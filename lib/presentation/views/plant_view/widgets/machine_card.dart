import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../data/models/machine.dart';
import '../../../../data/models/plant_models.dart';
import '../../../routes/app_routes.dart';
import '../../../widgets/status_badge.dart';

/// Color de la insignia para cada estado de planta. "Sin origen" usa el gris
/// de "sin comunicación": lo distingue el texto.
MachineStatus plantTone(PlantStatus s) => switch (s) {
  PlantStatus.run => MachineStatus.run,
  PlantStatus.stop => MachineStatus.stop,
  PlantStatus.offline => MachineStatus.offline,
  PlantStatus.noSource => MachineStatus.offline,
};

/// Tarjeta de una máquina con los datos que manda el backend
/// (`GET /planta/estado`): estado, variables de la tarjeta y horómetro.
class MachineCard extends StatefulWidget {
  const MachineCard({super.key, required this.machine});

  final PlantMachine machine;

  @override
  State<MachineCard> createState() => _MachineCardState();
}

class _MachineCardState extends State<MachineCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.machine;
    final metrics = m.metrics;
    final hourMeter = m.hourMeter;
    final hours = hourMeter?.number;
    final lastSeen = m.lastSeen;
    final muted = AppText.sans(size: 11.5, color: AppColors.inkMuted);

    return Semantics(
      button: true,
      label: 'Ver detalle de ${m.name}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(
            context,
          ).pushReplacementNamed(AppRoutes.machine(m.code)),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _hover ? AppColors.white : AppColors.surface,
              border: Border.all(
                color: _hover
                    ? AppColors.primary.withValues(alpha: 0.4)
                    : AppColors.line,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Encabezado: nombre + tipo + estado
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.sans(
                              size: 14.5,
                              weight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            m.kindLabel,
                            style: AppText.overline(size: 10.5, tracking: 0.12),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusBadge(
                      status: plantTone(m.status),
                      label: m.status.label,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Variables de la tarjeta (las "No necesario" no se muestran)
                for (var i = 0; i < metrics.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  _MetricRow(field: metrics[i]),
                ],
                if (metrics.isEmpty)
                  Text(
                    'Sin variables asignadas',
                    style: AppText.sans(size: 13, color: AppColors.inkFaint),
                  ),
                const Spacer(),
                // Pie: horómetro + última lectura (o por qué no la hay)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Container(
                    padding: const EdgeInsets.only(top: 10),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: AppColors.line)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: hourMeter == null
                              ? const SizedBox.shrink()
                              : Text.rich(
                                  TextSpan(
                                    style: muted,
                                    children: [
                                      const TextSpan(text: 'Horómetro '),
                                      TextSpan(
                                        text: hours == null
                                            ? '—'
                                            : formatNumber(hours, 1),
                                        style: AppText.mono(
                                          size: 11.5,
                                          weight: FontWeight.w500,
                                        ),
                                      ),
                                      const TextSpan(text: ' h'),
                                    ],
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            lastSeen,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.field});

  final PlantField field;

  @override
  Widget build(BuildContext context) {
    final hasValue = field.number != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            field.name,
            style: AppText.sans(size: 13, color: AppColors.inkMuted),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          field.display,
          style: AppText.mono(
            size: 15,
            weight: FontWeight.w500,
            color: hasValue ? AppColors.ink : AppColors.inkFaint,
          ),
        ),
        if (field.unit.isNotEmpty) ...[
          const SizedBox(width: 6),
          SizedBox(
            width: 36,
            child: Text(
              field.unit,
              softWrap: false,
              style: AppText.mono(size: 11.5, color: AppColors.inkFaint),
            ),
          ),
        ],
      ],
    );
  }
}
