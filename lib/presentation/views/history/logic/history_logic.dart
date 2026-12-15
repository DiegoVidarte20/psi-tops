import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../../core/theme/chart_theme.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/history_models.dart';
import '../../../../data/models/plant_models.dart';

/// Máquina cargada en las gráficas.
class LoadedSeries {
  const LoadedSeries(this.id, this.name, this.color);

  /// Código del modelo de planta ("I1A").
  final String id;
  final String name;
  final Color color;
}

enum TypeFilter { integrado, rompedora, todos }

/// Cada cuánto resume el servidor los puntos de la gráfica.
const groupingOptions = {
  'auto': 'Automática',
  '15min': 'Cada 15 min',
  'hora': 'Cada 1 hora',
  'dia': 'Por día',
};

const _groupingSeconds = {'15min': 900, 'hora': 3600, 'dia': 86400};

/// Puntos por serie con la agrupación automática, y el tope de la API.
const _autoPoints = 600;
const _maxPoints = 2000;

/// Una variable que se puede graficar.
class ChartVariable {
  const ChartVariable(this.key, this.label, this.variable, this.aggregation);

  final String key;
  final String label;

  /// Nombre en la base (`metros`). Vacío = la velocidad principal de cada
  /// máquina (`vel_salida` en integrados, `vel_maquina` en rompedoras).
  final String variable;

  /// "promedio" (velocidades) o "ultimo" (contadores que solo suben).
  final String aggregation;

  /// Las velocidades se dibujan desde cero; los contadores, ajustados.
  bool get fromZero => aggregation == 'promedio';
}

const chartVariables = [
  ChartVariable('velocidad', 'Velocidad principal', '', 'promedio'),
  ChartVariable(
    'vel_alimentacion',
    'Velocidad de alimentación',
    'vel_alimentacion',
    'promedio',
  ),
  ChartVariable('metros', 'Metros (contador)', 'metros', 'ultimo'),
  ChartVariable('horometro', 'Horómetro', 'horometro', 'ultimo'),
];

ChartVariable chartVariableOf(String key) => chartVariables.firstWhere(
  (v) => v.key == key,
  orElse: () => chartVariables.first,
);

/// Resultado de una consulta: todo lo que pintan las tarjetas y gráficas.
class HistoryData {
  const HistoryData({
    required this.from,
    required this.to,
    required this.machines,
    required this.variable,
    required this.summary,
    this.daily = const [],
    this.shiftHours = const [],
    this.stops = const [],
    this.lines = const {},
    this.unit = '',
    this.intervalSeconds,
  });

  final DateTime from;
  final DateTime to;
  final List<LoadedSeries> machines;

  /// Variable de la gráfica de líneas.
  final ChartVariable variable;
  final HistorySummary summary;
  final List<DailyProduction> daily;
  final List<ShiftHours> shiftHours;
  final List<MachineStop> stops;

  /// Serie de la gráfica de cada máquina, por código. Falta la de las
  /// máquinas que no tienen esa variable.
  final Map<String, HistorySeries> lines;
  final String unit;

  /// Segundos que resume cada punto de la gráfica.
  final int? intervalSeconds;

  String nameOf(String code) {
    for (final m in machines) {
      if (m.id == code) return m.name;
    }
    return code;
  }

  /// Máquina bajo la que están guardados los datos de [code] (I3A → I1A).
  String dataMachineOf(String code) {
    final d = summary.of(code)?.dataMachine ?? '';
    return d.isEmpty ? code : d;
  }

  /// false si los datos de [code] ya los aporta otra máquina elegida antes
  /// (dos máquinas que leen del mismo PLC): así no se suman dos veces.
  bool counts(String code) {
    final source = dataMachineOf(code);
    for (final m in machines) {
      if (dataMachineOf(m.id) == source) return m.id == code;
    }
    return true;
  }

  /// Máquinas de la base que cubre la selección, sin repetir (para exportar).
  List<String> get dataMachines => [
    for (final m in machines)
      if (counts(m.id)) dataMachineOf(m.id),
  ];
}

