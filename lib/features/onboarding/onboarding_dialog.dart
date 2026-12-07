import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/app_settings.dart';
import '../../services/companion_platform.dart';
import '../../services/device_link.dart';
import '../../services/wake_gesture_service.dart';
import '../../ui/components/iris_ui.dart';
import '../../ui/theme/living_flow_theme.dart';

/// Platform-adaptive first-run setup wizard & interactive tutorial guide
/// for both Windows Studio and Android Companion.
class OnboardingDialog extends StatefulWidget {
  const OnboardingDialog({
    super.key,
    this.onNavigateTab,
    this.onTestGlow,
    this.onTestSweep,
  });

  final ValueChanged<int>? onNavigateTab;
  final VoidCallback? onTestGlow;
  final VoidCallback? onTestSweep;

  static Future<void> show(
    BuildContext context, {
    ValueChanged<int>? onNavigateTab,
    VoidCallback? onTestGlow,
    VoidCallback? onTestSweep,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Setup Guide',
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: AppSettings.instance.reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (ctx, _, __) => OnboardingDialog(
        onNavigateTab: onNavigateTab,
        onTestGlow: onTestGlow,
        onTestSweep: onTestSweep,
      ),
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: LivingFlowTokens.flowCurve,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<OnboardingDialog> {
  int _step = 0;
  CompanionPermissionStatus _perms = const CompanionPermissionStatus(
    notificationsGranted: false,
    cameraGranted: false,
    sdkInt: 0,
  );
  bool _checkingPerms = false;
  bool _spotlightPeek = false;

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const int _totalSteps = 4;

  @override
  void initState() {
    super.initState();
    if (_isAndroid) {
      _refreshPermissions();
    }
  }

  Future<void> _refreshPermissions() async {
    if (!mounted) return;
    setState(() => _checkingPerms = true);
    final status = await CompanionPlatform.getPermissionsStatus();
    if (!mounted) return;
    setState(() {
      _perms = status;
      _checkingPerms = false;
    });
  }

  Future<void> _requestPermissions() async {
    if (!mounted) return;
    setState(() => _checkingPerms = true);
    final status = await CompanionPlatform.requestPermissions();
    if (!mounted) return;
    setState(() {
      _perms = status;
      _checkingPerms = false;
    });
  }

  Future<void> _finish() async {
    if (mounted) Navigator.of(context).pop();
    await AppSettings.instance.setOnboardingCompleted(true);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    final size = MediaQuery.sizeOf(context);
    final settings = AppSettings.instance;

    final platform = Theme.of(context).platform;
    final isDesktopTheme = !kIsWeb &&
        (platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux ||
            platform == TargetPlatform.macOS);

    final innerContent = Container(
      decoration: BoxDecoration(
        color: isDesktopTheme ? tokens.acrylicElevated : null,
        borderRadius: BorderRadius.circular(isDesktopTheme ? 20 : 24),
        border: Border.all(color: tokens.acrylicBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(tokens),
          const IrisDivider(),
          Flexible(
            child: AnimatedBuilder(
              animation: Listenable.merge([
                settings,
                DeviceLink.instance,
              ]),
              builder: (context, _) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: _buildStepBody(tokens, settings),
                );
              },
            ),
          ),
          const IrisDivider(),
          _buildFooter(tokens),
        ],
      ),
    );

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        child: Material(
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 560,
              maxHeight: (size.height - 48).clamp(360.0, 680.0),
            ),
            child: isDesktopTheme
                ? innerContent
                : Stack(
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: GlassContainer(
                            useOwnLayer: true,
                            quality: GlassQuality.premium,
                            shape: const LiquidRoundedSuperellipse(
                              borderRadius: 24,
                            ),
                            padding: EdgeInsets.zero,
                            settings: LiquidGlassSettings(
                              glassColor: tokens.acrylicElevated.withValues(
                                alpha: tokens.isDark ? 0.88 : 0.94,
                              ),
                              blur: 24,
                              thickness: 28,
                              lightIntensity: tokens.isDark ? 0.65 : 0.9,
                            ),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                      innerContent,
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(LivingFlowTokens tokens) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IrisBrandMark(size: 36, radius: 10),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'IRIS Link Setup & Guide',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: tokens.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _isWindows
                          ? 'Windows Studio · Step ${_step + 1} of $_totalSteps'
                          : _isDesktop
                              ? 'Linux Studio · Step ${_step + 1} of $_totalSteps'
                              : 'Mobile Companion · Step ${_step + 1} of $_totalSteps',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close Guide',
                onPressed: _finish,
                icon: Icon(
                  Icons.close_rounded,
                  color: tokens.inkMuted,
                  size: 20,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(_totalSteps, (i) {
              final active = i <= _step;
              return Expanded(
                child: Container(
                  height: 4,
                  margin: EdgeInsets.only(right: i < _totalSteps - 1 ? 6 : 0),
                  decoration: BoxDecoration(
                    color: active ? tokens.primaryAccent : tokens.surfaceSunken,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildStepBody(LivingFlowTokens tokens, AppSettings settings) {
    switch (_step) {
      case 0:
        return _buildWelcomeStep(tokens);
      case 1:
        if (_isWindows) return _buildWindowsTriggerStep(tokens, settings);
        if (_isDesktop) return _buildLinuxDesktopStep(tokens);
        return _buildAndroidPermissionsStep(tokens, settings);
      case 2:
        return _buildPairingAndShieldStep(tokens);
      default:
        return _buildInteractiveWorkflowStep(tokens, settings);
    }
  }

  Widget _buildWelcomeStep(LivingFlowTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IrisPill(
          label: 'Zero-Focus Loss Capture & Live Sync',
          tone: IrisTone.aqua,
          dot: true,
        ),
        const SizedBox(height: 12),
        Text(
          'Capture anything on screen, extract structured text offline, and mirror items across Windows and Android on your local Wi-Fi.',
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: tokens.inkSecondary,
          ),
        ),
        const SizedBox(height: 16),
        _GuideTile(
          icon: Icons.visibility_off_outlined,
          accent: tokens.secondaryAqua,
          title: 'Page-Focus Safe Overlays',
          subtitle:
              'Glow Box, Spotlight Sweep, and notifications never steal focus from open browsers, quizzes, or editors.',
        ),
        const SizedBox(height: 10),
        _GuideTile(
          icon: Icons.blur_on_rounded,
          accent: tokens.primaryAccent,
          title: 'Noise Shield Reconstruction',
          subtitle:
              'Brush away animated static/Noise Shield overlays in Manual mode and finish only when you confirm or press Ctrl+Wiggle.',
        ),
        const SizedBox(height: 10),
        _GuideTile(
          icon: Icons.sync_rounded,
          accent: tokens.success,
          title: 'Resilient LAN Bridge',
          subtitle:
              'Automatic mDNS/UDP discovery with 22s keepalive heartbeats and queued offline delivery.',
        ),
      ],
    );
  }

  Widget _buildWindowsTriggerStep(
    LivingFlowTokens tokens,
    AppSettings settings,
  ) {
    final wakeRunning = WindowsWakeMonitor.instance.isRunning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Global Cursor Trigger',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: tokens.inkPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Use Ctrl + mouse wiggle anywhere on Windows to summon the non-focus Glow Box — and Ctrl + Wiggle again to toggle it closed.',
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: tokens.inkSecondary,
          ),
        ),
        const SizedBox(height: 14),
        IrisSurface(
          variant: IrisSurfaceVariant.sunken,
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  IrisKbdCombo(
                    keys: settings.requireCtrlForWiggle
                        ? const ['Ctrl', 'Wiggle']
                        : const ['Wiggle'],
                    accentFirst: wakeRunning,
                  ),
                  const Spacer(),
                  IrisPill(
                    label: wakeRunning ? 'Agent Active' : 'Paused',
                    tone: wakeRunning ? IrisTone.success : IrisTone.neutral,
                    size: IrisPillSize.compact,
                    dot: true,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const IrisDivider(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Require Ctrl + wiggle',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.inkPrimary,
                          ),
                        ),
                        Text(
                          'Prevents accidental triggers during normal mousing.',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IrisSwitch(
                    value: settings.requireCtrlForWiggle,
                    onChanged: (v) async {
                      await settings.setRequireCtrlForWiggle(v);
                      await DeviceLink.instance.syncWindowsWakeBridge();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Run silently on Windows startup',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.inkPrimary,
                          ),
                        ),
                        Text(
                          'Starts hidden in tray so Ctrl+Wiggle works immediately.',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IrisSwitch(
                    value: settings.wakeAutoStartEnabled,
                    onChanged: (v) async {
                      await settings.setWakeAutoStartEnabled(v);
                      await DeviceLink.instance.syncWindowsWakeBridge();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        if (widget.onTestGlow != null) ...[
          const SizedBox(height: 12),
          IrisButton(
            label: 'Test Glow Box Overlay',
            icon: Icons.auto_awesome_rounded,
            variant: IrisButtonVariant.aqua,
            expanded: true,
            onPressed: widget.onTestGlow,
          ),
        ],
      ],
    );
  }

  Widget _buildLinuxDesktopStep(LivingFlowTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Linux Desktop Capture & OCR',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: tokens.inkPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'IRIS Link runs as a full LAN host on Linux with Tesseract layout OCR, clipboard snips, and interactive region capture.',
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: tokens.inkSecondary,
          ),
        ),
        const SizedBox(height: 14),
        _GuideTile(
          icon: Icons.document_scanner_outlined,
          accent: tokens.primaryAccent,
          title: 'Tesseract OCR Engine',
          subtitle:
              'Install tesseract-ocr (and optionally imagemagick) for local layout-aware question & MCQ recognition.',
        ),
        const SizedBox(height: 10),
        _GuideTile(
          icon: Icons.crop_free_rounded,
          accent: tokens.secondaryAqua,
          title: 'Region & Clipboard Capture',
          subtitle:
              'Supports grim+slurp / wl-clipboard (Wayland) or gnome-screenshot, spectacle, scrot & xclip (X11).',
        ),
        const SizedBox(height: 10),
        _GuideTile(
          icon: Icons.keyboard_alt_outlined,
          accent: tokens.success,
          title: 'Remote Type on PC',
          subtitle:
              'Install wtype (Wayland) or xdotool (X11) so your Android companion can type answers onto Linux.',
        ),
      ],
    );
  }

  Widget _buildAndroidPermissionsStep(
    LivingFlowTokens tokens,
    AppSettings settings,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Permissions & Sync Alerts',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: tokens.inkPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Grant camera access to scan your Windows pairing QR code and notifications to alert you whenever a desktop capture arrives.',
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: tokens.inkSecondary,
          ),
        ),
        const SizedBox(height: 14),
        IrisSurface(
          variant: IrisSurfaceVariant.sunken,
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              _PermissionRow(
                icon: Icons.camera_alt_outlined,
                title: 'Camera Access',
                subtitle: 'Used only when scanning pairing QR codes',
                granted: _perms.cameraGranted,
              ),
              const SizedBox(height: 10),
              const IrisDivider(),
              const SizedBox(height: 10),
              _PermissionRow(
                icon: Icons.notifications_active_outlined,
                title: 'Sync Notifications',
                subtitle: 'Shows discreet alerts when PC sends an item',
                granted: _perms.notificationsGranted,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: IrisButton(
                      label: _perms.allGranted
                          ? 'Permissions Granted'
                          : _checkingPerms
                              ? 'Requesting...'
                              : 'Grant Permissions',
                      icon: _perms.allGranted
                          ? Icons.check_circle_outline_rounded
                          : Icons.verified_user_outlined,
                      variant: _perms.allGranted
                          ? IrisButtonVariant.secondary
                          : IrisButtonVariant.primary,
                      expanded: true,
                      onPressed: _checkingPerms ? null : _requestPermissions,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        IrisSurface(
          variant: IrisSurfaceVariant.sunken,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Notify on incoming PC capture',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.inkPrimary,
                      ),
                    ),
                    Text(
                      'Uses custom IRIS Link status bar icon.',
                      style: TextStyle(fontSize: 12, color: tokens.inkMuted),
                    ),
                  ],
                ),
              ),
              IrisSwitch(
                value: settings.syncNotificationsEnabled,
                onChanged: (v) => settings.setSyncNotificationsEnabled(v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPairingAndShieldStep(LivingFlowTokens tokens) {
    final link = DeviceLink.instance;
    final payload =
        link.host.isRunning ? jsonEncode(link.host.pairingPayload) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _isDesktop ? 'Pair Android Companion' : 'Connect to Desktop Host',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: tokens.inkPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _isDesktop
              ? 'Keep both devices on the same Wi-Fi network and scan this code from the Android IRIS Link app.'
              : 'Ensure both devices share the same Wi-Fi. Open Mobile Link to auto-connect to a nearby PC or scan its QR code.',
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: tokens.inkSecondary,
          ),
        ),
        const SizedBox(height: 14),
        if (_isDesktop && payload != null)
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: QrImageView(
                    data: payload,
                    size: 96,
                    padding: EdgeInsets.zero,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      IrisPill(
                        label: link.isLinked
                            ? 'Linked (${link.host.connectedCompanionName ?? 'Phone'})'
                            : 'LAN Host Ready',
                        tone:
                            link.isLinked ? IrisTone.success : IrisTone.accent,
                        size: IrisPillSize.compact,
                        dot: true,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${link.host.address ?? 'Detecting IP'}:${link.host.port}',
                        style: tokens.monoStyle(
                          fontSize: 12,
                          color: tokens.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'You can also manage adapters in Pairing anytime.',
                        style: TextStyle(fontSize: 12, color: tokens.inkMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          IrisSurface(
            variant: IrisSurfaceVariant.sunken,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IrisPill(
                      label: link.isLinked
                          ? 'Connected to ${link.connectedDeviceSummary}'
                          : 'Ready to Connect',
                      tone: link.isLinked ? IrisTone.success : IrisTone.aqua,
                      dot: true,
                    ),
                    if (widget.onNavigateTab != null)
                      IrisButton(
                        label: 'Open Link',
                        variant: IrisButtonVariant.secondary,
                        size: IrisButtonSize.sm,
                        onPressed: () {
                          _finish();
                          widget.onNavigateTab!(2);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Tip: Once paired, reconnects are automatic whenever both apps are open.',
                  style: TextStyle(fontSize: 12, color: tokens.inkMuted),
                ),
              ],
            ),
          ),
        const SizedBox(height: 14),
        // Interactive Noise Shield preview card
        IrisSurface(
          variant: IrisSurfaceVariant.spotlight,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.flare_rounded,
                    size: 16,
                    color: tokens.secondaryAqua,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Interactive Noise Shield Preview',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Move your cursor over hidden lines during Spotlight Sweep to reveal clean pixels cleanly, then close via Ctrl+Wiggle, Right-Click, or Done & Send.',
                style: TextStyle(fontSize: 12, color: tokens.inkSecondary),
              ),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: () => setState(() => _spotlightPeek = !_spotlightPeek),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _spotlightPeek
                        ? tokens.acrylicElevated
                        : tokens.isDark
                            ? const Color(0xFF0A0D14)
                            : const Color(0xFFE5EAF2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _spotlightPeek
                          ? tokens.secondaryAqua
                          : tokens.acrylicBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _spotlightPeek
                              ? 'Clear Reconstruction · Tap to mask'
                              : 'Noise Shield Active · Tap to test spotlight cutout',
                          style: tokens.monoStyle(
                            fontSize: 12,
                            color: _spotlightPeek
                                ? tokens.secondaryAqua
                                : tokens.inkMuted,
                          ),
                        ),
                      ),
                      Icon(
                        _spotlightPeek
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        size: 16,
                        color: tokens.secondaryAqua,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInteractiveWorkflowStep(
    LivingFlowTokens tokens,
    AppSettings settings,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IrisPill(
          label: 'All Set',
          tone: IrisTone.success,
          dot: true,
        ),
        const SizedBox(height: 10),
        Text(
          'Your IRIS Link workspace is ready',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: tokens.inkPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _isWindows
              ? 'Spotlight Sweep defaults to Manual finish so overlays stay open until you press Done & OCR, Esc, Right-Click, or Ctrl+Wiggle.'
              : _isDesktop
                  ? 'Captured regions, clipboard images, and imported screenshots are OCR-analyzed locally and synced straight to your paired phone.'
                  : 'Captured items stream straight into History, and your own mobile photo or manual OCR captures sync back to Desktop automatically.',
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: tokens.inkSecondary,
          ),
        ),
        const SizedBox(height: 14),
        IrisSurface(
          variant: IrisSurfaceVariant.sunken,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ShortcutLine(
                badge: _isWindows
                    ? 'Ctrl + Wiggle'
                    : _isDesktop
                        ? 'Select Region'
                        : 'Swipe / Capture',
                label: _isWindows
                    ? 'Open Glow Box overlay or toggle an open overlay closed'
                    : _isDesktop
                        ? 'Grab any screen region or clipboard image with OCR'
                        : 'Capture questions or inspect structured solutions',
              ),
              const SizedBox(height: 9),
              _ShortcutLine(
                badge: _isWindows ? 'Sweep · Manual' : 'Auto Sync',
                label: _isWindows
                    ? 'Brushes away animated Noise Shield masks without timing out'
                    : 'Streams items between Desktop Host and Android automatically',
              ),
              const SizedBox(height: 9),
              _ShortcutLine(
                badge: 'Settings',
                label: 'Reopen this interactive guide anytime from Settings',
              ),
            ],
          ),
        ),
        if (_isWindows && widget.onTestSweep != null) ...[
          const SizedBox(height: 14),
          IrisButton(
            label: 'Try Spotlight Sweep Now',
            icon: Icons.flare_rounded,
            variant: IrisButtonVariant.primary,
            expanded: true,
            onPressed: () {
              _finish();
              widget.onTestSweep!();
            },
          ),
        ],
      ],
    );
  }

  Widget _buildFooter(LivingFlowTokens tokens) {
    final isLast = _step == _totalSteps - 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
      child: Row(
        children: [
          if (_step > 0)
            IrisButton(
              label: 'Back',
              variant: IrisButtonVariant.ghost,
              size: IrisButtonSize.sm,
              onPressed: () => setState(() => _step--),
            )
          else
            IrisButton(
              label: 'Skip',
              variant: IrisButtonVariant.ghost,
              size: IrisButtonSize.sm,
              onPressed: _finish,
            ),
          const Spacer(),
          IrisButton(
            label: isLast ? 'Get Started' : 'Continue',
            icon: isLast ? Icons.check_rounded : Icons.arrow_forward_rounded,
            variant: IrisButtonVariant.primary,
            size: IrisButtonSize.md,
            onPressed: () {
              if (isLast) {
                _finish();
              } else {
                setState(() => _step++);
              }
            },
          ),
        ],
      ),
    );
  }
}

class _GuideTile extends StatelessWidget {
  const _GuideTile({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return IrisSurface(
      variant: IrisSurfaceVariant.sunken,
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: tokens.isDark ? 0.16 : 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.inkPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.42,
                    color: tokens.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.granted,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool granted;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Row(
      children: [
        Icon(
          icon,
          size: 19,
          color: granted ? tokens.success : tokens.inkSecondary,
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.inkPrimary,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, color: tokens.inkMuted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IrisPill(
          label: granted ? 'Allowed' : 'Needed',
          tone: granted ? IrisTone.success : IrisTone.warning,
          size: IrisPillSize.compact,
          dot: true,
        ),
      ],
    );
  }
}

class _ShortcutLine extends StatelessWidget {
  const _ShortcutLine({required this.badge, required this.label});

  final String badge;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = LivingFlowTokens.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 108),
          child: IrisPill(
            label: badge,
            tone: IrisTone.accent,
            size: IrisPillSize.compact,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              height: 1.42,
              color: tokens.inkSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
