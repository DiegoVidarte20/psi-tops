import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../../../../core/utils/save_file.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/plc_api_models.dart';

/// Columnas de la tabla `Plc_VR` (+ su `VR_maquina`) que se pueden ver y
/// exportar.
class DbColumn {
  const DbColumn(this.key, this.label, {this.checked = true});
  final String key;
  final String label;
  final bool checked;
}

const plcVrColumns = [
  DbColumn('id', 'ID'),
  DbColumn('fecha_hora', 'Fecha / hora'),
  DbColumn('maquina', 'Máquina'),
  DbColumn('variable', 'Variable'),
  DbColumn('valor', 'Valor'),
  DbColumn('unidad', 'Unidad'),
  DbColumn('estado', 'Estado'),
  DbColumn('id_turnos', 'Turno'),
  DbColumn('id_usuario', 'Usuario', checked: false),
  DbColumn('tag_plc', 'Tag del PLC', checked: false),
];

const quickRanges = ['Hoy', 'Últimos 7 días', 'Este mes', 'Este año'];

class DbFilters {
  DbFilters({
    required this.from,
    required this.to,
    this.range = 'Hoy',
    this.machine = todas,
    this.variable = todas,
    this.shiftId,
    this.state = todas,
  });

  static const todas = '';

  DateTime from;
  DateTime to;
  String? range;

  /// '' = todas.
  String machine;
  String variable;

  /// null = todos los turnos.
  int? shiftId;

  /// '' = cualquiera.
  String state;

  factory DbFilters.initial(DateTime now) => DbFilters(
    from: DateTime(now.year, now.month, now.day),
    to: DateTime(now.year, now.month, now.day, now.hour, now.minute),
  );

  DbFilters copy() => DbFilters(
    from: from,
    to: to,
    range: range,
    machine: machine,
    variable: variable,
    shiftId: shiftId,
    state: state,
  );
}

/// Pestaña "Base de datos": consulta de las lecturas guardadas (`Plc_VR`)
/// con `GET /plc-vr`. Filtros, paginación del servidor, columnas visibles y
/// selección de filas.
class DatabaseController extends ChangeNotifier {
  DatabaseController({
    required this.api,
    DateTime Function()? clock,
    FileSaver? saver,
  }) : _now = clock ?? DateTime.now,
       _saver = saver {
    draft = DbFilters.initial(_now());
    _applied = draft.copy();
    load();
  }

  final PlcApi api;
  final DateTime Function() _now;
  /// null = el global [fileSaver] (descarga en web, diálogo en celular).
  final FileSaver? _saver;
  bool _disposed = false;

  // ---------- Opciones de los filtros ----------
  List<String> machines = const [];
  List<({String machine, String variable, String? unit})> variables =
      const [];
  List<ShiftInfo> shifts = const [];

  /// `GET /plc-vr/resumen` y `GET /db/conexion` (tarjetas de abajo).
  Map<String, dynamic>? summary;
  DbStatus? db;

  /// Variables de la máquina elegida (o todas).
  List<String> variablesFor(String machine) {
    final set = <String>{
      for (final v in variables)
        if (machine.isEmpty || v.machine == machine) v.variable,
    };
    return set.toList()..sort();
  }

  /// Valores de `estado` vistos (siempre incluye "ok").
  final Set<String> states = {'ok'};

  ShiftInfo? shift(int? id) =>
      id == null ? null : shifts.where((s) => s.id == id).firstOrNull;

  /// Texto del turno en el filtro: "Turno 1"; si dos se llaman igual,
  /// "prueba (#2)" para distinguirlos.
  String shiftOption(ShiftInfo s) {
    final dup = shifts.where((o) => o.label == s.label).length > 1;
    return dup ? '${s.label} (#${s.id})' : s.label;
  }

  // ---------- Filtros ----------
  late DbFilters draft;
  late DbFilters _applied;

  /// Los filtros con los que se consultó (y con los que se exporta).
  DbFilters get applied => _applied;

  void updateDraft(void Function(DbFilters f) change) {
    change(draft);
    notifyListeners();
  }

  void setMachine(String m) {
    draft.machine = m;
    if (!variablesFor(m).contains(draft.variable)) {
      draft.variable = DbFilters.todas;
    }
    notifyListeners();
  }

