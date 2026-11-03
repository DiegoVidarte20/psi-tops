import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/format.dart';
import '../../core/state/plc_controller.dart';
import '../../core/state/recording_controller.dart';
import '../routes/app_routes.dart';

enum _Tone { ok, alert, plain }

class _Row {
  final String label;
  final String value;
  final _Tone tone;
  const _Row(this.label, this.value, [this.tone = _Tone.plain]);
}

/// Bloque de estado al pie del sidebar (cambia según la sección).
/// Los PLC vienen de la API; el resto sigue en duro por ahora.
class SidebarStatus extends StatelessWidget {
  const SidebarStatus({super.key, required this.currentRoute});

  final String currentRoute;

  @override
  Widget build(BuildContext context) {
    final plc = PlcScope.of(context);
    final connected = plc.connectedCount;
    final plcRow = _Row(
      'PLC conectados',
      '$connected / ${plc.total}',
      connected > 0 ? _Tone.ok : _Tone.plain,
    );

    final List<_Row> rows;
    if (currentRoute.startsWith(AppRoutes.database)) {
      rows = const [
        _Row('Base de datos', 'En línea', _Tone.ok),
        _Row('Registros', '48,2 M'),
        _Row('Retención', '5 años'),
      ];
    } else if (currentRoute.startsWith(AppRoutes.connection)) {
      final online = plc.socketConnected;
      final rec = RecordingScope.of(context);
      rows = [
        plcRow,
        _Row(
          'Servidor',
          online ? 'En línea' : (plc.loaded ? 'Sin conexión' : '…'),
          online ? _Tone.ok : (plc.loaded ? _Tone.alert : _Tone.plain),
        ),
        _Row(
          'Grabado',
          !rec.isActive ? 'Detenido' : (rec.isPaused ? 'En pausa' : '● Activo'),
          rec.isActive ? _Tone.alert : _Tone.plain,
        ),
        if (rec.isActive)
          _Row('Registros', formatNumber(rec.records))
        else
          _Row('Tags en vivo', formatNumber(plc.totalTags)),
      ];
    } else {
      rows = [
        plcRow,
        const _Row('Base de datos', 'En línea', _Tone.ok),
        const _Row('Último registro', 'hace 1 s'),
      ];
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.navy700,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    rows[i].label,
                    style: AppText.sans(
                      size: 12.5,
                      color: Colors.white.withValues(alpha: 0.8),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  rows[i].value,
                  softWrap: false,
                  style: AppText.mono(
                    size: 12.5,
                    weight: FontWeight.w500,
                    color: switch (rows[i].tone) {
                      _Tone.ok => AppColors.runBright,
                      _Tone.alert => AppColors.alertText,
                      _Tone.plain => Colors.white,
                    },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
