import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/time.dart';
import '../../../../data/models/history_models.dart';
import '../../../widgets/app_card.dart';
import '../logic/history_logic.dart';

/// Paradas del rango, de la más larga a la más corta
/// (`GET /historico/paradas`). Se listan como mucho [maxRows].
class StopsTable extends StatelessWidget {
  const StopsTable({super.key, required this.data});

  /// null = todavía no se cargó nada.
  final HistoryData? data;

  static const maxRows = 20;

  @override
  Widget build(BuildContext context) {
    final d = data;
    final stops = <MachineStop>[];
    final notes = <String>[];
    if (d != null) {
      for (final s in d.stops) {
        if (!d.counts(s.machine)) continue; // mismos datos que otra
        if (s.start == null) {
          if (s.reason.isNotEmpty) {
            notes.add('${d.nameOf(s.machine)}: ${s.reason}');
          }
          continue;
        }
        stops.add(s);
      }
    }
    stops.sort((a, b) => (b.seconds ?? 0).compareTo(a.seconds ?? 0));
    final shown = stops.take(maxRows).toList();
    final muted = AppText.sans(size: 12.5, color: AppColors.inkMuted);

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Paradas del rango · de mayor a menor duración',
            style: AppText.sans(size: 15, weight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          if (shown.isEmpty)
            Text(
              d == null
                  ? 'Seleccione máquinas y pulse «Cargar datos».'
                  : notes.isEmpty
                  ? 'Sin paradas en este rango.'
                  : 'No se pudieron calcular las paradas.',
              style: muted,
            )
          else ...[
            const _Row(
              cells: ['MÁQUINA', 'INICIO', 'DURACIÓN', 'TURNO'],
              header: true,
            ),
            for (final s in shown)
              _Row(
                cells: [
                  d?.nameOf(s.machine) ?? s.machine,
                  _when(s.start),
                  s.seconds == null
                      ? '—'
                      : s.ongoing
                      ? '${formatSpan(s.seconds!)} · en curso'
                      : formatSpan(s.seconds!),
                  s.shift == null ? '—' : 'T${s.shift}',
                ],
              ),
            if (stops.length > shown.length) ...[
              const SizedBox(height: 10),
              Text(
                'Se muestran las ${shown.length} más largas de '
                '${formatNumber(stops.length)}.',
                style: muted,
              ),
            ],
          ],
          for (final n in notes) ...[
            const SizedBox(height: 10),
            Text(n, style: AppText.sans(size: 12, color: AppColors.inkMuted)),
          ],
        ],
      ),
    );
  }

  /// "01/12 18:30".
  static String _when(DateTime? t) => t == null
      ? '—'
      : '${formatDayMonth(t)} ${formatClock(t, withSeconds: false)}';
}

class _Row extends StatelessWidget {
  const _Row({required this.cells, this.header = false});

  final List<String> cells;
  final bool header;

  static const _flex = [5, 4, 5, 2];

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 8),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.lineSoft)),
    ),
    child: Row(
      children: [
        for (var i = 0; i < cells.length; i++)
          Expanded(
            flex: _flex[i],
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                cells[i],
                style: header
                    ? AppText.overline()
                    : i == 0
                    ? AppText.sans(size: 13, weight: FontWeight.w600)
                    : AppText.mono(size: 12.5, color: AppColors.ink),
              ),
            ),
          ),
      ],
    ),
  );
}