  void setQuickRange(String r) {
    final now = _now();
    draft.range = r;
    draft.to = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    draft.from = switch (r) {
      'Hoy' => DateTime(now.year, now.month, now.day),
      'Últimos 7 días' => DateTime(now.year, now.month, now.day - 7),
      'Este mes' => DateTime(now.year, now.month, 1),
      _ => DateTime(now.year, 1, 1),
    };
    notifyListeners();
  }

  /// Aplica los filtros y devuelve cuántos registros hay.
  Future<int> applyFilters() async {
    _applied = draft.copy();
    page = 1;
    await _query();
    return total;
  }

  /// Filtra por el tag de una fila: pone su máquina y variable (ese par
  /// identifica el tag) y consulta. Fechas, turno y estado se mantienen.
  Future<int> filterByRecord(PlcVrRecord r) async {
    draft
      ..machine = r.machine
      ..variable = r.variable;
    return applyFilters();
  }

  void clearFilters() {
    draft = DbFilters.initial(_now());
    notifyListeners();
  }

  // ---------- Datos ----------
  bool loading = false;
  String? error;
  List<PlcVrRecord> rows = const [];

  /// Total en la base con los filtros aplicados (todas las páginas).
  int total = 0;

  /// Carga las opciones de los filtros y la primera página.
  Future<void> load() async {
    loading = true;
    error = null;
    _notify();
    try {
      final r = await Future.wait([
        api.readingMachines(),
        api.readingVariables(),
        api.shifts(),
        api.readingsSummary(),
        api.dbStatus(),
      ]);
      machines = (r[0] as List<String>)..sort();
      variables =
          r[1] as List<({String machine, String variable, String? unit})>;
      shifts = (r[2] as List<ShiftInfo>)
        ..sort((a, b) => a.label.compareTo(b.label));
      summary = r[3] as Map<String, dynamic>;
      db = r[4] as DbStatus;
    } on ApiException catch (e) {
      error = e.message;
    }
    await _query();
  }

  /// Vuelve a pedir la página actual (botón Actualizar).
  Future<void> reload() => load();

