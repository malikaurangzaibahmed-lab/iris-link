import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import '../models/collected_question.dart';
import '../models/collection_session.dart';
import 'app_settings.dart';
import 'collection_store.dart';
import 'companion_platform.dart';
import 'lan_client.dart';
import 'lan_host.dart';
import 'layout_ocr_service.dart';
import 'question_extractor.dart';
import 'wake_gesture_service.dart';
import 'windows_capture_service.dart';

class FluidCloudNotice {
  const FluidCloudNotice({
    required this.title,
    required this.subtitle,
    this.isBusy = false,
  });

  final String title;
  final String subtitle;
  final bool isBusy;
}

/// App-lifetime connection & silent-capture coordinator uniting Windows Host
/// and Android Companion.
class DeviceLink extends ChangeNotifier {
  DeviceLink._() {
    host.addListener(notifyListeners);
    client.addListener(notifyListeners);
    host.onActivity = (title, sub) => pulseNotice(title: title, subtitle: sub);
    host.onRemoteTypeRequest = _handleIncomingRemoteTypeRequest;
    client.onActivity =
        (title, sub) => pulseNotice(title: title, subtitle: sub);
    client.onRemoteTypeStatus = _handleRemoteTypeStatus;
  }

  static final DeviceLink instance = DeviceLink._();

  final LanHost host = LanHost();
  final LanClient client = LanClient();
  final WindowsCaptureService _captureService = WindowsCaptureService();
  final LayoutOcrService _ocrService = LayoutOcrService();

  FluidCloudNotice? _activeNotice;
  Timer? _noticeTimer;
  bool _pipelineInitialized = false;
  bool _ingestingCapture = false;
  String _activeOcrEngineLabel = 'Auto';

  String? _stagedAutoTypeText;
  int _stagedAutoTypeDelayMs = 46;
  String _remoteAutoTypeStatus = 'idle'; // 'idle'|'armed'|'typing'|'done'|'cancelled'
  String _remoteAutoTypeDetail = '';

  bool _linuxTypingActive = false;
  bool _linuxTypingCancelled = false;

  void Function(CollectedQuestion question)? onBackgroundCaptureProcessed;

  FluidCloudNotice? get activeNotice => _activeNotice;
  bool get isIngestingCapture => _ingestingCapture;
  String get activeOcrEngineLabel => _activeOcrEngineLabel;
  String? get stagedAutoTypeText => _stagedAutoTypeText;
  String get remoteAutoTypeStatus => _remoteAutoTypeStatus;
  String get remoteAutoTypeDetail => _remoteAutoTypeDetail;

  bool get isLinked =>
      client.isConnected || (host.isRunning && host.connectedClients > 0);

  bool get isHosting => host.isRunning;

  String get connectedDeviceSummary {
    if (client.isConnected) {
      final rtt = client.lastRttMs;
      final rttTag = rtt != null ? ' · ${rtt}ms' : '';
      return '${client.connectedHostName ?? 'Windows PC'} (${client.connectedEndpoint}$rttTag)';
    }
    if (host.isRunning && host.connectedClients > 0) {
      return host.connectedCompanionName ??
          '${host.connectedClients} companion device${host.connectedClients == 1 ? '' : 's'}';
    }
    return 'Not paired';
  }

  String get statusLabel {
    if (client.isConnected) {
      final rtt = client.lastRttMs;
      final latency = rtt != null ? ' · ${rtt}ms' : '';
      return 'Linked · ${client.connectedHostName ?? client.connectedEndpoint}$latency';
    }
    if (client.state == LinkConnectionState.connecting) {
      return 'Connecting to Windows…';
    }
    if (client.isScanning) {
      return 'Scanning Wi-Fi for PC…';
    }
    if (host.isRunning) {
      final peers = host.connectedClients;
      if (peers > 0) {
        return 'Live Sync · ${host.connectedCompanionName ?? '$peers linked'}';
      }
      return 'Hosting · ${host.address}:${host.port}';
    }
    return 'Ready · Offline Collection';
  }

  Future<void> initializePipeline({
    List<String> initialIngestPaths = const [],
  }) async {
    if (_pipelineInitialized) return;
    _pipelineInitialized = true;

    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }

    _activeOcrEngineLabel = await LayoutOcrService.probeActiveEngineLabel();
    notifyListeners();

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      // Auto-start persistent desktop LAN host immediately on app launch.
      try {
        await host.start(silent: true);
      } catch (_) {}

      if (Platform.isWindows) {
        await syncWindowsWakeBridge();
      }

