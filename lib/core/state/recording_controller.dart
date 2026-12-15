import 'dart:async';
import 'dart:collection';
import 'package:flutter/widgets.dart';
import '../../data/api/api_exception.dart';
import '../../data/api/plc_api.dart';
import '../../data/models/plc_api_models.dart';
import '../config/api_config.dart';

/// Cada cuánto se guarda un registro de cada variable.
enum RecordInterval {
  s1('1 s', 'Cada 1 s', 1),
  s5('5 s', 'Cada 5 s', 5),
  s10('10 s', 'Cada 10 s', 10),
  m1('1 min', 'Cada 1 min', 60),
  changes('Solo cambios', 'Solo cuando cambian', null);

  const RecordInterval(this.short, this.label, this.seconds);
  final String short;
  final String label;

  /// null = solo cuando cambia el valor.
  final int? seconds;

  /// Modo del historizador del backend.
  String get mode => seconds == null ? 'cambios' : 'muestreo';
  int get intervalMs => (seconds ?? 1) * 1000;

  /// El intervalo más parecido a lo que tiene configurado el backend.
  static RecordInterval fromBackend(String mode, int ms) {
    if (mode == 'cambios') return RecordInterval.changes;
    final timed = values.where((i) => i.seconds != null);
    return timed.reduce(
      (a, b) =>
          (a.intervalMs - ms).abs() <= (b.intervalMs - ms).abs() ? a : b,
    );
  }
}

enum RecordState { idle, recording, paused }

/// Qué variables de qué PLC se graban y el estado del grabado.
///
/// Usa el historizador del backend: las lecturas van a la tabla `Plc_VR` de
/// SQL Server, dentro del turno que se elige (Turno 1, 2, 3… creados en
/// Base de datos → Turnos). Los turnos se reutilizan: detener NO los cierra.
/// - Iniciar: `GET /planta/historizar` (para saber con qué nombre guarda
///   el modelo de planta cada variable) + `PUT /historico/tags` +
///   `PUT /historico/config` + `POST /historico/iniciar`.
/// Esto es el grabado MANUAL. Desde el backend 1.6 las variables del modelo
/// de planta se guardan además solas (capa automática), y si una variable
/// está en las dos listas con el mismo nombre no se repiten filas.
/// - Mientras graba: `GET /historico` y `GET /plc-vr?id_turnos=` (registros
///   guardados del turno) cada [activePoll].
/// - Pausar y Detener = `POST /historico/detener` sin cerrar el turno;
///   Reanudar = iniciar en el mismo turno.
/// Si el historizador ya estaba activo (otra pantalla, otro celular), lo
/// muestra y bloquea la selección.
class RecordingController extends ChangeNotifier {
  RecordingController({
    this.api,
    String Function(String plcId)? machineOf,
    this.userId = ApiConfig.userId,
    DateTime Function()? clock,
    this.activePoll = const Duration(seconds: 2),
    this.idlePoll = const Duration(seconds: 10),
  }) : machineOf = machineOf ?? ((id) => id),
       _now = clock ?? DateTime.now {
    if (api != null) _schedule(Duration.zero);
  }

  /// null = sin backend (no se puede grabar).
  final PlcApi? api;

  /// Columna `maquina` de cada PLC (p. ej. "PLC_1").
  String Function(String plcId) machineOf;
  final int userId;
  final Duration activePoll;
  final Duration idlePoll;
  final DateTime Function() _now;

  /// plc_id -> nombres completos de tag (`LiveTag.name`).
  final Map<String, Set<String>> _sel = {};

  RecordInterval interval = RecordInterval.s1;
  RecordState state = RecordState.idle;
  String name = '';

  /// Registros guardados en la base en este grabado (lecturas del turno).
  int records = 0;
  DateTime? lastSavedAt;

  /// Turno del grabado en curso.
  int? shiftId;

  /// Último turno elegido en el diálogo (se propone la próxima vez).
  int? chosenShiftId;

