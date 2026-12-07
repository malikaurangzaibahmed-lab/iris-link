import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/collection_session.dart';
import '../../services/app_settings.dart';
import '../../services/collection_store.dart';
import '../../services/companion_platform.dart';
import '../../services/device_link.dart';
import '../../services/wake_gesture_service.dart';
import '../../ui/components/iris_ui.dart';
import '../../ui/fluid/fluid_cloud_pill.dart';
import '../../ui/fluid/luminous_backdrop.dart';
import '../../ui/fluid/metaball_nav.dart';
import '../../ui/theme/living_flow_theme.dart';
import '../capture/windows_collector_screen.dart';
import '../inbox/collection_inbox_screen.dart';
import '../onboarding/onboarding_dialog.dart';
import '../pairing/pairing_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _collectorKey = GlobalKey<WindowsCollectorScreenState>();
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppSettings.instance.addListener(_syncWakeMonitor);
    _syncWakeMonitor();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final inTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
      if (!inTest && !AppSettings.instance.onboardingCompleted) {
        _openGuide();
      }
    });
  }

  void _syncWakeMonitor() {
    DeviceLink.instance.syncWindowsWakeBridge();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_isDesktop) {
        DeviceLink.instance.host.refreshAddresses();
        _syncWakeMonitor();
      } else if (!kIsWeb) {
        DeviceLink.instance.client.startDiscovery();
        DeviceLink.instance.client.ensureConnected();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettings.instance.removeListener(_syncWakeMonitor);
    WindowsWakeMonitor.instance.stop();
    super.dispose();
  }

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<void> _quitDesktopApp({required bool stopWakeAgent}) async {
    if (!kIsWeb && Platform.isWindows) {
      await WindowsWakeMonitor.instance.quitApp(stopWakeAgent: stopWakeAgent);
      return;
    }
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      exit(0);
    }
  }

  void _navigateTo(int next) {
    if (_index == next) return;
    setState(() => _index = next);
  }

  void _openPairing() {
    if (!_isDesktop) {
      _navigateTo(2);
      return;
    }
    _navigateTo(3);
  }

  Future<void> _promptNewSession() async {
    final ctrl = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start collection session'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. Organic Chemistry Midterm',
          ),
        ),
        actions: [
          IrisButton(
            label: 'Cancel',
            variant: IrisButtonVariant.ghost,
            size: IrisButtonSize.sm,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          IrisButton(
            label: 'Start Session',
            size: IrisButtonSize.sm,
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          ),
        ],
      ),
    );
    if (title != null && title.isNotEmpty) {
      final session = await CollectionStore.instance.startSession(title: title);
      DeviceLink.instance.broadcastSession(session);
      DeviceLink.instance.pulseNotice(
        title: 'Session started',
        subtitle: session.title,
      );
    }
  }

  Future<void> _captureNow() async {
    _navigateTo(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _collectorKey.currentState?.triggerRegionCapture();
    });
  }

  Future<void> _triggerGlowOverlay() async {
    final launched = await WindowsWakeMonitor.instance.triggerGlowOverlay();
    if (!launched) {
      await _captureNow();
    }
  }

  void _openGuide() {
    OnboardingDialog.show(
      context,
      onNavigateTab: _navigateTo,
      onTestGlow: _isDesktop ? _triggerGlowOverlay : null,
      onTestSweep: _isDesktop
          ? () {
              _navigateTo(1);
            }
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        AppSettings.instance,
        WindowsWakeMonitor.instance,
      ]),
      builder: (context, _) {
        final desktopPages = [
          _SessionDashboardTab(
            isDesktop: true,
            showBrandInContent: false,
            onNavigate: _navigateTo,
            onOpenPairing: _openPairing,
            onCaptureNow: _captureNow,
            onTriggerGlow: _triggerGlowOverlay,
            onNewSession: _promptNewSession,
          ),
          WindowsCollectorScreen(key: _collectorKey),
          const CollectionInboxScreen(),
          const PairingScreen(embedded: true),
          _SettingsTab(
            isDesktop: true,
            onOpenPairing: _openPairing,
            onOpenGuide: _openGuide,
          ),
        ];

        final mobilePages = [
          _SessionDashboardTab(
            isDesktop: false,
            showBrandInContent: true,
            onNavigate: _navigateTo,
            onOpenPairing: _openPairing,
            onCaptureNow: () => _navigateTo(1),
            onTriggerGlow: () {},
            onNewSession: _promptNewSession,
          ),
          const CollectionInboxScreen(),
          const PairingScreen(embedded: true),
          _SettingsTab(
            isDesktop: false,
            onOpenPairing: _openPairing,
            onOpenGuide: _openGuide,
          ),
        ];

        return LayoutBuilder(
          builder: (context, constraints) {
            final useDesktopShell = _isDesktop && constraints.maxWidth >= 700;

            if (useDesktopShell) {
              final compactRail = constraints.maxWidth < 1040;
              final safeIdx = _index.clamp(0, desktopPages.length - 1);

              return Scaffold(
                body: LuminousBackdrop(
                  child: Row(
                    children: [
                      AnimatedBuilder(
                        animation: Listenable.merge([
                          CollectionStore.instance,
                          DeviceLink.instance,
                        ]),
                        builder: (context, _) {
                          final desktopNavItems = [
                            const FluidNavItem(
                              icon: Icons.dashboard_outlined,
                              activeIcon: Icons.dashboard_rounded,
                              label: 'Session',
                            ),
                            const FluidNavItem(
                              icon: Icons.crop_free_outlined,
                              activeIcon: Icons.crop_free_rounded,
                              label: 'Collect',
                            ),
                            FluidNavItem(
                              icon: Icons.inbox_outlined,
                              activeIcon: Icons.inbox_rounded,
                              label: 'History',
                              badgeCount:
                                  CollectionStore.instance.uncertainCapturesCount,
                            ),
                            const FluidNavItem(
                              icon: Icons.devices_outlined,
                              activeIcon: Icons.devices_rounded,
                              label: 'Mobile Link',
                            ),
                            const FluidNavItem(
                              icon: Icons.tune_outlined,
                              activeIcon: Icons.tune_rounded,
                              label: 'Settings',
                            ),
                          ];
                          return DesktopSidebarNav(
                            items: desktopNavItems,
                            selectedIndex: safeIdx,
                            onSelected: _navigateTo,
                            compact: compactRail,
                            onToggleTheme: () =>
                                AppSettings.instance.toggleLightDark(context),
                            onTriggerWiggleOverlay: _isWindows
                                ? _triggerGlowOverlay
                                : _captureNow,
                            onHideToTray: _isWindows
                                ? () => WindowsWakeMonitor.instance.hideToTray()
                                : null,
                            onQuitApp: () =>
                                _quitDesktopApp(stopWakeAgent: false),
                            onOpenGuide: _openGuide,
                          );
                        },
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            DesktopHeaderBar(
                              pageTitle: compactRail
                                  ? 'IRIS LINK'
                                  : _desktopTitles[safeIdx],
                              onCaptureNow: _captureNow,
                              onTriggerGlow:
                                  _isWindows ? _triggerGlowOverlay : null,
                              onOpenPairing: _openPairing,
                              onNewSession: _promptNewSession,
                              onOpenGuide: _openGuide,
                            ),
                            Expanded(
                              child: RepaintBoundary(
                                child: IndexedStack(
                                  index: safeIdx,
                                  children: desktopPages,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            final safeMobileIdx = _index.clamp(0, mobilePages.length - 1);
            return Scaffold(
              extendBody: true,
              body: LuminousBackdrop(
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                        child: RepaintBoundary(
                          child: FluidCloudPill(
                            onOpenPairing: _openPairing,
                            onOpenGuide: _openGuide,
                          ),
                        ),
                      ),
                      Expanded(
                        child: RepaintBoundary(
                          child: IndexedStack(
                            index: safeMobileIdx,
                            children: mobilePages,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              bottomNavigationBar: SafeArea(
                top: false,
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: CollectionStore.instance,
                    builder: (context, _) {
                      final mobileNavItems = [
                        const FluidNavItem(
                          icon: Icons.sensors_outlined,
                          activeIcon: Icons.sensors_rounded,
                          label: 'Session',
                        ),
                        FluidNavItem(
                          icon: Icons.inbox_outlined,
                          activeIcon: Icons.inbox_rounded,
                          label: 'Inbox',
                          badgeCount:
                              CollectionStore.instance.uncertainCapturesCount,
                        ),
                        const FluidNavItem(
                          icon: Icons.qr_code_scanner_outlined,
                          activeIcon: Icons.qr_code_scanner_rounded,
                          label: 'Pair',
                        ),
                        const FluidNavItem(
                          icon: Icons.tune_outlined,
                          activeIcon: Icons.tune_rounded,
                          label: 'Settings',
                        ),
                      ];
                      return FluidMetaballNav(
                        items: mobileNavItems,
                        selectedIndex: safeMobileIdx,
                        onSelected: _navigateTo,
                      );
                    },
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  static const _desktopTitles = [
    'Session Overview',
    'Capture Studio',
    'Collection History',
    'Mobile Link & Sync',
    'Settings',
  ];
}

class _SessionDashboardTab extends StatelessWidget {
  const _SessionDashboardTab({
    required this.isDesktop,
    required this.showBrandInContent,
    required this.onNavigate,
    required this.onOpenPairing,
    required this.onCaptureNow,
    required this.onTriggerGlow,
    required this.onNewSession,
  });

  final bool isDesktop;
  final bool showBrandInContent;
  final ValueChanged<int> onNavigate;
  final VoidCallback onOpenPairing;
  final VoidCallback onCaptureNow;
  final VoidCallback onTriggerGlow;
  final VoidCallback onNewSession;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        CollectionStore.instance,
        DeviceLink.instance,
      ]),
      builder: (context, _) {
        final tokens = LivingFlowTokens.of(context);
        final store = CollectionStore.instance;
        final link = DeviceLink.instance;
        final settings = AppSettings.instance;
        final activeSession = store.activeSession;
        final sessions = store.sessions;
        final recentQuestions = store.questions.take(4).toList();

    final linkTone = link.isLinked
        ? IrisTone.success
        : link.isHosting
            ? IrisTone.accent
            : IrisTone.neutral;

    final commandBanner = IrisSurface(
      variant: IrisSurfaceVariant.spotlight,
      radius: LivingFlowTokens.radiusLg,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IrisPill(
                          label: link.isLinked
                              ? 'Connected'
                              : link.isHosting
                                  ? 'Ready to pair'
                                  : 'Offline',
                          tone: linkTone,
                          dot: true,
                          size: IrisPillSize.compact,
                        ),
                        const SizedBox(width: 8),
                        if (isDesktop &&
                            Theme.of(context).platform ==
                                TargetPlatform.windows &&
                            settings.wakeGestureEnabled)
                          IrisKbdCombo(
                            keys: settings.requireCtrlForWiggle
                                ? const ['Ctrl', 'Wiggle']
                                : const ['Wiggle'],
                            accentFirst: false,
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      activeSession != null
                          ? activeSession.title
                          : 'Ready for Session Collection',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isDesktop
                          ? 'Companion: ${link.connectedDeviceSummary} · OCR: ${link.activeOcrEngineLabel}'
                          : 'Windows host: ${link.connectedDeviceSummary}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              IrisButton(
                label: isDesktop ? 'Select Region' : 'Open Inbox',
                icon:
                    isDesktop ? Icons.crop_free_rounded : Icons.inbox_rounded,
                onPressed: isDesktop ? onCaptureNow : () => onNavigate(1),
              ),
              if (isDesktop &&
                  Theme.of(context).platform == TargetPlatform.windows)
                IrisButton(
                  label: 'Glow Box',
                  icon: Icons.flare_rounded,
                  variant: IrisButtonVariant.secondary,
                  onPressed: onTriggerGlow,
                ),
              IrisButton(
                label: link.isLinked ? 'Manage Mobile Link' : 'Pair Mobile',
                icon: Icons.qr_code_2_rounded,
                variant: IrisButtonVariant.secondary,
                onPressed: onOpenPairing,
              ),
            ],
          ),
        ],
      ),
    );

    final statsGrid = LayoutBuilder(
      builder: (context, constraints) {
        final fourAcross = constraints.maxWidth >= 680;
        final tiles = [
          IrisStatTile(
            label: 'Captures',
            value: '${store.totalCapturesCount}',
            tone: IrisTone.accent,
            icon: Icons.photo_library_outlined,
          ),
          IrisStatTile(
            label: 'Questions',
            value: '${store.recognizedQuestionsCount}',
            tone: IrisTone.aqua,
            icon: Icons.quiz_outlined,
          ),
          IrisStatTile(
            label: 'Need Review',
            value: '${store.uncertainCapturesCount}',
            tone: store.uncertainCapturesCount > 0
                ? IrisTone.warning
                : IrisTone.success,
            icon: Icons.rate_review_outlined,
          ),
          IrisStatTile(
            label: 'Queued Sync',
            value: '${store.pendingTransferCount}',
            tone: store.pendingTransferCount > 0
                ? IrisTone.warning
                : IrisTone.neutral,
            icon: Icons.sync_outlined,
          ),
        ];

        if (fourAcross) {
          return Row(
            children: [
              for (var i = 0; i < tiles.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: tiles[i]),
              ],
            ],
          );
        }

        return Column(
          children: [
            Row(
              children: [
                Expanded(child: tiles[0]),
                const SizedBox(width: 12),
                Expanded(child: tiles[1]),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: tiles[2]),
                const SizedBox(width: 12),
                Expanded(child: tiles[3]),
              ],
            ),
          ],
        );
      },
    );

    final wiggleGuideCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: IrisSectionHeader(
                  title: 'Quick Capture Workflow',
                  trailing: IrisPill(
                    label: settings.wakeGestureEnabled ? 'Active' : 'Off',
                    tone: settings.wakeGestureEnabled
                        ? IrisTone.success
                        : IrisTone.neutral,
                    dot: settings.wakeGestureEnabled,
                    size: IrisPillSize.compact,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _StepRow(
            indexLabel: '01',
            keys: settings.requireCtrlForWiggle
                ? const ['Ctrl', 'Wiggle']
                : const ['Wiggle'],
            text:
                'Trigger Glow Box anywhere without stealing window focus; press Ctrl+Wiggle again anytime to toggle it closed.',
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: IrisDivider(),
          ),
          const _StepRow(
            indexLabel: '02',
            keys: ['Shift', 'Drag'],
            text:
                'Zero-focus box cursor or Noise Shield Sweep. Stays open in Manual mode until Done & OCR or Ctrl+Wiggle.',
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: IrisDivider(),
          ),
          const _StepRow(
            indexLabel: '03',
            text:
                'Extracts text offline with Windows OCR and syncs live to your paired companion.',
          ),
        ],
      ),
    );

    final sessionHistoryCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: IrisSectionHeader(title: 'Session History'),
              ),
              IrisButton(
                label: 'New',
                icon: Icons.add_rounded,
                variant: IrisButtonVariant.ghost,
                size: IrisButtonSize.sm,
                onPressed: onNewSession,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (sessions.isEmpty)
            Text(
              isDesktop
                  ? (Theme.of(context).platform == TargetPlatform.windows
                      ? 'Capture any region or hold Ctrl + wiggle anywhere to create your first session automatically.'
                      : 'Capture any region, clipboard screenshot, or image file to start your first session.')
                  : 'Pair with Desktop via QR or LAN discovery to receive live collection sessions.',
              style: Theme.of(context).textTheme.bodyMedium,
            )
          else
            ...sessions.take(5).map(
                  (s) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _SessionHistoryRow(
                      session: s,
                      count: store.questionsForSession(s.id).length,
                      onTap: () => onNavigate(isDesktop ? 2 : 1),
                    ),
                  ),
                ),
        ],
      ),
    );

    final recentCapturesCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: IrisSectionHeader(title: 'Recent Captures'),
              ),
              IrisButton(
                label: 'View all',
                variant: IrisButtonVariant.ghost,
                size: IrisButtonSize.sm,
                onPressed: () => onNavigate(isDesktop ? 2 : 1),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (recentQuestions.isEmpty)
            Text(
              'No captures yet.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            ...recentQuestions.map(
              (q) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: IrisSurface(
                  variant: IrisSurfaceVariant.sunken,
                  radius: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  onTap: () => onNavigate(isDesktop ? 2 : 1),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          q.displayHeadline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.inkPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IrisPill(
                        label: '${(q.ocrConfidence * 100).round()}%',
                        tone: q.ocrConfidence >= 0.72
                            ? IrisTone.success
                            : IrisTone.warning,
                        size: IrisPillSize.compact,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoCol = isDesktop && constraints.maxWidth >= 860;
        return ListView(
          padding: EdgeInsets.fromLTRB(
            isDesktop ? 24 : 16,
            isDesktop ? 20 : 16,
            isDesktop ? 24 : 16,
            isDesktop ? 32 : 104,
          ),
          children: [
            if (showBrandInContent) ...[
              Row(
                children: [
                  const IrisBrandMark(size: 38, radius: 11),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'IRIS LINK',
                          style: TextStyle(
                            letterSpacing: 0.6,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: tokens.inkPrimary,
                          ),
                        ),
                        Text(
                          isDesktop
                              ? (Theme.of(context).platform ==
                                      TargetPlatform.windows
                                  ? 'Windows Primary Collector'
                                  : 'Linux Desktop Collector')
                              : 'Android Collection Companion',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IrisButton(
                    label: tokens.isDark ? 'Light' : 'Dark',
                    icon: tokens.isDark
                        ? Icons.light_mode_outlined
                        : Icons.dark_mode_outlined,
                    variant: IrisButtonVariant.secondary,
                    size: IrisButtonSize.sm,
                    onPressed: () =>
                        AppSettings.instance.toggleLightDark(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            commandBanner,
            const SizedBox(height: 16),
            if (isDesktop &&
                (link.remoteAutoTypeStatus == 'armed' ||
                    link.remoteAutoTypeStatus == 'typing')) ...[
              IrisSurface(
                variant: IrisSurfaceVariant.accent,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Icon(
                      link.remoteAutoTypeStatus == 'typing'
                          ? Icons.keyboard_alt_rounded
                          : Icons.gesture_rounded,
                      size: 18,
                      color: tokens.primaryAccent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        link.remoteAutoTypeDetail.isNotEmpty
                            ? link.remoteAutoTypeDetail
                            : 'Remote Auto-Type ready',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.inkPrimary,
                        ),
                      ),
                    ),
                    if (link.remoteAutoTypeStatus == 'armed') ...[
                      IrisButton(
                        label: 'Type Now',
                        size: IrisButtonSize.sm,
                        onPressed: () =>
                            DeviceLink.instance.triggerStagedAutoType(),
                      ),
                      const SizedBox(width: 6),
                    ],
                    IrisButton(
                      label: 'Stop',
                      variant: IrisButtonVariant.danger,
                      size: IrisButtonSize.sm,
                      onPressed: () =>
                          DeviceLink.instance.cancelStagedAutoType(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            statsGrid,
            const SizedBox(height: 16),
            if (!isDesktop) ...[
              const _RemoteTypeCard(),
              const SizedBox(height: 16),
            ],
            if (twoCol)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 6,
                    child: Column(
                      children: [
                        sessionHistoryCard,
                        const SizedBox(height: 16),
                        recentCapturesCard,
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 5,
                    child: Theme.of(context).platform == TargetPlatform.windows
                        ? wiggleGuideCard
                        : _LinuxDesktopTipsCard(
                            ocrLabel: link.activeOcrEngineLabel,
                            onCaptureNow: onCaptureNow,
                          ),
                  ),
                ],
              )
            else ...[
              if (isDesktop) ...[
                Theme.of(context).platform == TargetPlatform.windows
                    ? wiggleGuideCard
                    : _LinuxDesktopTipsCard(
                        ocrLabel: link.activeOcrEngineLabel,
                        onCaptureNow: onCaptureNow,
                      ),
                const SizedBox(height: 16),
              ],
              sessionHistoryCard,
              const SizedBox(height: 16),
              recentCapturesCard,
            ],
            ],
          );
        },
      );
      },
    );
  }
}

class _RemoteTypeCard extends StatefulWidget {
  const _RemoteTypeCard();

  @override
  State<_RemoteTypeCard> createState() => _RemoteTypeCardState();
}

class _RemoteTypeCardState extends State<_RemoteTypeCard> {
  final _textCtrl = TextEditingController();
  int _charDelayMs = 46; // 18 Fast | 46 Natural | 90 Careful

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mobile clipboard is empty.')),
      );
      return;
    }
    _textCtrl.text = text;
    _textCtrl.selection = TextSelection.collapsed(offset: text.length);
    setState(() {});
  }

  void _send(String mode) {
    final text = _textCtrl.text;
    if (mode != 'cancel' && text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paste or enter text first.')),
      );
      return;
    }
    if (!DeviceLink.instance.isLinked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connect to your Desktop PC in Pair tab first.'),
        ),
      );
      return;
    }
    try {
      DeviceLink.instance.sendRemoteAutoType(
        text: text,
        typingMode: mode,
        charDelayMs: _charDelayMs,
      );
      if (mode == 'wiggle') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Armed on PC — place cursor in target box and wiggle mouse.',
            ),
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final link = DeviceLink.instance;
    final status = link.remoteAutoTypeStatus;
    final activeOrArmed = status == 'armed' || status == 'typing';

    final (String pillLabel, IrisTone pillTone) = switch (status) {
      'armed' => ('Armed · Wiggle PC', IrisTone.aqua),
      'typing' => ('Typing…', IrisTone.accent),
      'done' => ('Typed', IrisTone.success),
      'cancelled' => ('Stopped', IrisTone.warning),
      _ => ('Keystroke Sim', IrisTone.neutral),
    };

    return IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IrisSectionHeader(
            title: 'Remote Keyboard · Type on PC',
            trailing: IrisPill(
              label: pillLabel,
              tone: pillTone,
              dot: activeOrArmed,
              size: IrisPillSize.compact,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _textCtrl,
            minLines: 2,
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText:
                  'Paste text here — PC simulates letter-by-letter keystrokes (no Ctrl+V)',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              IrisButton(
                label: 'Paste',
                icon: Icons.content_paste_rounded,
                variant: IrisButtonVariant.secondary,
                size: IrisButtonSize.sm,
                onPressed: _pasteFromClipboard,
              ),
              const SizedBox(width: 8),
              if (_textCtrl.text.isNotEmpty)
                IrisButton(
                  label: 'Clear',
                  variant: IrisButtonVariant.ghost,
                  size: IrisButtonSize.sm,
                  onPressed: () {
                    _textCtrl.clear();
                    setState(() {});
                  },
                ),
              const Spacer(),
              Text(
                '${_textCtrl.text.length} chars',
                style: tokens.monoStyle(
                  fontSize: 12,
                  color: tokens.inkMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          IrisSegmentControl<int>(
            selected: _charDelayMs,
            compact: true,
            items: const [
              IrisSegmentItem(value: 18, label: 'Fast'),
              IrisSegmentItem(value: 46, label: 'Natural'),
              IrisSegmentItem(value: 90, label: 'Careful'),
            ],
            onChanged: (v) => setState(() => _charDelayMs = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: IrisButton(
                  label: 'Wiggle Type',
                  icon: Icons.gesture_rounded,
                  variant: IrisButtonVariant.secondary,
                  size: IrisButtonSize.md,
                  expanded: true,
                  onPressed: () => _send('wiggle'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: activeOrArmed
                    ? IrisButton(
                        label: 'Stop',
                        icon: Icons.stop_circle_outlined,
                        variant: IrisButtonVariant.danger,
                        size: IrisButtonSize.md,
                        expanded: true,
                        onPressed: () => _send('cancel'),
                      )
                    : IrisButton(
                        label: 'Type Now',
                        icon: Icons.keyboard_alt_outlined,
                        variant: IrisButtonVariant.primary,
                        size: IrisButtonSize.md,
                        expanded: true,
                        onPressed: () => _send('instant'),
                      ),
              ),
            ],
          ),
          if (link.remoteAutoTypeDetail.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              link.remoteAutoTypeDetail,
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

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.indexLabel,
    required this.text,
    this.keys,
  });

  final String indexLabel;
  final String text;
  final List<String>? keys;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tokens.surfaceSunken,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: tokens.acrylicBorder),
          ),
          child: Text(
            indexLabel,
            style: tokens.monoStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: tokens.primaryAccent,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (keys != null && keys!.isNotEmpty) ...[
                IrisKbdCombo(keys: keys!, accentFirst: true),
                const SizedBox(height: 6),
              ],
              Text(
                text,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.48,
                  color: tokens.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SessionHistoryRow extends StatelessWidget {
  const _SessionHistoryRow({
    required this.session,
    required this.count,
    required this.onTap,
  });

  final CollectionSession session;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return IrisSurface(
      variant: IrisSurfaceVariant.sunken,
      radius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderColor: session.isActive
          ? tokens.primaryAccent.withValues(alpha: 0.36)
          : null,
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: session.isActive ? tokens.success : tokens.inkMuted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                    color: tokens.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  session.startedAt.toLocal().toString().substring(0, 16),
                  style: tokens.monoStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: tokens.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          IrisPill(
            label: '$count items',
            tone: session.isActive ? IrisTone.accent : IrisTone.neutral,
            size: IrisPillSize.compact,
          ),
        ],
      ),
    );
  }
}

class _SettingsTab extends StatefulWidget {
  const _SettingsTab({
    required this.isDesktop,
    required this.onOpenPairing,
    this.onOpenGuide,
  });

  final bool isDesktop;
  final VoidCallback onOpenPairing;
  final VoidCallback? onOpenGuide;

  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab> {
  late final TextEditingController _deviceNameCtrl;
  late final TextEditingController _aiPromptCtrl;

  static const _aiProviders = <(String, String)>[
    ('ChatGPT', 'https://chatgpt.com/'),
    ('Gemini', 'https://gemini.google.com/'),
    ('Duck.ai', 'https://duck.ai/'),
    ('Copilot', 'https://copilot.microsoft.com/'),
    ('Perplexity', 'https://www.perplexity.ai/'),
  ];

  static const _promptPresets = <String>[
    'Answer only',
    'Short steps',
    'Final answer only, no explanation',
  ];

  @override
  void initState() {
    super.initState();
    _deviceNameCtrl =
        TextEditingController(text: AppSettings.instance.deviceName);
    _aiPromptCtrl =
        TextEditingController(text: AppSettings.instance.aiPopupPrompt);
  }

  @override
  void dispose() {
    _deviceNameCtrl.dispose();
    _aiPromptCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        CollectionStore.instance,
        DeviceLink.instance,
      ]),
      builder: (context, _) {
        final tokens = LivingFlowTokens.of(context);
        final settings = AppSettings.instance;
        final store = CollectionStore.instance;

    final appearanceCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IrisSectionHeader(title: 'Appearance & Interface'),
          const SizedBox(height: 14),
          IrisSegmentControl<ThemeMode>(
            selected: settings.themeMode,
            items: const [
              IrisSegmentItem(
                value: ThemeMode.light,
                icon: Icons.light_mode_rounded,
                label: 'Light',
              ),
              IrisSegmentItem(
                value: ThemeMode.dark,
                icon: Icons.dark_mode_rounded,
                label: 'Dark',
              ),
              IrisSegmentItem(
                value: ThemeMode.system,
                icon: Icons.contrast_rounded,
                label: 'System',
              ),
            ],
            onChanged: settings.setThemeMode,
          ),
          const SizedBox(height: 16),
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                IrisSettingRow(
                  icon: Icons.motion_photos_off_outlined,
                  title: 'Reduced motion',
                  subtitle: 'Minimize UI transitions and ring animations',
                  switchValue: settings.reducedMotion,
                  onSwitchChanged: settings.setReducedMotion,
                ),
                const IrisDivider(indent: 64),
                IrisSettingRow(
                  icon: Icons.vibration_rounded,
                  title: 'Feedback haptics',
                  subtitle: 'Subtle tactile pulse on selections',
                  switchValue: settings.hapticsEnabled,
                  onSwitchChanged: settings.setHapticsEnabled,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final windowsPipelineCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: IrisSectionHeader(title: 'Universal Wiggle & OCR Pipeline'),
              ),
              IrisButton(
                label: 'Test Glow',
                icon: Icons.auto_awesome_rounded,
                variant: IrisButtonVariant.aqua,
                size: IrisButtonSize.sm,
                onPressed: () =>
                    WindowsWakeMonitor.instance.triggerGlowOverlay(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                IrisSettingRow(
                  icon: Icons.auto_awesome_rounded,
                  iconTone: settings.wakeGestureEnabled
                      ? IrisTone.aqua
                      : IrisTone.neutral,
                  title: 'Universal cursor-wiggle glow capture',
                  subtitle:
                      'Works globally even when app is closed — glows screen edges & box selects with zero page focus steal',
                  switchValue: settings.wakeGestureEnabled,
                  onSwitchChanged: (v) async {
                    await settings.setWakeGestureEnabled(v);
                    await DeviceLink.instance.syncWindowsWakeBridge();
                  },
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.keyboard_command_key_rounded,
                  iconTone: settings.requireCtrlForWiggle
                      ? IrisTone.accent
                      : IrisTone.neutral,
                  title: 'Require Ctrl + wiggle/swipe',
                  subtitle:
                      'Only activates when holding Ctrl while swiping/wiggling cursor',
                  switchValue: settings.requireCtrlForWiggle,
                  onSwitchChanged: (v) async {
                    await settings.setRequireCtrlForWiggle(v);
                    await DeviceLink.instance.syncWindowsWakeBridge();
                  },
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.flashlight_on_rounded,
                  iconTone: settings.spotlightWiggleDefault
                      ? IrisTone.aqua
                      : IrisTone.neutral,
                  title: 'Noise Shield / Spotlight sweep on wiggle',
                  subtitle:
                      'Opens Spotlight Sweep cutout mode immediately on Ctrl+Wiggle',
                  switchValue: settings.spotlightWiggleDefault,
                  onSwitchChanged: (v) async {
                    await settings.setSpotlightWiggleDefault(v);
                    await DeviceLink.instance.syncWindowsWakeBridge();
                  },
                ),
                const IrisDivider(indent: 64),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sweep finish timing',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        settings.spotlightSweepSeconds <= 0
                            ? 'Manual — closes & sends via Done & Send, Right-Click, or Ctrl+Wiggle'
                            : 'Auto-finishes after ${settings.spotlightSweepSeconds}s',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      IrisSegmentControl<int>(
                        selected: settings.spotlightSweepSeconds,
                        compact: true,
                        items: const [
                          IrisSegmentItem(value: 0, label: 'Manual'),
                          IrisSegmentItem(value: 3, label: '3s'),
                          IrisSegmentItem(value: 5, label: '5s'),
                          IrisSegmentItem(value: 8, label: '8s'),
                        ],
                        onChanged: (v) async {
                          await settings.setSpotlightSweepSeconds(v);
                          await DeviceLink.instance.syncWindowsWakeBridge();
                        },
                      ),
                    ],
                  ),
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.power_rounded,
                  title: 'Start universal wake at Windows login',
                  subtitle: 'Keeps background tray listener ready',
                  switchValue: settings.wakeAutoStartEnabled,
                  onSwitchChanged: (v) async {
                    if (!settings.wakeGestureEnabled) return;
                    await settings.setWakeAutoStartEnabled(v);
                    await DeviceLink.instance.syncWindowsWakeBridge();
                  },
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.vertical_align_bottom_rounded,
                  title: 'Minimize to system tray on close (X)',
                  subtitle: 'Keeps mobile LAN WebSocket linked',
                  switchValue: settings.hideToTrayOnClose,
                  onSwitchChanged: (v) async {
                    await settings.setHideToTrayOnClose(v);
                    await DeviceLink.instance.syncWindowsWakeBridge();
                  },
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.auto_fix_high_rounded,
                  iconTone: IrisTone.accent,
                  title: 'Noise-aware 2× image preprocessing',
                  subtitle: '2× upscale + contrast cleanup before OCR',
                  switchValue: settings.noiseAwarePreprocessing,
                  onSwitchChanged: settings.setNoiseAwarePreprocessing,
                ),
                const IrisDivider(indent: 64),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hover-region capture delay',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${settings.hoverCaptureDelaySeconds}s wait after dragging hover capture box',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      IrisSegmentControl<int>(
                        selected: settings.hoverCaptureDelaySeconds,
                        compact: true,
                        items: const [
                          IrisSegmentItem(value: 1, label: '1s'),
                          IrisSegmentItem(value: 2, label: '2s'),
                          IrisSegmentItem(value: 3, label: '3s'),
                          IrisSegmentItem(value: 5, label: '5s'),
                          IrisSegmentItem(value: 8, label: '8s'),
                        ],
                        onChanged: settings.setHoverCaptureDelaySeconds,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final matchedProvider = _aiProviders
            .where((p) =>
                p.$2 == settings.aiPopupUrl ||
                (p.$1 == 'ChatGPT' &&
                    settings.aiPopupUrl.contains('chatgpt.com')))
            .map((p) => p.$2)
            .firstOrNull ??
        _aiProviders.first.$2;

    final matchedPrompt = _promptPresets.contains(settings.aiPopupPrompt)
        ? settings.aiPopupPrompt
        : _promptPresets.first;

    final aiPopupCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: IrisSectionHeader(title: 'Stealth Guest AI Popup'),
              ),
              IrisButton(
                label: 'New Guest',
                icon: Icons.refresh_rounded,
                variant: IrisButtonVariant.ghost,
                size: IrisButtonSize.sm,
                onPressed: () =>
                    WindowsWakeMonitor.instance.resetAiGuestSession(),
              ),
              const SizedBox(width: 6),
              IrisButton(
                label: 'Open Popup',
                icon: Icons.open_in_new_rounded,
                variant: IrisButtonVariant.secondary,
                size: IrisButtonSize.sm,
                onPressed: () => DeviceLink.instance.openAiPopupWindow(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                IrisSettingRow(
                  icon: Icons.auto_awesome_mosaic_outlined,
                  iconTone: settings.aiPopupEnabled
                      ? IrisTone.accent
                      : IrisTone.neutral,
                  title: 'No-login AI popup on capture',
                  subtitle:
                      'Opens non-activating corner card and auto-pastes screenshot + prompt',
                  switchValue: settings.aiPopupEnabled,
                  onSwitchChanged: settings.setAiPopupEnabled,
                ),
                const IrisDivider(indent: 68),
                IrisSettingRow(
                  icon: Icons.verified_user_outlined,
                  iconTone: settings.aiPopupPersistSession
                      ? IrisTone.success
                      : IrisTone.aqua,
                  title: 'Keep signed in across prompts',
                  subtitle: settings.aiPopupPersistSession
                      ? 'Saves browser sign-in after first login · Off resets session per prompt'
                      : 'Fresh ephemeral session resets on every capture prompt',
                  switchValue: settings.aiPopupPersistSession,
                  onSwitchChanged: settings.setAiPopupPersistSession,
                ),
                const IrisDivider(indent: 68),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI provider',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      IrisSegmentControl<String>(
                        selected: matchedProvider,
                        compact: true,
                        items: _aiProviders
                            .map((p) =>
                                IrisSegmentItem(value: p.$2, label: p.$1))
                            .toList(growable: false),
                        onChanged: settings.setAiPopupUrl,
                      ),
                    ],
                  ),
                ),
                const IrisDivider(indent: 68),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Preset prompt auto-inserted with capture',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      IrisSegmentControl<String>(
                        selected: matchedPrompt,
                        compact: true,
                        items: const [
                          IrisSegmentItem(
                            value: 'Answer only',
                            label: 'Answer only',
                          ),
                          IrisSegmentItem(
                            value: 'Short steps',
                            label: 'Short steps',
                          ),
                          IrisSegmentItem(
                            value: 'Final answer only, no explanation',
                            label: 'Direct',
                          ),
                        ],
                        onChanged: (v) {
                          _aiPromptCtrl.text = v;
                          settings.setAiPopupPrompt(v);
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _aiPromptCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Active preset prompt',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IrisButton(
                            label: 'Apply',
                            variant: IrisButtonVariant.secondary,
                            size: IrisButtonSize.sm,
                            onPressed: () {
                              settings.setAiPopupPrompt(_aiPromptCtrl.text);
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('AI preset prompt updated.'),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.send_and_archive_rounded,
                  iconTone: settings.aiPopupAutoSubmit
                      ? IrisTone.aqua
                      : IrisTone.neutral,
                  title: 'Auto-send after pasting capture',
                  subtitle:
                      'Submits the preset prompt + image/OCR without clicking inside popup',
                  switchValue: settings.aiPopupAutoSubmit,
                  onSwitchChanged: settings.setAiPopupAutoSubmit,
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.shield_outlined,
                  iconTone: settings.aiPopupExcludeFromCapture
                      ? IrisTone.success
                      : IrisTone.neutral,
                  title: 'Hide AI popup from screen share',
                  subtitle:
                      'Applies Windows display affinity (WDA_EXCLUDEFROMCAPTURE)',
                  switchValue: settings.aiPopupExcludeFromCapture,
                  onSwitchChanged: settings.setAiPopupExcludeFromCapture,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final identityAndDataCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IrisSectionHeader(title: 'Device Identity & Data'),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _deviceNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Device name',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IrisButton(
                label: 'Save',
                variant: IrisButtonVariant.secondary,
                size: IrisButtonSize.md,
                onPressed: () {
                  settings.setDeviceName(_deviceNameCtrl.text);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Device name updated.')),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          IrisPill(
            label: 'OCR Engine: ${DeviceLink.instance.activeOcrEngineLabel}',
            icon: Icons.memory_rounded,
            tone: IrisTone.neutral,
          ),
          const SizedBox(height: 14),
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                if (widget.onOpenGuide != null) ...[
                  _ActionSettingTile(
                    icon: Icons.school_outlined,
                    iconColor: tokens.primaryAccent,
                    title: 'Open Setup & Interactive Guide',
                    enabled: true,
                    onTap: widget.onOpenGuide!,
                  ),
                  const IrisDivider(indent: 48),
                ],
                if (!widget.isDesktop) ...[
                  IrisSettingRow(
                    icon: Icons.notifications_active_outlined,
                    iconTone: settings.syncNotificationsEnabled
                        ? IrisTone.aqua
                        : IrisTone.neutral,
                    title: 'Sync capture notifications',
                    subtitle: 'Notify when Windows sends an item',
                    switchValue: settings.syncNotificationsEnabled,
                    onSwitchChanged: settings.setSyncNotificationsEnabled,
                  ),
                  const IrisDivider(indent: 48),
                  _ActionSettingTile(
                    icon: Icons.verified_user_outlined,
                    iconColor: tokens.secondaryAqua,
                    title: 'Check Android camera & notification access',
                    enabled: true,
                    onTap: () async {
                      final status =
                          await CompanionPlatform.requestPermissions();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            status.allGranted
                                ? 'Camera and notification permissions granted.'
                                : 'Notifications: ${status.notificationsGranted ? 'OK' : 'Off'} · Camera: ${status.cameraGranted ? 'OK' : 'Off'}',
                          ),
                        ),
                      );
                    },
                  ),
                  const IrisDivider(indent: 48),
                ],
                _ActionSettingTile(
                  icon: Icons.copy_all_rounded,
                  iconColor: tokens.secondaryAqua,
                  title: 'Export all captures (Markdown)',
                  enabled: store.questions.isNotEmpty,
                  onTap: () {
                    Clipboard.setData(
                      ClipboardData(text: store.exportAsMarkdown()),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Copied Markdown to clipboard.'),
                      ),
                    );
                  },
                ),
                const IrisDivider(indent: 48),
                _ActionSettingTile(
                  icon: Icons.delete_sweep_outlined,
                  iconColor: tokens.danger,
                  title: 'Clear local collection',
                  enabled: store.questions.isNotEmpty,
                  onTap: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Clear all captures?'),
                        content: const Text(
                          'This removes all locally saved sessions and captures from this device.',
                        ),
                        actions: [
                          IrisButton(
                            label: 'Cancel',
                            variant: IrisButtonVariant.ghost,
                            size: IrisButtonSize.sm,
                            onPressed: () => Navigator.of(ctx).pop(false),
                          ),
                          IrisButton(
                            label: 'Clear',
                            variant: IrisButtonVariant.danger,
                            size: IrisButtonSize.sm,
                            onPressed: () => Navigator.of(ctx).pop(true),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      await store.clearAll();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Local collection cleared.'),
                          ),
                        );
                      }
                    }
                  },
                ),
                if (widget.isDesktop) ...[
                  const IrisDivider(indent: 48),
                  _ActionSettingTile(
                    icon: Icons.power_settings_new_rounded,
                    iconColor: tokens.inkMuted,
                    title: Theme.of(context).platform == TargetPlatform.windows
                        ? 'Quit IRIS Link & background wake service'
                        : 'Quit IRIS Link',
                    enabled: true,
                    onTap: () {
                      if (!kIsWeb && Platform.isWindows) {
                        WindowsWakeMonitor.instance
                            .quitApp(stopWakeAgent: true);
                      } else if (!Platform.environment
                          .containsKey('FLUTTER_TEST')) {
                        exit(0);
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    final isWindowsDesktop = !kIsWeb &&
        Theme.of(context).platform == TargetPlatform.windows;

    final linuxPipelineCard = IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: IrisSectionHeader(title: 'Linux Desktop Pipeline'),
              ),
              IrisPill(
                label: DeviceLink.instance.host.isRunning
                    ? 'LAN Host Active'
                    : 'LAN Offline',
                tone: DeviceLink.instance.host.isRunning
                    ? IrisTone.success
                    : IrisTone.neutral,
                size: IrisPillSize.compact,
                dot: true,
              ),
            ],
          ),
          const SizedBox(height: 10),
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                IrisSettingRow(
                  icon: Icons.document_scanner_outlined,
                  iconTone: IrisTone.accent,
                  title: 'Layout-aware OCR',
                  subtitle: DeviceLink.instance.activeOcrEngineLabel,
                ),
                const IrisDivider(indent: 56),
                IrisSettingRow(
                  icon: Icons.auto_fix_high_rounded,
                  iconTone: settings.noiseAwarePreprocessing
                      ? IrisTone.accent
                      : IrisTone.neutral,
                  title: 'Noise-aware 2× OCR cleanup',
                  subtitle: 'Uses ImageMagick when installed',
                  switchValue: settings.noiseAwarePreprocessing,
                  onSwitchChanged: settings.setNoiseAwarePreprocessing,
                ),
                const IrisDivider(indent: 56),
                const IrisSettingRow(
                  icon: Icons.crop_free_rounded,
                  iconTone: IrisTone.aqua,
                  title: 'Region & clipboard helpers',
                  subtitle:
                      'Wayland (grim+slurp, wl-paste, wtype) · X11 (gnome-screenshot/spectacle/scrot, xclip, xdotool)',
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoCol = widget.isDesktop && constraints.maxWidth >= 920;
        if (twoCol) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 6,
                  child: Column(
                    children: [
                      if (isWindowsDesktop) ...[
                        windowsPipelineCard,
                        const SizedBox(height: 16),
                        aiPopupCard,
                      ] else
                        linuxPipelineCard,
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 5,
                  child: Column(
                    children: [
                      appearanceCard,
                      const SizedBox(height: 16),
                      identityAndDataCard,
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            widget.isDesktop ? 32 : 104,
          ),
          children: [
            if (widget.isDesktop) ...[
              if (isWindowsDesktop) ...[
                windowsPipelineCard,
                const SizedBox(height: 16),
                aiPopupCard,
                const SizedBox(height: 16),
              ] else ...[
                linuxPipelineCard,
                const SizedBox(height: 16),
              ],
            ],
            appearanceCard,
            const SizedBox(height: 16),
            identityAndDataCard,
          ],
        );
        },
      );
      },
    );
  }
}

