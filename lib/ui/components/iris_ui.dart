import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../services/app_settings.dart';
import '../theme/living_flow_theme.dart';

bool _isDesktopStudioPlatform(BuildContext context) {
  if (kIsWeb) return false;
  final platform = Theme.of(context).platform;
  return platform == TargetPlatform.windows ||
      platform == TargetPlatform.linux ||
      platform == TargetPlatform.macOS;
}

enum IrisTone { neutral, accent, aqua, success, warning, danger }

enum IrisSurfaceVariant { elevated, sunken, spotlight, accent, glass }

enum IrisPillSize { compact, standard, badge }

enum IrisButtonVariant { primary, secondary, aqua, ghost, danger }

enum IrisButtonSize { sm, md, lg }

class IrisToneStyle {
  const IrisToneStyle({
    required this.fg,
    required this.bg,
    required this.border,
    required this.dot,
  });

  final Color fg;
  final Color bg;
  final Color border;
  final Color dot;

  static IrisToneStyle resolve(LivingFlowTokens tokens, IrisTone tone) {
    final dark = tokens.isDark;
    return switch (tone) {
      IrisTone.neutral => IrisToneStyle(
          fg: tokens.inkSecondary,
          bg: dark ? const Color(0xFF1A1F2B) : const Color(0xFFEEF1F6),
          border: tokens.acrylicBorder,
          dot: tokens.inkMuted,
        ),
      IrisTone.accent => IrisToneStyle(
          fg: dark ? const Color(0xFF93B4FF) : const Color(0xFF0A59F7),
          bg: tokens.primaryAccent.withValues(alpha: dark ? 0.14 : 0.08),
          border: tokens.primaryAccent.withValues(alpha: dark ? 0.30 : 0.20),
          dot: tokens.primaryAccent,
        ),
      IrisTone.aqua => IrisToneStyle(
          fg: dark ? const Color(0xFF7DD3FC) : const Color(0xFF0284C7),
          bg: tokens.secondaryAqua.withValues(alpha: dark ? 0.14 : 0.08),
          border: tokens.secondaryAqua.withValues(alpha: dark ? 0.30 : 0.20),
          dot: tokens.secondaryAqua,
        ),
      IrisTone.success => IrisToneStyle(
          fg: dark ? const Color(0xFF6EE7B7) : const Color(0xFF059669),
          bg: tokens.success.withValues(alpha: dark ? 0.14 : 0.08),
          border: tokens.success.withValues(alpha: dark ? 0.30 : 0.20),
          dot: tokens.success,
        ),
      IrisTone.warning => IrisToneStyle(
          fg: dark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
          bg: tokens.warning.withValues(alpha: dark ? 0.14 : 0.08),
          border: tokens.warning.withValues(alpha: dark ? 0.30 : 0.22),
          dot: tokens.warning,
        ),
      IrisTone.danger => IrisToneStyle(
          fg: dark ? const Color(0xFFFCA5A5) : const Color(0xFFDC2626),
          bg: tokens.danger.withValues(alpha: dark ? 0.14 : 0.08),
          border: tokens.danger.withValues(alpha: dark ? 0.30 : 0.22),
          dot: tokens.danger,
        ),
    };
  }
}

/// Bespoke vector IRIS optical aperture brand emblem matching app_icon.ico / launcher.
class IrisBrandMark extends StatelessWidget {
  const IrisBrandMark({
    super.key,
    this.size = 36,
    this.radius,
  });

  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final br = radius ?? (size * 0.28);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF151E34), Color(0xFF0B1120)],
        ),
        borderRadius: BorderRadius.circular(br),
        border: Border.all(
          color: tokens.isDark
              ? const Color(0xFF2D3C5E)
              : const Color(0xFF1E293B),
        ),
        boxShadow: [
          BoxShadow(
            color: tokens.primaryAccent.withValues(alpha: 0.20),
            blurRadius: size * 0.32,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _IrisAperturePainter(),
      ),
    );
  }
}