  /// Último error del backend o de la red (null = todo bien).
  String? error;

  /// Estado de la base de datos (null = todavía no se sabe).
  DbStatus? db;

  /// Hora de la última fila guardada en Plc_VR por el historizador
  /// (`ultimo_insert`), aunque no se esté grabando ahora.
  DateTime? lastInsert;

  /// Total de lecturas en Plc_VR (`GET /plc-vr/resumen`); null = no se sabe.
  int? totalReadings;

  /// Variables del modelo de planta que el servidor está guardando solo
  /// (capa automática del backend 1.6); 0 = no lo hace o no se sabe.
  int autoTags = 0;

  /// Esperando una respuesta de iniciar / pausar / detener.
  bool busy = false;

  DateTime? _startedAt;

  /// Desde cuándo se cuentan las filas de este grabado en el turno.
  DateTime? _countFrom;
  DateTime? _pausedAt;
  Duration _pausedTotal = Duration.zero;
  Timer? _timer;
  Future<void>? _inflight;
  bool _disposed = false;

  /// Sube con cada iniciar/pausar/reanudar/detener: un refresh que empezó
  /// antes trae un estado viejo y se descarta.
  int _gen = 0;

  bool get isActive => state != RecordState.idle;
  bool get isPaused => state == RecordState.paused;

  /// Mientras se graba no se puede cambiar la selección.
  bool get locked => isActive || busy;

  /// La base está conectada (o todavía no se sabe).
  bool get dbReady => db == null || db!.connected;

  Duration get elapsed {
    final start = _startedAt;
    if (start == null) return Duration.zero;
    final end = (isPaused ? _pausedAt : null) ?? _now();
    final d = end.difference(start) - _pausedTotal;
    return d.isNegative ? Duration.zero : d;
  }

  // ------------------------------------------------------------ Selección

  Set<String> selectedOf(String plcId) =>
      UnmodifiableSetView(_sel[plcId] ?? const <String>{});

  bool isSelected(String plcId, String tag) =>
      _sel[plcId]?.contains(tag) ?? false;

  int countOf(String plcId) => _sel[plcId]?.length ?? 0;

  int get total => _sel.values.fold(0, (n, s) => n + s.length);

  /// PLC con al menos una variable marcada.
  List<String> get plcIds => [
    for (final e in _sel.entries)
      if (e.value.isNotEmpty) e.key,
  ];

  int get plcCount => plcIds.length;

  void toggle(String plcId, String tag) {
    if (locked) return;
    final s = _sel.putIfAbsent(plcId, () => <String>{});
    s.contains(tag) ? s.remove(tag) : s.add(tag);
    notifyListeners();
  }

  void setMany(String plcId, Iterable<String> tags, bool on) {
    if (locked) return;
    final s = _sel.putIfAbsent(plcId, () => <String>{});
    on ? s.addAll(tags) : s.removeAll(tags);
    notifyListeners();
  }

  /// Olvida un PLC quitado.
  void forgetPlc(String plcId) {
    if (_sel.remove(plcId) != null) notifyListeners();
  }

  void clear() {
    if (locked) return;
    _sel.clear();
    notifyListeners();
  }

  void setInterval(RecordInterval i) {
    if (locked) return;
    interval = i;
    notifyListeners();
  }

  /// Registros por hora estimados (null = depende de los cambios).
  int? get perHour {
    final s = interval.seconds;
    return s == null ? null : total * 3600 ~/ s;
  }

  /// Columna `variable`: la ruta sin el DB
  /// ("DB_OPCUA_Test.Data.Real32.0.Value" -> "Data.Real32.0.Value").
  static String variableOf(String tag) {
    final i = tag.indexOf('.');
    final v = i < 0 || i == tag.length - 1 ? tag : tag.substring(i + 1);
    return v.length <= 100 ? v : v.substring(v.length - 100);
  }

