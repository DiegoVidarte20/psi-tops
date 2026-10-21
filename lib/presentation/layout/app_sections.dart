import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../routes/app_routes.dart';

/// Una sección de "Planta de tops" (sidebar + barra de navegación del
/// contenido usan la misma lista).
class AppSection {
  final String label;
  final String route;
  final IconData icon;
  final bool Function(String path) match;
  const AppSection(this.label, this.route, this.icon, this.match);
}

/// Nombre del grupo principal del menú.
const plantaGroupLabel = 'Planta de tops';

final appSections = <AppSection>[
  AppSection(
    'Vista de planta',
    AppRoutes.plantView,
    LucideIcons.layoutGrid,
    (p) => p == AppRoutes.plantView,
  ),
  AppSection(
    'Detalle de máquina',
    AppRoutes.machine(AppRoutes.defaultMachineId),
    LucideIcons.cpu,
    (p) => p.startsWith(AppRoutes.machineDetail),
  ),
  AppSection(
    'Histórico y gráficas',
    AppRoutes.history,
    LucideIcons.trendingUp,
    (p) => p.startsWith(AppRoutes.history),
  ),
  AppSection(
    'Base de datos',
    AppRoutes.database,
    LucideIcons.database,
    (p) => p.startsWith(AppRoutes.database),
  ),
  AppSection(
    'Conexión y grabado',
    AppRoutes.connection,
    LucideIcons.cable,
    (p) => p.startsWith(AppRoutes.connection),
  ),
];
