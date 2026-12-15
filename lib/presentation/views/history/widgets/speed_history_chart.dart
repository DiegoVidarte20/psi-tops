import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/theme/chart_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/time.dart';
import '../../../../data/models/history_models.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../logic/history_logic.dart';

/// Zoom máximo: se llega a ver 1/24 del rango cargado.
const _maxScale = 24.0;

/// Pasos del eje X, en horas: de 5 min a 30 días.
const _xSteps = [
  1 / 12,
  0.25,
  0.5,
  1.0,
  2.0,
  4.0,
  6.0,
  12.0,
  24.0,
  48.0,
  72.0,
  168.0,
  336.0,
  720.0,
];

/// Una línea lista para dibujar.
class _Line {
  const _Line(this.machine, this.spots);
  final LoadedSeries machine;
  final List<FlSpot> spots;
}

/// Gráfica de líneas del rango: la variable elegida de cada máquina, con
/// los puntos que ya reduce el servidor (`GET /historico/serie`) y las
/// paradas sombreadas. Zoom horizontal (rueda, pellizco o botones) y paneo
/// (arrastrar o flechas).
class SpeedHistoryChart extends StatefulWidget {
  const SpeedHistoryChart({
    super.key,
    required this.data,
    required this.loading,
    this.error,
  });

  /// null = todavía no se cargó nada.
  final HistoryData? data;
  final bool loading;

  /// Error de la última consulta (se muestra si no hay nada que dibujar).
  final String? error;

  @override
  State<SpeedHistoryChart> createState() => _SpeedHistoryChartState();
}

class _SpeedHistoryChartState extends State<SpeedHistoryChart> {
  final _zoom = TransformationController();

  /// Ancho del área del gráfico (para acercar alrededor del centro).
  double _width = 1;

  @override
  void initState() {
    super.initState();
    // Las etiquetas del eje X cambian según el zoom.
    _zoom.addListener(_onZoom);
  }