  List<HistorianTag> _tagList() => [
    for (final e in _sel.entries)
      for (final t in e.value)
        HistorianTag(
          plcId: e.key,
          tag: t,
          machine: _cut(machineOf(e.key), 100),
          variable: variableOf(t),
        ),
  ];

  static String _cut(String s, int n) => s.length <= n ? s : s.substring(0, n);

  /// La selección con el nombre con que se guarda en la base. Las variables
  /// que están en el modelo de planta llevan su máquina y su nombre del
  /// modelo ("I1A" · "vel_salida"): así las encuentran Detalle de máquina e
  /// Histórico. Las demás, el PLC y la ruta del tag, como siempre.
  Future<List<HistorianTag>> _namedTags(PlcApi a) async {
    final manual = _tagList();
    final List<HistorianTag> model;
    try {
      model = await a.plantHistorianTags();
    } on ApiException {
      return manual; // backend sin modelo de planta
    }
    final byKey = {for (final t in model) '${t.plcId}|${t.tag}': t};
    return [for (final t in manual) byKey['${t.plcId}|${t.tag}'] ?? t];
  }

  PlcApi _api() =>
      api ?? (throw const ApiException('No hay conexión con la API.'));

  // ------------------------------------------------------------ Grabado

  /// Sube la selección al historizador y empieza a guardar en la base,
  /// dentro del turno [shiftId] ([shiftName] es solo para mostrarlo).
  /// Lanza [ApiException] si la base no está conectada o la API falla.
  Future<void> start({required int shiftId, String shiftName = ''}) async {
    if (isActive || busy || total == 0) return;
    final a = _api();
    await _run(() async {
      final status = await a.dbStatus();
      db = status;
      if (!status.connected) throw ApiException(status.problem);
      await a.setHistorianTags(await _namedTags(a));
      await a.setHistorianConfig(
        mode: interval.mode,
        intervalMs: interval.seconds == null ? null : interval.intervalMs,
      );
      // Margen por si el reloj del servidor va unos segundos atrás.
      final from = _now().subtract(const Duration(seconds: 2));
      await a.startHistorian(userId: userId, shiftId: shiftId);
      this.shiftId = shiftId;
      chosenShiftId = shiftId;
      name = shiftName;
      state = RecordState.recording;
      records = 0;
      lastSavedAt = null;
      error = null;
      _startedAt = _now();
      _countFrom = from;
      _pausedAt = null;
      _pausedTotal = Duration.zero;
    });
    _schedule(activePoll);
  }

  /// Deja de guardar sin cerrar el turno.
  Future<void> pause() async {
    if (state != RecordState.recording || busy) return;
    final a = _api();
    await _run(() async {
      await a.stopHistorian(closeShift: false);
      state = RecordState.paused;
      _pausedAt = _now();
    });
  }

  /// Vuelve a guardar en el mismo turno.
  Future<void> resume() async {
    if (state != RecordState.paused || busy) return;
    final a = _api();
    await _run(() async {
      await a.startHistorian(userId: userId, shiftId: shiftId);
      if (_pausedAt != null) _pausedTotal += _now().difference(_pausedAt!);
      _pausedAt = null;
      state = RecordState.recording;
    });
    _schedule(activePoll);
  }

  /// Detiene (el turno queda como está, para volver a usarlo) y devuelve
  /// el resumen del grabado.
  Future<({int records, Duration elapsed})> stop() async {
    final summary = (records: records, elapsed: elapsed);
    if (!isActive || busy) return summary;
    final a = _api();
    await _run(() async {
      if (!isPaused) await a.stopHistorian(closeShift: false);
      await _refreshShift(a);
      _reset();
    });
    return (records: records, elapsed: summary.elapsed);
  }

  void _reset() {
    state = RecordState.idle;
    shiftId = null;
    _startedAt = null;
    _countFrom = null;
    _pausedAt = null;
    _pausedTotal = Duration.zero;
  }

