import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/app_settings.dart';
import '../theme/living_flow_theme.dart';

/// Crisp desktop-native interactive surface:
/// - Mouse pointer cursor + smooth 140ms hover elevation/glow
/// - Subtle press compression (no nauseating card 3D warping)
/// - Respects reduced motion cleanly
class FlexibleFeedbackSurface extends StatefulWidget {
  const FlexibleFeedbackSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius = 14,
    this.pressScale = 0.985,
    this.enableTilt = false,
    this.enableCondensedLight = true,
    this.glowColor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double borderRadius;
  final double pressScale;
  final bool enableTilt;
  final bool enableCondensedLight;
  final Color? glowColor;

  @override
  State<FlexibleFeedbackSurface> createState() =>
      _FlexibleFeedbackSurfaceState();
}

class _FlexibleFeedbackSurfaceState extends State<FlexibleFeedbackSurface> {
  bool _hovered = false;
  bool _pressed = false;

  bool get _interactive => widget.onTap != null || widget.onLongPress != null;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final reduced = AppSettings.instance.reducedMotion;
    final dur = reduced ? Duration.zero : LivingFlowTokens.fastDuration;
    final glow = widget.glowColor ?? tokens.primaryAccent;

    final scale = (!_interactive || reduced)
        ? 1.0
        : _pressed
            ? widget.pressScale
            : 1.0;

    return MouseRegion(
      cursor:
          _interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: _interactive ? (_) => setState(() => _hovered = true) : null,
      onExit: _interactive
          ? (_) => setState(() {
                _hovered = false;
                _pressed = false;
              })
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _interactive
            ? (_) {
                setState(() => _pressed = true);
                if (AppSettings.instance.hapticsEnabled) {
                  HapticFeedback.selectionClick();
                }
              }
            : null,
        onTapUp: _interactive ? (_) => setState(() => _pressed = false) : null,
        onTapCancel:
            _interactive ? () => setState(() => _pressed = false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: scale,
          duration: dur,
          curve: LivingFlowTokens.flowCurve,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            child: Stack(
              children: [
                widget.child,
                if (_interactive && widget.enableCondensedLight)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedContainer(
                        duration: dur,
                        curve: LivingFlowTokens.flowCurve,
                        decoration: BoxDecoration(
                          borderRadius:
                              BorderRadius.circular(widget.borderRadius),
                          color: _pressed
                              ? glow.withValues(alpha: 0.09)
                              : _hovered
                                  ? glow.withValues(alpha: 0.045)
                                  : Colors.transparent,
                          border: Border.all(
                            color: _hovered || _pressed
                                ? glow.withValues(alpha: _pressed ? 0.55 : 0.34)
                                : Colors.transparent,
                            width: 1.1,
                          ),
                        ),
                      ),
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
