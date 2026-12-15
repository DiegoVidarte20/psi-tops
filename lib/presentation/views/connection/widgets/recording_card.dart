import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/state/recording_controller.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../data/api/api_exception.dart';
import '../../../widgets/app_toast.dart';
import 'plc_detail.dart';
import 'start_recording_dialog.dart';

String _vars(int n) => n == 1 ? '1 variable' : '${formatNumber(n)} variables';

/// Tarjeta "Grabado" (quinta tarjeta de la fila de KPI). Es el control del
/// grabado, sin barra aparte:
/// - detenido: qué hay marcado + botón Iniciar (abre el diálogo);
/// - grabando / en pausa: cronómetro, resumen, Pausar/Reanudar y Detener.
class RecordingCard extends StatelessWidget {
  const RecordingCard({super.key});

  Future<void> _stop(BuildContext context, RecordingController rec) async {
    final yes = await confirmDialog(
      context,
      title: 'Detener grabado',
      message:
          'Se deja de guardar en la base de datos. Lo grabado se conserva y el turno queda para usarlo de nuevo.',
      confirm: 'Detener',
      danger: true,
    );
    if (!yes) return;
    try {
      final r = await rec.stop();
      AppToast.successGlobal(
        'Grabado detenido',
        description:
            '${formatNumber(r.records)} registros en ${formatDuration(r.elapsed.inSeconds)}',
      );
    } on ApiException catch (e) {
      AppToast.errorGlobal('No se pudo detener', description: e.message);
    }
  }

  Future<void> _pauseOrResume(RecordingController rec) async {
    try {
      rec.isPaused ? await rec.resume() : await rec.pause();
    } on ApiException catch (e) {
      AppToast.errorGlobal(
        rec.isPaused ? 'No se pudo reanudar' : 'No se pudo pausar',
        description: e.message,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rec = RecordingScope.of(context);
    final active = rec.isActive;
    final paused = rec.isPaused;
    final n = rec.total;

    final accent = !active
        ? AppColors.offline
        : (paused ? AppColors.pause : AppColors.stop);
    final strong = !active
        ? AppColors.inkMuted
        : (paused ? AppColors.pauseStrong : AppColors.stopStrong);

    final status = !active ? 'Grabado' : (paused ? 'En pausa' : 'Grabando');
    // Grabando: el turno elegido ("GRABANDO · TURNO 1").
    final label = active && rec.name.isNotEmpty ? '$status · ${rec.name}' : status;
    final value = active ? formatDuration(rec.elapsed.inSeconds) : 'Detenido';
    final lines = active
        ? [
            '${_vars(n)} · ${rec.interval.label.toLowerCase()}',
            '${formatNumber(rec.records)} registros guardados',
          ]
        : [
            n == 0
                ? 'Marque las variables que quiere grabar'
                : '${_vars(n)} ${n == 1 ? 'lista' : 'listas'} · ${rec.plcCount} PLC',
          ];
    // El servidor guarda solo las variables del modelo de planta, se grabe
    // o no desde aquí.
    if (rec.autoTags > 0) {
      lines.add('Automático: ${_vars(rec.autoTags)} del modelo de planta');
    }
    // Problema que impide grabar o que llegó del historizador.
    final problem = !rec.dbReady
        ? 'Base de datos sin conexión'
        : (rec.error != null && rec.error!.isNotEmpty ? rec.error : null);

    final info = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (active) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label.toUpperCase(),
                style: AppText.overline(color: strong, height: 1.25),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: AppText.mono(
              size: context.isSm ? 24 : 22,
              weight: FontWeight.w600,
              color: active ? AppColors.ink : AppColors.offlineStrong,
              height: 1,
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (final l in lines)
          Text(
            l,
            style: AppText.sans(
              size: 12,
              color: AppColors.inkMuted,
              height: 1.375,
            ),
          ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              problem,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.sans(
                size: 11.5,
                weight: FontWeight.w600,
                color: AppColors.stop,
                height: 1.3,
              ),
            ),
          ),
      ],
    );

    final actions = active
        ? [
            _IconAction(
              key: const ValueKey('rec-pause'),
              tooltip: paused ? 'Reanudar' : 'Pausar',
              icon: paused ? LucideIcons.play : LucideIcons.pause,
              onTap: rec.busy ? null : () => _pauseOrResume(rec),
            ),
            _IconAction(
              key: const ValueKey('rec-stop'),
              tooltip: 'Detener grabado',
              icon: LucideIcons.square,
              filled: AppColors.stop,
              onTap: rec.busy ? null : () => _stop(context, rec),
            ),
          ]
        : [
            _IconAction(
              key: const ValueKey('rec-start'),
              tooltip: n == 0
                  ? 'Marque variables para grabar'
                  : (!rec.dbReady
                        ? 'La base de datos no está conectada'
                        : 'Iniciar grabado'),
              icon: LucideIcons.circle,
              filled: AppColors.primary,
              onTap: n == 0 || rec.busy || !rec.dbReady
                  ? null
                  : () => showStartRecordingDialog(context),
            ),
          ];

    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Grabado',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        constraints: const BoxConstraints(minHeight: 112),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.white,
          border: Border.all(
            color: active ? accent.withValues(alpha: 0.35) : AppColors.line,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(active ? 18 : 16, 14, 12, 14),
              child: Row(
                children: [
                  Expanded(child: info),
                  const SizedBox(width: 10),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        actions[i],
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (active)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 4,
                child: ColoredBox(color: accent),
              ),
          ],
        ),
      ),
    );
  }
}

/// Botón cuadrado de 36 px solo con ícono (con tooltip y etiqueta accesible).
class _IconAction extends StatelessWidget {
  const _IconAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.filled,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;

  /// null = botón con borde (blanco); color = botón relleno.
  final Color? filled;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final bg = filled ?? AppColors.white;
    final fg = filled != null ? Colors.white : AppColors.ink;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: Opacity(
          opacity: enabled ? 1 : 0.4,
          child: Material(
            color: bg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: filled != null
                  ? BorderSide.none
                  : const BorderSide(color: AppColors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                width: 36,
                height: 36,
                child: Center(
                  // Lucide es de contorno: grabar y detener van rellenos.
                  child: icon == LucideIcons.circle || icon == LucideIcons.square
                      ? Container(
                          width: 11,
                          height: 11,
                          decoration: BoxDecoration(
                            color: fg,
                            shape: icon == LucideIcons.circle
                                ? BoxShape.circle
                                : BoxShape.rectangle,
                            borderRadius: icon == LucideIcons.square
                                ? BorderRadius.circular(2)
                                : null,
                          ),
                        )
                      : Icon(icon, size: 15, color: fg),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
