import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../routes/app_routes.dart';
import 'app_logo.dart';
import 'app_sections.dart';
import 'machine_nav_list.dart';
import 'nav_hover_tile.dart';
import 'sidebar_status.dart';

/// Sidebar navy (236 px en escritorio, drawer de 272 px en móvil):
/// logo, grupo plegable "Planta de tops" con sus 5 secciones, lista de
/// máquinas (en Detalle de máquina) y estado al pie.
class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.currentRoute,
    required this.onNavigate,
  });

  final String currentRoute;
  final void Function(String route) onNavigate;

  /// Grupo "Planta de tops" abierto/cerrado. Es global para que no se cierre
  /// al cambiar de sección (cada sección es una ruta nueva).
  static final plantaOpen = ValueNotifier<bool>(false);

  @override
  Widget build(BuildContext context) {
    final onDetail = currentRoute.startsWith(AppRoutes.machineDetail);

    const header = Padding(
      padding: EdgeInsets.fromLTRB(20, 24, 20, 20),
      child: AppLogo(),
    );

    final nav = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: _PlantaGroup(currentRoute: currentRoute, onNavigate: onNavigate),
    );

    final status = Padding(
      padding: const EdgeInsets.all(16),
      child: SidebarStatus(currentRoute: currentRoute),
    );

    return ColoredBox(
      color: AppColors.navy,
      child: LayoutBuilder(
        builder: (context, c) {
          // Pantallas muy bajas (móvil horizontal): todo el sidebar hace scroll.
          if (c.maxHeight < 560) {
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  nav,
                  if (onDetail)
                    MachineNavList(
                      currentRoute: currentRoute,
                      onNavigate: onNavigate,
                      scrollable: false,
                    ),
                  status,
                ],
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              nav,
              Expanded(
                child: onDetail
                    ? MachineNavList(
                        currentRoute: currentRoute,
                        onNavigate: onNavigate,
                      )
                    : const SizedBox.shrink(),
              ),
              status,
            ],
          );
        },
      ),
    );
  }
}

class _PlantaGroup extends StatelessWidget {
  const _PlantaGroup({required this.currentRoute, required this.onNavigate});

  final String currentRoute;
  final void Function(String route) onNavigate;

  @override
  Widget build(BuildContext context) {
    final inside = appSections.any((s) => s.match(currentRoute));
    return ValueListenableBuilder<bool>(
      valueListenable: Sidebar.plantaOpen,
      builder: (context, open, _) {
        // Cerrado y estando en una de sus secciones: el grupo se resalta.
        final highlight = inside && !open;
        final color = highlight || open
            ? Colors.white
            : Colors.white.withValues(alpha: 0.85);
        final header = Semantics(
          button: true,
          expanded: open,
          child: NavHoverTile(
            active: highlight,
            onTap: () => Sidebar.plantaOpen.value = !open,
            child: Row(
              children: [
                Icon(LucideIcons.factory, size: 18, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    plantaGroupLabel,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: AppText.sans(
                      size: 14,
                      weight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
                AnimatedRotation(
                  turns: open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    LucideIcons.chevronRight,
                    size: 16,
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        );

        final children = Padding(
          padding: const EdgeInsets.only(left: 20, top: 4),
          child: Container(
            padding: const EdgeInsets.only(left: 8),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in appSections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: _NavLink(
                      section: s,
                      active: s.match(currentRoute),
                      onTap: () => onNavigate(s.route),
                    ),
                  ),
              ],
            ),
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            ClipRect(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: open ? children : const SizedBox(width: double.infinity),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _NavLink extends StatelessWidget {
  const _NavLink({
    required this.section,
    required this.active,
    required this.onTap,
  });

  final AppSection section;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? Colors.white : Colors.white.withValues(alpha: 0.78);
    return NavHoverTile(
      active: active,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: Row(
        children: [
          Icon(section.icon, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              section.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: AppText.sans(
                size: 13.5,
                weight: active ? FontWeight.w600 : FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
