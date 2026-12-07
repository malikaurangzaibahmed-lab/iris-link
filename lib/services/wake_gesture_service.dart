import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Pure-Dart 2D vector-reversal + peak-tracking cursor-wiggle detector.
///
/// Supports horizontal, vertical, diagonal, and rapid back-and-forth shaking
/// while rejecting smooth linear or curved pointer movement.
class CursorWiggleDetector {
  CursorWiggleDetector({
    this.requiredReversals = 4,
    this.minSegmentDistance = 18.0,
    this.window = const Duration(milliseconds: 900),
    this.cooldown = const Duration(milliseconds: 1600),
    this.idleReset = const Duration(milliseconds: 420),
  });

  final int requiredReversals;
  final double minSegmentDistance;
  final Duration window;
  final Duration cooldown;
  final Duration idleReset;

  Offset? _anchor;
  double _dirX = 0;
  double _dirY = 0;
  bool _hasDir = false;
  DateTime? _lastSampleTime;
  final List<DateTime> _reversals = <DateTime>[];
  DateTime? _lastTrigger;

  void reset() {
    _anchor = null;
    _dirX = 0;
    _dirY = 0;
    _hasDir = false;
    _lastSampleTime = null;
    _reversals.clear();
  }

  /// Feeds a pointer sample at [point] and [timestamp].
  /// Returns `true` when a deliberate wiggle gesture is detected.
  bool addSample(Offset point, DateTime timestamp) {
    if (_lastTrigger != null &&
        timestamp.difference(_lastTrigger!) < cooldown) {
      _anchor = point;
      _hasDir = false;
      _reversals.clear();
      _lastSampleTime = timestamp;
      return false;
    }

    if (_anchor == null ||
        (_lastSampleTime != null &&
            timestamp.difference(_lastSampleTime!) > idleReset)) {
      _anchor = point;
      _hasDir = false;
      _reversals.clear();
      _lastSampleTime = timestamp;
      return false;
    }
    _lastSampleTime = timestamp;

    // Prune stale reversals outside the sliding window.
    _reversals.removeWhere((t) => timestamp.difference(t) > window);

    final dx = point.dx - _anchor!.dx;
    final dy = point.dy - _anchor!.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < 1.0) return false;

    final ux = dx / dist;
    final uy = dy / dist;

    if (!_hasDir) {
      if (dist >= minSegmentDistance) {
        _dirX = ux;
        _dirY = uy;
        _hasDir = true;
        _anchor = point;
      }
      return false;
    }

    final dot = ux * _dirX + uy * _dirY;

    if (dist >= minSegmentDistance && dot <= -0.15) {
      _dirX = ux;
      _dirY = uy;
      _anchor = point;
      _reversals.add(timestamp);
      if (_reversals.length >= requiredReversals) {
        _lastTrigger = timestamp;
        reset();
        return true;
      }
      return false;
    }

    if (dist >= minSegmentDistance) {
      _dirX = ux;
      _dirY = uy;
      _anchor = point;
      return false;
    }

    if (dot >= 0.55) {
      _anchor = point;
    }

    return false;
  }
}

class NativeWinRtOcrWord {
  const NativeWinRtOcrWord({
    required this.text,
    required this.left,
    required this.top,
    required this.height,
  });

  final String text;
  final int left;
  final int top;
  final int height;
}

class NativeWinRtOcrLine {
  const NativeWinRtOcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.height,
    required this.words,
  });

  final String text;
  final int left;
  final int top;
  final int height;
  final List<NativeWinRtOcrWord> words;
}

class NativeWinRtOcrResult {
  const NativeWinRtOcrResult({
    required this.success,
    required this.fullText,
    required this.languageTag,
    required this.lines,
    this.error,
  });

  final bool success;
  final String fullText;
  final String languageTag;
  final List<NativeWinRtOcrLine> lines;
  final String? error;
}

/// Native Win32 bridge for universal cursor-wiggle glow capture, WinRT OCR,
/// GDI+ image preprocessing, tray visibility, and floating desktop toasts.
class WindowsWakeMonitor extends ChangeNotifier {
  WindowsWakeMonitor._();
  static final WindowsWakeMonitor instance = WindowsWakeMonitor._();

  static const _channel = MethodChannel('com.irislink/wake');

  static bool get _isSupportedPlatform {
    if (kIsWeb || !Platform.isWindows) return false;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
    return true;
  }

  bool _handlerRegistered = false;
  bool _agentRunning = false;
  bool _hookActive = false;
  final List<String> _pendingIngests = [];

  VoidCallback? _onWake;
  Future<void> Function(String path)? _onCaptureIngest;
  VoidCallback? _onRemoteAutoTypeWiggle;
  void Function(int typedChars, bool cancelled)? _onTypingDone;
  void Function(
      bool enabled, bool autoStart, bool requireCtrl, bool spotlightMode)?
      _onExternalConfigChanged;

  bool get agentRunning => _agentRunning;
  bool get hookActive => _hookActive;
  bool get isRunning => _hookActive || _agentRunning;

