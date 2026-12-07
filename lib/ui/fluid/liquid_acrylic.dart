import 'package:flutter/material.dart';
import '../theme/living_flow_theme.dart';

/// Refined studio card surface with crisp 1px hairline border and balanced depth.
class LiquidAcrylic extends StatelessWidget {
  const LiquidAcrylic({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = LivingFlowTokens.radiusMd,
    this.elevated = false,
    this.blurSigma = 0,
    this.gradient,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool elevated;
  final double blurSigma;
  final Gradient? gradient;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final fill = elevated ? tokens.acrylicElevated : tokens.acrylicSurface;
    final rim = borderColor ?? tokens.acrylicBorder;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: gradient == null ? fill : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: rim, width: 1),
        boxShadow: [
          BoxShadow(
            color: tokens.isDark
                ? Colors.black.withValues(alpha: elevated ? 0.34 : 0.20)
                : const Color(0xFF101217)
                    .withValues(alpha: elevated ? 0.055 : 0.03),
            blurRadius: elevated ? 18 : 12,
            offset: Offset(0, elevated ? 6 : 2),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: child,
      ),
    );
  }
}
