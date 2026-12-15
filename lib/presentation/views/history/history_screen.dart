import 'package:flutter/material.dart';
import '../../../core/responsive/breakpoints.dart';
import '../../../core/state/plant_controller.dart';
import '../../../core/state/plc_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/save_file.dart';
import '../../../core/utils/time.dart';
import '../../../data/api/api_exception.dart';
import '../../layout/app_shell.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/kpi_card.dart';
import '../../widgets/responsive_grid.dart';
import 'logic/history_logic.dart';
import 'widgets/history_filter_panel.dart';
import 'widgets/production_bar_chart.dart';
import 'widgets/shift_hours_panel.dart';
import 'widgets/speed_history_chart.dart';
import 'widgets/stops_table.dart';

/// "Histórico y gráficas": todo sale del servidor. Las máquinas, del modelo
/// de planta; las cifras y las gráficas, de las consultas del histórico
/// (`/historico/resumen`, `/serie`, `/produccion-diaria`, `/horas-turno` y
/// `/paradas`). Lo que el servidor no puede calcular se muestra "—" con su
/// motivo.
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) => const AppShell(child: _HistoryBody());
}

class _HistoryBody extends StatefulWidget {
  const _HistoryBody();

  @override
  State<_HistoryBody> createState() => _HistoryBodyState();
}

