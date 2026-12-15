import 'dart:async';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../core/responsive/breakpoints.dart';
import '../../../core/state/plant_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/time.dart';
import '../../../data/models/plant_models.dart';
import '../../layout/app_shell.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_card.dart';
import '../../widgets/kpi_card.dart';
import '../../widgets/responsive_grid.dart';
import 'widgets/clock_box.dart';
import 'widgets/line_section.dart';

/// Vista de planta con los datos en vivo del backend (`GET /planta/estado`,
/// ver PlantController): contadores, producción del turno y una tarjeta por
/// máquina agrupadas por línea.
class PlantViewScreen extends StatelessWidget {
  const PlantViewScreen({super.key});

  @override
  Widget build(BuildContext context) => const AppShell(child: _PlantViewBody());
}

class _PlantViewBody extends StatefulWidget {
  const _PlantViewBody();

  @override
  State<_PlantViewBody> createState() => _PlantViewBodyState();
}

class _PlantViewBodyState extends State<_PlantViewBody> {
  DateTime _now = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Reloj de la cabecera (los datos llegan aparte, por PlantController).
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() => _now = DateTime.now()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// "Rompedora 1A, Integrado 2B y 3 más" (o [empty] si no hay ninguna).
  static String _names(List<PlantMachine> list, {required String empty}) {
    if (list.isEmpty) return empty;
    final shown = list.take(3).map((m) => m.name).join(', ');
    final rest = list.length - 3;
    return rest > 0 ? '$shown y $rest más' : shown;
  }

  static String _hours(double? h) => h == null ? '—' : formatNumber(h, 1);

  @override
  Widget build(BuildContext context) {
    final ctrl = PlantScope.of(context);
    final plant = ctrl.state;
    final error = ctrl.error;
    final shift = plant?.activeShift;

    final header = _Header(
      now: _now,
      shift: shift == null ? '—' : 'Turno $shift',
      subtitle: plant == null
          ? 'Datos en vivo de los PLC'
          : '${plant.lines.length} líneas · ${plant.breakers} rompedoras · '
                '${plant.integrated} integrados · actualización cada '
                '${ctrl.pollInterval.inSeconds} s',
    );

    // Todavía no llegó ningún estado: cargando, o el motivo del fallo.
    if (plant == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 20),
          if (error != null)
            _ApiErrorBanner(message: error, onRetry: ctrl.refresh)
          else
            const _Loading(),
        ],
      );
    }

    final all = plant.allMachines;
    List<PlantMachine> byStatus(PlantStatus s) =>
        all.where((m) => m.status == s).toList();
    final running = byStatus(PlantStatus.run);
    final stopped = byStatus(PlantStatus.stop);
    final offline = byStatus(PlantStatus.offline);
    final production = plant.production;
    final coverage = plant.productionCoverage;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        // Falló la última consulta: lo de abajo es lo último que se recibió.
        if (error != null) ...[
          const SizedBox(height: 16),
          _ApiErrorBanner(
            message: 'Sin respuesta del servidor; se muestra el último '
                'estado recibido. $error',
            onRetry: ctrl.refresh,
          ),
        ],
        const SizedBox(height: 20),

        // KPIs: grid-cols-2 · md:grid-cols-3 · xl:grid-cols-6
        ResponsiveGrid(
          columns: context.isXl ? 6 : (context.isMd ? 3 : 2),
          gap: 12,
          children: [
            KpiCard(
              label: 'En marcha',
              value: '${plant.running}',
              unit: '/ ${plant.withSource}',
              valueColor: AppColors.run,
              sub:
                  '${running.where((m) => m.isBreaker).length} rompedoras · '
                  '${running.where((m) => !m.isBreaker).length} integrados',
            ),
            KpiCard(
              label: 'Detenidas',
              value: '${plant.stopped}',
              valueColor: AppColors.stop,
              sub: _names(stopped, empty: 'Ninguna máquina detenida'),
            ),
            KpiCard(
              label: 'Sin comunicación',
              value: '${plant.offline}',
              valueColor: AppColors.offlineStrong,
              sub: _names(offline, empty: 'Todos los PLC responden'),
            ),
            KpiCard(
              label: 'Sin origen',
              value: '${plant.noSource}',
              valueColor: AppColors.inkFaint,
              sub: 'Máquinas sin PLC asignado',
            ),
            KpiCard(
              label: 'Producción del turno',
              value: production == null ? '—' : formatNumber(production),
              unit: 'm',
              sub: coverage.isEmpty
                  ? 'Suma de integrados'
                  : 'Suma de integrados · con dato $coverage',
            ),
            KpiCard(
              label: 'Horas marcha / detenida',
              value: _hours(plant.hoursRunning),
              unit: '/ ${_hours(plant.hoursStopped)} h',
              sub: 'Acumulado del turno',
            ),
          ],
        ),
        const SizedBox(height: 20),

        const _Legend(),
        const SizedBox(height: 20),

        for (var i = 0; i < plant.lines.length; i++) ...[
          if (i > 0) const SizedBox(height: 20),
          LineSection(line: plant.lines[i]),
        ],
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.now,
    required this.shift,
    required this.subtitle,
  });

  final DateTime now;

  /// Turno activo que informa el PLC ("Turno 2"), o "—" si no se sabe.
  final String shift;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Estado de planta en tiempo real',
          style: AppText.sans(
            size: context.isSm ? 27 : 24,
            weight: FontWeight.w700,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: AppText.sans(size: 13.5, color: AppColors.inkMuted),
        ),
      ],
    );

    final dateBox = ClockBox(
      label: 'Fecha y hora',
      value: '${formatDate(now)} · ${formatClock(now)}',
    );
    final shiftBox = ClockBox(label: 'Turno actual', value: shift);

    // xl: título a la izquierda y relojes a la derecha
    if (context.isXl) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: title),
          const SizedBox(width: 16),
          IntrinsicWidth(
            child: Row(
              children: [
                Expanded(child: dateBox),
                const SizedBox(width: 12),
                Expanded(child: shiftBox),
              ],
            ),
          ),
        ],
      );
    }

    // < xl: apilado; relojes en 1 columna (móvil) o 2 columnas (sm+)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        const SizedBox(height: 16),
        ResponsiveGrid(
          columns: context.isSm ? 2 : 1,
          gap: 12,
          children: [dateBox, shiftBox],
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  static const _items = [
    ('En marcha', AppColors.run),
    ('Detenida', AppColors.stop),
    ('Sin comunicación', AppColors.offline),
    ('Sin origen', AppColors.lineStrong),
  ];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 24,
      runSpacing: 8,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 6,
          children: [
            Text('LEYENDA', style: AppText.overline(tracking: 0.1)),
            for (final (label, color) in _items)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
                  ),
                ],
              ),
          ],
        ),
        if (context.isMd)
          Text(
            'Haga clic en una máquina para ver su detalle, turnos y tendencias',
            style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
          ),
      ],
    );
  }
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

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
    child: Text(
      'Cargando el estado de planta…',
      textAlign: TextAlign.center,
      style: AppText.sans(size: 13.5, color: AppColors.inkMuted),
    ),
  );
}