/// Totales de la selección para las tarjetas de arriba. Lo que ninguna
/// máquina pudo aportar queda null (se muestra "—", nunca cero).
class HistoryTotals {
  const HistoryTotals({
    this.readings = 0,
    this.production,
    this.productionNames = const [],
    this.speedAvg,
    this.speedMax,
    this.speedMin,
    this.speedUnit = '',
    this.speedMachines = 0,
    this.hoursRunning,
    this.hoursStopped,
    this.hoursNoData,
    this.availability,
    this.stops,
    this.longest,
    this.reason = '',
  });

  final int readings;

  /// Metros del rango y las máquinas que los aportan.
  final double? production;
  final List<String> productionNames;

  /// Media de los promedios de velocidad de las máquinas con dato.
  final double? speedAvg;
  final double? speedMax;
  final double? speedMin;
  final String speedUnit;
  final int speedMachines;

  final double? hoursRunning;
  final double? hoursStopped;
  final double? hoursNoData;
  final double? availability;

  final int? stops;

  /// Máquina con la parada más larga del rango.
  final MachineSummary? longest;

  /// Primer motivo que da el servidor cuando falta algo.
  final String reason;

  factory HistoryTotals.of(HistoryData d) {
    final rows = [
      for (final m in d.summary.machines)
        if (d.counts(m.machine)) m,
    ];

    double? sum(double? Function(MachineSummary m) pick) {
      double? total;
      for (final m in rows) {
        final v = pick(m);
        if (v != null) total = (total ?? 0.0) + v;
      }
      return total;
    }

    final speeds = [
      for (final m in rows)
        if (m.speedAvg != null) m,
    ];
    double? speedMax;
    double? speedMin;
    for (final m in speeds) {
      final hi = m.speedMax;
      final lo = m.speedMinRunning;
      if (hi != null && (speedMax == null || hi > speedMax)) speedMax = hi;
      if (lo != null && (speedMin == null || lo < speedMin)) speedMin = lo;
    }

    int? stops;
    MachineSummary? longest;
    for (final m in rows) {
      final n = m.stops;
      if (n != null) stops = (stops ?? 0) + n;
      final s = m.longestStopSeconds;
      if (s != null && s > (longest?.longestStopSeconds ?? 0)) longest = m;
    }

    final run = sum((m) => m.hoursRunning);
    final stop = sum((m) => m.hoursStopped);
    final known = (run ?? 0.0) + (stop ?? 0.0);

    return HistoryTotals(
      readings: rows.fold(0, (a, m) => a + m.readings),
      production: sum((m) => m.production),
      productionNames: [
        for (final m in rows)
          if (m.production != null) d.nameOf(m.machine),
      ],
      speedAvg: speeds.isEmpty
          ? null
          : speeds.fold(0.0, (a, m) => a + (m.speedAvg ?? 0.0)) / speeds.length,
      speedMax: speedMax,
      speedMin: speedMin,
      speedUnit: speeds.isEmpty ? '' : speeds.first.speedUnit,
      speedMachines: speeds.length,
      hoursRunning: run,
      hoursStopped: stop,
      hoursNoData: sum((m) => m.hoursNoData),
      availability: run == null || known <= 0 ? null : run / known * 100,
      stops: stops,
      longest: longest,
      reason: rows
          .map((m) => m.reason)
          .firstWhere((r) => r.isNotEmpty, orElse: () => ''),
    );
  }
}

/// Filtros y resultado de "Histórico y gráficas". Todo sale del servidor:
/// las líneas y máquinas, del modelo de planta; los números, de las
/// consultas del histórico (`/historico/resumen`, `/serie`…).
class HistoryController extends ChangeNotifier {
  HistoryController({required this.api, DateTime Function()? now})
    : _now = now ?? DateTime.now {
    _resetRange();
  }

  final PlcApi api;
  final DateTime Function() _now;

  late DateTime from;
  late DateTime to;

  /// true mientras "Hasta" no se toque: cada consulta llega hasta ahora.
  bool _toIsNow = true;

  static DateTime get minDate => DateTime(
    DateTime.now().year - 5,
    DateTime.now().month,
    DateTime.now().day,
  );
  static DateTime get maxDate => DateTime.now().add(const Duration(days: 1));

