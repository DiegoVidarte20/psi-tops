import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/theme/chart_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/time.dart';
import '../../../widgets/app_card.dart';
import '../logic/machine_series.dart';
import 'chart_helpers.dart';

/// "Velocidad de máquina (m/min)": velocidad principal y, si la máquina la
/// tiene, la de alimentación. Se dibuja con las lecturas guardadas.
class SpeedChart extends StatelessWidget {
  const SpeedChart({
    super.key,
    required this.series,
    required this.outLabel,
    required this.outNow,
    required this.hasVariable,
    this.feedLabel,
    this.feedNow,
    this.error,
  });

  /// null = todavía consultando.
  final DetailSeries? series;

  /// "Vel. salida" (integrado) o "Vel. máquina" (rompedora).
  final String outLabel;

  /// Valor actual ya formateado ("12,5" o "—").
  final String outNow;

  /// null = la máquina no tiene velocidad de alimentación asignada.
  final String? feedLabel;
  final String? feedNow;

  /// false = la máquina no tiene velocidad de PLC asignada.
  final bool hasVariable;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final s = series;
    final placeholder = chartPlaceholder(
      hasVariable: hasVariable,
      series: s,
      empty: s == null || s.speed.isEmpty,
      error: error,
    );
    final speed = s?.speed.points ?? const <SeriesPoint>[];

    // Máximo de la ventana y mínimo con la máquina andando (> 0), sobre
    // el máximo y el mínimo reales de cada punto (no sobre su promedio).
    double? max;
    double? min;
    for (final p in speed) {
      final hi = p.max ?? p.y;
      final lo = p.min ?? p.y;
      if (hi != null && (max == null || hi > max)) max = hi;
      if (lo != null && lo > 0 && (min == null || lo < min)) min = lo;
    }
    final every = s?.intervalSeconds;
    String n(double? v) => v == null ? '—' : formatNumber(v, 1);

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Velocidad de máquina (m/min)',
                style: AppText.sans(size: 15, weight: FontWeight.w700),
              ),
              Wrap(
                spacing: 16,
                runSpacing: 4,
                children: [
                  _LegendLine(color: AppColors.primary, label: outLabel),
                  if (feedLabel != null)
                    _LegendLine(color: ChartTheme.feed, label: feedLabel!),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: context.isSm ? 250 : 230,
            child: placeholder != null || s == null
                ? ChartEmpty(placeholder ?? '')
                : _chart(s, max ?? 0),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 24,
            runSpacing: 4,
            children: [
              Text.rich(
                TextSpan(
                  style: _foot,
                  children: [
                    const TextSpan(text: 'Valor actual: '),
                    TextSpan(text: outNow, style: _num(AppColors.primary)),
                    if (feedNow != null) ...[
                      const TextSpan(text: ' / '),
                      TextSpan(text: feedNow, style: _num(ChartTheme.feed)),
                    ],
                    const TextSpan(text: ' m/min'),
                  ],
                ),
              ),
              Text.rich(
                TextSpan(
                  style: _foot,
                  children: [
                    const TextSpan(text: 'Máx. ventana: '),
                    TextSpan(text: n(max), style: _num(AppColors.ink)),
                  ],
                ),
              ),
              Text.rich(
                TextSpan(
                  style: _foot,
                  children: [
                    const TextSpan(text: 'Mín. en marcha: '),
                    TextSpan(text: n(min), style: _num(AppColors.ink)),
                  ],
                ),
              ),
              if (s != null && every != null && !s.speed.isEmpty)
                Text(
                  'Promedio cada ${formatSpan(every)} · '
                  '${formatNumber(s.speed.total)} lecturas',
                  style: _foot,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chart(DetailSeries s, double top) {
    final maxX = s.minutes;
    for (final p in s.feed.points) {
      final y = p.max ?? p.y;
      if (y != null && y > top) top = y;
    }
    // Techo redondo por encima del máximo (múltiplo de 50).
    final yMax = top <= 0 ? 100.0 : (top * 1.15 / 50).ceil() * 50.0;

    // Un intervalo sin lecturas no trae punto: si entre dos puntos falta
    // más de tres intervalos, la línea se corta (hueco, no una recta).
    final every = s.intervalSeconds ?? 0;
    final gap = every <= 0 ? double.infinity : math.max(every * 3, 30) / 60;
    List<FlSpot> spots(List<SeriesPoint> pts) {
      final out = <FlSpot>[];
      double? previous;
      for (final p in pts) {
        final y = p.y;
        if (y == null) continue;
        if (previous != null && p.x - previous > gap) out.add(FlSpot.nullSpot);
        out.add(FlSpot(p.x.clamp(0, maxX).toDouble(), y));
        previous = p.x;
      }
      return out;
    }
    LineChartBarData line(List<FlSpot> spots, Color color) => LineChartBarData(
      spots: spots,
      color: color,
      barWidth: 2,
      isCurved: false,
      dotData: const FlDotData(show: false),
    );
    final labels = [outLabel, feedLabel ?? ''];
    final colors = [AppColors.primary, ChartTheme.feed];

    return LineChart(
      duration: Duration.zero,
      LineChartData(
        minX: 0,
        maxX: maxX,
        minY: 0,
        maxY: yMax,
        clipData: const FlClipData.all(),
        borderData: FlBorderData(show: false),
        gridData: horizontalGrid(interval: yMax / 4),
        titlesData: timeTitles(
          series: s,
          leftReserved: 40,
          leftInterval: yMax / 4,
          leftLabel: (v) => v.round().toString(),
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => AppColors.white,
            tooltipBorder: const BorderSide(color: AppColors.line),
            tooltipBorderRadius: BorderRadius.circular(6),
            tooltipPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItems: (touched) => [
              for (var k = 0; k < touched.length; k++)
                LineTooltipItem(
                  k == 0
                      ? '${formatClock(s.timeAt(touched[k].x), withSeconds: false)}\n'
                      : '',
                  AppText.mono(size: 12, color: AppColors.ink),
                  textAlign: TextAlign.left,
                  children: [
                    TextSpan(
                      text:
                          '${labels[touched[k].barIndex]}: ${formatNumber(touched[k].y, 1)} m/min',
                      style: AppText.mono(
                        size: 12,
                        color: colors[touched[k].barIndex],
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        lineBarsData: [
          line(spots(s.speed.points), AppColors.primary),
          if (!s.feed.isEmpty) line(spots(s.feed.points), ChartTheme.feed),
        ],
      ),
    );
  }

  static final _foot = AppText.sans(size: 12, color: AppColors.inkMuted);
  static TextStyle _num(Color c) =>
      AppText.mono(size: 12, weight: FontWeight.w600, color: c);
}

class _LegendLine extends StatelessWidget {
  const _LegendLine({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 16,
          height: 2,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: AppText.sans(size: 12.5, color: AppColors.inkMuted)),
      ],
    );
  }
}
