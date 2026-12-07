import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_settings.dart';
import '../../services/collection_store.dart';
import '../../services/device_link.dart';
import '../components/iris_ui.dart';
import '../theme/living_flow_theme.dart';

/// ColorOS 17 minimal desktop command header bar for Windows viewports.
class DesktopHeaderBar extends StatelessWidget {
  const DesktopHeaderBar({
    super.key,
    required this.pageTitle,
    required this.onCaptureNow,
    this.onTriggerGlow,
    required this.onOpenPairing,
    required this.onNewSession,
    this.onOpenGuide,
  });

  final String pageTitle;
  final VoidCallback onCaptureNow;
  final VoidCallback? onTriggerGlow;
  final VoidCallback onOpenPairing;
  final VoidCallback onNewSession;
  final VoidCallback? onOpenGuide;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return AnimatedBuilder(
      animation:
          Listenable.merge([DeviceLink.instance, CollectionStore.instance]),
      builder: (context, _) {
        final link = DeviceLink.instance;
        final store = CollectionStore.instance;
        final notice = link.activeNotice;
        final session = store.activeSession;
        final sessions = store.sessions;

        final linkTone = notice?.isBusy == true
            ? IrisTone.aqua
            : link.isLinked
                ? IrisTone.success
                : link.isHosting
                    ? IrisTone.accent
                    : IrisTone.neutral;

        return LayoutBuilder(
          builder: (context, constraints) {
            final narrowHeader = constraints.maxWidth < 760;
            return Container(
              height: 58,
              padding: EdgeInsets.symmetric(horizontal: narrowHeader ? 16 : 24),
              decoration: BoxDecoration(
                color: tokens.sidebarSurface,
                border: Border(
                  bottom: BorderSide(color: tokens.acrylicBorder, width: 1),
                ),
              ),
              child: Row(
                children: [
                  Text(
                    pageTitle,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.35,
                      color: tokens.inkPrimary,
                    ),
                  ),
                  if (session != null && !narrowHeader) ...[
                    const SizedBox(width: 12),
                    PopupMenuButton<String>(
                      tooltip: 'Switch or create session',
                      color: tokens.acrylicElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: tokens.acrylicBorder),
                      ),
                      onSelected: (val) {
                        if (val == '__new__') {
                          onNewSession();
                        } else if (val == '__guide__') {
                          onOpenGuide?.call();
                        } else {
                          store.selectSession(val);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem<String>(
                          value: '__new__',
                          child: Row(
                            children: [
                              Icon(Icons.add_circle_outline_rounded, size: 17),
                              SizedBox(width: 9),
                              Text('New Session'),
                            ],
                          ),
                        ),
                        if (sessions.isNotEmpty) const PopupMenuDivider(),
                        ...sessions.take(5).map((item) {
                          final itemCount =
                              store.questionsForSession(item.id).length;
                          final isCurrent = item.id == session.id;
                          return PopupMenuItem<String>(
                            value: item.id,
                            child: Row(
                              children: [
                                Icon(
                                  isCurrent
                                      ? Icons.check_circle_rounded
                                      : Icons.folder_outlined,
                                  size: 16,
                                  color: isCurrent
                                      ? tokens.primaryAccent
                                      : tokens.inkMuted,
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Text(
                                    '${item.title} ($itemCount)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                        if (onOpenGuide != null) ...[
                          const PopupMenuDivider(),
                          const PopupMenuItem<String>(
                            value: '__guide__',
                            child: Row(
                              children: [
                                Icon(Icons.help_outline_rounded, size: 17),
                                SizedBox(width: 9),
                                Text('Setup & Interactive Guide'),
                              ],
                            ),
                          ),
                        ],
                      ],
                      child: Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: tokens.surfaceSunken,
                          borderRadius:
                              BorderRadius.circular(LivingFlowTokens.radiusPill),
                          border: Border.all(color: tokens.acrylicBorder),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 15,
                              color: tokens.inkSecondary,
                            ),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 160),
                              child: Text(
                                session.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.inkPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: tokens.inkMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (!narrowHeader && notice != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 210),
                        child: IrisPill(
                          label: '${notice.title} · ${notice.subtitle}',
                          tone: notice.isBusy ? IrisTone.aqua : IrisTone.accent,
                          dot: !notice.isBusy,
                        ),
                      ),
                    ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: narrowHeader ? 148 : 200,
                    ),
                    child: IrisPill(
                      label: link.statusLabel,
                      tone: linkTone,
                      dot: true,
                      onTap: onOpenPairing,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (narrowHeader) ...[
                    if (onTriggerGlow != null) ...[
                      _HeaderCompactAction(
                        tooltip: 'Glow Box Capture',
                        icon: Icons.flare_rounded,
                        color: tokens.inkSecondary,
                        onTap: onTriggerGlow!,
                      ),
                      const SizedBox(width: 6),
                    ],
                    IrisButton(
                      label: 'Capture',
                      icon: Icons.crop_free_rounded,
                      size: IrisButtonSize.sm,
                      onPressed: onCaptureNow,
                    ),
                  ] else ...[
                    if (onTriggerGlow != null) ...[
                      IrisButton(
                        label: 'Glow Box',
                        icon: Icons.flare_rounded,
                        variant: IrisButtonVariant.secondary,
                        size: IrisButtonSize.sm,
                        onPressed: onTriggerGlow,
                      ),
                      const SizedBox(width: 8),
                    ],
                    IrisButton(
                      label: 'Select Region',
                      icon: Icons.crop_free_rounded,
                      variant: IrisButtonVariant.primary,
                      size: IrisButtonSize.sm,
                      onPressed: onCaptureNow,
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _HeaderCompactAction extends StatelessWidget {
  const _HeaderCompactAction({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: tokens.surfaceSunken,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.acrylicBorder),
          ),
          child: Icon(icon, size: 17, color: color),
        ),
      ),
    );
  }
}

/// Companion Status Pill for Android / compact viewports (preserved intact).
class FluidCloudPill extends StatefulWidget {
  const FluidCloudPill({
    super.key,
    required this.onOpenPairing,
    this.onOpenGuide,
  });

  final VoidCallback onOpenPairing;
  final VoidCallback? onOpenGuide;

  @override
  State<FluidCloudPill> createState() => _FluidCloudPillState();
}

class _FluidCloudPillState extends State<FluidCloudPill> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final reduced = AppSettings.instance.reducedMotion;

    return AnimatedBuilder(
      animation:
          Listenable.merge([DeviceLink.instance, CollectionStore.instance]),
      builder: (context, _) {
        final link = DeviceLink.instance;
        final store = CollectionStore.instance;
        final notice = link.activeNotice;
        final pending = store.pendingTransferCount;
        final session = store.activeSession;

        final tone = notice?.isBusy == true
            ? IrisTone.aqua
            : link.isLinked
                ? IrisTone.success
                : link.isHosting
                    ? IrisTone.accent
                    : IrisTone.neutral;

        final headline = notice?.title ?? link.statusLabel;
        final subline = notice?.subtitle;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: IrisPill(
                label: subline != null ? '$headline · $subline' : headline,
                tone: tone,
                size: IrisPillSize.badge,
                dot: true,
                trailing: Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: tokens.inkMuted,
                ),
                onTap: () {
                  if (AppSettings.instance.hapticsEnabled) {
                    HapticFeedback.selectionClick();
                  }
                  setState(() => _expanded = !_expanded);
                },
              ),
            ),
            AnimatedCrossFade(
              duration: Duration(milliseconds: reduced ? 0 : 180),
              sizeCurve: LivingFlowTokens.flowCurve,
              crossFadeState: _expanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: const SizedBox.shrink(),
              secondChild: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: IrisSurface(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: IrisPill(
                                label: link.isLinked
                                    ? 'Linked · ${link.connectedDeviceSummary}'
                                    : link.isHosting
                                        ? 'Host Ready for QR Scan'
                                        : 'Standalone Mode',
                                tone: tone,
                                dot: true,
                                size: IrisPillSize.compact,
                              ),
                            ),
                            if (widget.onOpenGuide != null) ...[
                              const SizedBox(width: 8),
                              IrisButton(
                                label: 'Guide',
                                icon: Icons.help_outline_rounded,
                                variant: IrisButtonVariant.ghost,
                                size: IrisButtonSize.sm,
                                onPressed: () {
                                  setState(() => _expanded = false);
                                  widget.onOpenGuide!();
                                },
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '${session?.title ?? 'No active session'} · '
                          '${store.totalCapturesCount} captures · '
                          '${store.uncertainCapturesCount} review'
                          '${pending > 0 ? ' · $pending queued' : ''}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: IrisButton(
                                label:
                                    link.isLinked ? 'Manage Link' : 'Pair PC',
                                icon: Icons.qr_code_2_rounded,
                                variant: IrisButtonVariant.secondary,
                                size: IrisButtonSize.md,
                                expanded: true,
                                onPressed: () {
                                  setState(() => _expanded = false);
                                  widget.onOpenPairing();
                                },
                              ),
                            ),
                            if (pending > 0 && link.isLinked) ...[
                              const SizedBox(width: 8),
                              IrisButton(
                                label: 'Flush Queue',
                                icon: Icons.sync_rounded,
                                variant: IrisButtonVariant.primary,
                                size: IrisButtonSize.md,
                                onPressed: () =>
                                    DeviceLink.instance.flushPending(),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