      for (final path in initialIngestPaths) {
        await processSilentCaptureFile(path);
      }
    } else if (Platform.isAndroid || Platform.isIOS) {
      unawaited(() async {
        final display = await CompanionPlatform.getDeviceDisplayName();
        if (display != null && display.trim().isNotEmpty) {
          await AppSettings.instance.applyDefaultDeviceNameIfUnset(display);
        }
        await client.startDiscovery();
        await client.tryAutoReconnectFromSettings();
      }());
    }
  }

  Future<void> syncWindowsWakeBridge() async {
    if (kIsWeb ||
        !Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final settings = AppSettings.instance;
    await WindowsWakeMonitor.instance.sync(
      enabled: settings.wakeGestureEnabled,
      autoStart: settings.wakeAutoStartEnabled,
      hideOnClose: settings.hideToTrayOnClose,
      requireCtrl: settings.requireCtrlForWiggle,
      spotlightMode: settings.spotlightWiggleDefault,
      sweepSeconds: settings.spotlightSweepSeconds,
      onCaptureIngest: processSilentCaptureFile,
      onRemoteAutoTypeWiggle: triggerStagedAutoType,
      onTypingDone: _handleTypingDone,
      onExternalConfigChanged:
          (enabled, autoStart, requireCtrl, spotlightMode) async {
        await AppSettings.instance.syncWakeFromNative(
          enabled: enabled,
          autoStart: autoStart,
          requireCtrl: requireCtrl,
          spotlightMode: spotlightMode,
        );
      },
    );
    await WindowsWakeMonitor.instance.applyAiPopupConfig(
      url: settings.aiPopupUrl,
      presetPrompt: settings.aiPopupPrompt,
      autoSubmit: settings.aiPopupAutoSubmit,
      excludeFromCapture: settings.aiPopupExcludeFromCapture,
      darkMode: settings.themeMode != ThemeMode.light,
      persistSession: settings.aiPopupPersistSession,
    );
  }

  /// Processes a wiggle-captured PNG silently in the background (without
  /// pulling the desktop window to the front), extracts question/MCQ via OCR,
  /// saves to the active session, and sends/queues to paired mobile.
  Future<CollectedQuestion?> processSilentCaptureFile(
    String pngPath, {
    String captureMethod = 'wiggle-region',
  }) async {
    if (pngPath.trim().isEmpty || !File(pngPath).existsSync()) return null;

    _ingestingCapture = true;
    notifyListeners();
    pulseNotice(
      title: 'Processing region OCR',
      subtitle: 'Extracting text & syncing to mobile…',
      isBusy: true,
    );

    try {
      final asset = await _captureService.ingestExistingImageFile(
        pngPath,
        captureMethod: captureMethod,
        preprocessForNoise: AppSettings.instance.noiseAwarePreprocessing,
      );
      if (asset == null) {
        clearNotice();
        return null;
      }

      final ocr = await _ocrService.recognize(asset.ocrInputPath);
      final draft = QuestionExtractor.extract(ocr);
      final session = await CollectionStore.instance.ensureActiveSession();
      broadcastSession(session);

      final question = CollectedQuestion.create(
        sessionId: session.id,
        originalImagePath: asset.originalPath,
        originalImageBase64: asset.originalBase64,
        questionText: draft.questionText,
        rawOcrText: draft.rawOcrText,
        questionType: draft.questionType,
        options: draft.options,
        visibleAnswer: draft.visibleAnswer,
        answerProvenance: draft.answerProvenance,
        ocrConfidence: draft.ocrConfidence,
        processingStatus: draft.processingStatus,
        ocrEngine: ocr.engine,
        captureMethod: asset.captureMethod,
        reviewNotes: draft.reviewNotes,
        tags: const ['Wiggle'],
      );

      await CollectionStore.instance.upsertQuestion(question);
      final sent = await dispatchQuestion(question);
      onBackgroundCaptureProcessed?.call(question);

      if (AppSettings.instance.aiPopupEnabled) {
        await showAiPopupForCapture(
          pngPath: asset.originalPath,
          ocrText: draft.questionText,
        );
      }

      final confPct = (question.ocrConfidence * 100).round();
      await WindowsWakeMonitor.instance.showCaptureToast(
        title: sent
            ? 'Sent to mobile ($confPct% OCR)'
            : 'Saved & queued ($confPct% OCR)',
        subtitle: question.displayHeadline,
        isAccent: true,
      );

      return question;
    } catch (e) {
      clearNotice();
      await WindowsWakeMonitor.instance.showCaptureToast(
        title: 'OCR warning',
        subtitle: e.toString().replaceFirst('Bad state: ', ''),
        isAccent: false,
      );
      return null;
    } finally {
      _ingestingCapture = false;
      notifyListeners();
    }
  }

  void pulseNotice({
    required String title,
    required String subtitle,
    bool isBusy = false,
    Duration duration = const Duration(seconds: 3),
  }) {
    _noticeTimer?.cancel();
    _activeNotice = FluidCloudNotice(
      title: title,
      subtitle: subtitle,
      isBusy: isBusy,
    );
    notifyListeners();
    if (!isBusy) {
      _noticeTimer = Timer(duration, () {
        _activeNotice = null;
        notifyListeners();
      });
    }
  }

  void clearNotice() {
    _noticeTimer?.cancel();
    if (_activeNotice != null) {
      _activeNotice = null;
      notifyListeners();
    }
  }

  void broadcastSession(CollectionSession session) {
    if (host.isRunning && host.connectedClients > 0) {
      host.broadcastSession(session);
    }
  }

  /// Sends a newly captured question from Windows to paired Android, or queues it offline.
  /// Always queues until Android sends back `question.ack` for guaranteed delivery.
  Future<bool> dispatchQuestion(
    CollectedQuestion question, {
    bool isUpdate = false,
  }) async {
    await CollectionStore.instance.queueTransfer(question.id);

    if (host.isRunning && host.connectedClients > 0) {
      final sent = await host.broadcastQuestion(question, isUpdate: isUpdate);
      if (sent) {
        pulseNotice(
          title: isUpdate ? 'Updated on mobile' : 'Sent to mobile',
          subtitle: question.displayHeadline,
        );
        return true;
      }
    }
    if (client.isConnected && isUpdate) {
      try {
        client.sendQuestionUpdate(question);
        await CollectionStore.instance.markTransferred(question.id);
        pulseNotice(
          title: 'Correction synced',
          subtitle: question.displayHeadline,
        );
        return true;
      } catch (_) {}
    }

    pulseNotice(
      title: 'Saved & queued for sync',
      subtitle: question.displayHeadline,
    );
    return false;
  }

  Future<int> flushPending() async {
    var sentCount = 0;
    final activeSession = CollectionStore.instance.activeSession;
    if (activeSession != null && host.isRunning && host.connectedClients > 0) {
      host.broadcastSession(activeSession);
    }

    for (final q in CollectionStore.instance.pendingTransferQuestions) {
      if (host.isRunning && host.connectedClients > 0) {
        if (await host.broadcastQuestion(q)) {
          sentCount++;
        }
      } else if (client.isConnected) {
        try {
          client.sendQuestionUpdate(q);
          await CollectionStore.instance.markTransferred(q.id);
          sentCount++;
        } catch (_) {}
      }
    }
    if (sentCount > 0) {
      pulseNotice(
        title: 'Synced $sentCount capture${sentCount == 1 ? '' : 's'}',
        subtitle: 'Transfer queue flushed',
      );
    }
    return sentCount;
  }

  Future<void> showAiPopupForCapture({
    required String pngPath,
    required String ocrText,
  }) async {
    if (kIsWeb ||
        !Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final settings = AppSettings.instance;
    await WindowsWakeMonitor.instance.showAiPopupCapture(
      pngPath: pngPath,
      ocrText: ocrText,
      url: settings.aiPopupUrl,
      presetPrompt: settings.aiPopupPrompt,
      autoSubmit: settings.aiPopupAutoSubmit,
      excludeFromCapture: settings.aiPopupExcludeFromCapture,
      darkMode: settings.themeMode != ThemeMode.light,
      persistSession: settings.aiPopupPersistSession,
    );
  }

  Future<void> openAiPopupWindow() async {
    if (kIsWeb ||
        !Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final settings = AppSettings.instance;
    await WindowsWakeMonitor.instance.openAiPopup(
      url: settings.aiPopupUrl,
      presetPrompt: settings.aiPopupPrompt,
      autoSubmit: settings.aiPopupAutoSubmit,
      excludeFromCapture: settings.aiPopupExcludeFromCapture,
      darkMode: settings.themeMode != ThemeMode.light,
      persistSession: settings.aiPopupPersistSession,
    );
  }

  Future<void> _handleIncomingRemoteTypeRequest(
    String text,
    String mode,
    int charDelayMs,
  ) async {
    final delay = charDelayMs.clamp(10, 220);

    if (mode == 'cancel') {
      await cancelStagedAutoType();
      return;
    }
    if (text.isEmpty) return;

    if (mode == 'instant') {
      _stagedAutoTypeText = null;
      _stagedAutoTypeDelayMs = delay;
      if (Platform.isLinux) {
        unawaited(_startTypingOnLinux(text, delay, initialPauseMs: 180));
        return;
      }
      await WindowsWakeMonitor.instance.setAutoTypeArmed(false);
      await _startTypingOnWindows(text, delay, initialPauseMs: 120);
      return;
    }

    _stagedAutoTypeText = text;
    _stagedAutoTypeDelayMs = delay;
    _remoteAutoTypeStatus = 'armed';
    _remoteAutoTypeDetail = Platform.isWindows
        ? 'Armed (${text.length} chars) · Wiggle mouse in target box'
        : 'Staged (${text.length} chars) · Use Type Now on phone';
    notifyListeners();

    if (Platform.isWindows) {
      await WindowsWakeMonitor.instance.setAutoTypeArmed(true);
    }
    host.broadcastRemoteTypeStatus(
      status: 'armed',
      detail: Platform.isWindows
          ? 'Wiggle cursor in target PC box (${text.length} chars)'
          : 'Staged on desktop · Use Type Now to type (${text.length} chars)',
    );
    pulseNotice(
      title: 'Auto-Type armed',
      subtitle: Platform.isWindows
          ? '${text.length} chars · Wiggle in box'
          : '${text.length} chars staged',
    );
    if (Platform.isWindows) {
      final hint = AppSettings.instance.requireCtrlForWiggle
          ? 'Wiggle cursor (without Ctrl) in target box · Esc stops'
          : 'Wiggle cursor inside target box · Esc stops';
      await WindowsWakeMonitor.instance.showCaptureToast(
        title: 'Auto-Type ready (${text.length} chars)',
        subtitle: hint,
        isAccent: true,
      );
    }
  }

  Future<void> triggerStagedAutoType() async {
    final text = _stagedAutoTypeText;
    if (text == null || text.isEmpty) return;
    _stagedAutoTypeText = null;
    if (Platform.isLinux) {
      await _startTypingOnLinux(text, _stagedAutoTypeDelayMs, initialPauseMs: 220);
      return;
    }
    await WindowsWakeMonitor.instance.setAutoTypeArmed(false);
    await _startTypingOnWindows(
      text,
      _stagedAutoTypeDelayMs,
      initialPauseMs: 220,
    );
  }

  Future<void> _startTypingOnLinux(
    String text,
    int delayMs, {
    int initialPauseMs = 180,
  }) async {
    _linuxTypingCancelled = false;
    _linuxTypingActive = true;
    _remoteAutoTypeStatus = 'typing';
    _remoteAutoTypeDetail = 'Typing ${text.length} chars letter-by-letter…';
    notifyListeners();
    host.broadcastRemoteTypeStatus(
      status: 'typing',
      detail: 'Typing ${text.length} chars letter-by-letter on Linux…',
    );
    pulseNotice(
      title: 'Auto-typing on Linux',
      subtitle: '${text.length} chars (${delayMs}ms/char)',
      isBusy: true,
    );

    final isWayland = (Platform.environment['WAYLAND_DISPLAY'] ?? '').isNotEmpty ||
        Platform.environment['XDG_SESSION_TYPE'] == 'wayland';
    String? typingBin;
    if (isWayland && (await Process.run('which', ['wtype'])).exitCode == 0) {
      typingBin = 'wtype';
    } else if ((await Process.run('which', ['xdotool'])).exitCode == 0) {
      typingBin = 'xdotool';
    } else if ((await Process.run('which', ['wtype'])).exitCode == 0) {
      typingBin = 'wtype';
    }

    if (typingBin == null) {
      _linuxTypingActive = false;
      _remoteAutoTypeStatus = 'cancelled';
      _remoteAutoTypeDetail =
          'Install xdotool (X11) or wtype (Wayland) for Linux typing';
      notifyListeners();
      host.broadcastRemoteTypeStatus(
        status: 'cancelled',
        detail: _remoteAutoTypeDetail,
      );
      clearNotice();
      return;
    }

    await Future<void>.delayed(Duration(milliseconds: initialPauseMs));
    var typed = 0;
    for (final rune in text.runes) {
      if (_linuxTypingCancelled) break;
      final ch = String.fromCharCode(rune);
      if (typingBin == 'wtype') {
        if (ch == '\n' || ch == '\r') {
          await Process.run('wtype', ['-k', 'Return']);
        } else if (ch == '\t') {
          await Process.run('wtype', ['-k', 'Tab']);
        } else {
          await Process.run('wtype', [ch]);
        }
      } else {
        if (ch == '\n' || ch == '\r') {
          await Process.run('xdotool', ['key', '--clearmodifiers', 'Return']);
        } else if (ch == '\t') {
          await Process.run('xdotool', ['key', '--clearmodifiers', 'Tab']);
        } else {
          await Process.run(
            'xdotool',
            ['type', '--clearmodifiers', '--delay', '0', '--', ch],
          );
        }
      }
      typed++;
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }

    final cancelled = _linuxTypingCancelled;
    _linuxTypingActive = false;
    _handleTypingDone(typed, cancelled);
  }

  Future<void> _startTypingOnWindows(
    String text,
    int delayMs, {
    int initialPauseMs = 160,
  }) async {
    _remoteAutoTypeStatus = 'typing';
    _remoteAutoTypeDetail = 'Typing ${text.length} chars letter-by-letter…';
    notifyListeners();
    host.broadcastRemoteTypeStatus(
      status: 'typing',
      detail: 'Typing ${text.length} chars on PC…',
    );
    pulseNotice(
      title: 'Auto-typing on PC',
      subtitle: '${text.length} chars · Esc to stop',
      isBusy: true,
    );
    await WindowsWakeMonitor.instance.showCaptureToast(
      title: 'Typing letter-by-letter…',
      subtitle: '${text.length} chars · Press Esc to stop',
      isAccent: true,
    );
    await WindowsWakeMonitor.instance.simulateKeystrokeTyping(
      text: text,
      charDelayMs: delayMs,
      initialPauseMs: initialPauseMs,
    );
  }

  void _handleTypingDone(int typedChars, bool cancelled) {
    _remoteAutoTypeStatus = cancelled ? 'cancelled' : 'done';
    _remoteAutoTypeDetail = cancelled
        ? 'Stopped after $typedChars chars'
        : 'Typed $typedChars chars letter-by-letter';
    notifyListeners();

    host.broadcastRemoteTypeStatus(
      status: _remoteAutoTypeStatus,
      detail: _remoteAutoTypeDetail,
    );
    pulseNotice(
      title: cancelled ? 'Auto-type stopped' : 'Typed $typedChars chars',
      subtitle: _remoteAutoTypeDetail,
    );
    unawaited(WindowsWakeMonitor.instance.showCaptureToast(
      title: cancelled ? 'Auto-type stopped' : 'Typed $typedChars chars',
      subtitle: cancelled
          ? 'Stopped after $typedChars characters'
          : 'Completed letter-by-letter input',
      isAccent: !cancelled,
    ));
  }

  Future<void> cancelStagedAutoType() async {
    _stagedAutoTypeText = null;
    if (_linuxTypingActive) {
      _linuxTypingCancelled = true;
    }
    _remoteAutoTypeStatus = 'cancelled';
    _remoteAutoTypeDetail = 'Cancelled';
    notifyListeners();
    if (Platform.isWindows) {
      await WindowsWakeMonitor.instance.setAutoTypeArmed(false);
      await WindowsWakeMonitor.instance.stopKeystrokeTyping();
    }
    host.broadcastRemoteTypeStatus(
      status: 'cancelled',
      detail: 'Auto-type stopped',
    );
    clearNotice();
  }

  void _handleRemoteTypeStatus(String status, String detail) {
    _remoteAutoTypeStatus = status;
    _remoteAutoTypeDetail = detail;
    notifyListeners();
  }

  /// Sends mobile-pasted/entered text to the connected Windows PC for real
  /// letter-by-letter keyboard typing (`'wiggle'` arm or `'instant'` immediate,
  /// or `'cancel'` to stop/disarm).
  void sendRemoteAutoType({
    required String text,
    String typingMode = 'wiggle',
    int charDelayMs = 46,
  }) {
    if (typingMode == 'cancel') {
      client.sendRemoteTypeRequest(text: '', typingMode: 'cancel');
      _remoteAutoTypeStatus = 'cancelled';
      _remoteAutoTypeDetail = 'Cancelled';
      notifyListeners();
      return;
    }
    client.sendRemoteTypeRequest(
      text: text,
      typingMode: typingMode,
      charDelayMs: charDelayMs,
    );
    _remoteAutoTypeStatus = typingMode == 'wiggle' ? 'armed' : 'typing';
    _remoteAutoTypeDetail = typingMode == 'wiggle'
        ? 'Armed · Wiggle cursor on PC to type (${text.length} chars)'
        : 'Typing ${text.length} chars on PC…';
    notifyListeners();
  }
}
