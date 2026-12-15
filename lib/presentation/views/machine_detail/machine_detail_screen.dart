import 'dart:async';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/responsive/breakpoints.dart';
import '../../../core/state/plc_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/save_file.dart';
import '../../../core/utils/time.dart';
import '../../../data/api/api_exception.dart';
import '../../../data/api/plc_api.dart';
import '../../../data/models/plant_models.dart';
import '../../layout/app_shell.dart';
import '../../routes/app_routes.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/kpi_card.dart';
import '../../widgets/responsive_grid.dart';
import '../../widgets/status_badge.dart';
import '../plant_view/widgets/machine_card.dart' show plantTone;
import 'logic/machine_kpis.dart';
import 'logic/machine_series.dart';
import 'widgets/monitored_variables.dart';
import 'widgets/shifts_table.dart';
import 'widgets/speed_chart.dart';
import 'widgets/status_timeline_chart.dart';

/// Detalle de una máquina con los datos del backend:
/// - en vivo, `GET /planta/estado/{maquina}` cada 2 s (recuadros, turnos,
///   variables y estado);
/// - las gráficas, con las lecturas guardadas en la base, ya reducidas por
///   el servidor (`GET /historico/serie`).
/// [machineId] es el código del modelo de planta ("I1A", "R3B").
class MachineDetailScreen extends StatelessWidget {
  const MachineDetailScreen({super.key, required this.machineId});

  final String machineId;

  @override
  Widget build(BuildContext context) =>
      AppShell(child: _MachineDetailBody(machineId: machineId));
}

class _MachineDetailBody extends StatefulWidget {
  const _MachineDetailBody({required this.machineId});

  final String machineId;

  @override
  State<_MachineDetailBody> createState() => _MachineDetailBodyState();
}

class _MachineDetailBodyState extends State<_MachineDetailBody> {
  static const _liveEvery = Duration(seconds: 2);
  static const _seriesEvery = Duration(seconds: 30);

  late final PlcApi _api = PlcScope.read(context).api;

  // En vivo
  PlantMachineDetail? _detail;
  String? _error;
  bool _notFound = false;
  bool _loading = false;
  Timer? _liveTimer;