class _IrisAperturePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide * 0.34;

    final haloPaint = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0x5538BDF8), Color(0x000A59F7)],
      ).createShader(Rect.fromCircle(center: c, radius: r * 1.35));
    canvas.drawCircle(c, r * 1.25, haloPaint);

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * 0.085
      ..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(
        colors: [
          Color(0xFF38BDF8),
          Color(0xFF2563EB),
          Color(0xFF60A5FA),
          Color(0xFF38BDF8),
        ],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r * 0.86, ringPaint);

    final corePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF7DD3FC), Color(0xFF0A59F7)],
      ).createShader(Rect.fromCircle(center: c, radius: r * 0.42));
    canvas.drawCircle(c, r * 0.38, corePaint);

    final glintPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(
      c + Offset(-r * 0.14, -r * 0.15),
      size.shortestSide * 0.045,
      glintPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _IrisAperturePainter oldDelegate) => false;
}

class IrisDivider extends StatelessWidget {
  const IrisDivider({super.key, this.indent = 0});

  final double indent;

  @override
  Widget build(BuildContext context) {
    if (_isDesktopStudioPlatform(context)) {
      final tokens = LivingFlowTokens.of(context);
      return Padding(
        padding: EdgeInsets.only(left: indent),
        child: Container(height: 1, color: tokens.acrylicBorder),
      );
    }
    return GlassDivider(indent: indent);
  }
}

/// IRIS studio surface combining Obsidian/Porcelain card geometry with
/// Liquid Glass (`GlassQuality.premium`) chrome when used as focal panels on mobile
/// and crisp tonal ColorOS cards on Windows Skia.
class IrisSurface extends StatefulWidget {
  const IrisSurface({
    super.key,
    required this.child,
    this.variant = IrisSurfaceVariant.elevated,
    this.padding = const EdgeInsets.all(16),
    this.radius,
    this.borderColor,
    this.backgroundColor,
    this.onTap,
  });

  final Widget child;
  final IrisSurfaceVariant variant;
  final EdgeInsetsGeometry padding;
  final double? radius;
  final Color? borderColor;
  final Color? backgroundColor;
  final VoidCallback? onTap;

  @override
  State<IrisSurface> createState() => _IrisSurfaceState();
}

class _IrisSurfaceState extends State<IrisSurface> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final reduced = AppSettings.instance.reducedMotion;
    final interactive = widget.onTap != null;
    final isWindows = _isDesktopStudioPlatform(context);
    final effectiveRadius = widget.radius ??
        (widget.variant == IrisSurfaceVariant.sunken
            ? LivingFlowTokens.radiusMd
            : LivingFlowTokens.radiusLg);

    if (!isWindows && widget.variant == IrisSurfaceVariant.glass && !interactive) {
      return GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.premium,
        padding: widget.padding,
        shape: LiquidRoundedSuperellipse(borderRadius: effectiveRadius),
        color: widget.backgroundColor,
        child: Material(type: MaterialType.transparency, child: widget.child),
      );
    }

    final Color bg = widget.backgroundColor ??
        switch (widget.variant) {
          IrisSurfaceVariant.elevated => _hovered && interactive
              ? tokens.hoverSurface
              : tokens.acrylicSurface,
          IrisSurfaceVariant.sunken => tokens.surfaceSunken,
          IrisSurfaceVariant.spotlight => tokens.acrylicSurface,
          IrisSurfaceVariant.glass => tokens.acrylicSurface,
          IrisSurfaceVariant.accent =>
            tokens.primaryAccent.withValues(alpha: tokens.isDark ? 0.11 : 0.06),
        };

    final Color border = widget.borderColor ??
        (_hovered && interactive
            ? tokens.hoverBorder
            : widget.variant == IrisSurfaceVariant.accent
                ? tokens.primaryAccent
                    .withValues(alpha: tokens.isDark ? 0.30 : 0.20)
                : tokens.acrylicBorder);

    final Gradient? gradient =
        (widget.variant == IrisSurfaceVariant.spotlight)
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tokens.heroStart,
                  tokens.heroMid,
                  tokens.heroEnd,
                ],
              )
            : null;

    final showCardShadow = widget.variant == IrisSurfaceVariant.elevated ||
        widget.variant == IrisSurfaceVariant.spotlight;

    Widget content = AnimatedContainer(
      duration: reduced ? Duration.zero : LivingFlowTokens.fastDuration,
      curve: LivingFlowTokens.flowCurve,
      transform: _pressed && !reduced
          ? (Matrix4.identity()..scaleByDouble(0.994, 0.994, 1.0, 1.0))
          : Matrix4.identity(),
      transformAlignment: Alignment.center,
      padding: widget.padding,
      decoration: BoxDecoration(
        color: gradient == null ? bg : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(effectiveRadius),
        border: Border.all(color: border),
        boxShadow: showCardShadow
            ? [
                if (!tokens.isDark)
                  const BoxShadow(
                    color: Color(0x0B0F172A),
                    blurRadius: 22,
                    offset: Offset(0, 6),
                  ),
                if (tokens.isDark && !isWindows)
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.30),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
              ]
            : null,
      ),
      child: Material(type: MaterialType.transparency, child: widget.child),
    );

    if (!interactive) return content;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: content,
      ),
    );
  }
}

