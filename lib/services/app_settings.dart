import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  static const _themeKey = 'iris_link_theme_mode_v2';
  static const _reducedMotionKey = 'iris_link_reduced_motion_v2';
  static const _hapticsKey = 'iris_link_haptics_v2';
  static const _preprocessKey = 'iris_link_noise_preprocess_v2';
  static const _autoHideSelectKey = 'iris_link_auto_hide_select_v1';
  static const _hoverDelayKey = 'iris_link_hover_delay_sec_v2';
  static const _wakeGestureKey = 'iris_link_universal_wake_v3';
  static const _wakeAutoStartKey = 'iris_link_wake_autostart_v1';
  static const _hideOnCloseKey = 'iris_link_hide_on_close_v1';
  static const _requireCtrlKey = 'iris_link_require_ctrl_wake_v1';
  static const _spotlightWiggleKey = 'iris_link_spotlight_wiggle_v1';
  static const _spotlightSweepSecKey = 'iris_link_spotlight_sweep_sec_v2';
  static const _onboardingKey = 'iris_link_onboarding_done_v1';
  static const _syncNotificationsKey = 'iris_link_sync_notifications_v1';
  static const _deviceIdKey = 'iris_link_device_id_v1';
  static const _deviceNameKey = 'iris_link_device_name_v2';
  static const _aiPopupEnabledKey = 'iris_link_ai_popup_enabled_v1';
  static const _aiPopupUrlKey = 'iris_link_ai_popup_url_v1';
  static const _aiPopupPromptKey = 'iris_link_ai_popup_prompt_v1';
  static const _aiPopupAutoSubmitKey = 'iris_link_ai_popup_auto_submit_v1';
  static const _aiPopupExcludeCaptureKey = 'iris_link_ai_popup_exclude_capture_v1';
  static const _aiPopupPersistSessionKey = 'iris_link_ai_popup_persist_session_v1';

  // Persisted Windows LAN host identity so Android pairings survive restarts.
  static const _hostIdKey = 'iris_link_host_id_v1';
  static const _hostTokenKey = 'iris_link_host_token_v1';
  static const _hostPortKey = 'iris_link_host_port_v1';

  // Persisted Android companion pairing state for seamless auto-reconnect.
  static const _pairedHostIdKey = 'iris_link_paired_host_id_v1';
  static const _pairedHostAddrKey = 'iris_link_paired_host_addr_v1';
  static const _pairedHostAddrsKey = 'iris_link_paired_host_addrs_v1';
  static const _pairedHostPortKey = 'iris_link_paired_host_port_v1';
  static const _pairedHostTokenKey = 'iris_link_paired_host_token_v1';
  static const _pairedHostNameKey = 'iris_link_paired_host_name_v1';

  static bool get _defaultWindowsWake => !kIsWeb && Platform.isWindows;

  ThemeMode _themeMode = ThemeMode.dark;
  bool _reducedMotion = false;
  bool _hapticsEnabled = true;
  bool _noiseAwarePreprocessing = true;
  bool _autoHideOnRegionSelect = true;
  int _hoverCaptureDelaySeconds = 3;
  bool _wakeGestureEnabled = _defaultWindowsWake;
  bool _wakeAutoStartEnabled = _defaultWindowsWake;
  bool _hideToTrayOnClose = _defaultWindowsWake;
  bool _requireCtrlForWiggle = true;
  bool _spotlightWiggleDefault = false;
  int _spotlightSweepSeconds = 0; // 0 = Manual (never auto-closes)
  bool _onboardingCompleted = false;
  bool _syncNotificationsEnabled = true;
  bool _aiPopupEnabled = _defaultWindowsWake;
  String _aiPopupUrl = 'https://chatgpt.com/?temporary-chat=true';
  String _aiPopupPrompt = 'Answer only';
  bool _aiPopupAutoSubmit = true;
  bool _aiPopupExcludeFromCapture = true;
  bool _aiPopupPersistSession = true;
  String _deviceId = const Uuid().v4();
  String _deviceName = _defaultDeviceName();

  String _hostId = const Uuid().v4();
  String _hostToken = const Uuid().v4();
  int _preferredHostPort = 47621;

  String? _pairedHostId;
  String? _pairedHostAddress;
  List<String> _pairedHostAddresses = const [];
  int? _pairedHostPort;
  String? _pairedHostToken;
  String? _pairedHostName;

  ThemeMode get themeMode => _themeMode;
  bool get reducedMotion => _reducedMotion;
  bool get hapticsEnabled => _hapticsEnabled;
  bool get noiseAwarePreprocessing => _noiseAwarePreprocessing;
  bool get autoHideOnRegionSelect => _autoHideOnRegionSelect;
  int get hoverCaptureDelaySeconds => _hoverCaptureDelaySeconds;
  bool get wakeGestureEnabled => _wakeGestureEnabled;
  bool get wakeAutoStartEnabled => _wakeAutoStartEnabled;
  bool get hideToTrayOnClose => _hideToTrayOnClose;
  bool get requireCtrlForWiggle => _requireCtrlForWiggle;
  bool get spotlightWiggleDefault => _spotlightWiggleDefault;
  int get spotlightSweepSeconds => _spotlightSweepSeconds;
  bool get onboardingCompleted => _onboardingCompleted;
  bool get syncNotificationsEnabled => _syncNotificationsEnabled;
  bool get aiPopupEnabled => _aiPopupEnabled;
  String get aiPopupUrl => _aiPopupUrl;
  String get aiPopupPrompt => _aiPopupPrompt;
  bool get aiPopupAutoSubmit => _aiPopupAutoSubmit;
  bool get aiPopupExcludeFromCapture => _aiPopupExcludeFromCapture;
  bool get aiPopupPersistSession => _aiPopupPersistSession;
  String get deviceId => _deviceId;
  String get deviceName => _deviceName;

  String get hostId => _hostId;
  String get hostToken => _hostToken;
  int get preferredHostPort => _preferredHostPort;

  String? get pairedHostId => _pairedHostId;
  String? get pairedHostAddress => _pairedHostAddress;
  List<String> get pairedHostAddresses => List.unmodifiable(_pairedHostAddresses);
  int? get pairedHostPort => _pairedHostPort;
  String? get pairedHostToken => _pairedHostToken;
  String? get pairedHostName => _pairedHostName;
  bool get hasSavedPairing =>
      (_pairedHostAddress != null || _pairedHostAddresses.isNotEmpty) &&
      _pairedHostPort != null &&
      _pairedHostToken != null;

  static String _defaultDeviceName() {
    if (kIsWeb) return 'Web Client';
    try {
      final host = Platform.localHostname.trim();
      final lower = host.toLowerCase();
      if (host.isNotEmpty &&
          lower != 'localhost' &&
          lower != '127.0.0.1' &&
          lower != 'android') {
        return host;
      }
    } catch (_) {}
    if (Platform.isWindows) return 'Windows PC';
    if (Platform.isLinux) return 'Linux Desktop';
    if (Platform.isMacOS) return 'Mac Desktop';
    if (Platform.isAndroid) return 'Android Companion';
    return 'IRIS Link Device';
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final storedTheme = prefs.getString(_themeKey);
    if (storedTheme != null) {
      _themeMode = ThemeMode.values.firstWhere(
        (m) => m.name == storedTheme,
        orElse: () => ThemeMode.dark,
      );
    }
    _reducedMotion = prefs.getBool(_reducedMotionKey) ?? false;
    _hapticsEnabled = prefs.getBool(_hapticsKey) ?? true;
    _noiseAwarePreprocessing = prefs.getBool(_preprocessKey) ?? true;
    _autoHideOnRegionSelect = prefs.getBool(_autoHideSelectKey) ?? true;
    _hoverCaptureDelaySeconds =
        (prefs.getInt(_hoverDelayKey) ?? 3).clamp(1, 10);
    _wakeGestureEnabled =
        prefs.getBool(_wakeGestureKey) ?? _defaultWindowsWake;
    _wakeAutoStartEnabled =
        prefs.getBool(_wakeAutoStartKey) ?? _defaultWindowsWake;
    _hideToTrayOnClose =
        prefs.getBool(_hideOnCloseKey) ?? _defaultWindowsWake;
    _requireCtrlForWiggle = prefs.getBool(_requireCtrlKey) ?? true;
    _spotlightWiggleDefault = prefs.getBool(_spotlightWiggleKey) ?? false;
    final rawSweep = prefs.getInt(_spotlightSweepSecKey) ?? 0;
    _spotlightSweepSeconds = rawSweep <= 0 ? 0 : rawSweep.clamp(2, 12);
    _onboardingCompleted = prefs.getBool(_onboardingKey) ?? false;
    _syncNotificationsEnabled = prefs.getBool(_syncNotificationsKey) ?? true;
    _aiPopupEnabled =
        prefs.getBool(_aiPopupEnabledKey) ?? _defaultWindowsWake;
    final storedAiUrl = prefs.getString(_aiPopupUrlKey);
    if (storedAiUrl != null && storedAiUrl.trim().isNotEmpty) {
      _aiPopupUrl = storedAiUrl.trim();
    }
    final storedAiPrompt = prefs.getString(_aiPopupPromptKey);
    if (storedAiPrompt != null && storedAiPrompt.trim().isNotEmpty) {
      _aiPopupPrompt = storedAiPrompt.trim();
    }
    _aiPopupAutoSubmit = prefs.getBool(_aiPopupAutoSubmitKey) ?? true;
    _aiPopupExcludeFromCapture =
        prefs.getBool(_aiPopupExcludeCaptureKey) ?? true;
    _aiPopupPersistSession =
        prefs.getBool(_aiPopupPersistSessionKey) ?? true;

    final storedDeviceId = prefs.getString(_deviceIdKey);
    if (storedDeviceId != null && storedDeviceId.isNotEmpty) {
      _deviceId = storedDeviceId;
    } else {
      await prefs.setString(_deviceIdKey, _deviceId);
    }

    final storedName = prefs.getString(_deviceNameKey);
    if (storedName != null &&
        storedName.trim().isNotEmpty &&
        storedName.trim().toLowerCase() != 'localhost') {
      _deviceName = storedName.trim();
    }

    final storedHostId = prefs.getString(_hostIdKey);
    if (storedHostId != null && storedHostId.isNotEmpty) {
      _hostId = storedHostId;
    } else {
      await prefs.setString(_hostIdKey, _hostId);
    }

    final storedHostToken = prefs.getString(_hostTokenKey);
    if (storedHostToken != null && storedHostToken.isNotEmpty) {
      _hostToken = storedHostToken;
    } else {
      await prefs.setString(_hostTokenKey, _hostToken);
    }

    _preferredHostPort = prefs.getInt(_hostPortKey) ?? 47621;

    _pairedHostId = prefs.getString(_pairedHostIdKey);
    _pairedHostAddress = prefs.getString(_pairedHostAddrKey);
    _pairedHostAddresses = prefs.getStringList(_pairedHostAddrsKey) ??
        (_pairedHostAddress != null ? [_pairedHostAddress!] : const []);
    _pairedHostPort = prefs.getInt(_pairedHostPortKey);
    _pairedHostToken = prefs.getString(_pairedHostTokenKey);
    _pairedHostName = prefs.getString(_pairedHostNameKey);

    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode.name);
  }

  Future<void> toggleLightDark(BuildContext context) async {
    final isCurrentlyDark = _themeMode == ThemeMode.dark ||
        (_themeMode == ThemeMode.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark);
    await setThemeMode(isCurrentlyDark ? ThemeMode.light : ThemeMode.dark);
  }

  Future<void> setReducedMotion(bool value) async {
    if (_reducedMotion == value) return;
    _reducedMotion = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_reducedMotionKey, value);
  }

  Future<void> setHapticsEnabled(bool value) async {
    if (_hapticsEnabled == value) return;
    _hapticsEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hapticsKey, value);
  }

  Future<void> setNoiseAwarePreprocessing(bool value) async {
    if (_noiseAwarePreprocessing == value) return;
    _noiseAwarePreprocessing = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_preprocessKey, value);
  }

  Future<void> setAutoHideOnRegionSelect(bool value) async {
    if (_autoHideOnRegionSelect == value) return;
    _autoHideOnRegionSelect = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoHideSelectKey, value);
  }

  Future<void> setHoverCaptureDelaySeconds(int seconds) async {
    final clamped = seconds.clamp(1, 10);
    if (_hoverCaptureDelaySeconds == clamped) return;
    _hoverCaptureDelaySeconds = clamped;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_hoverDelayKey, clamped);
  }

  Future<void> setWakeGestureEnabled(bool value) async {
    if (_wakeGestureEnabled == value) return;
    _wakeGestureEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_wakeGestureKey, value);
  }

  Future<void> setWakeAutoStartEnabled(bool value) async {
    if (_wakeAutoStartEnabled == value) return;
    _wakeAutoStartEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_wakeAutoStartKey, value);
  }

  Future<void> setHideToTrayOnClose(bool value) async {
    if (_hideToTrayOnClose == value) return;
    _hideToTrayOnClose = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hideOnCloseKey, value);
  }

  Future<void> setRequireCtrlForWiggle(bool value) async {
    if (_requireCtrlForWiggle == value) return;
    _requireCtrlForWiggle = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_requireCtrlKey, value);
  }

  Future<void> setSpotlightWiggleDefault(bool value) async {
    if (_spotlightWiggleDefault == value) return;
    _spotlightWiggleDefault = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_spotlightWiggleKey, value);
  }

  Future<void> setSpotlightSweepSeconds(int seconds) async {
    final normalized = seconds <= 0 ? 0 : seconds.clamp(2, 12);
    if (_spotlightSweepSeconds == normalized) return;
    _spotlightSweepSeconds = normalized;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_spotlightSweepSecKey, normalized);
  }

  Future<void> setOnboardingCompleted(bool value) async {
    if (_onboardingCompleted == value) return;
    _onboardingCompleted = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboardingKey, value);
  }

  Future<void> setSyncNotificationsEnabled(bool value) async {
    if (_syncNotificationsEnabled == value) return;
    _syncNotificationsEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_syncNotificationsKey, value);
  }

  Future<void> setAiPopupEnabled(bool value) async {
    if (_aiPopupEnabled == value) return;
    _aiPopupEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_aiPopupEnabledKey, value);
  }

  Future<void> setAiPopupUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty || _aiPopupUrl == trimmed) return;
    _aiPopupUrl = trimmed;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_aiPopupUrlKey, trimmed);
  }

  Future<void> setAiPopupPrompt(String prompt) async {
    final normalized =
        prompt.trim().isEmpty ? 'Answer only' : prompt.trim();
    if (_aiPopupPrompt == normalized) return;
    _aiPopupPrompt = normalized;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_aiPopupPromptKey, normalized);
  }

  Future<void> setAiPopupAutoSubmit(bool value) async {
    if (_aiPopupAutoSubmit == value) return;
    _aiPopupAutoSubmit = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_aiPopupAutoSubmitKey, value);
  }

  Future<void> setAiPopupExcludeFromCapture(bool value) async {
    if (_aiPopupExcludeFromCapture == value) return;
    _aiPopupExcludeFromCapture = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_aiPopupExcludeCaptureKey, value);
  }

  Future<void> setAiPopupPersistSession(bool value) async {
    if (_aiPopupPersistSession == value) return;
    _aiPopupPersistSession = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_aiPopupPersistSessionKey, value);
  }

  Future<void> syncWakeFromNative({
    required bool enabled,
    required bool autoStart,
    bool? requireCtrl,
    bool? spotlightMode,
  }) async {
    var changed = false;
    final prefs = await SharedPreferences.getInstance();
    if (_wakeGestureEnabled != enabled) {
      _wakeGestureEnabled = enabled;
      await prefs.setBool(_wakeGestureKey, enabled);
      changed = true;
    }
    if (_wakeAutoStartEnabled != autoStart) {
      _wakeAutoStartEnabled = autoStart;
      await prefs.setBool(_wakeAutoStartKey, autoStart);
      changed = true;
    }
    if (requireCtrl != null && _requireCtrlForWiggle != requireCtrl) {
      _requireCtrlForWiggle = requireCtrl;
      await prefs.setBool(_requireCtrlKey, requireCtrl);
      changed = true;
    }
    if (spotlightMode != null && _spotlightWiggleDefault != spotlightMode) {
      _spotlightWiggleDefault = spotlightMode;
      await prefs.setBool(_spotlightWiggleKey, spotlightMode);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<void> setDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == _deviceName) return;
    _deviceName = trimmed;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_deviceNameKey, trimmed);
  }

  Future<String> rotateHostToken() async {
    _hostToken = const Uuid().v4();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_hostTokenKey, _hostToken);
    return _hostToken;
  }

  Future<void> savePreferredHostPort(int port) async {
    if (port <= 0 || _preferredHostPort == port) return;
    _preferredHostPort = port;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_hostPortKey, port);
  }

  Future<void> applyDefaultDeviceNameIfUnset(String modelName) async {
    final trimmed = modelName.trim();
    if (trimmed.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_deviceNameKey);
    if (stored == null ||
        stored.trim().isEmpty ||
        stored.trim().toLowerCase() == 'localhost' ||
        stored.trim() == 'Android Companion') {
      _deviceName = trimmed;
      await prefs.setString(_deviceNameKey, trimmed);
      notifyListeners();
    }
  }

  Future<void> savePairedHost({
    String? hostId,
    required String host,
    List<String> addresses = const [],
    required int port,
    required String token,
    String? deviceName,
  }) async {
    _pairedHostId = hostId ?? _pairedHostId;
    _pairedHostAddress = host.trim();
    final merged = <String>[
      if (_pairedHostAddress!.isNotEmpty) _pairedHostAddress!,
      for (final a in addresses)
        if (a.trim().isNotEmpty) a.trim(),
      for (final prev in _pairedHostAddresses)
        if (prev.trim().isNotEmpty) prev.trim(),
    ];
    _pairedHostAddresses = merged.toSet().take(8).toList(growable: false);
    _pairedHostPort = port;
    _pairedHostToken = token.trim();
    _pairedHostName = deviceName ?? _pairedHostName;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (_pairedHostId != null) {
      await prefs.setString(_pairedHostIdKey, _pairedHostId!);
    }
    await prefs.setString(_pairedHostAddrKey, _pairedHostAddress!);
    await prefs.setStringList(_pairedHostAddrsKey, _pairedHostAddresses);
    await prefs.setInt(_pairedHostPortKey, _pairedHostPort!);
    await prefs.setString(_pairedHostTokenKey, _pairedHostToken!);
    if (_pairedHostName != null) {
      await prefs.setString(_pairedHostNameKey, _pairedHostName!);
    }
  }

  Future<void> clearPairedHost() async {
    _pairedHostId = null;
    _pairedHostAddress = null;
    _pairedHostAddresses = const [];
    _pairedHostPort = null;
    _pairedHostToken = null;
    _pairedHostName = null;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pairedHostIdKey);
    await prefs.remove(_pairedHostAddrKey);
    await prefs.remove(_pairedHostAddrsKey);
    await prefs.remove(_pairedHostPortKey);
    await prefs.remove(_pairedHostTokenKey);
    await prefs.remove(_pairedHostNameKey);
  }
}
