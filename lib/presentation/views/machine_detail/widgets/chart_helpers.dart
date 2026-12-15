import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/theme/chart_theme.dart';
import '../../../../core/utils/time.dart';
import '../logic/machine_series.dart';

/// Solo líneas horizontales (CartesianGrid vertical={false}).
FlGridData horizontalGrid({required double interval}) => FlGridData(
  show: true,
  drawVerticalLine: false,
  horizontalInterval: interval,
  getDrawingHorizontalLine: (_) =>
      const FlLine(color: ChartTheme.gridStroke, strokeWidth: 1),
);

/// Ejes: X con 5 horas a lo largo de la ventana e Y a la izquierda.
FlTitlesData timeTitles({
  required DetailSeries series,
  required double leftReserved,
  required double leftInterval,
  required String Function(double value) leftLabel,
}) {
  const none = AxisTitles(sideTitles: SideTitles(showTitles: false));
  return FlTitlesData(
    topTitles: none,
    rightTitles: none,
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 24,
        interval: series.minutes / 4,
        getTitlesWidget: (value, meta) => SideTitleWidget(
          meta: meta,
          space: 6,
          fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
          child: Text(
            formatClock(series.timeAt(value), withSeconds: false),
            style: ChartTheme.tick,
          ),
        ),
      ),
    ),
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: leftReserved,
        interval: leftInterval,
        minIncluded: true,
        maxIncluded: false,
        getTitlesWidget: (value, meta) => SideTitleWidget(
          meta: meta,
          space: 6,
          child: Text(leftLabel(value), style: ChartTheme.tick),
        ),
      ),
    ),
  );
}

/// Lo que se ve en lugar de la gráfica cuando no hay nada que dibujar:
/// nunca se rellena con datos de ejemplo.
class ChartEmpty extends StatelessWidget {
  const ChartEmpty(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.lineSoft),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      message,
      textAlign: TextAlign.center,
      style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
    ),
  );
}

/// Texto para el hueco de una gráfica según en qué va la consulta.
/// null = hay lecturas y se puede dibujar. [error] se muestra tal cual.
String? chartPlaceholder({
  required bool hasVariable,
  required DetailSeries? series,
  required bool empty,
  required String? error,
}) {
  if (!hasVariable) return 'Esta máquina no tiene esta variable asignada.';
  if (error != null) return error;
  if (series == null) return 'Consultando las lecturas guardadas…';
  if (empty) return 'Sin lecturas guardadas en este rango.';
  return null;
}