/// Interactive pill built with Liquid Glass (`GlassQuality.premium` + `GlassToggle.button`)
/// when clickable, or high-speed semantic status pill inside lists.
class IrisPill extends StatelessWidget {
  const IrisPill({
    super.key,
    required this.label,
    this.tone = IrisTone.neutral,
    this.size = IrisPillSize.standard,
    this.icon,
    this.dot = false,
    this.trailing,
    this.onTap,
  });

  final String label;
  final IrisTone tone;
  final IrisPillSize size;
  final IconData? icon;
  final bool dot;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final style = IrisToneStyle.resolve(tokens, tone);

    final (double vPad, double hPad, double fontSize, double iconSize, double glassH) =
        switch (size) {
      IrisPillSize.compact => (4.0, 10.0, 12.0, 13.0, 28.0),
      IrisPillSize.standard => (6.0, 12.0, 12.5, 14.0, 32.0),
      IrisPillSize.badge => (8.0, 14.0, 13.0, 15.0, 36.0),
    };

    final inner = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot) ...[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: style.dot,
            ),
          ),
          const SizedBox(width: 6),
        ],
        if (icon != null) ...[
          Icon(icon, size: iconSize, color: style.fg),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              height: 1.15,
              letterSpacing: -0.05,
              color: style.fg,
            ),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 5),
          trailing!,
        ],
      ],
    );

    if (onTap != null && !_isDesktopStudioPlatform(context)) {
      return GlassButton.custom(
        onTap: onTap!,
        useOwnLayer: true,
        quality: GlassQuality.premium,
        height: glassH,
        shape: const LiquidRoundedSuperellipse(borderRadius: 999),
        style: tone == IrisTone.neutral
            ? GlassButtonStyle.filled
            : GlassButtonStyle.prominent,
        tintColor: tone == IrisTone.neutral
            ? null
            : style.dot.withValues(alpha: tokens.isDark ? 0.24 : 0.14),
        glowColor: style.dot.withValues(alpha: 0.55),
        glowRadius: 1.25,
        stretch: 0.18,
        interactionScale: 1.04,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: inner,
        ),
      );
    }

    final pill = Container(
      padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(LivingFlowTokens.radiusPill),
        border: Border.all(color: style.border),
      ),
      child: inner,
    );

    if (onTap == null) return pill;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: pill,
      ),
    );
  }
}