  Future<void> _query() async {
    loading = true;
    _notify();
    final f = _applied;
    try {
      final p = await api.readings(
        machine: f.machine.isEmpty ? null : f.machine,
        variable: f.variable.isEmpty ? null : f.variable,
        shiftId: f.shiftId,
        from: f.from,
        // "Hasta" incluye todo el minuto (12:05 -> 12:05:59).
        to: f.to.add(const Duration(seconds: 59)),
        state: f.state.isEmpty ? null : f.state,
        ascending: ascending,
        limit: perPage,
        page: page,
      );
      rows = p.items;
      total = p.total;
      for (final r in rows) {
        if (r.state != null) states.add(r.state!);
      }
      error = null;
    } on ApiException catch (e) {
      rows = const [];
      total = 0;
      error = e.message;
    } finally {
      loading = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // ---------- Búsqueda (en la página) + paginación (servidor) ----------
  String query = '';
  int page = 1;
  int perPage = 25;

  /// true = más antiguos primero (desde el registro 1); false = más nuevos.
  bool ascending = false;

  /// Cambia el orden y vuelve a la página 1.
  Future<void> setAscending(bool v) async {
    if (v == ascending) return;
    ascending = v;
    page = 1;
    await _query();
  }

  Future<void> toggleOrder() => setAscending(!ascending);

  void setQuery(String q) {
    query = q;
    notifyListeners();
  }

  Future<void> setPerPage(int v) async {
    perPage = v;
    page = 1;
    await _query();
  }

  Future<void> setPage(int p) async {
    final next = p.clamp(1, pageCount);
    if (next == page) return;
    page = next;
    await _query();
  }

  int get pageCount => math.max(1, (total / perPage).ceil());

  /// Filas de la página que coinciden con la búsqueda.
  List<PlcVrRecord> get pageRows {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return rows;
    return rows.where((r) => _searchText(r).contains(q)).toList();
  }

  /// Todo lo que se ve en la fila, como texto, para el buscador:
  /// ID, fecha/hora, máquina, variable, valor, unidad, estado, tag,
  /// turno y usuario.
  String _searchText(PlcVrRecord r) {
    String two(int v) => v.toString().padLeft(2, '0');
    final t = r.time;
    final fecha = t == null
        ? ''
        : '${two(t.day)}/${two(t.month)}/${t.year} '
              '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
    final s = shift(r.shiftId);
    final v = r.value;
    return [
      '${r.id}',
      fecha,
      r.machine,
      r.variable,
      // "22.5" o "22,5" (la tabla lo muestra con coma)
      if (v != null) ...['$v', '$v'.replaceAll('.', ',')],
      r.unit ?? '',
      r.state ?? '',
      r.tagPlc ?? '',
      s?.label ?? '',
      s?.user ?? '',
    ].join(' ').toLowerCase();
  }

  /// "1 – 25" de la página actual (o "0" si no hay filas).
  String get rangeLabel {
    if (total == 0) return '0';
    final start = (page - 1) * perPage + 1;
    final end = math.min(page * perPage, total);
    return '$start – $end';
  }

  // ---------- Columnas visibles en la tabla ----------
  // (el Excel del backend siempre trae todas)
  final Set<String> exportCols = {
    for (final c in plcVrColumns)
      if (c.checked) c.key,
  };

  List<DbColumn> get visibleColumns =>
      plcVrColumns.where((c) => exportCols.contains(c.key)).toList();

  void toggleExportCol(String key) {
    exportCols.contains(key) ? exportCols.remove(key) : exportCols.add(key);
    notifyListeners();
  }

  void setAllExportCols(bool all) {
    exportCols.clear();
    if (all) exportCols.addAll(plcVrColumns.map((c) => c.key));
    notifyListeners();
  }

  // ---------- Exportar a Excel (POST /export/excel) ----------
  bool exporting = false;

  /// El Excel no filtra por estado ni por la búsqueda de la página.
  bool get exportIgnoresSomething =>
      _applied.state.isNotEmpty || query.trim().isNotEmpty;

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String _dt(DateTime d) =>
      '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

  /// "Turno 1 · PLC_1 · 03/11/2026 06:00 – 03/11/2026 14:00".
  String get exportTitle {
    final f = _applied;
    return [
      shift(f.shiftId)?.label ?? 'Todos los turnos',
      f.machine.isEmpty ? 'Todas las máquinas' : f.machine,
      if (f.variable.isNotEmpty) f.variable,
      '${_dt(f.from)} – ${_dt(f.to)}',
    ].join(' · ');
  }

  /// "psi_top_Turno_1_PLC_1_20261103_1530.xlsx".
  String get exportFileName {
    final f = _applied;
    final n = _now();
    final parts = [
      'psi_top',
      if (shift(f.shiftId) != null) shift(f.shiftId)!.label,
      if (f.machine.isNotEmpty) f.machine,
      '${n.year}${_two(n.month)}${_two(n.day)}_${_two(n.hour)}${_two(n.minute)}',
    ];
    final name = parts
        .join('_')
        .replaceAll(RegExp(r'[^A-Za-z0-9_\-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return '$name.xlsx';
  }

  /// Genera el Excel con los filtros aplicados y lo guarda en el
  /// dispositivo. Devuelve el nombre del archivo, o null si se canceló.
  /// Lanza [ApiException] si la API falla.
  Future<String?> exportExcel() async {
    if (exporting) return null;
    exporting = true;
    _notify();
    try {
      final f = _applied;
      final fileName = exportFileName;
      final file = await api.exportExcel(
        title: exportTitle,
        machine: f.machine.isEmpty ? null : f.machine,
        variables: f.variable.isEmpty ? const [] : [f.variable],
        shiftId: f.shiftId,
        from: f.from,
        to: f.to.add(const Duration(seconds: 59)),
        fileName: fileName,
      );
      // En web no se ve Content-Disposition (CORS): se usa el nombre propio.
      final name = file.fileName.startsWith('historico') ? fileName : file.fileName;
      final saved = await (_saver ?? fileSaver)(name, file.bytes, xlsxMime);
      return saved ? name : null;
    } finally {
      exporting = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
