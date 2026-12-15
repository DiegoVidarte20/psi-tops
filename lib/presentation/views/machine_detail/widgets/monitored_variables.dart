import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/models/plant_models.dart';
import '../../../widgets/app_card.dart';
import '../logic/machine_kpis.dart';

/// "Variables monitoreadas": las que la máquina tiene asignadas en el modelo
/// de planta, con su valor actual y el tag del PLC de donde salen.
class MonitoredVariables extends StatelessWidget {
  const MonitoredVariables({super.key, required this.machine});

  final PlantMachine machine;

  @override
  Widget build(BuildContext context) {
    // (nombre de la fila, campo). Las "No necesario" no se listan.
    final vars = <(String, PlantField)>[
      for (final g in machine.groups)
        if (isVariablesGroup(g))
          for (final f in g.fields)
            if (!f.notNeeded && !f.isInterface) (g.title, f),
    ];
    final origin = machine.plc.isEmpty
        ? 'Sin PLC asignado'
        : (machine.plcId.isEmpty
              ? machine.plc
              : '${machine.plc} · ${machine.plcId}');

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Variables monitoreadas',
            style: AppText.sans(size: 15, weight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          if (vars.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'Esta máquina no tiene variables de PLC asignadas.',
                style: AppText.sans(size: 12.5, color: AppColors.inkMuted),
              ),
            ),
          for (final (name, f) in vars)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.lineSoft)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(name, style: AppText.sans(size: 12.5)),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        f.valueText,
                        softWrap: false,
                        style: AppText.mono(
                          size: 12.5,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  if (f.tags.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      f.tags.join('  ·  '),
                      style: AppText.mono(size: 11, color: AppColors.inkMuted),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'Origen: $origin',
            style: AppText.sans(size: 12, color: AppColors.inkMuted),
          ),
        ],
      ),
    );
  }
}