/// Physical keycap badge for shortcuts (`Ctrl`, `Wiggle`, `Shift`, `Drag`).
class IrisKbd extends StatelessWidget {
  const IrisKbd(this.label, {super.key, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: accent
            ? tokens.primaryAccent.withValues(alpha: tokens.isDark ? 0.16 : 0.10)
            : tokens.surfaceSunken,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: accent
              ? tokens.primaryAccent.withValues(alpha: 0.34)
              : tokens.acrylicBorder,
        ),
        boxShadow: [
          BoxShadow(
            color: tokens.isDark
                ? Colors.black.withValues(alpha: 0.4)
                : tokens.acrylicBorder,
            offset: const Offset(0, 1),
            blurRadius: 0,
          ),
        ],
      ),
      child: Text(
        label,
        style: tokens.monoStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: accent
              ? (tokens.isDark
                  ? const Color(0xFF93B4FF)
                  : tokens.primaryAccent)
              : tokens.inkPrimary,
        ),
      ),
    );
  }
}

class IrisKbdCombo extends StatelessWidget {
  const IrisKbdCombo({super.key, required this.keys, this.accentFirst = false});

  final List<String> keys;
  final bool accentFirst;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < keys.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(
                '+',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: tokens.inkMuted,
                ),
              ),
            ),
          IrisKbd(keys[i], accent: accentFirst && i == 0),
        ],
      ],
    );
  }
}

class IrisSegmentItem<T> {
  const IrisSegmentItem({
    required this.value,
    required this.label,
    this.icon,
    this.count,
  });

  final T value;
  final String label;
  final IconData? icon;
  final int? count;
}

/// Segmented control powered by `GlassSegmentedControl` (`GlassQuality.premium` +
/// jelly indicator lens physics). Uses `.scrollable()` for long/compact option lists
/// and equal-width mode for 2–4 segments so narrow viewports never overflow.
class IrisSegmentControl<T> extends StatelessWidget {
  const IrisSegmentControl({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
    this.compact = false,
  });

  final List<IrisSegmentItem<T>> items;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    if (items.isEmpty) return const SizedBox.shrink();

    final idx = items.indexWhere((e) => e.value == selected);
    final safeIdx = idx < 0 ? 0 : idx;

    final segments = items
        .map(
          (item) => GlassSegment(
            label: item.count != null
                ? '${item.label} (${item.count})'
                : item.label,
            icon: item.icon != null ? Icon(item.icon, size: compact ? 13 : 15) : null,
          ),
        )
        .toList(growable: false);

    final useScrollable = compact || items.length > 3 || items.length == 1;

    final selectedStyle = TextStyle(
      fontSize: compact ? 12.5 : 13,
      fontWeight: FontWeight.w600,
      color: tokens.inkPrimary,
    );
    final unselectedStyle = TextStyle(
      fontSize: compact ? 12.5 : 13,
      fontWeight: FontWeight.w500,
      color: tokens.inkSecondary,
    );

