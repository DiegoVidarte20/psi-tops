import 'dart:math' as math;
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/history_models.dart';

/// Rango de las gráficas del detalle. Todos terminan ahora: "Turno" empieza
/// con el turno activo y los demás, [minutes] antes.
enum RangeKey {
  h1('1 h', 60),
  h2('2 h', 120),
  h8('8 h', 480),
  shift('Turno', 0),
  h24('24 h', 1440);

  const RangeKey(this.label, this.minutes);
  final String label;
  final int minutes;

  /// Inicio de la ventana que termina en [now]. null = se pidió "Turno" y
  /// no se conoce a qué hora empezó.
  DateTime? startFor(DateTime now, {DateTime? shiftStart}) {
    if (this != RangeKey.shift) {
      return now.subtract(Duration(minutes: minutes));
    }
    if (shiftStart == null || !shiftStart.isBefore(now)) return null;
    return shiftStart;
  }
}

/// Un punto de una serie: minutos desde el inicio de la ventana y valor.
class SeriesPoint {
  const SeriesPoint(this.x, this.y, {this.min, this.max});
  final double x;

  /// null = desde aquí no hay lecturas (hueco).
  final double? y;

  /// Mínimo y máximo de las lecturas que resume el punto.
  final double? min;
  final double? max;
}

/// Serie de una variable dentro de la ventana, ya reducida por el servidor.
class VariableSeries {
  const VariableSeries({this.points = const [], this.total = 0});

  /// En orden cronológico.
  final List<SeriesPoint> points;

  /// Lecturas guardadas en la base en esa ventana.
  final int total;

  bool get isEmpty => !points.any((p) => p.y != null);
  bool get hasGaps => points.any((p) => p.y == null);
}

/// Series del detalle de una máquina (`GET /historico/serie`).
class DetailSeries {
  const DetailSeries({
    required this.start,
    required this.minutes,
    this.intervalSeconds,
    this.state = const VariableSeries(),
    this.speed = const VariableSeries(),
    this.feed = const VariableSeries(),
  });

  /// Inicio de la ventana y su largo en minutos.
  final DateTime start;
  final double minutes;

  /// Segundos que resume cada punto de las velocidades.
  final int? intervalSeconds;

  /// Estado de máquina: un punto por cambio (valor crudo del PLC).
  final VariableSeries state;

  /// Velocidad principal (salida en integrados, máquina en rompedoras).
  final VariableSeries speed;

  /// Velocidad de alimentación (vacía si la máquina no la tiene).
  final VariableSeries feed;

  /// Hora que corresponde a una posición del eje X.
  DateTime timeAt(double x) => start.add(Duration(seconds: (x * 60).round()));
}

/// Puntos por serie que se piden al servidor.
const seriesPoints = 600;

/// Segundos sin lecturas de estado a partir de los cuales el rato cuenta
/// como "sin datos" (3 latidos del estado, que se guarda cada 60 s).
const stateGapSeconds = 180;

/// Pide al servidor las series de una máquina entre [start] y [end]. Una
/// variable vacía (la máquina no la tiene) devuelve una serie vacía sin
/// consultar. Lanza ApiException si la API o la base no responden.
Future<DetailSeries> loadDetailSeries(
  PlcApi api, {
  required String machine,
  required DateTime start,
  required DateTime end,
  String stateVar = '',
  String speedVar = '',
  String feedVar = '',
}) async {
  final speedVars = [
    if (speedVar.isNotEmpty) speedVar,
    if (feedVar.isNotEmpty) feedVar,
  ];

  Future<HistorySeriesResult?> states() async {
    if (machine.isEmpty || stateVar.isEmpty) return null;
    return api.historySeries(
      machines: [machine],
      variables: [stateVar],
      from: start,
      to: end,
      aggregation: 'cambios',
      gapSeconds: stateGapSeconds,
    );
  }

  Future<HistorySeriesResult?> speeds() async {
    if (machine.isEmpty || speedVars.isEmpty) return null;
    return api.historySeries(
      machines: [machine],
      variables: speedVars,
      from: start,
      to: end,
      points: seriesPoints,
    );
  }

  final r = await Future.wait([states(), speeds()]);

  VariableSeries pick(HistorySeriesResult? result, String variable) {
    if (result == null || variable.isEmpty) return const VariableSeries();
    for (final s in result.series) {
      if (s.variable != variable) continue;
      return VariableSeries(
        total: s.total,
        points: [
          for (final p in s.points)
            SeriesPoint(
              p.time.difference(start).inMilliseconds / 60000,
              p.value,
              min: p.min,
              max: p.max,
            ),
        ],
      );
    }
    return const VariableSeries();
  }

  return DetailSeries(
    start: start,
    // Nunca 0: los ejes de las gráficas dividen por el largo de la ventana.
    minutes: math.max(1.0, end.difference(start).inSeconds / 60),
    intervalSeconds: r[1]?.intervalSeconds,
    state: pick(r[0], stateVar),
    speed: pick(r[1], speedVar),
    feed: pick(r[1], feedVar),
  );
}