  void ensureHandlerRegistered() {
    if (!_isSupportedPlatform || _handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWakeTriggered') {
        _onWake?.call();
      } else if (call.method == 'onRemoteAutoTypeWiggle') {
        _onRemoteAutoTypeWiggle?.call();
      } else if (call.method == 'onTypingDone') {
        final args = call.arguments as Map?;
        final typed = (args?['typedChars'] as num?)?.toInt() ?? 0;
        final cancelled = (args?['cancelled'] as bool?) ?? false;
        _onTypingDone?.call(typed, cancelled);
      } else if (call.method == 'onCaptureIngest') {
        final args = call.arguments as Map?;
        final path = args?['path'] as String?;
        if (path != null && path.isNotEmpty) {
          if (_onCaptureIngest != null) {
            await _onCaptureIngest!(path);
          } else {
            _pendingIngests.add(path);
          }
        }
      } else if (call.method == 'onExternalConfigChanged') {
        final args = call.arguments as Map?;
        final enabled = (args?['enabled'] as bool?) ?? true;
        final autoStart = (args?['autoStart'] as bool?) ?? true;
        final requireCtrl = (args?['requireCtrl'] as bool?) ?? true;
        final spotlightMode = (args?['spotlightMode'] as bool?) ?? false;
        _onExternalConfigChanged?.call(
            enabled, autoStart, requireCtrl, spotlightMode);
      }
    });
  }

  Future<void> sync({
    required bool enabled,
    bool autoStart = true,
    bool hideOnClose = true,
    bool requireCtrl = true,
    bool spotlightMode = false,
    int sweepSeconds = 4,
    VoidCallback? onWake,
    Future<void> Function(String path)? onCaptureIngest,
    VoidCallback? onRemoteAutoTypeWiggle,
    void Function(int typedChars, bool cancelled)? onTypingDone,
    void Function(
            bool enabled, bool autoStart, bool requireCtrl, bool spotlightMode)?
        onExternalConfigChanged,
  }) async {
    _onWake = onWake ?? _onWake;
    _onCaptureIngest = onCaptureIngest ?? _onCaptureIngest;
    _onRemoteAutoTypeWiggle =
        onRemoteAutoTypeWiggle ?? _onRemoteAutoTypeWiggle;
    _onTypingDone = onTypingDone ?? _onTypingDone;
    _onExternalConfigChanged =
        onExternalConfigChanged ?? _onExternalConfigChanged;

    if (!_isSupportedPlatform) return;
    ensureHandlerRegistered();

    if (_onCaptureIngest != null && _pendingIngests.isNotEmpty) {
      final copy = List<String>.from(_pendingIngests);
      _pendingIngests.clear();
      for (final p in copy) {
        await _onCaptureIngest!(p);
      }
    }

    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'syncWakeConfig',
        {
          'enabled': enabled,
          'autoStart': autoStart,
          'hideOnClose': hideOnClose,
          'requireCtrl': requireCtrl,
          'spotlightMode': spotlightMode,
          'sweepSeconds': sweepSeconds,
        },
      );
      _agentRunning = (res?['agentRunning'] as bool?) ?? false;
      _hookActive = (res?['hookActive'] as bool?) ?? false;
      notifyListeners();
    } catch (_) {}
  }

  Future<String?> captureRegionNative({
    int hoverDelayMs = 0,
    bool hideWindow = true,
    String hintText = '',
  }) async {
    if (!_isSupportedPlatform) return null;
    ensureHandlerRegistered();
    return _channel.invokeMethod<String>('captureRegionNative', {
      'hoverDelayMs': hoverDelayMs,
      'hideWindow': hideWindow,
      'hintText': hintText,
    });
  }

  Future<String?> captureSpotlightNative({
    int durationMs = 4000,
    bool hideWindow = true,
    String hintText = '',
  }) async {
    if (!_isSupportedPlatform) return null;
    ensureHandlerRegistered();
    return _channel.invokeMethod<String>('captureSpotlightNative', {
      'durationMs': durationMs,
      'hideWindow': hideWindow,
      'hintText': hintText,
    });
  }

  Future<String?> preprocessImageNative({
    required String inputPath,
    String? outputPath,
  }) async {
    if (!_isSupportedPlatform) return null;
    try {
      return await _channel.invokeMethod<String>('preprocessImageNative', {
        'inputPath': inputPath,
        if (outputPath != null) 'outputPath': outputPath,
      });
    } catch (_) {
      return null;
    }
  }

  Future<NativeWinRtOcrResult?> recognizeImageNative(String imagePath) async {
    if (!_isSupportedPlatform) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'recognizeImageNative',
        {'imagePath': imagePath},
      );
      if (res == null) return null;
      final rawLines = (res['lines'] as List?) ?? const [];
      final lines = rawLines.map((entry) {
        final lm = Map<String, dynamic>.from(entry as Map);
        final rawWords = (lm['words'] as List?) ?? const [];
        final words = rawWords.map((w) {
          final wm = Map<String, dynamic>.from(w as Map);
          return NativeWinRtOcrWord(
            text: (wm['text'] as String?) ?? '',
            left: (wm['left'] as num?)?.toInt() ?? 0,
            top: (wm['top'] as num?)?.toInt() ?? 0,
            height: (wm['height'] as num?)?.toInt() ?? 18,
          );
        }).toList();
        return NativeWinRtOcrLine(
          text: (lm['text'] as String?) ?? '',
          left: (lm['left'] as num?)?.toInt() ?? 0,
          top: (lm['top'] as num?)?.toInt() ?? 0,
          height: (lm['height'] as num?)?.toInt() ?? 18,
          words: words,
        );
      }).toList();

      return NativeWinRtOcrResult(
        success: (res['success'] as bool?) ?? false,
        fullText: (res['fullText'] as String?) ?? '',
        languageTag: (res['languageTag'] as String?) ?? 'en-US',
        lines: lines,
        error: res['error'] as String?,
      );
    } catch (e) {
      return NativeWinRtOcrResult(
        success: false,
        fullText: '',
        languageTag: '',
        lines: const [],
        error: e.toString(),
      );
    }
  }

  Future<void> showCaptureToast({
    required String title,
    required String subtitle,
    bool isAccent = true,
  }) async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('showCaptureToast', {
        'title': title,
        'subtitle': subtitle,
        'isAccent': isAccent,
      });
    } catch (_) {}
  }

  Future<void> showAiPopupCapture({
    required String pngPath,
    String ocrText = '',
    String url = 'https://chatgpt.com/?temporary-chat=true',
    String presetPrompt = 'Answer only',
    bool autoSubmit = true,
    bool excludeFromCapture = true,
    bool darkMode = true,
    bool persistSession = true,
  }) async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('showAiPopupCapture', {
        'pngPath': pngPath,
        'ocrText': ocrText,
        'url': url,
        'presetPrompt': presetPrompt,
        'autoSubmit': autoSubmit,
        'excludeFromCapture': excludeFromCapture,
        'darkMode': darkMode,
        'persistSession': persistSession,
      });
    } catch (_) {}
  }

  Future<void> openAiPopup({
    String url = 'https://chatgpt.com/?temporary-chat=true',
    String presetPrompt = 'Answer only',
    bool autoSubmit = true,
    bool excludeFromCapture = true,
    bool darkMode = true,
    bool persistSession = true,
  }) async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('openAiPopup', {
        'url': url,
        'presetPrompt': presetPrompt,
        'autoSubmit': autoSubmit,
        'excludeFromCapture': excludeFromCapture,
        'darkMode': darkMode,
        'persistSession': persistSession,
      });
    } catch (_) {}
  }

  Future<void> applyAiPopupConfig({
    String url = 'https://chatgpt.com/?temporary-chat=true',
    String presetPrompt = 'Answer only',
    bool autoSubmit = true,
    bool excludeFromCapture = true,
    bool darkMode = true,
    bool persistSession = true,
  }) async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('applyAiPopupConfig', {
        'url': url,
        'presetPrompt': presetPrompt,
        'autoSubmit': autoSubmit,
        'excludeFromCapture': excludeFromCapture,
        'darkMode': darkMode,
        'persistSession': persistSession,
      });
    } catch (_) {}
  }

  Future<void> hideAiPopup() async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('hideAiPopup');
    } catch (_) {}
  }

  Future<void> resetAiGuestSession() async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('resetAiGuestSession');
    } catch (_) {}
  }

  Future<bool> simulateKeystrokeTyping({
    required String text,
    int charDelayMs = 46,
    int initialPauseMs = 160,
  }) async {
    if (!_isSupportedPlatform || text.isEmpty) return false;
    ensureHandlerRegistered();
    try {
      return await _channel.invokeMethod<bool>('typeTextNative', {
            'text': text,
            'charDelayMs': charDelayMs,
            'initialPauseMs': initialPauseMs,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopKeystrokeTyping() async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('stopTypingNative');
    } catch (_) {}
  }

  Future<void> setAutoTypeArmed(bool armed) async {
    if (!_isSupportedPlatform) return;
    ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<bool>(
        'setAutoTypeArmed',
        {'armed': armed},
      );
    } catch (_) {}
  }

  Future<bool> triggerGlowOverlay() async {
    if (!_isSupportedPlatform) return false;
    try {
      return await _channel.invokeMethod<bool>('triggerGlowOverlay') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setCaptureInProgress(bool active) async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>(
        'setCaptureInProgress',
        {'active': active},
      );
    } catch (_) {}
  }

  Future<void> bringToFront() async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('bringToFront');
    } catch (_) {}
  }

  Future<void> hideToTray() async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('hideToTray');
    } catch (_) {}
  }

  Future<void> quitApp({bool stopWakeAgent = false}) async {
    if (!_isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>(
        'quitApp',
        {'stopWakeAgent': stopWakeAgent},
      );
    } catch (_) {}
  }

  Future<void> stop() async {
    // Detaches UI callbacks cleanly without killing the persistent system-tray
    // wake service (which continues listening universally when closed).
    _onWake = null;
    _onExternalConfigChanged = null;
  }
}