  @override
  void didUpdateWidget(SpeedHistoryChart old) {
    super.didUpdateWidget(old);
    // Datos nuevos (otro rango u otras máquinas): se vuelve a ver entero.
    if (!identical(old.data, widget.data) && _scale > 1.01) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _zoom.value = Matrix4.identity();
      });
    }
  }

  @override
  void dispose() {
    _zoom.removeListener(_onZoom);
    _zoom.dispose();
    super.dispose();
  }

  /// Rueda, pellizco o arrastre: actualiza etiquetas, "×N" y botones.
  void _onZoom() {
    if (mounted) setState(() {});
  }

  double get _scale => _zoom.value.storage[0];
  double get _dx => _zoom.value.storage[12];

  /// Aplica escala [scale] y desplazamiento [dx] (solo eje X), sin salir
  /// de los bordes del gráfico.
  void _set(double scale, double dx) {
    final s = scale.clamp(1.0, _maxScale);
    final x = dx.clamp(_width - _width * s, 0.0);
    _zoom.value = Matrix4.identity()
      ..setEntry(0, 0, s)
      ..setEntry(0, 3, x);
    setState(() {});
  }

  /// Acerca (>1) o aleja (<1) manteniendo el centro de lo que se ve.
  void _zoomBy(double factor) {
    final s = _scale;
    final ns = (s * factor).clamp(1.0, _maxScale);
    final center = (_width / 2 - _dx) / s;
    _set(ns, _width / 2 - center * ns);
  }

  /// Mueve un cuarto de pantalla a la izquierda (-1) o derecha (+1).
  void _panBy(int dir) => _set(_scale, _dx - dir * _width / 4);

  void _reset() => _set(1, 0);

  /// Paso de las etiquetas del eje X (en horas) para que quepan en lo que
  /// se ve con el zoom actual.
  double _xInterval(double hours) {
    final visible = hours / _scale;
    final labels = math.max(2, math.min(8, (_width / 120).floor()));
    for (final step in _xSteps) {
      if (visible / step <= labels) return step;
    }
    return _xSteps.last * (visible / _xSteps.last / labels).ceil();
  }

  /// Paso "redondo" (1, 2, 2,5, 5 o 10 × 10ⁿ) igual o mayor que [raw].
  static double _niceStep(double raw) {
    if (raw <= 0 || raw.isNaN || raw.isInfinite) return 1;
    final mag = math
        .pow(10, (math.log(raw) / math.ln10).floor())
        .toDouble();
    for (final m in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
      if (raw <= m * mag * 1.000001) return m * mag;
    }
    return 10 * mag;
  }

  /// Puntos de una serie en horas desde el inicio del rango. Donde faltan
  /// más de tres intervalos seguidos la línea se corta: es un hueco.
  static List<FlSpot> _spots(HistoryData d, HistorySeries s, double hours) {
    final every = d.intervalSeconds ?? 0;
    final gap = every <= 0 ? double.infinity : every * 3 / 3600;
    final out = <FlSpot>[];
    double? previous;
    for (final p in s.points) {
      final y = p.value;
      if (y == null) continue;
      final x = p.time.difference(d.from).inSeconds / 3600;
      if (x < 0 || x > hours) continue;
      if (previous != null && x - previous > gap) out.add(FlSpot.nullSpot);
      out.add(FlSpot(x, y));
      previous = x;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final loading = widget.loading;
    final hours = d == null
        ? 1.0
        : math.max(d.to.difference(d.from).inSeconds / 3600, 1 / 60);

    // Líneas con algo que dibujar y el rango de sus valores.
    final lines = <_Line>[];
    double? lo;
    double? hi;
    if (d != null) {
      for (final m in d.machines) {
        final s = d.lines[m.id];
        if (s == null) continue;
        final spots = _spots(d, s, hours);
        if (spots.isEmpty) continue;
        lines.add(_Line(m, spots));
        for (final p in s.points) {
          final v = p.value;
          if (v == null) continue;
          if (lo == null || v < lo) lo = v;
          if (hi == null || v > hi) hi = v;
        }
      }
    }

    // Eje Y: desde cero las velocidades; ajustado a los datos los
    // contadores (si no, su línea queda pegada arriba).
    var minY = 0.0;
    var maxY = 100.0;
    var stepY = 25.0;
    if (lo != null && hi != null) {
      if (d == null || d.variable.fromZero) {
        final top = hi <= 0 ? 1.0 : hi * 1.1;
        stepY = _niceStep(top / 4);
        maxY = (top / stepY).ceil() * stepY;
      } else {
        var span = hi - lo;
        if (span <= 0) span = math.max(1.0, hi.abs() * 0.01);
        stepY = _niceStep(span * 1.2 / 4);
        minY = ((lo - span * 0.1) / stepY).floor() * stepY;
        maxY = ((hi + span * 0.1) / stepY).ceil() * stepY;
      }
    }
    final decimals = stepY >= 1 ? 0 : (stepY >= 0.1 ? 1 : 2);

    final interval = _xInterval(hours);
    final zoomed = _scale > 1.01;
    final hasLines = lines.isNotEmpty;
    final unit = d?.unit ?? '';
    final from = d?.from ?? DateTime.now();
    DateTime timeAt(double x) =>
        from.add(Duration(seconds: (x * 3600).round()));
    String axisLabel(double x) {
      final t = timeAt(x);
      if (interval >= 24) return formatDayMonth(t);
      final clock = formatClock(t, withSeconds: false);
      return hours > 24 ? '${formatDayMonth(t)} $clock' : clock;
    }

    // Lo que se ve cuando no hay líneas: por qué.
    final error = widget.error;
    final String? message;
    if (hasLines) {
      message = null;
    } else if (loading) {
      message = 'Consultando el histórico…';
    } else if (error != null) {
      message = 'No se pudo consultar el histórico: $error';
    } else if (d == null) {
      message = 'Seleccione máquinas y pulse «Cargar datos».';
    } else {
      message =
          'Sin lecturas guardadas de «${d.variable.label}» en este rango.';
    }

    const none = AxisTitles(sideTitles: SideTitles(showTitles: false));

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Text(
                _title(d),
                style: AppText.sans(size: 15, weight: FontWeight.w700),
              ),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final l in lines)
                    _Legend(
                      label: l.machine.name,
                      swatch: Container(
                        width: 16,
                        height: 2,
                        color: l.machine.color,
                      ),
                    ),
                  _Legend(
                    label: 'Máquina detenida',
                    swatch: Container(
                      width: 16,
                      height: 12,
                      decoration: BoxDecoration(
                        color: ChartTheme.stopFill,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: context.isSm ? 300 : 260,
            child: LayoutBuilder(
              builder: (context, c) {
                // Ancho del área de trazado (sin las etiquetas del eje Y).
                _width = (c.maxWidth - 52).clamp(1.0, double.infinity);
                return Stack(
                  children: [
                    // La rueda del mouse sobre el gráfico es para el zoom:
                    // se "reclama" el evento para que la página no haga
                    // scroll a la vez (fl_chart hace el zoom).
                    Listener(
                      onPointerSignal: (e) {
                        if (!hasLines) return;
                        if (e is PointerScrollEvent) {
                          GestureBinding.instance.pointerSignalResolver
                              .register(e, (_) {});
                        }
                      },
                      child: MouseRegion(
                        // Con zoom se puede arrastrar: manito.
                        cursor: zoomed
                            ? SystemMouseCursors.grab
                            : MouseCursor.defer,
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 200),
                          opacity: loading ? 0.4 : 1,
                          child: LineChart(
                            duration: Duration.zero,
                            // Zoom solo en el tiempo (eje X).
                            transformationConfig: FlTransformationConfig(
                              scaleAxis: FlScaleAxis.horizontal,
                              minScale: 1,
                              maxScale: _maxScale,
                              panEnabled: true,
                              scaleEnabled: hasLines,
                              trackpadScrollCausesScale: true,
                              transformationController: _zoom,
                            ),
                            LineChartData(
                              minX: 0,
                              maxX: hours,
                              minY: minY,
                              maxY: maxY,
                              clipData: const FlClipData.all(),
                              borderData: FlBorderData(show: false),
                              gridData: FlGridData(
                                drawVerticalLine: false,
                                horizontalInterval: stepY,
                                getDrawingHorizontalLine: (_) => const FlLine(
                                  color: ChartTheme.gridStroke,
                                  strokeWidth: 1,
                                ),
                              ),
                              titlesData: FlTitlesData(
                                topTitles: none,
                                rightTitles: none,
                                bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    interval: interval,
                                    reservedSize: 24,
                                    getTitlesWidget: (v, meta) =>
                                        SideTitleWidget(
                                          meta: meta,
                                          space: 6,
                                          fitInside:
                                              SideTitleFitInsideData.fromTitleMeta(
                                                meta,
                                              ),
                                          child: Text(
                                            axisLabel(v),
                                            style: ChartTheme.tick,
                                          ),
                                        ),
                                  ),
                                ),
                                leftTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    interval: stepY,
                                    reservedSize: 52,
                                    getTitlesWidget: (v, meta) =>
                                        SideTitleWidget(
                                          meta: meta,
                                          space: 6,
                                          child: Text(
                                            formatNumber(v, decimals),
                                            style: ChartTheme.tick,
                                          ),
                                        ),
                                  ),
                                ),
                              ),
                              rangeAnnotations: RangeAnnotations(
                                verticalRangeAnnotations: [
                                  if (d != null)
                                    for (final s in d.stops)
                                      if (s.start != null && s.end != null)
                                        VerticalRangeAnnotation(
                                          x1: _hoursAt(d, s.start!, hours),
                                          x2: _hoursAt(d, s.end!, hours),
                                          color: ChartTheme.stopFill,
                                        ),
                                ],
                              ),
                              lineTouchData: LineTouchData(
                                enabled: hasLines,
                                touchTooltipData: LineTouchTooltipData(
                                  getTooltipColor: (_) => AppColors.white,
                                  tooltipBorder: const BorderSide(
                                    color: AppColors.line,
                                  ),
                                  tooltipBorderRadius: BorderRadius.circular(6),
                                  fitInsideHorizontally: true,
                                  fitInsideVertically: true,
                                  getTooltipItems: (spots) => [
                                    for (var k = 0; k < spots.length; k++)
                                      LineTooltipItem(
                                        k == 0
                                            ? '${formatDayMonth(timeAt(spots[k].x))} · '
                                                  '${formatClock(timeAt(spots[k].x), withSeconds: false)}\n'
                                            : '',
                                        AppText.mono(
                                          size: 12,
                                          color: AppColors.ink,
                                        ),
                                        textAlign: TextAlign.left,
                                        children: [
                                          TextSpan(
                                            text:
                                                '${lines[spots[k].barIndex].machine.name}: '
                                                '${formatNumber(spots[k].y, decimals == 0 ? 1 : decimals)}'
                                                '${unit.isEmpty ? '' : ' $unit'}',
                                            style: AppText.mono(
                                              size: 12,
                                              color: lines[spots[k].barIndex]
                                                  .machine
                                                  .color,
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                              lineBarsData: [
                                for (final l in lines)
                                  LineChartBarData(
                                    spots: l.spots,
                                    color: l.machine.color,
                                    barWidth: 2,
                                    dotData: const FlDotData(show: false),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (message != null)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            message,
                            textAlign: TextAlign.center,
                            style: AppText.sans(
                              size: 13,
                              color: AppColors.inkMuted,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Herramientas:',
                style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
              ),
              AppButton(
                key: const ValueKey('chart-zoom-in'),
                label: 'Acercar',
                icon: const Icon(LucideIcons.zoomIn, size: 14),
                size: AppButtonSize.sm,
                variant: AppButtonVariant.outline,
                onPressed: !hasLines || _scale >= _maxScale
                    ? null
                    : () => _zoomBy(2),
              ),
              AppButton(
                key: const ValueKey('chart-zoom-out'),
                label: 'Alejar',
                icon: const Icon(LucideIcons.zoomOut, size: 14),
                size: AppButtonSize.sm,
                variant: AppButtonVariant.outline,
                onPressed: zoomed ? () => _zoomBy(0.5) : null,
              ),
              Tooltip(
                message: 'Mover a la izquierda',
                child: AppButton(
                  key: const ValueKey('chart-pan-left'),
                  label: '',
                  icon: const Icon(LucideIcons.chevronLeft, size: 16),
                  size: AppButtonSize.sm,
                  variant: AppButtonVariant.outline,
                  onPressed: zoomed && _dx < -0.5 ? () => _panBy(-1) : null,
                ),
              ),
              Tooltip(
                message: 'Mover a la derecha',
                child: AppButton(
                  key: const ValueKey('chart-pan-right'),
                  label: '',
                  icon: const Icon(LucideIcons.chevronRight, size: 16),
                  size: AppButtonSize.sm,
                  variant: AppButtonVariant.outline,
                  onPressed: zoomed && _dx > _width - _width * _scale + 0.5
                      ? () => _panBy(1)
                      : null,
                ),
              ),
              AppButton(
                key: const ValueKey('chart-reset'),
                label: 'Restablecer',
                icon: const Icon(LucideIcons.rotateCcw, size: 14),
                size: AppButtonSize.sm,
                variant: AppButtonVariant.outline,
                onPressed: zoomed ? _reset : null,
              ),
              Text(
                zoomed
                    ? '×${_scale.toStringAsFixed(1)} · arrastre para moverse'
                    : 'Rueda del mouse o pellizco para acercar',
                style: AppText.sans(size: 12, color: AppColors.inkFaint),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Posición en el eje X (horas desde el inicio), dentro del rango.
  static double _hoursAt(HistoryData d, DateTime t, double hours) =>
      (t.difference(d.from).inSeconds / 3600).clamp(0.0, hours).toDouble();

  /// "Velocidad principal (m/min) · promedio cada 1 h · 26/11 – 02/12/2026".
  static String _title(HistoryData? d) {
    if (d == null) return 'Gráfica del rango';
    final every = d.intervalSeconds;
    final kind = d.variable.aggregation == 'ultimo' ? 'valor' : 'promedio';
    return [
      d.unit.isEmpty ? d.variable.label : '${d.variable.label} (${d.unit})',
      if (every != null) '$kind cada ${formatSpan(every)}',
      '${formatDayMonth(d.from)} – ${formatDate(d.to)}',
    ].join(' · ');
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.label, required this.swatch});

  final String label;
  final Widget swatch;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      swatch,
      const SizedBox(width: 6),
      Text(label, style: AppText.sans(size: 12.5, color: AppColors.inkMuted)),
    ],
  );
}
