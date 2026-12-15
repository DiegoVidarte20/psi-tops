import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../widgets/app_card.dart';
import '../logic/history_logic.dart';

/// "Horas en marcha vs detenida por turno" del rango, sumando las máquinas
/// cargadas (`GET /historico/horas-turno`). Lo que el servidor no pudo
/// repartir entre turnos se dice abajo con su motivo.
class ShiftHoursPanel extends StatelessWidget {
  const ShiftHoursPanel({super.key, required this.data});

  /// null = todavía no se cargó nada.
  final HistoryData? data;

  @override
  Widget build(BuildContext context) {
    final d = data;

    // Horas por turno (1, 2, 3) y lo que quedó sin repartir.
    final run = <int, double>{};
    final stop = <int, double>{};
    final notes = <String>[];
    if (d != null) {
      for (final row in d.shiftHours) {
        if (!d.counts(row.machine)) continue; // mismos datos que otra
        final shift = row.shift;
        final r = row.running;
        final s = row.stopped;
        if (shift == null || r == null || s == null) {
          if (row.reason.isNotEmpty) {
            final hours = r == null || s == null
                ? ''
                : ' (${formatNumber(r, 1)} h / ${formatNumber(s, 1)} h)';
            notes.add('${d.nameOf(row.machine)}: ${row.reason}$hours');
          }
          continue;
        }
        run[shift] = (run[shift] ?? 0.0) + r;
        stop[shift] = (stop[shift] ?? 0.0) + s;
      }
    }
    final shifts = run.keys.toList()..sort();
    final muted = AppText.sans(size: 12.5, color: AppColors.inkMuted);

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Horas en marcha vs detenida por turno · rango',
            style: AppText.sans(size: 15, weight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          if (shifts.isEmpty)
            Text(
              d == null
                  ? 'Seleccione máquinas y pulse «Cargar datos».'
                  : 'Sin horas por turno en este rango.',
              style: muted,
            ),
          for (var i = 0; i < shifts.length; i++) ...[
            if (i > 0) const SizedBox(height: 16),
            _ShiftBar(
              label: 'Turno ${shifts[i]}',
              run: run[shifts[i]] ?? 0.0,
              stop: stop[shifts[i]] ?? 0.0,
            ),
          ],
          for (final n in notes) ...[
            const SizedBox(height: 10),
            Text(n, style: AppText.sans(size: 12, color: AppColors.inkMuted)),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 20,
            runSpacing: 4,
            children: const [
              _Key(color: AppColors.run, label: 'Horas en marcha'),
              _Key(color: AppColors.stop, label: 'Horas detenida'),
            ],
          ),
        ],
      ),
    );
  }
}

class _ShiftBar extends StatelessWidget {
  const _ShiftBar({required this.label, required this.run, required this.stop});

  final String label;
  final double run;
  final double stop;

  @override
  Widget build(BuildContext context) {
    // Centésimas de hora: la proporción de cada tramo de la barra.
    final runFlex = (run * 100).round();
    final stopFlex = (stop * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          children: [
            Text(label, style: AppText.sans(size: 13, weight: FontWeight.w600)),
            Text(
              '${formatNumber(run, 1)} h / ${formatNumber(stop, 1)} h',
              style: AppText.mono(size: 13, color: AppColors.inkMuted),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 10,
            child: ColoredBox(
              // Fondo: lo que se ve si el turno no tuvo horas.
              color: AppColors.lineSoft,
              child: Row(
                // stretch: sin esto las barras miden 0 px de alto
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (runFlex > 0)
                    Expanded(
                      flex: runFlex,
                      child: const ColoredBox(color: AppColors.run),
                    ),
                  if (stopFlex > 0)
                    Expanded(
                      flex: stopFlex,
                      child: const ColoredBox(color: AppColors.stop),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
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