  /// Código de la línea elegida ("" hasta que llega el modelo de planta).
  String line = '';
  TypeFilter machineType = TypeFilter.integrado;
  String grouping = 'auto';

  /// Clave de [chartVariables].
  String variable = 'velocidad';

  /// Códigos de las máquinas marcadas.
  final List<String> machines = [];

  /// Líneas del modelo de planta (vacío hasta que el servidor responde).
  List<PlantLine> lines = const [];
  bool _preselected = false;

  /// Última consulta que terminó bien.
  HistoryData? data;

  /// Error de la última consulta (null = fue bien).
  String? error;
  bool loading = false;

  int _request = 0;
  bool _disposed = false;

  void _resetRange() {
    final n = _now();
    to = DateTime(n.year, n.month, n.day, n.hour, n.minute);
    // Los últimos 7 días naturales: desde las 00:00 de hace 6 días.
    from = DateTime(n.year, n.month, n.day).subtract(const Duration(days: 6));
    _toIsNow = true;
  }

  /// Recibe el modelo de planta (se llama cada vez que se refresca). La
  /// primera vez elige la selección inicial: [preferred] si se abrió desde
  /// el detalle de una máquina; si no, la primera línea. Devuelve true
  /// cuando acaba de elegirla, para lanzar la primera consulta.
  bool setPlant(PlantState? plant, {String? preferred}) {
    if (plant == null || plant.lines.isEmpty) return false;
    lines = plant.lines;
    if (_preselected) return false;
    _preselected = true;

    PlantMachine? wanted;
    for (final m in plant.allMachines) {
      if (m.code == preferred && m.plc.isNotEmpty) wanted = m;
    }
    if (wanted != null) {
      line = wanted.line;
      machineType = wanted.isBreaker
          ? TypeFilter.rompedora
          : TypeFilter.integrado;
      machines
        ..clear()
        ..add(wanted.code);
    } else {
      line = lines.first.code;
      _selectDefaults();
    }
    return machines.isNotEmpty;
  }

  PlantLine? get _line {
    for (final l in lines) {
      if (l.code == line) return l;
    }
    return null;
  }

  bool _matches(PlantMachine m) => switch (machineType) {
    TypeFilter.todos => true,
    TypeFilter.integrado => !m.isBreaker,
    TypeFilter.rompedora => m.isBreaker,
  };

  /// Opciones del selector de línea.
  Map<String, String> get lineOptions => lines.isEmpty
      ? const {'': 'Cargando…'}
      : {
          for (final l in lines)
            l.code: l.name.isEmpty ? 'Línea ${l.code}' : l.name,
        };

  /// Máquinas de la línea y del tipo elegidos que se pueden consultar.
  List<PlantMachine> get lineMachines => [
    for (final m in _line?.machines ?? const <PlantMachine>[])
      if (m.plc.isNotEmpty && _matches(m)) m,
  ];

  /// Las de la línea y del tipo elegidos que no tienen PLC: sin histórico.
  List<PlantMachine> get machinesWithoutPlc => [
    for (final m in _line?.machines ?? const <PlantMachine>[])
      if (m.plc.isEmpty && _matches(m)) m,
  ];

  /// Color de una máquina: su posición dentro de la línea.
  Color colorFor(String code) {
    final all = _line?.machines ?? const <PlantMachine>[];
    final pos = all.indexWhere((m) => m.code == code);
    return ChartTheme.series[(pos < 0 ? 0 : pos) % ChartTheme.series.length];
  }

  void _selectDefaults() {
    machines
      ..clear()
      ..addAll(lineMachines.take(2).map((m) => m.code));
  }

  void setFrom(DateTime v) {
    from = v;
    if (to.isBefore(from)) to = from;
    notifyListeners();
  }

  void setTo(DateTime v) {
    to = v;
    _toIsNow = false;
    if (from.isAfter(to)) from = to;
    notifyListeners();
  }

  void setLine(String v) {
    line = v;
    _selectDefaults();
    notifyListeners();
  }

  void setMachineType(TypeFilter v) {
    machineType = v;
    _selectDefaults();
    notifyListeners();
  }

