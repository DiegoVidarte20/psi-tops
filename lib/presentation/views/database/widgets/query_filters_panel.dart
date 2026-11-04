import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/date_time_field.dart';
import '../../../widgets/search_select_field.dart';
import '../../../widgets/select_field.dart';
import '../logic/database_controller.dart';

/// "Filtros de consulta" sobre las lecturas guardadas (`GET /plc-vr`).
/// Máquina, variable y turno salen de lo que hay en la base.
class QueryFiltersPanel extends StatelessWidget {
  const QueryFiltersPanel({super.key, required this.ctrl});

  final DatabaseController ctrl;

  @override
  Widget build(BuildContext context) {
    final f = ctrl.draft;
    final now = DateTime.now();
    final minDate = DateTime(now.year - 5, now.month, now.day);
    final maxDate = now.add(const Duration(days: 1));

    Widget gap([double h = 12]) => SizedBox(height: h);

    // Si la opción elegida ya no existe, vuelve a "todas".
    final machine = ctrl.machines.contains(f.machine) ? f.machine : '';
    final vars = ctrl.variablesFor(machine);
    final variable = vars.contains(f.variable) ? f.variable : '';
    final shiftId = ctrl.shift(f.shiftId) == null ? 0 : f.shiftId!;
    final state = ctrl.states.contains(f.state) ? f.state : '';

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Filtros de consulta',
            style: AppText.sans(size: 14, weight: FontWeight.w700),
          ),
          gap(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: DateTimeField(
                  label: 'Fecha desde',
                  compact: true,
                  value: f.from,
                  firstDate: minDate,
                  lastDate: f.to,
                  onChanged: (v) => ctrl.updateDraft((d) {
                    d.from = v;
                    d.range = null;
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DateTimeField(
                  label: 'Fecha hasta',
                  compact: true,
                  value: f.to,
                  firstDate: f.from,
                  lastDate: maxDate,
                  onChanged: (v) => ctrl.updateDraft((d) {
                    d.to = v;
                    d.range = null;
                  }),
                ),
              ),
            ],
          ),
          gap(10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in quickRanges)
                _RangeChip(
                  label: r,
                  active: f.range == r,
                  onTap: () => ctrl.setQuickRange(r),
                ),
            ],
          ),
          gap(),
          SelectField<String>(
            label: 'Máquina',
            value: machine,
            options: {
              '': 'Todas las máquinas',
              for (final m in ctrl.machines) m: m,
            },
            onChanged: ctrl.setMachine,
          ),
          gap(),
          // Con cientos de variables: ventana con buscador en vez de una
          // lista que ocupa toda la pantalla.
          SearchSelectField<String>(
            label: 'Variable',
            title: 'Elegir variable',
            searchHint: 'Buscar variable (p. ej. Real32.1)…',
            value: variable,
            options: {'': 'Todas las variables', for (final v in vars) v: v},
            onChanged: (v) => ctrl.updateDraft((d) => d.variable = v),
          ),
          gap(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectField<int>(
                  label: 'Turno',
                  value: shiftId,
                  options: {
                    0: 'Todos',
                    for (final s in ctrl.shifts) s.id: ctrl.shiftOption(s),
                  },
                  onChanged: (v) =>
                      ctrl.updateDraft((d) => d.shiftId = v == 0 ? null : v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SelectField<String>(
                  label: 'Estado',
                  value: state,
                  options: {
                    '': 'Cualquiera',
                    for (final s in ctrl.states) s: s,
                  },
                  onChanged: (v) => ctrl.updateDraft((d) => d.state = v),
                ),
              ),
            ],
          ),
          gap(16),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: ctrl.loading ? 'Consultando…' : 'Aplicar filtros',
                  expand: true,
                  onPressed: ctrl.loading
                      ? null
                      : () async {
                          final n = await ctrl.applyFilters();
                          if (!context.mounted) return;
                          if (ctrl.error != null) {
                            AppToast.error(
                              context,
                              'No se pudo consultar',
                              description: ctrl.error,
                            );
                          } else {
                            AppToast.success(
                              context,
                              'Filtros aplicados',
                              description:
                                  '${formatNumber(n)} registros encontrados.',
                            );
                          }
                        },
                ),
              ),
              const SizedBox(width: 8),
              AppButton(
                label: 'Limpiar',
                variant: AppButtonVariant.outline,
                onPressed: ctrl.clearFilters,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RangeChip extends StatefulWidget {
  const _RangeChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_RangeChip> createState() => _RangeChipState();
}

class _RangeChipState extends State<_RangeChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = widget.active;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        button: true,
        selected: a,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: a
                  ? AppColors.primarySoft
                  : _hover
                  ? AppColors.surface
                  : AppColors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: a ? AppColors.primary : AppColors.lineStrong,
              ),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                widget.label,
                style: AppText.sans(
                  size: 11.5,
                  weight: FontWeight.w600,
                  color: a ? AppColors.primaryStrong : AppColors.inkMuted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
