import 'package:flutter/material.dart';
import '../../../../core/responsive/breakpoints.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/chip_checkbox.dart';
import '../../../widgets/field_label.dart';
import '../../../widgets/responsive_grid.dart';
import '../../../widgets/select_field.dart';
import '../../../widgets/date_time_field.dart';
import '../logic/history_logic.dart';

/// Panel "Filtros de consulta": rango, línea, tipo, variable de la gráfica,
/// agrupación y las máquinas a comparar (las del modelo de planta).
class HistoryFilterPanel extends StatelessWidget {
  const HistoryFilterPanel({super.key, required this.ctrl});

  final HistoryController ctrl;

  void _load(BuildContext context) {
    if (ctrl.machines.isEmpty) {
      AppToast.error(context, 'Seleccione al menos una máquina para graficar');
      return;
    }
    ctrl.load();
  }

  @override
  Widget build(BuildContext context) {
    // grid-cols-1 · sm:2 · lg:3 · xl:6
    final cols = context.isXl
        ? 6
        : context.isLg
        ? 3
        : context.isSm
        ? 2
        : 1;

    final lineOptions = ctrl.lineOptions;
    final fields = ResponsiveGrid(
      columns: cols,
      gap: 12,
      equalHeight: false,
      children: [
        DateTimeField(
          label: 'Desde',
          value: ctrl.from,
          firstDate: HistoryController.minDate,
          lastDate: ctrl.to,
          onChanged: ctrl.setFrom,
        ),
        DateTimeField(
          label: 'Hasta',
          value: ctrl.to,
          firstDate: ctrl.from,
          lastDate: HistoryController.maxDate,
          onChanged: ctrl.setTo,
        ),
        SelectField<String>(
          label: 'Línea',
          value: lineOptions.containsKey(ctrl.line)
              ? ctrl.line
              : lineOptions.keys.first,
          options: lineOptions,
          enabled: ctrl.lines.isNotEmpty,
          onChanged: ctrl.setLine,
        ),
        SelectField<TypeFilter>(
          label: 'Tipo de máquina',
          value: ctrl.machineType,
          options: const {
            TypeFilter.integrado: 'Integrado',
            TypeFilter.rompedora: 'Rompedora',
            TypeFilter.todos: 'Todos',
          },
          onChanged: ctrl.setMachineType,
        ),
        SelectField<String>(
          label: 'Variable de la gráfica',
          value: ctrl.variable,
          options: {for (final v in chartVariables) v.key: v.label},
          onChanged: ctrl.setVariable,
        ),
        SelectField<String>(
          label: 'Agrupación',
          value: ctrl.grouping,
          options: groupingOptions,
          onChanged: ctrl.setGrouping,
        ),
      ],
    );

    final available = ctrl.lineMachines;
    final withoutPlc = ctrl.machinesWithoutPlc;
    final hint = AppText.sans(size: 12.5, color: AppColors.inkMuted);
    final machinesSet = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Máquinas a graficar', bottom: 8),
        if (ctrl.lines.isEmpty)
          Text('Esperando la lista de máquinas del servidor…', style: hint)
        else if (available.isEmpty)
          Text('No hay máquinas con PLC de ese tipo en la línea.', style: hint)
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in available)
                ChipCheckbox(
                  label: m.name,
                  checked: ctrl.machines.contains(m.code),
                  color: ctrl.colorFor(m.code),
                  onChanged: () => ctrl.toggleMachine(m.code),
                ),
            ],
          ),
        if (withoutPlc.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Sin PLC asignado (sin histórico): '
            '${withoutPlc.map((m) => m.name).join(', ')}',
            style: hint,
          ),
        ],
      ],
    );

    final loadBtn = AppButton(
      label: ctrl.loading ? 'Cargando' : 'Cargar datos',
      expand: true,
      icon: ctrl.loading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : null,
      onPressed: ctrl.loading ? null : () => _load(context),
    );
    final clearBtn = AppButton(
      label: 'Limpiar filtros',
      variant: AppButtonVariant.outline,
      expand: true,
      onPressed: ctrl.clear,
    );

    final Widget bottom;
    if (context.isLg) {
      // lg: [máquinas 1fr] [botones apilados abajo]
      bottom = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: machinesSet),
            const SizedBox(width: 20),
            SizedBox(
              width: 126,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [loadBtn, const SizedBox(height: 8), clearBtn],
              ),
            ),
          ],
        ),
      );
    } else {
      bottom = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          machinesSet,
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(child: loadBtn),
              const SizedBox(width: 8),
              Expanded(child: clearBtn),
            ],
          ),
        ],
      );
    }

    return AppCard(
      padding: EdgeInsets.all(context.isSm ? 18 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [fields, const SizedBox(height: 16), bottom],
      ),
    );
  }
}
