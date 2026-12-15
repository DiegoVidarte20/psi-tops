import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/theme/chart_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/time.dart';
import '../../../../data/models/history_models.dart';
import '../../../widgets/app_card.dart';
import '../../machine_detail/widgets/chart_helpers.dart' show ChartEmpty;
import '../logic/history_logic.dart';

/// "Producción por día (m)": barras agrupadas por máquina con los metros
/// que calcula el servidor (`GET /historico/produccion-diaria`). Las
/// máquinas sin contadores de producción no llevan barra: se dice abajo.
class ProductionBarChart extends StatelessWidget {
  const ProductionBarChart({super.key, required this.data});

  /// null = todavía no se cargó nada.
  final HistoryData? data;

  static const _leftReserved = 52.0;

  static String _key(String machine, DateTime day) =>
      '$machine|${day.year}-${day.month}-${day.day}';

  /// "Integrado 1A vs 1B" si todas son del mismo tipo; si no, los nombres.
  static String _names(List<LoadedSeries> machines) {
    if (machines.isEmpty) return '—';
    final first = machines.first.name.split(' ').first;
    final sameKind = machines.every((m) => m.name.startsWith('$first '));
    if (!sameKind) return machines.map((m) => m.name).join(' vs ');
    return '$first '
        '${machines.map((m) => m.name.substring(first.length + 1)).join(' vs ')}';
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final machines = d?.machines ?? const <LoadedSeries>[];

    // Metros por máquina y día; los días salen de la respuesta.
    final values = <String, double?>{};
    final daySet = <DateTime>{};
    final withCounter = <String>{};
    final notes = <String>[];
    for (final row in d?.daily ?? const <DailyProduction>[]) {
      final date = row.date;
      if (date == null) {
        // La máquina no tiene contadores (o no hay lecturas): un motivo.
        if (row.reason.isNotEmpty) {
          notes.add('${d?.nameOf(row.machine) ?? row.machine}: ${row.reason}');
        }
        continue;
      }
      final day = DateTime(date.year, date.month, date.day);
      daySet.add(day);
      withCounter.add(row.machine);
      values[_key(row.machine, day)] = row.production;
    }
    final days = daySet.toList()..sort();
    final bars = [
      for (final m in machines)
        if (withCounter.contains(m.id)) m,
    ];

    var top = 0.0;
    for (final v in values.values) {
      if (v != null && v > top) top = v;
    }
    final hasBars = days.isNotEmpty && bars.isNotEmpty;
    final step = _niceStep((top <= 0 ? 1.0 : top * 1.1) / 2);
    final maxY = step * 2;
    const none = AxisTitles(sideTitles: SideTitles(showTitles: false));

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Producción por día (m) · ${_names(bars.isEmpty ? machines : bars)}',
            style: AppText.sans(size: 15, weight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 220,
            child: !hasBars
                ? ChartEmpty(
                    d == null
                        ? 'Seleccione máquinas y pulse «Cargar datos».'
                        : 'Sin producción registrada en este rango.',
                  )
                // Ancho de barra como recharts (maxBarSize 24, barGap 6)
                : LayoutBuilder(
                    builder: (context, c) {
                      final n = bars.length;
                      final group = (c.maxWidth - _leftReserved) / days.length;
                      final space = group < 40 ? 1.0 : 6.0;
                      final rodW = math
                          .min(24.0, (group * 0.8 - space * (n - 1)) / n)
                          .clamp(1.0, 24.0)
                          .toDouble();
                      // Etiquetas de día: las que quepan (una cada N días).
                      final plot = math.max(1.0, c.maxWidth - _leftReserved);
                      final every = math.max(
                        1,
                        (days.length * 48 / plot).ceil(),
                      );
                      return BarChart(
                        duration: Duration.zero,
                        BarChartData(
                          minY: 0,
                          maxY: maxY,
                          alignment: BarChartAlignment.spaceAround,
                          borderData: FlBorderData(show: false),
                          gridData: FlGridData(
                            drawVerticalLine: false,
                            horizontalInterval: step,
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
                                reservedSize: 24,
                                getTitlesWidget: (v, meta) {
                                  final i = v.toInt();
                                  if (i < 0 ||
                                      i >= days.length ||
                                      i % every != 0) {
                                    return const SizedBox.shrink();
                                  }
                                  return SideTitleWidget(
                                    meta: meta,
                                    space: 6,
                                    child: Text(
                                      formatDayMonth(days[i]),
                                      style: ChartTheme.tick,
                                    ),
                                  );
                                },
                              ),
                            ),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: _leftReserved,
                                interval: step,
                                getTitlesWidget: (v, meta) => SideTitleWidget(
                                  meta: meta,
                                  space: 6,
                                  child: Text(
                                    formatNumber(v),
                                    style: ChartTheme.tick,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          barTouchData: BarTouchData(
                            touchTooltipData: BarTouchTooltipData(
                              getTooltipColor: (_) => AppColors.white,
                              tooltipBorder: const BorderSide(
                                color: AppColors.line,
                              ),
                              tooltipBorderRadius: BorderRadius.circular(6),
                              fitInsideHorizontally: true,
                              fitInsideVertically: true,
                              getTooltipItem: (group, gi, rod, ri) {
                                final value =
                                    values[_key(bars[ri].id, days[group.x])];
                                return BarTooltipItem(
                                  '${formatDayMonth(days[group.x])}\n',
                                  AppText.mono(size: 12, color: AppColors.ink),
                                  textAlign: TextAlign.left,
                                  children: [
                                    TextSpan(
                                      text: value == null
                                          ? '${bars[ri].name}: sin lecturas'
                                          : '${bars[ri].name}: ${formatNumber(value)} m',
                                      style: AppText.mono(
                                        size: 12,
                                        color: bars[ri].color,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                          barGroups: [
                            for (var i = 0; i < days.length; i++)
                              BarChartGroupData(
                                x: i,
                                barsSpace: space,
                                barRods: [
                                  for (final m in bars)
                                    BarChartRodData(
                                      // Día sin lecturas: sin barra.
                                      toY: values[_key(m.id, days[i])] ?? 0.0,
                                      color: m.color,
                                      width: rodW,
                                      borderRadius: BorderRadius.zero,
                                    ),
                                ],
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final n in notes)
              Text(n, style: AppText.sans(size: 12, color: AppColors.inkMuted)),
          ],
        ],
      ),
    );
  }

  /// Paso "redondo" (1, 2, 2,5, 5 o 10 × 10ⁿ) igual o mayor que [raw].
  static double _niceStep(double raw) {
    if (raw <= 0 || raw.isNaN || raw.isInfinite) return 1;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    for (final m in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
      if (raw <= m * mag * 1.000001) return m * mag;
    }
    return 10 * mag;
  }
}
