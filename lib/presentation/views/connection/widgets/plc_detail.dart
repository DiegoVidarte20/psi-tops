import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/plc_controller.dart';
import '../../../../core/state/recording_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/time.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/models/machine.dart';
import '../../../../data/models/plc.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/responsive_grid.dart';
import '../../../widgets/status_badge.dart';
import 'add_plc_sheet.dart';
import 'live_tags_table.dart';
import 'plc_list.dart';

MachineStatus plcTone(PlcStatus s) => switch (s) {
  PlcStatus.connected => MachineStatus.run,
  PlcStatus.connecting => MachineStatus.pause,
  PlcStatus.error => MachineStatus.stop,
  PlcStatus.disconnected => MachineStatus.offline,
};

/// "hace 5 min", "hace 2 h", "hace 3 d".
String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'hace un momento';
  if (d.inHours < 1) return 'hace ${d.inMinutes} min';
  if (d.inDays < 1) return 'hace ${d.inHours} h';
  return 'hace ${d.inDays} d';
}

/// Diálogo de confirmación simple (Cancelar / [confirm]).
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool danger = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      title: Text(
        title,
        style: AppText.sans(size: 17, weight: FontWeight.w700),
      ),
      content: Text(
        message,
        style: AppText.sans(size: 14, color: AppColors.inkMuted, height: 1.4),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      actions: [
        AppButton(
          label: 'Cancelar',
          variant: AppButtonVariant.outline,
          onPressed: () => Navigator.of(c).pop(false),
        ),
        AppButton(
          label: confirm,
          variant: danger ? AppButtonVariant.danger : AppButtonVariant.primary,
          onPressed: () => Navigator.of(c).pop(true),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Detalle de un PLC: estado, datos de conexión, acciones y tags en vivo.
class PlcDetail extends StatefulWidget {
  const PlcDetail({super.key, required this.plcId});

  final String plcId;

  @override
  State<PlcDetail> createState() => _PlcDetailState();
}

class _PlcDetailState extends State<PlcDetail> {
  bool _busy = false;

  Future<void> _run(
    Future<void> Function() action, {
    required String ok,
    String? okDescription,
  }) async {
    setState(() => _busy = true);
    try {
      await action();
      // Global: al quitar el PLC este widget desaparece antes del aviso.
      AppToast.successGlobal(ok, description: okDescription);
    } on ApiException catch (e) {
      AppToast.errorGlobal('No se pudo completar', description: e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = PlcScope.of(context);
    final p = ctrl.plc(widget.plcId);
    if (p == null) return const SizedBox.shrink();
    final pad = context.isSm ? 18.0 : 16.0;
    final s7 = p.transport == PlcTransport.s7comm;

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 6,
          children: [
            Text(
              p.displayName,
              style: AppText.sans(
                size: context.isSm ? 20 : 18,
                weight: FontWeight.w700,
              ),
            ),
            StatusBadge(status: plcTone(p.status), label: p.status.label),
            if (p.transport != null) TransportChip(p.transport!),
          ],
        ),
        const SizedBox(height: 4),
        SelectableText(
          p.endpoint ?? p.host ?? p.id,
          style: AppText.mono(size: 12.5, color: AppColors.inkMuted),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        AppButton(
          label: 'Reconectar',
          size: AppButtonSize.sm,
          variant: AppButtonVariant.outline,
          icon: const Icon(LucideIcons.refreshCw),
          onPressed: _busy
              ? null
              : () => _run(
                  () => ctrl.reconnect(p.id),
                  ok: 'Reconectando ${p.displayName}',
                ),
        ),
        AppButton(
          label: 'Editar',
          size: AppButtonSize.sm,
          variant: AppButtonVariant.outline,
          icon: const Icon(LucideIcons.pencil),
          onPressed: _busy ? null : () => showPlcForm(context, edit: p),
        ),
        AppButton(
          label: 'Quitar',
          size: AppButtonSize.sm,
          variant: AppButtonVariant.outlineDanger,
          icon: const Icon(LucideIcons.trash2),
          onPressed: _busy
              ? null
              : () async {
                  final yes = await confirmDialog(
                    context,
                    title: 'Quitar ${p.displayName}',
                    message:
                        'Se cierra la conexión y el servidor olvida sus variables y permisos de escritura. Puede volver a agregarlo después.',
                    confirm: 'Quitar PLC',
                    danger: true,
                  );
                  if (yes) {
                    await _run(
                      () async {
                        final rec = RecordingScope.read(context);
                        await ctrl.removePlc(p.id);
                        rec.forgetPlc(p.id); // ya no se graba
                      },
                      ok: 'PLC quitado',
                      okDescription: p.displayName,
                    );
                  }
                },
        ),
      ],
    );

    final since = p.status == PlcStatus.connected ? p.connectedSince : null;
    final lastAt = ctrl.lastValueOf(p.id);
    final stats = [
      ('CPU', p.model ?? '—'),
      ('Familia', p.family ?? (s7 ? 'S7 (S7comm)' : '—')),
      if (p.status == PlcStatus.connected || lastAt == null)
        (
          'Conectado desde',
          since == null ? '—' : '${formatClock(since)} · ${_ago(since)}',
        )
      else
        ('Último dato', '${formatTagTime(lastAt)} · ${_ago(lastAt)}'),
      ('Variables', formatNumber(ctrl.tagCountOf(p.id))),
      (
        'Conexión',
        s7
            ? 'S7comm · ${p.rack ?? 0}/${p.slot ?? 1}'
            : 'OPC UA · ${p.port ?? 4840}',
      ),
      (
        'Lectura',
        [
          p.readMode ?? '—',
          if (p.samplingMs != null) '${p.samplingMs} ms',
        ].join(' · '),
      ),
      ('Mensajes', p.messages == null ? '—' : formatNumber(p.messages!)),
      ('Reconexiones', '${p.reconnects ?? 0}'),
    ];

    final showError =
        p.error != null &&
        (p.status == PlcStatus.error || p.status == PlcStatus.disconnected);

    return AppCard(
      padding: EdgeInsets.all(pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (context.isMd)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: title),
                const SizedBox(width: 12),
                actions,
              ],
            )
          else ...[
            title,
            const SizedBox(height: 12),
            actions,
          ],
          if (showError) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.stopSoft,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    LucideIcons.triangleAlert,
                    size: 16,
                    color: AppColors.stop,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      p.error!,
                      style: AppText.sans(
                        size: 12.5,
                        color: AppColors.stopStrong,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          ResponsiveGrid(
            columns: context.isXl ? 4 : 2,
            gap: 10,
            children: [
              for (final (label, value) in stats)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label.toUpperCase(),
                        style: AppText.overline(size: 10.5),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.mono(size: 13, weight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          LiveTagsTable(key: ValueKey(p.id), plc: p),
        ],
      ),
    );
  }
}