    if (_isDesktopStudioPlatform(context)) {
      final ctrlH = compact ? 36.0 : 40.0;
      return Container(
        height: ctrlH,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: tokens.surfaceSunken,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: tokens.acrylicBorder),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(items.length, (i) {
              final item = items[i];
              final isSelected = i == safeIdx;
              final labelText = item.count != null
                  ? '${item.label} (${item.count})'
                  : item.label;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(item.value),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: AnimatedContainer(
                    duration: AppSettings.instance.reducedMotion
                        ? Duration.zero
                        : LivingFlowTokens.fastDuration,
                    curve: LivingFlowTokens.flowCurve,
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 12 : 16,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? tokens.acrylicSurface
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: isSelected
                          ? Border.all(color: tokens.acrylicBorder)
                          : null,
                      boxShadow: isSelected && !tokens.isDark
                          ? const [
                              BoxShadow(
                                color: Color(0x0A0F141E),
                                blurRadius: 4,
                                offset: Offset(0, 1),
                              ),
                            ]
                          : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (item.icon != null) ...[
                          Icon(
                            item.icon,
                            size: compact ? 14 : 15,
                            color: isSelected
                                ? tokens.primaryAccent
                                : tokens.inkSecondary,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          labelText,
                          style: isSelected ? selectedStyle : unselectedStyle,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      );
    }

    if (useScrollable) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final control = GlassSegmentedControl.scrollable(
            segments: segments,
            selectedIndex: safeIdx,
            onSegmentSelected: (i) => onChanged(items[i].value),
            height: compact ? 38 : 42,
            useOwnLayer: true,
            quality: GlassQuality.premium,
            iconSize: compact ? 14 : 15,
            labelPadding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16),
            selectedTextStyle: selectedStyle,
            unselectedTextStyle: unselectedStyle,
            selectedIconColor: tokens.primaryAccent,
            unselectedIconColor: tokens.inkSecondary,
            backgroundColor: tokens.surfaceSunken.withValues(alpha: 0.72),
            indicatorColor: tokens.surfaceActive.withValues(alpha: 0.92),
          );
          if (constraints.hasBoundedWidth) {
            return SizedBox(width: constraints.maxWidth, child: control);
          }
          return ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact ? 280 : 360),
            child: control,
          );
        },
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final control = GlassSegmentedControl(
          segments: segments,
          selectedIndex: safeIdx,
          onSegmentSelected: (i) => onChanged(items[i].value),
          height: compact ? 38 : 42,
          useOwnLayer: true,
          quality: GlassQuality.premium,
          selectedTextStyle: selectedStyle,
          unselectedTextStyle: unselectedStyle,
          backgroundColor: tokens.surfaceSunken.withValues(alpha: 0.72),
          indicatorColor: tokens.surfaceActive.withValues(alpha: 0.92),
        );
        if (constraints.hasBoundedWidth) {
          return control;
        }
        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 280 : 360),
          child: control,
        );
      },
    );
  }
}

/// Custom liquid-glass toggle switch (`GlassSwitch` at `GlassQuality.premium`).
class IrisSwitch extends StatelessWidget {
  const IrisSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    if (_isDesktopStudioPlatform(context)) {
      final enabled = onChanged != null;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Opacity(
            opacity: enabled ? 1.0 : 0.45,
            child: AnimatedContainer(
              duration: AppSettings.instance.reducedMotion
                  ? Duration.zero
                  : LivingFlowTokens.fastDuration,
              curve: LivingFlowTokens.flowCurve,
              width: 40,
              height: 22,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: value
                    ? tokens.primaryAccent
                    : (tokens.isDark
                        ? const Color(0xFF2D3340)
                        : const Color(0xFFD2D6DF)),
                borderRadius: BorderRadius.circular(999),
              ),
              child: AnimatedAlign(
                duration: AppSettings.instance.reducedMotion
                    ? Duration.zero
                    : LivingFlowTokens.fastDuration,
                curve: LivingFlowTokens.flowCurve,
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return GlassSwitch(
      value: value,
      onChanged: onChanged,
      width: 52,
      height: 28,
      useOwnLayer: true,
      quality: GlassQuality.premium,
      activeColor: tokens.primaryAccent,
      inactiveColor: tokens.surfaceActive.withValues(alpha: 0.9),
      enableHaptics: AppSettings.instance.hapticsEnabled,
    );
  }
}

/// Clean settings row designed for grouped sections (`IrisSurface`).
class IrisSettingRow extends StatelessWidget {
  const IrisSettingRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconTone = IrisTone.neutral,
    this.trailing,
    this.switchValue,
    this.onSwitchChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final IrisTone iconTone;
  final Widget? trailing;
  final bool? switchValue;
  final ValueChanged<bool>? onSwitchChanged;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final style = IrisToneStyle.resolve(tokens, iconTone);

    final control = trailing ??
        (switchValue != null && onSwitchChanged != null
            ? IrisSwitch(value: switchValue!, onChanged: onSwitchChanged!)
            : const SizedBox.shrink());

    final row = Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconTone == IrisTone.neutral
                    ? (tokens.isDark
                        ? tokens.hoverSurface
                        : tokens.surfaceSunken)
                    : style.bg,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                icon,
                size: 19,
                color: iconTone == IrisTone.neutral
                    ? tokens.inkSecondary
                    : style.fg,
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkPrimary,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.44,
                      color: tokens.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          control,
        ],
      ),
    );

    if (switchValue != null && onSwitchChanged != null && trailing == null) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onSwitchChanged!(!switchValue!),
          child: row,
        ),
      );
    }
    return row;
  }
}

