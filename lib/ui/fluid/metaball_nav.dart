import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../services/app_settings.dart';
import '../../services/device_link.dart';
import '../../services/wake_gesture_service.dart';
import '../components/iris_ui.dart';
import '../theme/living_flow_theme.dart';

class FluidNavItem {
  const FluidNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.badgeCount = 0,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int badgeCount;
}

/// ColorOS 17 Minimal Windows desktop navigation rail (expanded 220px or compact 68px).
/// Lightweight pure-Flutter rendering with zero shader dependencies.
class DesktopSidebarNav extends StatelessWidget {
  const DesktopSidebarNav({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    required this.compact,
    required this.onToggleTheme,
    required this.onTriggerWiggleOverlay,
    this.onHideToTray,
    required this.onQuitApp,
    this.onOpenGuide,
  });

  final List<FluidNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool compact;
  final VoidCallback onToggleTheme;
  final VoidCallback onTriggerWiggleOverlay;
  final VoidCallback? onHideToTray;
  final VoidCallback onQuitApp;
  final VoidCallback? onOpenGuide;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final settings = AppSettings.instance;
    final link = DeviceLink.instance;
    final wakeRunning = WindowsWakeMonitor.instance.isRunning;

    return AnimatedContainer(
      duration: settings.reducedMotion
          ? Duration.zero
          : LivingFlowTokens.mediumDuration,
      curve: LivingFlowTokens.flowCurve,
      width: compact ? 76 : 236,
      decoration: BoxDecoration(
        color: tokens.sidebarSurface,
        border: Border(
          right: BorderSide(color: tokens.acrylicBorder, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment:
            compact ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
        children: [
          // Brand Header
          Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 12 : 18,
              20,
              compact ? 12 : 16,
              18,
            ),
            child: Row(
              mainAxisAlignment:
                  compact ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                const IrisBrandMark(size: 36, radius: 11),
                if (!compact) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'IRIS LINK',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: tokens.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'ColorOS Studio',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: tokens.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const IrisDivider(),
          const SizedBox(height: 10),

          // Navigation items
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, i) {
                final item = items[i];
                final active = i == selectedIndex;
                return _ColorOsNavTile(
                  item: item,
                  active: active,
                  compact: compact,
                  onTap: () => onSelected(i),
                );
              },
            ),
          ),

          // Minimal Connection & Trigger Summary
          if (!compact)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: tokens.surfaceSunken,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: tokens.acrylicBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: link.isLinked
                                ? tokens.success
                                : link.isHosting
                                    ? tokens.primaryAccent
                                    : tokens.inkMuted,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            link.isLinked
                                ? (link.host.connectedCompanionName ?? 'Linked')
                                : link.isHosting
                                    ? 'LAN Ready'
                                    : 'Offline',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.inkPrimary,
                            ),
                          ),
                        ),
                        if (link.isHosting)
                          Text(
                            ':${link.host.port}',
                            style: tokens.monoStyle(
                              fontSize: 11.5,
                              color: tokens.inkMuted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            Theme.of(context).platform == TargetPlatform.windows
                                ? (settings.wakeGestureEnabled
                                    ? (settings.requireCtrlForWiggle
                                        ? 'Ctrl + Wiggle'
                                        : 'Wiggle')
                                    : 'Trigger off')
                                : 'Linux Studio',
                            style: TextStyle(
                              fontSize: 12,
                              color: wakeRunning ||
                                      Theme.of(context).platform !=
                                          TargetPlatform.windows
                                  ? tokens.inkSecondary
                                  : tokens.inkMuted,
                            ),
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: onTriggerWiggleOverlay,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              Theme.of(context).platform ==
                                      TargetPlatform.windows
                                  ? 'Glow'
                                  : 'Crop',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: tokens.primaryAccent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          const IrisDivider(),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 12,
              vertical: 10,
            ),
            child: Wrap(
              alignment:
                  compact ? WrapAlignment.center : WrapAlignment.spaceBetween,
              spacing: 2,
              runSpacing: 4,
              children: [
                if (onOpenGuide != null)
                  _RailIconAction(
                    tooltip: 'Setup & Interactive Guide',
                    icon: Icons.help_outline_rounded,
                    onTap: onOpenGuide!,
                  ),
                _RailIconAction(
                  tooltip: tokens.isDark ? 'Light theme' : 'Dark theme',
                  icon: tokens.isDark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                  onTap: onToggleTheme,
                ),
                if (onHideToTray != null)
                  _RailIconAction(
                    tooltip: 'Minimize to tray',
                    icon: Icons.vertical_align_bottom_rounded,
                    onTap: onHideToTray!,
                  ),
                _RailIconAction(
                  tooltip: 'Quit IRIS Link',
                  icon: Icons.power_settings_new_rounded,
                  dangerHover: true,
                  onTap: onQuitApp,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RailIconAction extends StatefulWidget {
  const _RailIconAction({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.dangerHover = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool dangerHover;

  @override
  State<_RailIconAction> createState() => _RailIconActionState();
}

class _RailIconActionState extends State<_RailIconAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: LivingFlowTokens.fastDuration,
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: _hovered ? tokens.hoverSurface : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              widget.icon,
              size: 16.5,
              color: _hovered
                  ? (widget.dangerHover ? tokens.danger : tokens.inkPrimary)
                  : tokens.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorOsNavTile extends StatefulWidget {
  const _ColorOsNavTile({
    required this.item,
    required this.active,
    required this.compact,
    required this.onTap,
  });

  final FluidNavItem item;
  final bool active;
  final bool compact;
  final VoidCallback onTap;

  @override
  State<_ColorOsNavTile> createState() => _ColorOsNavTileState();
}

class _ColorOsNavTileState extends State<_ColorOsNavTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final reduced = AppSettings.instance.reducedMotion;
    final dur = reduced ? Duration.zero : LivingFlowTokens.fastDuration;

    final bg = widget.active
        ? tokens.surfaceActive
        : _hovered
            ? tokens.hoverSurface
            : Colors.transparent;
    final iconColor =
        widget.active ? tokens.primaryAccent : tokens.inkSecondary;
    final labelColor = widget.active ? tokens.inkPrimary : tokens.inkSecondary;

    final tile = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: dur,
          curve: LivingFlowTokens.flowCurve,
          height: 44,
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 0 : 14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisAlignment: widget.compact
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              if (!widget.compact) ...[
                AnimatedContainer(
                  duration: dur,
                  width: 3,
                  height: widget.active ? 18 : 0,
                  margin: const EdgeInsets.only(right: 9),
                  decoration: BoxDecoration(
                    color: widget.active
                        ? tokens.primaryAccent
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ],
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    widget.active ? widget.item.activeIcon : widget.item.icon,
                    size: 19,
                    color: iconColor,
                  ),
                  if (widget.compact && widget.item.badgeCount > 0)
                    Positioned(
                      right: -7,
                      top: -5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.warning,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          widget.item.badgeCount > 9
                              ? '9+'
                              : '${widget.item.badgeCount}',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (!widget.compact) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight:
                          widget.active ? FontWeight.w600 : FontWeight.w500,
                      color: labelColor,
                    ),
                  ),
                ),
                if (widget.item.badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.warning.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      widget.item.badgeCount > 99
                          ? '99+'
                          : '${widget.item.badgeCount}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.warning,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );

    return widget.compact
        ? Tooltip(message: widget.item.label, child: tile)
        : tile;
  }
}

/// Liquid Glass bottom navigation dock for Android companion viewports.
/// Preserved intentionally untouched for Android.
class FluidMetaballNav extends StatelessWidget {
  const FluidMetaballNav({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<FluidNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: GlassTabBar.bottom(
            tabs: items.map((item) {
              return GlassTab(
                icon: GlassBadge(
                  count: item.badgeCount,
                  surfaceStyle: GlassSurfaceStyle.solid,
                  backgroundColor: tokens.warning,
                  textColor: Colors.white,
                  child: Icon(item.icon, size: 20),
                ),
                activeIcon: GlassBadge(
                  count: item.badgeCount,
                  surfaceStyle: GlassSurfaceStyle.solid,
                  backgroundColor: tokens.warning,
                  textColor: Colors.white,
                  child: Icon(item.activeIcon, size: 20),
                ),
                label: item.label,
                glowColor: tokens.primaryAccent,
              );
            }).toList(growable: false),
            selectedIndex: selectedIndex,
            onTabSelected: (index) {
              if (AppSettings.instance.hapticsEnabled) {
                HapticFeedback.selectionClick();
              }
              onSelected(index);
            },
            quality: GlassQuality.premium,
            backgroundQuality: GlassQuality.premium,
            barHeight: 64,
            horizontalPadding: 10,
            verticalPadding: 6,
            spacing: 4,
            iconSize: 20,
            labelFontSize: 12,
            iconLabelSpacing: 3,
            selectedIconColor: tokens.primaryAccent,
            unselectedIconColor: tokens.inkSecondary,
            selectedLabelColor: tokens.inkPrimary,
            unselectedLabelColor: tokens.inkSecondary,
            indicatorColor: tokens.primaryAccent.withValues(
              alpha: tokens.isDark ? 0.24 : 0.16,
            ),
            glowBlurRadius: 24,
            glowSpreadRadius: 4,
            glowOpacity: 0.45,
          ),
        ),
      ),
    );
  }
}
