import 'package:flutter/material.dart';
import '../../../core/responsive/breakpoints.dart';
import '../../../core/state/plc_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text.dart';
import '../../layout/app_shell.dart';
import '../../widgets/app_card.dart';
import 'logic/database_controller.dart';
import 'widgets/config_tables.dart';
import 'widgets/machine_variables_tab.dart';
import 'widgets/export_panel.dart';
import 'widgets/query_filters_panel.dart';
import 'widgets/records_table.dart';
import 'widgets/storage_summary.dart';

class DatabaseSettingsScreen extends StatelessWidget {
  const DatabaseSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => const AppShell(child: _DatabaseBody());
}

enum _Tab {
  base('Base de datos'),
  variables('Variables por máquina'),
  turnos('Turnos'),
  usuarios('Usuarios');

  const _Tab(this.label);
  final String label;
}

class _DatabaseBody extends StatefulWidget {
  const _DatabaseBody();

  @override
  State<_DatabaseBody> createState() => _DatabaseBodyState();
}

class _DatabaseBodyState extends State<_DatabaseBody> {
  // Se conserva al ir a otra sección y volver: filtros, página, orden,
  // columnas, búsqueda y pestaña. Al volver se refrescan los datos con los
  // mismos filtros. Se rehace solo si cambia la API (otra sesión / tests).
  static DatabaseController? _kept;
  static _Tab _keptTab = _Tab.base;

  late final DatabaseController _ctrl = _obtain();

  DatabaseController _obtain() {
    final api = PlcScope.read(context).api;
    final k = _kept;
    if (k != null && identical(k.api, api)) {
      k.reload();
      return k;
    }
    k?.dispose();
    _keptTab = _Tab.base;
    return _kept = DatabaseController(api: api);
  }

  _Tab get _tab => _keptTab;
  set _tab(_Tab t) => _keptTab = t;

  @override
  void initState() {
    super.initState();
    // Se obtiene ya (no al primer uso): si cambió la API, _obtain() también
    // devuelve la pestaña a "Base de datos", y build() lee la pestaña antes
    // de tocar el controlador. Sin esto, con otra API se seguía abriendo la
    // última pestaña (p. ej. Turnos) sin llegar a reiniciar nada.
    _ctrl;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Configuración · Base de datos',
          style: AppText.sans(
            size: context.isSm ? 27 : 24,
            weight: FontWeight.w700,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Lecturas grabadas de los PLC (tabla Plc_VR) · filtre por fecha, máquina, variable y turno, y elija las columnas',
          style: AppText.sans(size: 13.5, color: AppColors.inkMuted),
        ),
        const SizedBox(height: 20),
        // Pestañas (scroll horizontal en móvil)
        Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: AppCard(
              padding: const EdgeInsets.all(4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final t in _Tab.values) ...[
                    if (t != _Tab.values.first) const SizedBox(width: 4),
                    _TabButton(
                      label: t.label,
                      active: _tab == t,
                      onTap: () => setState(() => _tab = t),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        if (_tab == _Tab.base)
          ListenableBuilder(
            listenable: _ctrl,
            builder: (context, _) => _BaseTab(ctrl: _ctrl),
          )
        else if (_tab == _Tab.variables)
          // Variables guardadas en Plc_VR; la flecha abre sus lecturas.
          MachineVariablesTab(
            onOpen: (machine, variable) {
              _ctrl.updateDraft((d) {
                d.machine = machine;
                d.variable = variable;
              });
              _ctrl.applyFilters();
              setState(() => _tab = _Tab.base);
            },
          )
        else
          ConfigTables(
            key: ValueKey(_tab),
            tab: _tab == _Tab.turnos ? ConfigTab.turnos : ConfigTab.usuarios,
          ),
      ],
    );
  }
}

class _BaseTab extends StatelessWidget {
  const _BaseTab({required this.ctrl});

  final DatabaseController ctrl;

  @override
  Widget build(BuildContext context) {
    final left = [
      QueryFiltersPanel(ctrl: ctrl),
      const SizedBox(height: 20),
      ExportPanel(ctrl: ctrl),
    ];
    final right = [
      RecordsTable(ctrl: ctrl),
      const SizedBox(height: 20),
      StorageSummary(ctrl: ctrl),
    ];

    // lg: [260px | 1fr] · xl: [280px | 1fr] · < lg: apilado
    if (context.isLg) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: context.isXl ? 280 : 260,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: left,
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: right,
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [...left, const SizedBox(height: 20), ...right],
    );
  }
}

class _TabButton extends StatefulWidget {
  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_TabButton> createState() => _TabButtonState();
}

class _TabButtonState extends State<_TabButton> {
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
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: a
                  ? AppColors.navy
                  : _hover
                  ? AppColors.surface
                  : AppColors.surface.withValues(alpha: 0),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                widget.label,
                softWrap: false,
                style: AppText.sans(
                  size: 13,
                  weight: FontWeight.w600,
                  color: a ? Colors.white : AppColors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