/// Liquid Glass button (`GlassButton.custom` with `GlassQuality.premium`,
/// specular rim glow, and spring stretch physics).
class IrisButton extends StatelessWidget {
  const IrisButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = IrisButtonVariant.primary,
    this.size = IrisButtonSize.md,
    this.loading = false,
    this.expanded = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final IrisButtonVariant variant;
  final IrisButtonSize size;
  final bool loading;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final enabled = onPressed != null && !loading;

    final (double height, double hPad, double fontSize, double iconSize) =
        switch (size) {
      IrisButtonSize.sm => (36.0, 14.0, 12.5, 14.5),
      IrisButtonSize.md => (42.0, 18.0, 13.5, 16.0),
      IrisButtonSize.lg => (48.0, 22.0, 14.5, 17.5),
    };

    final (GlassButtonStyle glassStyle, Color? tint, Color glow, Color fg) =
        switch (variant) {
      IrisButtonVariant.primary => (
          GlassButtonStyle.prominent,
          tokens.primaryAccent,
          tokens.primaryAccent,
          Colors.white,
        ),
      IrisButtonVariant.secondary => (
          GlassButtonStyle.filled,
          tokens.isDark ? tokens.acrylicElevated : null,
          tokens.primaryAccent.withValues(alpha: 0.45),
          tokens.inkPrimary,
        ),
      IrisButtonVariant.aqua => (
          GlassButtonStyle.prominent,
          tokens.secondaryAqua
              .withValues(alpha: tokens.isDark ? 0.24 : 0.16),
          tokens.secondaryAqua,
          tokens.isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0284C7),
        ),
      IrisButtonVariant.ghost => (
          GlassButtonStyle.transparent,
          null,
          tokens.primaryAccent.withValues(alpha: 0.35),
          tokens.inkSecondary,
        ),
      IrisButtonVariant.danger => (
          GlassButtonStyle.prominent,
          tokens.danger.withValues(alpha: tokens.isDark ? 0.24 : 0.16),
          tokens.danger,
          tokens.isDark ? const Color(0xFFFCA5A5) : const Color(0xFFDC2626),
        ),
    };

    final inner = Padding(
      padding: EdgeInsets.symmetric(horizontal: hPad),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (loading) ...[
            SizedBox(
              width: iconSize - 1,
              height: iconSize - 1,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: fg,
              ),
            ),
            const SizedBox(width: 8),
          ] else if (icon != null) ...[
            Icon(icon, size: iconSize, color: fg),
            const SizedBox(width: 7),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );

    if (_isDesktopStudioPlatform(context)) {
      final (Color winBg, Color winBorder, Color winFg) = switch (variant) {
        IrisButtonVariant.primary => (
            tokens.primaryAccent,
            tokens.primaryAccent,
            Colors.white,
          ),
        IrisButtonVariant.secondary => (
            tokens.surfaceSunken,
            tokens.acrylicBorder,
            tokens.inkPrimary,
          ),
        IrisButtonVariant.aqua => (
            tokens.secondaryAqua.withValues(alpha: tokens.isDark ? 0.16 : 0.09),
            tokens.secondaryAqua.withValues(alpha: tokens.isDark ? 0.34 : 0.22),
            fg,
          ),
        IrisButtonVariant.ghost => (
            Colors.transparent,
            Colors.transparent,
            tokens.inkSecondary,
          ),
        IrisButtonVariant.danger => (
            tokens.danger.withValues(alpha: tokens.isDark ? 0.16 : 0.09),
            tokens.danger.withValues(alpha: tokens.isDark ? 0.34 : 0.22),
            fg,
          ),
      };

      final winBtn = Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Material(
          color: winBg,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: enabled ? onPressed : null,
            child: Container(
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: winBorder),
              ),
              alignment: Alignment.center,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: hPad),
                child: Row(
                  mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (loading) ...[
                      SizedBox(
                        width: iconSize - 1,
                        height: iconSize - 1,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: winFg,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ] else if (icon != null) ...[
                      Icon(icon, size: iconSize, color: winFg),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: fontSize,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.1,
                          color: winFg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return expanded ? SizedBox(width: double.infinity, child: winBtn) : winBtn;
    }

    final button = GlassButton.custom(
      onTap: enabled ? onPressed! : () {},
      enabled: enabled,
      useOwnLayer: true,
      quality: GlassQuality.premium,
      height: height,
      shape: const LiquidRoundedSuperellipse(borderRadius: 11),
      style: glassStyle,
      tintColor: tint,
      glowColor: glow.withValues(alpha: 0.65),
      glowRadius: 1.4,
      stretch: AppSettings.instance.reducedMotion ? 0.0 : 0.2,
      interactionScale: AppSettings.instance.reducedMotion ? 1.0 : 1.03,
      child: inner,
    );

    return expanded ? SizedBox(width: double.infinity, child: button) : button;
  }
}