  Future<void> _run(Future<void> Function() body) async {
    _gen++;
    busy = true;
    notifyListeners();
    try {
      await body();
    } on ApiException catch (e) {
      error = e.message;
      rethrow;
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  // ------------------------------------------------- Estado del backend

  void _schedule(Duration d) {
    _timer?.cancel();
    if (_disposed || api == null) return;
    _timer = Timer(d, () async {
      await refresh();
      _schedule(state == RecordState.recording ? activePoll : idlePoll);
    });
  }

  /// Lee el historizador (y la base y el turno) y actualiza la tarjeta.
  /// Si ya hay una lectura en curso, espera esa.
  Future<void> refresh() {
    if (api == null || busy || _disposed) return Future.value();
    return _inflight ??= _refresh().whenComplete(() => _inflight = null);
  }

  Future<void> _refresh() async {
    final a = api!;
    final gen = _gen;
    try {
      final h = await a.historian();
      final d = isActive ? db : await a.dbStatus();
      if (gen != _gen || busy || _disposed) return;
      db = d;
      autoTags = h.autoRecording ? h.autoTags : 0;
      lastInsert = h.lastInsert ?? lastInsert;
      await _apply(a, h);
      error = h.error;
      // Para el sidebar: total de lecturas guardadas (si la base responde).
      if (d?.connected ?? false) {
        try {
          final n = (await a.readingsSummary())['lecturas'];
          if (n is num) totalReadings = n.toInt();
        } on ApiException {
          // No es crítico: se reintenta en el siguiente sondeo.
        }
      }
    } on ApiException catch (e) {
      if (gen == _gen) error = e.message;
    } finally {
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _apply(PlcApi a, HistorianStatus h) async {
    if (h.active) {
      if (state != RecordState.recording) {
        // Lo inició otra pantalla (o se abrió la app grabando).
        final restore = state == RecordState.idle;
        shiftId = h.shiftId;
        _adopt(h);
        state = RecordState.recording;
        if (restore) await _restoreTimes(a);
      }
      lastSavedAt = h.lastInsert ?? lastSavedAt;
      await _refreshShift(a);
      return;
    }
    if (state == RecordState.recording) {
      // Lo detuvieron desde otro lado.
      _reset();
      return;
    }
    // Los turnos se reutilizan y quedan "abiertos": un turno abierto no
    // significa un grabado en pausa, así que no se restaura la pausa.
  }

  /// La selección y el muestreo pasan a ser los del backend.
  void _adopt(HistorianStatus h) {
    _sel.clear();
    for (final t in h.tags.where((t) => t.active)) {
      _sel.putIfAbsent(t.plcId, () => <String>{}).add(t.tag);
    }
    interval = RecordInterval.fromBackend(h.mode, h.intervalMs);
  }

  /// Grabado iniciado en otro lado: no se sabe cuándo empezó, así que el
  /// tiempo y los registros se cuentan desde que esta pantalla lo ve.
  Future<void> _restoreTimes(PlcApi a) async {
    final id = shiftId;
    final s = id == null ? null : await _shiftOrNull(a, id);
    name = s?.label ?? name;
    _startedAt = _now();
    _countFrom = _now().subtract(activePoll);
    _pausedTotal = Duration.zero;
  }

  /// Registros guardados = filas de Plc_VR del turno desde que empezó este
  /// grabado.
  Future<void> _refreshShift(PlcApi a) async {
    final id = shiftId;
    if (id == null) return;
    try {
      records = await a.shiftReadings(id, from: _countFrom);
    } on ApiException {
      // Se reintenta en el siguiente sondeo.
    }
  }

  Future<ShiftInfo?> _shiftOrNull(PlcApi a, int id) async {
    try {
      return await a.shift(id);
    } on ApiException {
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// Da acceso al [RecordingController] en toda la app.
class RecordingScope extends InheritedNotifier<RecordingController> {
  const RecordingScope({
    super.key,
    required RecordingController controller,
    required super.child,
  }) : super(notifier: controller);

  static RecordingController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecordingScope>()!.notifier!;

  static RecordingController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RecordingScope>()!.notifier!;
}
