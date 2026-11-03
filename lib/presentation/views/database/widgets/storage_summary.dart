import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../widgets/app_card.dart';
import '../logic/database_controller.dart';
import '../../../widgets/responsive_grid.dart';

enum _Tone { plain, ok, alert }

/// Resumen real de lo guardado: `GET /plc-vr/resumen` + `GET /db/conexion`.
class StorageSummary extends StatelessWidget {
  const StorageSummary({super.key, required this.ctrl});

  final DatabaseController ctrl;

  static String _date(Object? v) {
    final d = v is String ? DateTime.tryParse(v) : null;
    if (d == null) return '—';
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  static String _n(Object? v) => v is num ? formatNumber(v) : '—';

  @override
  Widget build(BuildContext context) {
    Widget card(String title, List<Widget> children) => AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppText.sans(size: 13.5, weight: FontWeight.w700)),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );

    final s = ctrl.summary ?? const <String, dynamic>{};
    final db = ctrl.db;
    final connected = db?.connected ?? false;

    return ResponsiveGrid(
      columns: context.isMd ? 2 : 1,
      gap: 16,
      children: [
        card('Datos guardados (Plc_VR)', [
          _Row('Lecturas', _n(s['lecturas'])),
          _Row('Máquinas', _n(s['maquinas'])),
          _Row('Variables', _n(s['variables'])),
          _Row('Primera lectura', _date(s['primera'])),
          _Row('Última lectura', _date(s['ultima'])),
        ]),
        card('Base de datos', [
          _Row(
            'Estado',
            db == null ? '—' : (connected ? 'Conectada' : db.state),
            db == null ? _Tone.plain : (connected ? _Tone.ok : _Tone.alert),
          ),
          _Row('Base', db?.database ?? '—'),
          if (db != null && !connected)
            _Row('Motivo', db.problem, _Tone.alert),
          _Row('Turnos registrados', formatNumber(ctrl.shifts.length)),
          const _Row('Límite SQL Server Express', '10 GB por base'),
        ]),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, [this.tone = _Tone.plain]);

  final String label;
  final String value;
  final _Tone tone;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: AppText.sans(size: 12, color: AppColors.inkMuted),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: AppText.mono(
              size: 12,
              weight: FontWeight.w500,
              color: switch (tone) {
                _Tone.ok => AppColors.run,
                _Tone.alert => AppColors.stop,
                _Tone.plain => AppColors.ink,
              },
            ),
          ),
        ),
      ],
    ),
  );
}
