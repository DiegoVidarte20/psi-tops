import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/mock/database_data.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/app_data_table.dart';
import 'shifts_tab.dart';

enum ConfigTab { turnos, usuarios }

/// Pestañas "Turnos" y "Usuarios" (Variables por máquina: MachineVariablesTab).
class ConfigTables extends StatefulWidget {
  const ConfigTables({super.key, required this.tab});

  final ConfigTab tab;

  @override
  State<ConfigTables> createState() => _ConfigTablesState();
}

class _ConfigTablesState extends State<ConfigTables> {
  @override
  Widget build(BuildContext context) {
    final title = AppText.sans(size: 14, weight: FontWeight.w700);
    final cell = AppText.sans(size: 13);
    final bold = cell.copyWith(fontWeight: FontWeight.w600);
    final muted = cell.copyWith(color: AppColors.inkMuted);
    final monoSm = AppText.mono(size: 12);

    Widget t(String s, TextStyle st) => Text(s, softWrap: false, style: st);

    Widget section(Widget header, AppDataTable table) => AppCard(
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.all(16), child: header),
          table,
        ],
      ),
    );

    switch (widget.tab) {
      case ConfigTab.turnos:
        // Turnos reales de la API (crear / editar / eliminar).
        return const ShiftsTab();
      case ConfigTab.usuarios:
        return section(
          Text('Usuarios con acceso', style: title),
          AppDataTable(
            minWidth: 620,
            columns: const [
              AppTableColumn('Nombre'),
              AppTableColumn('Correo', flex: true),
              AppTableColumn('Rol'),
              AppTableColumn('Último acceso'),
            ],
            rows: [
              for (final u in users)
                AppTableRow([
                  t(u.name, bold),
                  t(u.email, muted),
                  t(u.role, cell),
                  t(u.lastAccess, monoSm.copyWith(color: AppColors.inkMuted)),
                ]),
            ],
          ),
        );
    }
  }
}
