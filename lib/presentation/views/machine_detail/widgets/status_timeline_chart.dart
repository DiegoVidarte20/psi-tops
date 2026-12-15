import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../widgets/app_card.dart';
import '../logic/machine_series.dart';
import 'chart_helpers.dart';

/// "Estado de máquina · encendido / apagado" + selector de rango.
/// Se dibuja con los cambios guardados de `estado_maquina`; los ratos sin
/// lecturas quedan en blanco (no se supone ni marcha ni parada).
class StatusTimelineChart extends StatelessWidget {
  const StatusTimelineChart({
    super.key,
    required this.series,
    required this.range,
    required this.onRange,
    required this.runValue,
    required this.hasVariable,
    this.error,
  });

  /// null = todavía consultando.
  final DetailSeries? series;
  final RangeKey range;
  final ValueChanged<RangeKey> onRange;

  /// Valor de ESTADO_MAQUINA que significa EN MARCHA.
  final double runValue;

  /// false = la máquina no tiene estado de PLC asignado.
  final bool hasVariable;
  final String? error;

  static const _leftReserved = 36.0;

  @override
  Widget build(BuildContext context) {
    final s = series;
    final placeholder = chartPlaceholder(
      hasVariable: hasVariable,
      series: s,
      empty: s == null || s.state.isEmpty,
      error: error,
    );

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              Text(
                'Estado de máquina · encendido / apagado',
                style: AppText.sans(size: 15, weight: FontWeight.w700),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final r in RangeKey.values)
                    _RangeButton(
                      label: r.label,
                      active: r == range,
                      onTap: () => onRange(r),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 130,
            child: placeholder != null || s == null
                ? ChartEmpty(placeholder ?? '')
                : _chart(s),
          ),
          if (placeholder == null && s != null && s.state.hasGaps) ...[
            const SizedBox(height: 8),
            Text(
              'Los tramos en blanco son ratos sin lecturas (PLC o servidor '
              'sin comunicación).',
              style: AppText.sans(size: 12, color: AppColors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _chart(DetailSeries s) {
    final maxX = s.minutes;
    final spots = <FlSpot>[];
    // Estado vigente (1 = en marcha, 0 = detenida); null = sin lecturas.
    double? current;
    for (final p in s.state.points) {
      final x = p.x.clamp(0, maxX).toDouble();
      final y = p.y;
      if (y == null) {
        // Hueco: el estado llega hasta aquí y la línea se corta.
        if (current != null) spots.add(FlSpot(x, current));
        spots.add(FlSpot.nullSpot);
        current = null;
      } else {
        current = y == runValue ? 1.0 : 0.0;
        spots.add(FlSpot(x, current));
      }
    }
    // El último estado conocido se mantiene hasta el borde derecho.
    if (current != null) spots.add(FlSpot(maxX, current));
    return LineChart(
      duration: Duration.zero,
      LineChartData(
        minX: 0,
        maxX: maxX,
        minY: 0,
        maxY: 1.12,
        clipData: const FlClipData.all(),
        borderData: FlBorderData(show: false),
        gridData: horizontalGrid(interval: 1),
        lineTouchData: const LineTouchData(enabled: false),
        titlesData: timeTitles(
          series: s,
          leftReserved: _leftReserved,
          leftInterval: 1,
          leftLabel: (v) => v == 0
              ? 'OFF'
              : v == 1
              ? 'ON'
              : '',
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isStepLineChart: true,
            lineChartStepData: const LineChartStepData(
              stepDirection: LineChartStepData.stepDirectionForward,
            ),
            color: AppColors.run,
            barWidth: 2,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(show: true, color: AppColors.runSoft),
          ),
        ],
      ),
    );
  }
}

class _RangeButton extends StatefulWidget {
  const _RangeButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_RangeButton> createState() => _RangeButtonState();
}

class _RangeButtonState extends State<_RangeButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true,
        selected: active,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: active
                  ? AppColors.primary
                  : _hover
                  ? AppColors.surface
                  : AppColors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: active ? AppColors.primary : AppColors.lineStrong,
              ),
            ),
            // widthFactor: 1 -> el botón mide lo que su texto, no todo el ancho
            child: Center(
              widthFactor: 1,
              child: Text(
                widget.label,
                style: AppText.sans(
                  size: 12.5,
                  weight: FontWeight.w600,
                  color: active ? Colors.white : AppColors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