  void setGrouping(String v) {
    grouping = v;
    notifyListeners();
  }

  void setVariable(String v) {
    variable = v;
    notifyListeners();
  }

  void toggleMachine(String code) {
    machines.contains(code) ? machines.remove(code) : machines.add(code);
    notifyListeners();
  }

  /// Puntos por serie que hacen que el servidor agrupe como se eligió (él
  /// usa el intervalo "redondo" más corto que no pasa de esos puntos).
  int _points(DateTime f, DateTime t) {
    final step = _groupingSeconds[grouping];
    if (step == null) return _autoPoints;
    final n = (t.difference(f).inSeconds / step).ceil();
    return math.max(1, math.min(_maxPoints, n));
  }

  /// Consulta el histórico con los filtros actuales. Sin máquinas marcadas
  /// no hace nada. Si falla, [error] dice por qué y se conserva [data].
  Future<void> load() async {
    final selected = [
      for (final m in _line?.machines ?? const <PlantMachine>[])
        if (machines.contains(m.code)) m,
    ];
    if (selected.isEmpty) return;
    if (_toIsNow) {
      final n = _now();
      to = DateTime(n.year, n.month, n.day, n.hour, n.minute);
    }
    final f = from;
    final t = to;
    if (!t.isAfter(f)) {
      error = 'El rango está vacío: «Hasta» tiene que ser posterior a «Desde».';
      notifyListeners();
      return;
    }

    final codes = [for (final m in selected) m.code];
    final chart = chartVariableOf(variable);
    final loaded = [
      for (final m in selected) LoadedSeries(m.code, m.name, colorFor(m.code)),
    ];
    final id = ++_request;
    loading = true;
    error = null;
    notifyListeners();

    HistoryData? next;
    String? failure;
    try {
      final r = await Future.wait<Object>([
        api.historySummary(machines: codes, from: f, to: t),
        api.historyDailyProduction(machines: codes, from: f, to: t),
        api.historyShiftHours(machines: codes, from: f, to: t),
        api.historyStops(machines: codes, from: f, to: t),
      ]);
      final summary = r[0] as HistorySummary;

      // Variable de la gráfica de cada máquina: la elegida o, si es la
      // velocidad principal, la que el servidor dice que tiene cada una.
      final variableOf = <String, String>{};
      for (final code in codes) {
        final v = chart.variable.isNotEmpty
            ? chart.variable
            : (summary.of(code)?.speedVariable ?? '');
        if (v.isNotEmpty) variableOf[code] = v;
      }
      HistorySeriesResult? series;
      if (variableOf.isNotEmpty) {
        series = await api.historySeries(
          machines: variableOf.keys.toList(),
          variables: variableOf.values.toSet().toList(),
          from: f,
          to: t,
          points: _points(f, t),
          aggregation: chart.aggregation,
        );
      }

      final chartLines = <String, HistorySeries>{};
      var unit = '';
      for (final e in variableOf.entries) {
        final s = series?.find(e.key, e.value);
        if (s == null) continue;
        chartLines[e.key] = s;
        if (unit.isEmpty) unit = s.unit;
      }

      next = HistoryData(
        from: f,
        to: t,
        machines: loaded,
        variable: chart,
        summary: summary,
        daily: r[1] as List<DailyProduction>,
        shiftHours: r[2] as List<ShiftHours>,
        stops: r[3] as List<MachineStop>,
        lines: chartLines,
        unit: unit,
        intervalSeconds: series?.intervalSeconds,
      );
    } on ApiException catch (e) {
      failure = e.message;
    } catch (_) {
      failure = 'El servidor respondió algo que no se pudo leer.';
    }

    // Otra consulta más nueva está en curso: esta ya no cuenta.
    if (_disposed || id != _request) return;
    if (next != null) data = next;
    error = failure;
    loading = false;
    notifyListeners();
  }

  /// Vuelve a los filtros iniciales y desmarca las máquinas.
  void clear() {
    _resetRange();
    grouping = 'auto';
    variable = 'velocidad';
    machineType = TypeFilter.integrado;
    if (lines.isNotEmpty) line = lines.first.code;
    machines.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