class IrisSectionHeader extends StatelessWidget {
  const IrisSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                  color: tokens.inkMuted,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: 13,
                    color: tokens.inkSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class IrisStatTile extends StatelessWidget {
  const IrisStatTile({
    super.key,
    required this.label,
    required this.value,
    this.caption,
    this.tone = IrisTone.neutral,
    this.icon,
  });

  final String label;
  final String value;
  final String? caption;
  final IrisTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final style = IrisToneStyle.resolve(tokens, tone);

    return IrisSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkMuted,
                  ),
                ),
              ),
              if (icon != null)
                Icon(
                  icon,
                  size: 16,
                  color: tone == IrisTone.neutral
                      ? tokens.inkMuted
                      : style.fg.withValues(alpha: 0.9),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              height: 1.08,
              letterSpacing: -0.7,
              color: tokens.inkPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 4),
            Text(
              caption!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: tokens.inkSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class IrisActionCard extends StatelessWidget {
  const IrisActionCard({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    required this.onTap,
    this.tone = IrisTone.accent,
    this.keys,
    this.badge,
    this.busy = false,
  });

  final String title;
  final String description;
  final IconData icon;
  final VoidCallback? onTap;
  final IrisTone tone;
  final List<String>? keys;
  final String? badge;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final style = IrisToneStyle.resolve(tokens, tone);

    return IrisSurface(
      onTap: busy ? null : onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: tone == IrisTone.neutral
                      ? (tokens.isDark
                          ? tokens.hoverSurface
                          : tokens.surfaceSunken)
                      : style.bg,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: busy
                    ? Padding(
                        padding: const EdgeInsets.all(10),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: style.fg,
                        ),
                      )
                    : Icon(
                        icon,
                        size: 19,
                        color: tone == IrisTone.neutral
                            ? tokens.inkPrimary
                            : style.fg,
                      ),
              ),
              if (keys != null && keys!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: IrisKbdCombo(
                        keys: keys!,
                        accentFirst: tone != IrisTone.neutral,
                      ),
                    ),
                  ),
                ),
              ] else if (badge != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: IrisPill(
                        label: badge!,
                        tone: tone == IrisTone.neutral
                            ? IrisTone.neutral
                            : tone,
                        size: IrisPillSize.compact,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkPrimary,
                  ),
                ),
              ),
              Icon(
                Icons.arrow_outward_rounded,
                size: 15,
                color: tokens.inkMuted,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            description,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.42,
              color: tokens.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
