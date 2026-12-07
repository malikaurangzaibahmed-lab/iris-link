import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/living_flow_theme.dart';

/// Atmospheric canvas tuned for Liquid Glass refraction on mobile, and crisp
/// solid ColorOS studio canvas on Windows/Linux/macOS desktop.
class LuminousBackdrop extends StatelessWidget {
  const LuminousBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final platform = Theme.of(context).platform;
    final isDesktop = !kIsWeb &&
        (platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux ||
            platform == TargetPlatform.macOS);
    if (isDesktop) {
      return ColoredBox(color: tokens.canvas, child: child);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: tokens.canvas),
        Positioned.fill(
          child: RepaintBoundary(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.92, -0.88),
                    radius: 1.25,
                    colors: [
                      tokens.primaryAccent
                          .withValues(alpha: tokens.isDark ? 0.14 : 0.08),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: RepaintBoundary(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.90, 0.90),
                    radius: 1.15,
                    colors: [
                      tokens.secondaryAqua
                          .withValues(alpha: tokens.isDark ? 0.09 : 0.05),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
