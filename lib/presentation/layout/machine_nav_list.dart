import 'package:flutter/material.dart';
import '../../core/state/plant_controller.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../data/models/plant_models.dart';
import '../routes/app_routes.dart';
import 'nav_hover_tile.dart';

/// Una fila de la lista: id de la ruta de detalle, nombre y color del punto.
class _NavEntry {
  const _NavEntry(this.id, this.name, this.dot);

  final String id;
  final String name;
  final Color dot;
}

/// Lista de máquinas que aparece en el sidebar dentro de "Detalle de máquina".
///
/// Las máquinas y su estado (color del punto) salen del estado de planta del
/// backend; el id de cada una es su código ("I1A"). Mientras no haya llegado
/// no se lista ninguna: no hay máquinas ni estados en duro.
class MachineNavList extends StatelessWidget {
  const MachineNavList({
    super.key,
    required this.currentRoute,
    required this.onNavigate,
    this.scrollable = true,
  });

  final String currentRoute;
  final void Function(String route) onNavigate;
  final bool scrollable;

  static Color _dot(PlantStatus s) => switch (s) {
    PlantStatus.run => AppColors.runBright,
    PlantStatus.stop => AppColors.stopDot,
    PlantStatus.offline => Colors.white.withValues(alpha: 0.4),
    PlantStatus.noSource => Colors.white.withValues(alpha: 0.2),
  };

  @override
  Widget build(BuildContext context) {
    final live = PlantScope.maybeOf(context)?.state?.allMachines ?? const [];

    // Integrados primero y luego rompedoras, como en el diseño.
    final ordered = <_NavEntry>[
      for (final m in live.where((m) => !m.isBreaker))
        _NavEntry(m.code, m.name, _dot(m.status)),
      for (final m in live.where((m) => m.isBreaker))
        _NavEntry(m.code, m.name, _dot(m.status)),
    ];
    final segs = Uri.parse(currentRoute).pathSegments;
    final activeId = segs.length > 1 ? segs[1] : null;

    Widget item(_NavEntry m) {
      final route = AppRoutes.machine(m.id);
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: NavHoverTile(
          active: m.id == activeId,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          onTap: () => onNavigate(route),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: m.dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  m.name,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(
                    size: 13.5,
                    color: m.id == activeId
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final title = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'MÁQUINAS',
            style: AppText.overline(
              color: Colors.white.withValues(alpha: 0.55),
              tracking: 0.14,
            ),
          ),
          if (ordered.isEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Esperando la lista del servidor…',
              style: AppText.sans(
                size: 12.5,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ],
        ],
      ),
    );

    if (!scrollable) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [title, const SizedBox(height: 12), ...ordered.map(item)],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: 12),
          Expanded(
            child: ScrollbarTheme(
              data: ScrollbarThemeData(
                thumbColor: WidgetStatePropertyAll(
                  Colors.white.withValues(alpha: 0.18),
                ),
                thickness: const WidgetStatePropertyAll(8),
                radius: const Radius.circular(4),
              ),
              child: ListView(
                padding: const EdgeInsets.only(right: 4),
                children: ordered.map(item).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
