import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import 'app_sections.dart';

/// Barra de secciones arriba del contenido: muestra en qué sección está
/// (resaltada) y permite saltar a las otras. En celular hace scroll
/// horizontal y deja la sección actual a la vista.
class SectionNav extends StatefulWidget {
  const SectionNav({
    super.key,
    required this.currentRoute,
    required this.onNavigate,
  });

  final String currentRoute;
  final void Function(String route) onNavigate;

  @override
  State<SectionNav> createState() => _SectionNavState();
}

class _SectionNavState extends State<SectionNav> {
  final _activeKey = GlobalKey();
  final _viewportKey = GlobalKey();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerActive());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Ancho con el que se centró por última vez.
  double _lastWidth = -1;

  @override
  void didUpdateWidget(SectionNav old) {
    super.didUpdateWidget(old);
    if (old.currentRoute != widget.currentRoute) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _centerActive());
    }
  }

  /// Centra la pestaña activa (solo scroll horizontal: no mueve la página).
  void _centerActive() {
    if (!mounted || !_scroll.hasClients) return;
    final tab = _activeKey.currentContext?.findRenderObject() as RenderBox?;
    final view = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (tab == null || view == null || !tab.hasSize || !view.hasSize) return;
    // Al abrir la app en Android el primer cuadro puede medir 0 de ancho:
    // centrar con eso deja la barra corrida. Se espera al ancho real.
    if (view.size.width < tab.size.width) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) {
      if (_scroll.offset != 0) _scroll.jumpTo(0);
      return;
    }
    final x = tab.localToGlobal(Offset.zero, ancestor: view).dx;
    final target = _scroll.offset + x - (view.size.width - tab.size.width) / 2;
    _scroll.jumpTo(target.clamp(0.0, max));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(plantaGroupLabel.toUpperCase(), style: AppText.overline()),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: AppColors.white,
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(8),
          ),
          child: LayoutBuilder(
            builder: (context, c) {
              // Si cambia el ancho (arranque, girar el celular, ventana),
              // se vuelve a centrar la pestaña activa.
              if (c.maxWidth != _lastWidth) {
                _lastWidth = c.maxWidth;
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _centerActive(),
                );
              }
              return ClipRRect(
            borderRadius: BorderRadius.circular(8),
            key: _viewportKey,
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  for (final s in appSections) ...[
                    if (s != appSections.first) const SizedBox(width: 4),
                    _Tab(
                      key: s.match(widget.currentRoute) ? _activeKey : null,
                      section: s,
                      active: s.match(widget.currentRoute),
                      onTap: () => widget.onNavigate(s.route),
                    ),
                  ],
                ],
              ),
            ),
          );
            },
          ),
        ),
      ],
    );
  }
}

class _Tab extends StatefulWidget {
  const _Tab({
    super.key,
    required this.section,
    required this.active,
    required this.onTap,
  });

  final AppSection section;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = widget.active;
    final fg = a
        ? Colors.white
        : (_hover ? AppColors.ink : AppColors.inkMuted);
    return Semantics(
      button: true,
      selected: a,
      child: MouseRegion(
        cursor: a ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: a ? null : widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: a
                  ? AppColors.primary
                  : (_hover
                        ? AppColors.surface
                        : AppColors.surface.withValues(alpha: 0)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.section.icon, size: 15, color: fg),
                const SizedBox(width: 8),
                Text(
                  widget.section.label,
                  softWrap: false,
                  style: AppText.sans(
                    size: 13,
                    weight: FontWeight.w600,
                    color: fg,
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
