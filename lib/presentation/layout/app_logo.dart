import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_text.dart';

/// Logo de la empresa en el sidebar.
///
/// Para ponerlo: copie su imagen como `assets/images/logo.png` (PNG con fondo
/// transparente, idealmente ~480 x 120 px; el sidebar es azul marino) y
/// reinicie la app. Mientras no exista, se ve un recuadro reservado.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.height = 56});

  static const asset = 'assets/images/logo.png';
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: Image.asset(
      asset,
      fit: BoxFit.contain,
      alignment: Alignment.center,
      semanticLabel: 'Logo',
      errorBuilder: (_, _, _) => const _LogoSlot(),
    ),
  );
}

class _LogoSlot extends StatelessWidget {
  const _LogoSlot();

  @override
  Widget build(BuildContext context) {
    final faint = Colors.white.withValues(alpha: 0.45);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
        color: Colors.white.withValues(alpha: 0.03),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.image, size: 16, color: faint),
          const SizedBox(width: 8),
          Text('Su logo aquí', style: AppText.sans(size: 12.5, color: faint)),
        ],
      ),
    );
  }
}