class _HistoryBodyState extends State<_HistoryBody> {
  late final HistoryController _ctrl = HistoryController(
    api: PlcScope.read(context).api,
  );
  bool _exporting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Máquina desde cuyo detalle se abrió ("Ver histórico"), si la hay.
    final arg = ModalRoute.of(context)?.settings.arguments;
    final chosen = _ctrl.setPlant(
      PlantScope.maybeOf(context)?.state,
      preferred: arg is String ? arg : null,
    );
    // Primera vez que llega el modelo de planta: se consulta sola.
    if (chosen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ctrl.load();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// Excel con las lecturas de las máquinas cargadas en el rango cargado.
  Future<void> _export() async {
    final d = _ctrl.data;
    if (d == null) {
      AppToast.error(context, 'Cargue datos antes de exportar');
      return;
    }
    if (_exporting) return;
    setState(() => _exporting = true);
    final names = d.machines.map((m) => m.name).join(' + ');
    try {
      final file = await PlcScope.read(context).api.exportExcel(
        title: 'Histórico · $names',
        machines: d.dataMachines,
        from: d.from,
        to: d.to,
      );
      final saved = await fileSaver(file.fileName, file.bytes, xlsxMime);
      if (!mounted || !saved) return;
      AppToast.success(
        context,
        'Excel exportado',
        description: '$names · ${file.fileName}',
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'No se pudo exportar', description: e.message);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        final d = _ctrl.data;
        final error = _ctrl.error;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(exporting: _exporting, onExport: _export),
            const SizedBox(height: 20),
            HistoryFilterPanel(ctrl: _ctrl),
            // Falló la última consulta: lo de abajo es lo anterior.
            if (error != null && d != null) ...[
              const SizedBox(height: 16),
              _ErrorNote(
                'No se pudo consultar el histórico: $error '
                'Se muestra la consulta anterior.',
              ),
            ],
            const SizedBox(height: 20),

            // KPIs: grid-cols-2 · md:3 · xl:5
            ResponsiveGrid(
              columns: context.isXl ? 5 : (context.isMd ? 3 : 2),
              gap: 12,
              children: _kpis(d),
            ),
            const SizedBox(height: 20),

            SpeedHistoryChart(data: d, loading: _ctrl.loading, error: error),
            const SizedBox(height: 20),

            // lg: [1.65fr | 1fr] · < lg: apilado
            if (context.isLg)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 165, child: ProductionBarChart(data: d)),
                  const SizedBox(width: 20),
                  Expanded(flex: 100, child: ShiftHoursPanel(data: d)),
                ],
              )
            else ...[
              ProductionBarChart(data: d),
              const SizedBox(height: 20),
              ShiftHoursPanel(data: d),
            ],
            const SizedBox(height: 20),
            StopsTable(data: d),
          ],
        );
      },
    );
  }

  /// Las cinco tarjetas de arriba. Sin consulta, todas en "—".
  static List<Widget> _kpis(HistoryData? d) {
    String n(double? v, [int decimals = 0]) =>
        v == null ? '—' : formatNumber(v, decimals);

    if (d == null) {
      const sub = 'Seleccione máquinas y pulse «Cargar datos».';
      return const [
        KpiCard(label: 'Lecturas en el rango', value: '—', sub: sub),
        KpiCard(label: 'Producción del rango', value: '—', unit: 'm'),
        KpiCard(label: 'Velocidad promedio', value: '—', unit: 'm/min'),
        KpiCard(label: 'Horas en marcha / detenida', value: '—'),
        KpiCard(
          label: 'Paradas detectadas',
          value: '—',
          valueColor: AppColors.stop,
        ),
      ];
    }

    final t = HistoryTotals.of(d);
    final count = d.machines.length;
    final reason = t.reason.isEmpty ? 'Sin lecturas en el rango' : t.reason;

    final speedSub = t.speedAvg == null
        ? reason
        : [
            'máx. ${n(t.speedMax, 1)}',
            'mín. en marcha ${n(t.speedMin, 1)}',
            if (t.speedMachines > 1) 'media de ${t.speedMachines} máquinas',
          ].join(' · ');

    final noData = t.hoursNoData ?? 0.0;
    final hoursSub = t.availability == null
        ? reason
        : [
            'Disponibilidad ${n(t.availability, 1)} %',
            if (noData > 0) 'sin datos ${n(noData, 1)} h',
          ].join(' · ');

    final longest = t.longest;
    final longestSeconds = longest?.longestStopSeconds;
    final longestStart = longest?.longestStopStart;
    final String stopsSub;
    if (t.stops == null) {
      stopsSub = reason;
    } else if (longest == null || longestSeconds == null) {
      stopsSub = 'Sin paradas en el rango';
    } else {
      stopsSub = [
        'Más larga: ${formatSpan(longestSeconds)}',
        if (longestStart != null)
          '${formatDayMonth(longestStart)} '
              '${formatClock(longestStart, withSeconds: false)}',
        if (count > 1) d.nameOf(longest.machine),
      ].join(' · ');
    }

    return [
      KpiCard(
        label: 'Lecturas en el rango',
        value: formatNumber(t.readings),
        sub:
            '${formatDayMonth(d.from)} – ${formatDate(d.to)} · '
            '$count ${count == 1 ? 'máquina' : 'máquinas'}',
      ),
      KpiCard(
        label: 'Producción del rango',
        value: n(t.production),
        unit: 'm',
        sub: t.productionNames.isEmpty
            ? reason
            : t.productionNames.join(' + '),
      ),
      KpiCard(
        label: 'Velocidad promedio',
        value: n(t.speedAvg, 1),
        unit: t.speedUnit.isEmpty ? 'm/min' : t.speedUnit,
        sub: speedSub,
      ),
      KpiCard(
        label: 'Horas en marcha / detenida',
        value: n(t.hoursRunning, 1),
        unit: '/ ${n(t.hoursStopped, 1)} h',
        sub: hoursSub,
      ),
      KpiCard(
        label: 'Paradas detectadas',
        value: t.stops == null ? '—' : '${t.stops}',
        valueColor: AppColors.stop,
        sub: stopsSub,
      ),
    ];
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.exporting, required this.onExport});

  final bool exporting;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Histórico y gráficas',
          style: AppText.sans(
            size: context.isSm ? 27 : 24,
            weight: FontWeight.w700,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Consulta de la base de datos · compare máquinas en un rango de fechas',
          style: AppText.sans(size: 13.5, color: AppColors.inkMuted),
        ),
      ],
    );
    final actions = AppButton(
      label: exporting ? 'Generando Excel…' : 'Exportar selección',
      onPressed: exporting ? null : onExport,
    );

    if (context.isMd) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: title),
          const SizedBox(width: 16),
          actions,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [title, const SizedBox(height: 16), actions],
    );
  }
}

/// Aviso de que la última consulta falló.
class _ErrorNote extends StatelessWidget {
  const _ErrorNote(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.stopSoft,
      border: Border.all(color: AppColors.stop.withValues(alpha: 0.3)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      message,
      style: AppText.sans(size: 13, color: AppColors.stopStrong),
    ),
  );
}