class _LinuxDesktopTipsCard extends StatelessWidget {
  const _LinuxDesktopTipsCard({
    required this.ocrLabel,
    required this.onCaptureNow,
  });

  final String ocrLabel;
  final VoidCallback onCaptureNow;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return IrisSurface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IrisSectionHeader(title: 'Linux Capture & Sync'),
          const SizedBox(height: 10),
          Text(
            'OCR engine: $ocrLabel. Capture screen regions, read clipboard images, or import screenshots to stream to your mobile companion.',
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: tokens.inkSecondary,
            ),
          ),
          const SizedBox(height: 12),
          const _StepRow(
            indexLabel: '01',
            keys: ['Wayland'],
            text: 'grim + slurp + wl-clipboard + wtype for screen crop, clipboard, and remote auto-type.',
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: IrisDivider(),
          ),
          const _StepRow(
            indexLabel: '02',
            keys: ['X11'],
            text: 'gnome-screenshot / spectacle / scrot + xclip + xdotool, plus tesseract-ocr.',
          ),
          const SizedBox(height: 14),
          IrisButton(
            label: 'Select Region',
            icon: Icons.crop_free_rounded,
            variant: IrisButtonVariant.primary,
            onPressed: onCaptureNow,
          ),
        ],
      ),
    );
  }
}

class _ActionSettingTile extends StatelessWidget {
  const _ActionSettingTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, size: 19, color: iconColor),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkPrimary,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: tokens.inkMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