  // Gráficas (lecturas guardadas)
  RangeKey _range = RangeKey.h2;
  DetailSeries? _series;
  String? _seriesError;
  Timer? _seriesTimer;
  int _seriesRequest = 0;

  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _load();
      _liveTimer = Timer.periodic(_liveEvery, (_) => _load());
      _seriesTimer = Timer.periodic(_seriesEvery, (_) => _loadSeries());
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _seriesTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading || _notFound) return;
    _loading = true;
    try {
      final d = await _api.plantMachine(widget.machineId);
      if (!mounted) return;
      final first = _detail == null;
      setState(() {
        _detail = d;
        _error = null;
      });
      // Las gráficas necesitan saber qué variables tiene la máquina.
      if (first) _loadSeries();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.statusCode == 404) {
          _notFound = true;
          _liveTimer?.cancel();
          _seriesTimer?.cancel();
        } else {
          _error = e.message;
        }
      });
    } finally {
      _loading = false;
    }
  }

  Future<void> _loadSeries() async {
    final m = _detail?.machine;
    if (m == null) return;
    final id = ++_seriesRequest;
    final now = DateTime.now();
    final start = _range.startFor(now, shiftStart: m.shiftStart);
    if (start == null) {
      setState(() {
        _series = null;
        _seriesError =
            'El servidor no informa a qué hora empezó el turno de esta máquina.';
      });
      return;
    }
    try {
      // Se pide con el código de la máquina: si lee de otra (I3A → I1A),
      // el servidor lo resuelve.
      final s = await loadDetailSeries(
        _api,
        machine: m.code,
        start: start,
        end: now,
        stateVar: m.byRole('estado')?.variable ?? '',
        speedVar: m.byRole('velocidad_principal')?.variable ?? '',
        feedVar: m.byRole('velocidad_alimentacion')?.variable ?? '',
      );
      if (!mounted || id != _seriesRequest) return;
      setState(() {
        _series = s;
        _seriesError = null;
      });
    } on ApiException catch (e) {
      if (!mounted || id != _seriesRequest) return;
      setState(() => _seriesError = 'No se pudo leer la base: ${e.message}');
    }
  }

  void _setRange(RangeKey r) {
    if (r == _range) return;
    setState(() {
      _range = r;
      _series = null;
      _seriesError = null;
    });
    _loadSeries();
  }

  /// Excel con las lecturas de hoy de la máquina (las que haya en la base).
  Future<void> _export(PlantMachine m) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    final now = DateTime.now();
    try {
      final file = await _api.exportExcel(
        title: 'Histórico · ${m.name}',
        machine: m.historyCode,
        from: DateTime(now.year, now.month, now.day),
        to: now,
      );
      final saved = await fileSaver(file.fileName, file.bytes, xlsxMime);
      if (!mounted || !saved) return;
      AppToast.success(
        context,
        'Excel exportado',
        description: '${m.name} · ${file.fileName}',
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
    if (_notFound) return const _NotFound();
    final detail = _detail;
    final error = _error;
    if (detail == null) {
      return error != null
          ? _ApiErrorBanner(message: error, onRetry: _load)
          : const _Loading();
    }

    final machine = detail.machine;
    final kpis = buildDetailKpis(machine);
    final state = machine.byRole('estado');
    final speed = machine.byRole('velocidad_principal');
    final feed = machine.byRole('velocidad_alimentacion');

    final charts = [
      StatusTimelineChart(
        series: _series,
        range: _range,
        onRange: _setRange,
        runValue: detail.runValue,
        hasVariable: state != null,
        error: _seriesError,
      ),
      SpeedChart(
        series: _series,
        outLabel: machine.isBreaker ? 'Vel. máquina' : 'Vel. salida',
        outNow: speed?.display ?? '—',
        feedLabel: feed == null ? null : 'Vel. alimentación',
        feedNow: feed?.display,
        hasVariable: speed != null,
        error: _seriesError,
      ),
    ];
    final side = [
      ShiftsTable(machine: machine, date: formatDate(DateTime.now())),
      MonitoredVariables(machine: machine),
    ];

    Widget stack(List<Widget> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: 20),
          items[i],
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Breadcrumb(machine: machine),
        const SizedBox(height: 20),
        _Header(
          machine: machine,
          exporting: _exporting,
          onExport: () => _export(machine),
        ),
        // Falló la última consulta: lo de abajo es lo último que se recibió.
        if (error != null) ...[
          const SizedBox(height: 16),
          _ApiErrorBanner(
            message: 'Sin respuesta del servidor; se muestra el último '
                'estado recibido. $error',
            onRetry: _load,
          ),
        ],
        const SizedBox(height: 20),

        // KPIs: grid-cols-2 · md:grid-cols-3 · xl:grid-cols-5
        if (kpis.isNotEmpty) ...[
          ResponsiveGrid(
            columns: context.isXl ? 5 : (context.isMd ? 3 : 2),
            gap: 12,
            children: [
              for (final k in kpis)
                KpiCard(
                  label: k.label,
                  value: k.value,
                  unit: k.unit,
                  sub: k.sub,
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],

        // lg: gráficas + columna derecha de 340 px · < lg: apilado
        if (context.isLg)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: stack(charts)),
              const SizedBox(width: 20),
              SizedBox(width: 340, child: stack(side)),
            ],
          )
        else
          stack([...charts, ...side]),
      ],
    );
  }
}

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.machine});

  final PlantMachine machine;

  @override
  Widget build(BuildContext context) {
    const chevron = Icon(
      LucideIcons.chevronRight,
      size: 14,
      color: AppColors.inkFaint,
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        _TextLink(
          label: 'Vista de planta',
          onTap: () =>
              Navigator.of(context).pushReplacementNamed(AppRoutes.plantView),
        ),
        chevron,
        Text(
          'Línea ${machine.line}',
          style: AppText.sans(size: 13, color: AppColors.inkMuted),
        ),
        chevron,
        Text(
          machine.name,
          style: AppText.sans(size: 13, weight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.machine,
    required this.exporting,
    required this.onExport,
  });

  final PlantMachine machine;
  final bool exporting;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final since = machine.since;
    final status = machine.status.label;
    final origin = machine.plc.isEmpty
        ? 'Sin PLC asignado'
        : (machine.plcId.isEmpty
              ? machine.plc
              : '${machine.plc} · ${machine.plcId}');

    final info = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 8,
      children: [
        Text(
          machine.name,
          style: AppText.sans(
            size: context.isSm ? 29 : 26,
            weight: FontWeight.w700,
            height: 1.25,
          ),
        ),
        StatusBadge(
          status: plantTone(machine.status),
          size: BadgeSize.md,
          label: since == null
              ? status
              : '$status desde ${formatClock(since, withSeconds: false)}',
        ),
        Text(
          'Línea ${machine.line} · $origin',
          style: AppText.sans(size: 13, color: AppColors.inkMuted),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        AppButton(
          label: 'Ver histórico',
          variant: AppButtonVariant.outline,
          // El Histórico abre con esta máquina ya elegida.
          onPressed: () => Navigator.of(context).pushReplacementNamed(
            AppRoutes.history,
            arguments: machine.code,
          ),
        ),
        AppButton(
          label: exporting ? 'Generando Excel…' : 'Exportar datos',
          onPressed: exporting ? null : onExport,
        ),
      ],
    );

    if (context.isMd) {
      return Row(
        children: [
          Expanded(child: info),
          const SizedBox(width: 16),
          actions,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [info, const SizedBox(height: 16), actions],
    );
  }
}

class _NotFound extends StatelessWidget {
  const _NotFound();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          Text(
            'Máquina no encontrada',
            style: AppText.sans(size: 20, weight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'Seleccione una máquina de la vista de planta.',
            textAlign: TextAlign.center,
            style: AppText.sans(size: 14, color: AppColors.inkMuted),
          ),
          const SizedBox(height: 16),
          _TextLink(
            label: 'Volver a vista de planta',
            size: 14,
            bold: true,
            onTap: () =>
                Navigator.of(context).pushReplacementNamed(AppRoutes.plantView),
          ),
        ],
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
    child: Text(
      'Cargando la máquina…',
      textAlign: TextAlign.center,
      style: AppText.sans(size: 13.5, color: AppColors.inkMuted),
    ),
  );
}

/// Aviso de que el servidor no respondió, con el motivo y "Reintentar".
class _ApiErrorBanner extends StatelessWidget {
  const _ApiErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.stopSoft,
      border: Border.all(color: AppColors.stop.withValues(alpha: 0.3)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      runSpacing: 10,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.serverOff, size: 18, color: AppColors.stop),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                message,
                style: AppText.sans(size: 13, color: AppColors.stopStrong),
              ),
            ),
          ],
        ),
        AppButton(
          label: 'Reintentar',
          size: AppButtonSize.sm,
          variant: AppButtonVariant.outlineDanger,
          onPressed: onRetry,
        ),
      ],
    ),
  );
}

class _TextLink extends StatefulWidget {
  const _TextLink({
    required this.label,
    required this.onTap,
    this.size = 13,
    this.bold = false,
  });

  final String label;
  final VoidCallback onTap;
  final double size;
  final bool bold;

  @override
  State<_TextLink> createState() => _TextLinkState();
}

class _TextLinkState extends State<_TextLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Text(
          widget.label,
          style:
              AppText.sans(
                size: widget.size,
                weight: widget.bold ? FontWeight.w600 : FontWeight.w400,
                color: AppColors.primary,
              ).copyWith(
                decoration: _hover ? TextDecoration.underline : null,
                decorationColor: AppColors.primary,
              ),
        ),
      ),
    );
  }
}
