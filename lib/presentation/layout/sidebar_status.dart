import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/format.dart';
import '../../core/state/plc_controller.dart';
import '../../core/state/recording_controller.dart';
import '../routes/app_routes.dart';

enum _Tone { ok, alert, plain }

/// "hace 3 s", "hace 5 min", "hace 2 h", "03/11 14:56" o "—" (nunca).
String _ago(DateTime? t) {
  if (t == null) return '—';
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return 'hace ${d.inSeconds < 0 ? 0 : d.inSeconds} s';
  if (d.inMinutes < 60) return 'hace ${d.inMinutes} min';
  if (d.inHours < 24) return 'hace ${d.inHours} h';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
}

class _Row {
  final String label;
  final String value;
  final _Tone tone;
  const _Row(this.label, this.value, [this.tone = _Tone.plain]);
}

/// Bloque de estado al pie del sidebar (cambia según la sección).
/// Todo viene de la API: PLC (`/plcs` + WebSocket), base de datos
/// (`/db/conexion`), último registro (`ultimo_insert` de `/historico`) y
/// total de lecturas (`/plc-vr/resumen`), vía PlcController y
/// RecordingController.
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

    final rec = RecordingScope.of(context);
    final db = rec.db;
    final dbRow = _Row(
      'Base de datos',
      db == null ? '…' : (db.connected ? 'En línea' : 'Sin conexión'),
      db == null ? _Tone.plain : (db.connected ? _Tone.ok : _Tone.alert),
    );
    final lastRow = _Row('Último registro', _ago(rec.lastInsert));

    final List<_Row> rows;
    if (currentRoute.startsWith(AppRoutes.database)) {
      rows = [
        dbRow,
        _Row(
          'Registros',
          rec.totalReadings == null ? '—' : formatNumber(rec.totalReadings!),
        ),
        lastRow,
      ];
    } else if (currentRoute.startsWith(AppRoutes.connection)) {
      final online = plc.socketConnected;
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
      rows = [plcRow, dbRow, lastRow];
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
