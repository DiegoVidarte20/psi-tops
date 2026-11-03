import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/theme/chart_theme.dart';
import '../../../../data/mock/history_data.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_toast.dart';
import '../logic/history_logic.dart';

/// Herramientas que todavía son solo de muestra.
const _tools = ['Cursor de valor', 'Ver tabla', 'Descargar imagen'];

/// Zoom máximo: 168 h / 24 = unas 7 horas en pantalla.
const _maxScale = 24.0;

/// "Velocidad de salida (m/min) · promedio por hora" (7 días), con zoom
/// horizontal (rueda, pellizco o botones) y paneo (arrastrar o flechas).
class SpeedHistoryChart extends StatefulWidget {
  const SpeedHistoryChart({
    super.key,
    required this.series,
    required this.loading,
  });

  final List<LoadedSeries> series;
  final bool loading;

  @override
  State<SpeedHistoryChart> createState() => _SpeedHistoryChartState();
}

class _SpeedHistoryChartState extends State<SpeedHistoryChart> {
  final _zoom = TransformationController();

  /// Ancho del área del gráfico (para acercar alrededor del centro).
  double _width = 1;

  List<LoadedSeries> get series => widget.series;
  bool get loading => widget.loading;

  @override
  void initState() {
    super.initState();
    // Las etiquetas del eje X cambian según el zoom.
    _zoom.addListener(_onZoom);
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

  /// Paso de las etiquetas del eje X (en horas) según el zoom.
  static double _interval(double scale) => scale >= 12
      ? 2
      : scale >= 6
      ? 4
      : scale >= 3
      ? 6
      : scale >= 1.8
      ? 12
      : 24;

  @override
  Widget build(BuildContext context) {
    final data = buildHourlySeries(series);
    final interval = _interval(_scale);
    final zoomed = _scale > 1.01;
    final stops = activeStops(series);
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
                'Velocidad de salida (m/min) · promedio por hora · 07/10 – 14/10/2026',
                style: AppText.sans(size: 15, weight: FontWeight.w700),
              ),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final s in series)
                    _Legend(
                      label: s.name,
                      swatch: Container(width: 16, height: 2, color: s.color),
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
                _width = (c.maxWidth - 36).clamp(1.0, double.infinity);
                return Stack(
              children: [
                // La rueda del mouse sobre el gráfico es para el zoom: se
                // "reclama" el evento para que la página no haga scroll a la
                // vez (fl_chart hace el zoom; esto solo frena el scroll).
                Listener(
                  onPointerSignal: (e) {
                    if (series.isEmpty) return;
                    if (e is PointerScrollEvent) {
                      GestureBinding.instance.pointerSignalResolver.register(
                        e,
                        (_) {},
                      );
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
                    // Zoom solo en el tiempo (eje X): rueda del mouse,
                    // pellizco o botones; con zoom, arrastrar mueve.
                    transformationConfig: FlTransformationConfig(
                      scaleAxis: FlScaleAxis.horizontal,
                      minScale: 1,
                      maxScale: _maxScale,
                      panEnabled: true,
                      scaleEnabled: series.isNotEmpty,
                      trackpadScrollCausesScale: true,
                      transformationController: _zoom,
                    ),
                    LineChartData(
                      minX: 0,
                      maxX: 168,
                      minY: 0,
                      maxY: 300,
                      clipData: const FlClipData.all(),
                      borderData: FlBorderData(show: false),
                      gridData: FlGridData(
                        drawVerticalLine: false,
                        horizontalInterval: 100,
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
                            getTitlesWidget: (v, meta) => SideTitleWidget(
                              meta: meta,
                              space: 6,
                              fitInside: SideTitleFitInsideData.fromTitleMeta(
                                meta,
                              ),
                              child: Text(
                                interval >= 24
                                    ? historyDayLabels[(v / 24).round().clamp(
                                        0,
                                        historyDayLabels.length - 1,
                                      )]
                                    : _hourLabel(v),
                                style: ChartTheme.tick,
                              ),
                            ),
                          ),
                        ),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            interval: 100,
                            reservedSize: 36,
                            getTitlesWidget: (v, meta) => SideTitleWidget(
                              meta: meta,
                              space: 6,
                              child: Text(
                                v.round().toString(),
                                style: ChartTheme.tick,
                              ),
                            ),
                          ),
                        ),
                      ),
                      rangeAnnotations: RangeAnnotations(
                        verticalRangeAnnotations: [
                          for (final s in stops)
                            VerticalRangeAnnotation(
                              x1: s.from.toDouble(),
                              x2: s.to.toDouble(),
                              color: ChartTheme.stopFill,
                            ),
                        ],
                      ),
                      lineTouchData: LineTouchData(
                        enabled: series.isNotEmpty,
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
                                k == 0 ? '${_hourLabel(spots[k].x)}\n' : '',
                                AppText.mono(size: 12, color: AppColors.ink),
                                textAlign: TextAlign.left,
                                children: [
                                  TextSpan(
                                    text:
                                        '${series[spots[k].barIndex].name}: ${spots[k].y.round()} m/min',
                                    style: AppText.mono(
                                      size: 12,
                                      color: series[spots[k].barIndex].color,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      lineBarsData: [
                        for (final s in series)
                          LineChartBarData(
                            spots: [
                              for (var h = 0; h <= 168; h++)
                                FlSpot(h.toDouble(), data[s.id]![h].toDouble()),
                            ],
                            color: s.color,
                            barWidth: 2,
                            dotData: const FlDotData(show: false),
                          ),
                      ],
                    ),
                  ),
                ),
                  ),
                ),
                if (series.isEmpty)
                  Center(
                    child: Text(
                      'Seleccione máquinas y pulse «Cargar datos».',
                      style: AppText.sans(size: 13, color: AppColors.inkMuted),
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
                onPressed: series.isEmpty || _scale >= _maxScale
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
                onPressed:
                    zoomed && _dx > _width - _width * _scale + 0.5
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
              const SizedBox(width: 8),
              for (final t in _tools)
                AppButton(
                  label: t,
                  size: AppButtonSize.sm,
                  variant: AppButtonVariant.outline,
                  onPressed: () => AppToast.info(
                    context,
                    t,
                    description: 'Herramienta aplicada a la gráfica.',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _hourLabel(double x) {
    final h = x.round();
    final day =
        historyDayLabels[(h ~/ 24).clamp(0, historyDayLabels.length - 1)];
    return '$day · ${(h % 24).toString().padLeft(2, '0')}:00';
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
