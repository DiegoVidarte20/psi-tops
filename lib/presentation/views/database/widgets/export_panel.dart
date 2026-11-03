import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../core/utils/format.dart';
import '../../../../data/api/api_exception.dart';
import '../../../routes/app_routes.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_checkbox.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/text_link.dart';
import '../logic/database_controller.dart';

/// "Columnas a visualizar" + "Exportar a Excel" (dos tarjetas).
class ExportPanel extends StatelessWidget {
  const ExportPanel({super.key, required this.ctrl});

  final DatabaseController ctrl;

  @override
  Widget build(BuildContext context) {
    final columnsCard = AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Columnas a visualizar',
            style: AppText.sans(size: 14, weight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'Solo cambia la tabla. El Excel trae siempre todas las columnas.',
            style: AppText.sans(size: 11.5, color: AppColors.inkMuted, height: 1.35),
          ),
          const SizedBox(height: 8),
          for (final c in plcVrColumns)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => ctrl.toggleExportCol(c.key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      AppCheckbox(checked: ctrl.exportCols.contains(c.key)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(c.label, style: AppText.sans(size: 13)),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        c.key,
                        style: AppText.mono(
                          size: 11,
                          color: AppColors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            children: [
              TextLink(
                label: 'Seleccionar todo',
                size: 12.5,
                bold: true,
                onTap: () => ctrl.setAllExportCols(true),
              ),
              TextLink(
                label: 'Ninguna',
                size: 12.5,
                color: AppColors.inkMuted,
                hoverColor: AppColors.ink,
                underline: false,
                onTap: () => ctrl.setAllExportCols(false),
              ),
            ],
          ),
        ],
      ),
    );

    final f = ctrl.applied;
    final shift = ctrl.shift(f.shiftId);
    Widget info(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 74,
            child: Text(
              label,
              style: AppText.sans(size: 12, color: AppColors.inkMuted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: AppText.sans(size: 12, weight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    final exportCard = AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Exportar a Excel',
            style: AppText.sans(size: 14, weight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'Se exporta el resultado de los filtros aplicados, con todas sus páginas.',
            style: AppText.sans(size: 11.5, color: AppColors.inkMuted, height: 1.35),
          ),
          const SizedBox(height: 10),
          info('Registros', formatNumber(ctrl.total)),
          info('Turno', shift?.label ?? 'Todos'),
          info('Máquina', f.machine.isEmpty ? 'Todas' : f.machine),
          info('Variable', f.variable.isEmpty ? 'Todas' : f.variable),
          info('Hojas', 'Información, Datos, Registros, Estadísticas y Tendencia'),
          if (ctrl.exportIgnoresSomething) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.pauseSoft,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'El Excel no aplica el filtro Estado ni la búsqueda de la página.',
                style: AppText.sans(size: 11.5, color: AppColors.pauseStrong),
              ),
            ),
          ],
          const SizedBox(height: 14),
          AppButton(
            key: const ValueKey('db-export'),
            label: ctrl.exporting ? 'Generando Excel…' : 'Exportar a Excel',
            icon: const Icon(LucideIcons.fileSpreadsheet, size: 15),
            variant: AppButtonVariant.success,
            expand: true,
            onPressed: ctrl.exporting || ctrl.loading || ctrl.total == 0
                ? null
                : () async {
                    try {
                      final name = await ctrl.exportExcel();
                      if (!context.mounted || name == null) return;
                      AppToast.success(
                        context,
                        'Excel exportado',
                        description:
                            '$name · ${formatNumber(ctrl.total)} registros',
                      );
                    } on ApiException catch (e) {
                      if (context.mounted) {
                        AppToast.error(
                          context,
                          'No se pudo exportar',
                          description: e.message,
                        );
                      }
                    }
                  },
          ),
          const SizedBox(height: 8),
          AppButton(
            label: 'Cargar selección en gráfica',
            variant: AppButtonVariant.outlinePrimary,
            expand: true,
            onPressed: () =>
                Navigator.of(context).pushReplacementNamed(AppRoutes.history),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [columnsCard, const SizedBox(height: 20), exportCard],
    );
  }
}
