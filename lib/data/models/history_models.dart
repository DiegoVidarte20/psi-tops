// Respuestas de las consultas del histórico del backend 1.6
// (`/historico/serie`, `/resumen`, `/produccion-diaria`, `/horas-turno` y
// `/paradas`; ver docs/HISTORICO.md del backend, sección 8).
//
// Regla del backend: lo que no se puede calcular llega `null` con su
// `motivo`, nunca cero. Aquí se conserva tal cual (campos anulables).

String _s(Object? v) => v == null ? '' : '$v';

double? _d(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

int? _i(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

Map<String, dynamic> _m(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<Map<String, dynamic>> _maps(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) Map<String, dynamic>.from(e),
];

/// Fecha-hora del histórico: hora local sin zona ("2026-12-02T06:00:00").
DateTime? _t(Object? v) {
  final s = _s(v);
  return s.isEmpty ? null : DateTime.tryParse(s)?.toLocal();
}

/// Un punto de una serie.
class HistoryPoint {
  const HistoryPoint({
    required this.time,
    this.value,
    this.min,
    this.max,
    this.count = 0,
    this.gap = false,
  });

  /// Inicio del intervalo (promedio / último) o instante del cambio.
  final DateTime time;

  /// null = desde aquí no hay lecturas ([gap]).
  final double? value;

  /// Mínimo y máximo de las lecturas del intervalo.
  final double? min;
  final double? max;

  /// Lecturas que entraron en el intervalo.
  final int count;

  /// `sin_datos`: las lecturas se interrumpen en este instante.
  final bool gap;

  static HistoryPoint? tryFromJson(Map json) {
    final t = _t(json['t']);
    if (t == null) return null;
    final value = _d(json['valor']);
    return HistoryPoint(
      time: t,
      value: value,
      min: _d(json['min']),
      max: _d(json['max']),
      count: _i(json['n']) ?? 0,
      gap: json['sin_datos'] == true || value == null,
    );
  }
}

List<HistoryPoint> _points(Object? v) {
  final out = <HistoryPoint>[];
  for (final json in _maps(v)) {
    final p = HistoryPoint.tryFromJson(json);
    if (p != null) out.add(p);
  }
  return out;
}

/// Serie de una variable de una máquina.
class HistorySeries {
  const HistorySeries({
    required this.machine,
    this.dataMachine = '',
    required this.variable,
    this.unit = '',
    this.total = 0,
    this.points = const [],
    this.reason = '',
  });

  /// Máquina pedida ("I3A").
  final String machine;

  /// Máquina bajo la que están guardados los datos ("I1A").
  final String dataMachine;
  final String variable;
  final String unit;

  /// Lecturas de la serie en el rango (antes de reducirlas).
  final int total;
  final List<HistoryPoint> points;

  /// Por qué no hay puntos (vacío si los hay).
  final String reason;

  /// true si no hay ningún valor que dibujar.
  bool get isEmpty => !points.any((p) => p.value != null);

  factory HistorySeries.fromJson(Map json) => HistorySeries(
    machine: _s(json['maquina']),
    dataMachine: _s(json['maquina_datos']),
    variable: _s(json['variable']),
    unit: _s(json['unidad']),
    total: _i(json['total']) ?? 0,
    points: _points(json['puntos']),
    reason: _s(json['motivo']),
  );
}

/// Respuesta de `GET /historico/serie`.
class HistorySeriesResult {
  const HistorySeriesResult({
    this.from,
    this.to,
    this.aggregation = '',
    this.intervalSeconds,
    this.series = const [],
  });

  final DateTime? from;
  final DateTime? to;

  /// promedio | ultimo | cambios.
  final String aggregation;

  /// Segundos por punto (null con `cambios`).
  final int? intervalSeconds;
  final List<HistorySeries> series;

  /// La serie de [machine] y [variable], si vino.
  HistorySeries? find(String machine, String variable) {
    for (final s in series) {
      if (s.machine == machine && s.variable == variable) return s;
    }
    return null;
  }

  factory HistorySeriesResult.fromJson(Map json) => HistorySeriesResult(
    from: _t(json['desde']),
    to: _t(json['hasta']),
    aggregation: _s(json['agregacion']),
    intervalSeconds: _i(json['intervalo_s']),
    series: [for (final s in _maps(json['series'])) HistorySeries.fromJson(s)],
  );
}

/// Resumen de una máquina en un rango (`GET /historico/resumen`).
class MachineSummary {
  const MachineSummary({
    required this.machine,
    this.dataMachine = '',
    this.readings = 0,
    this.speedVariable = '',
    this.speedUnit = '',
    this.speedAvg,
    this.speedMax,
    this.speedMinRunning,
    this.speedAvgRunning,
    this.hoursRunning,
    this.hoursStopped,
    this.hoursNoData,
    this.availability,
    this.stops,
    this.longestStopSeconds,
    this.longestStopStart,
    this.production,
    this.reason = '',
    this.reasons = const {},
  });

  final String machine;
  final String dataMachine;

  /// Filas guardadas de las variables de la máquina en el rango.
  final int readings;

  /// Velocidad principal: `vel_salida` (integrados) o `vel_maquina`.
  final String speedVariable;
  final String speedUnit;
  final double? speedAvg;
  final double? speedMax;
  final double? speedMinRunning;
  final double? speedAvgRunning;

  final double? hoursRunning;
  final double? hoursStopped;

  /// Ratos sin lecturas de estado: ni marcha ni parada.
  final double? hoursNoData;

  /// En marcha / (en marcha + detenida), en %.
  final double? availability;
  final int? stops;
  final int? longestStopSeconds;
  final DateTime? longestStopStart;

  /// Metros producidos (null si la máquina no tiene contadores).
  final double? production;

  /// Todo lo que no se pudo calcular, en una frase.
  final String reason;

  /// Motivo campo a campo (`horas`, `velocidad`, `produccion_m`…).
  final Map<String, String> reasons;

  factory MachineSummary.fromJson(Map json) {
    final speed = _m(json['velocidad']);
    final hours = _m(json['horas']);
    final stops = _m(json['paradas']);
    return MachineSummary(
      machine: _s(json['maquina']),
      dataMachine: _s(json['maquina_datos']),
      readings: _i(json['lecturas']) ?? 0,
      speedVariable: _s(speed['variable']),
      speedUnit: _s(speed['unidad']),
      speedAvg: _d(speed['promedio']),
      speedMax: _d(speed['max']),
      speedMinRunning: _d(speed['min_en_marcha']),
      speedAvgRunning: _d(speed['promedio_en_marcha']),
      hoursRunning: _d(hours['en_marcha']),
      hoursStopped: _d(hours['detenida']),
      hoursNoData: _d(hours['sin_datos']),
      availability: _d(json['disponibilidad_pct']),
      stops: _i(stops['cantidad']),
      longestStopSeconds: _i(stops['mas_larga_s']),
      longestStopStart: _t(stops['mas_larga_inicio']),
      production: _d(json['produccion_m']),
      reason: _s(json['motivo']),
      reasons: {
        for (final e in _m(json['motivos']).entries) e.key: _s(e.value),
      },
    );
  }
}

/// Respuesta de `GET /historico/resumen`.
class HistorySummary {
  const HistorySummary({this.from, this.to, this.machines = const []});

  final DateTime? from;
  final DateTime? to;
  final List<MachineSummary> machines;

  MachineSummary? of(String machine) {
    for (final m in machines) {
      if (m.machine == machine) return m;
    }
    return null;
  }

  factory HistorySummary.fromJson(Map json) => HistorySummary(
    from: _t(json['desde']),
    to: _t(json['hasta']),
    machines: [
      for (final m in _maps(json['maquinas'])) MachineSummary.fromJson(m),
    ],
  );
}

/// Metros de una máquina en un día (`GET /historico/produccion-diaria`).
class DailyProduction {
  const DailyProduction({
    required this.machine,
    this.date,
    this.production,
    this.reason = '',
  });

  final String machine;

  /// null = la máquina no tiene contadores (un solo elemento con el motivo).
  final DateTime? date;
  final double? production;
  final String reason;

  factory DailyProduction.fromJson(Map json) => DailyProduction(
    machine: _s(json['maquina']),
    date: _t(json['fecha']),
    production: _d(json['produccion_m']),
    reason: _s(json['motivo']),
  );
}

/// Horas de una máquina en un turno (`GET /historico/horas-turno`).
class ShiftHours {
  const ShiftHours({
    required this.machine,
    this.shift,
    this.running,
    this.stopped,
    this.reason = '',
  });

  final String machine;

  /// 1, 2 o 3; null = sin repartir (no hay lecturas u horario).
  final int? shift;
  final double? running;
  final double? stopped;
  final String reason;

  factory ShiftHours.fromJson(Map json) => ShiftHours(
    machine: _s(json['maquina']),
    shift: _i(json['turno']),
    running: _d(json['en_marcha_h']),
    stopped: _d(json['detenida_h']),
    reason: _s(json['motivo']),
  );
}

/// Una parada (`GET /historico/paradas`).
class MachineStop {
  const MachineStop({
    required this.machine,
    this.start,
    this.end,
    this.seconds,
    this.shift,
    this.ongoing = false,
    this.reason = '',
  });

  final String machine;

  /// null = no se pudieron calcular las paradas de la máquina ([reason]).
  final DateTime? start;
  final DateTime? end;
  final int? seconds;

  /// Turno en que empezó.
  final int? shift;

  /// La parada sigue abierta (su fin es "ahora").
  final bool ongoing;
  final String reason;

  factory MachineStop.fromJson(Map json) => MachineStop(
    machine: _s(json['maquina']),
    start: _t(json['inicio']),
    end: _t(json['fin']),
    seconds: _i(json['duracion_s']),
    shift: _i(json['turno']),
    ongoing: json['en_curso'] == true,
    reason: _s(json['motivo']),
  );
}
