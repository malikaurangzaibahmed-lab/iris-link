import 'dart:io';

import 'package:flutter/material.dart';
import '../../services/app_settings.dart';
import '../theme/living_flow_theme.dart';

enum LinkOrbMode { idle, hosting, linked }

/// Crisp, zero-lag animated link topology indicator for Pairing & Diagnostics.
class MetaballLinkOrb extends StatefulWidget {
  const MetaballLinkOrb({
    super.key,
    required this.mode,
    this.height = 120,
  });

  final LinkOrbMode mode;
  final double height;

  @override
  State<MetaballLinkOrb> createState() => _MetaballLinkOrbState();
}

class _MetaballLinkOrbState extends State<MetaballLinkOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _syncAnimation();
  }

  void _syncAnimation() {
    final isTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (isTest ||
        AppSettings.instance.reducedMotion ||
        widget.mode == LinkOrbMode.idle) {
      _pulseController.stop();
      _pulseController.value = 0.35;
    } else {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat();
      }
    }
  }

  @override
  void didUpdateWidget(covariant MetaballLinkOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      _syncAnimation();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final accent = widget.mode == LinkOrbMode.linked
        ? tokens.success
        : widget.mode == LinkOrbMode.hosting
            ? tokens.primaryAccent
            : tokens.inkMuted;

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, _) {
          final t = _pulseController.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (widget.mode != LinkOrbMode.idle) ...[
                _Ring(
                  size: 62 + t * 50,
                  color: accent.withValues(alpha: (1.0 - t) * 0.25),
                ),
                _Ring(
                  size: 62 + ((t + 0.5) % 1.0) * 50,
                  color:
                      accent.withValues(alpha: (1.0 - ((t + 0.5) % 1.0)) * 0.18),
                ),
              ],
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _DeviceNode(
                    icon: Icons.laptop_windows_rounded,
                    color: accent,
                    filled: widget.mode != LinkOrbMode.idle,
                  ),
                  AnimatedContainer(
                    duration: LivingFlowTokens.mediumDuration,
                    width: widget.mode == LinkOrbMode.linked ? 40 : 54,
                    height: 2,
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      gradient: LinearGradient(
                        colors: [
                          accent.withValues(
                            alpha: widget.mode == LinkOrbMode.idle ? 0.22 : 0.9,
                          ),
                          tokens.secondaryAqua.withValues(
                            alpha: widget.mode == LinkOrbMode.linked ? 0.9 : 0.28,
                          ),
                        ],
                      ),
                    ),
                  ),
                  _DeviceNode(
                    icon: Icons.phone_android_rounded,
                    color: widget.mode == LinkOrbMode.linked
                        ? tokens.success
                        : tokens.inkMuted,
                    filled: widget.mode == LinkOrbMode.linked,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 1.25),
      ),
    );
  }
}

class _DeviceNode extends StatelessWidget {
  const _DeviceNode({
    required this.icon,
    required this.color,
    required this.filled,
  });

  final IconData icon;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: filled
            ? color.withValues(alpha: tokens.isDark ? 0.14 : 0.09)
            : tokens.surfaceSunken,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: filled
              ? color.withValues(alpha: 0.48)
              : tokens.acrylicBorder,
        ),
      ),
      child: Icon(icon, color: filled ? color : tokens.inkMuted, size: 21),
    );
  }
}
