import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class CompanionPermissionStatus {
  const CompanionPermissionStatus({
    required this.notificationsGranted,
    required this.cameraGranted,
    required this.sdkInt,
  });

  final bool notificationsGranted;
  final bool cameraGranted;
  final int sdkInt;

  bool get allGranted => notificationsGranted && cameraGranted;

  factory CompanionPermissionStatus.fromMap(Map<Object?, Object?>? raw) {
    return CompanionPermissionStatus(
      notificationsGranted: raw?['notifications'] == true,
      cameraGranted: raw?['camera'] == true,
      sdkInt: (raw?['sdkInt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Native Android bridge for runtime permissions (notifications + camera),
/// MulticastLock discovery + connectivity change events, and incoming-capture alerts.
class CompanionPlatform {
  CompanionPlatform._();

  static const _channel = MethodChannel('com.irislink/companion');
  static bool _handlerRegistered = false;
  static void Function()? _onNetworkChanged;

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  static void setNetworkChangedHandler(void Function()? handler) {
    _onNetworkChanged = handler;
    if (!_isAndroid ||
        _handlerRegistered ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNetworkChanged') {
        _onNetworkChanged?.call();
      }
    });
  }

  static Future<void> setMulticastLockEnabled(bool enabled) async {
    if (!_isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      await _channel.invokeMethod('setMulticastLock', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<String?> getDeviceDisplayName() async {
    if (!_isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    try {
      return await _channel.invokeMethod<String>('getDeviceDisplayName');
    } catch (_) {
      return null;
    }
  }

  static Future<({List<String> broadcasts, List<String> localIps})>
      getLocalNetworkInfo() async {
    if (!_isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return (broadcasts: const <String>[], localIps: const <String>[]);
    }
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'getLocalNetworkInfo',
      );
      final broadcasts = (raw?['broadcasts'] as List?)
              ?.whereType<String>()
              .toList(growable: false) ??
          const <String>[];
      final localIps = (raw?['localIps'] as List?)
              ?.whereType<String>()
              .toList(growable: false) ??
          const <String>[];
      return (broadcasts: broadcasts, localIps: localIps);
    } catch (_) {
      return (broadcasts: const <String>[], localIps: const <String>[]);
    }
  }

  static Future<CompanionPermissionStatus> getPermissionsStatus() async {
    if (!_isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return const CompanionPermissionStatus(
        notificationsGranted: true,
        cameraGranted: true,
        sdkInt: 0,
      );
    }
    try {
      final res =
          await _channel.invokeMapMethod<Object?, Object?>('getPermissionsStatus');
      return CompanionPermissionStatus.fromMap(res);
    } catch (_) {
      return const CompanionPermissionStatus(
        notificationsGranted: false,
        cameraGranted: false,
        sdkInt: 0,
      );
    }
  }

  static Future<CompanionPermissionStatus> requestPermissions() async {
    if (!_isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return const CompanionPermissionStatus(
        notificationsGranted: true,
        cameraGranted: true,
        sdkInt: 0,
      );
    }
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>(
        'requestCompanionPermissions',
      );
      return CompanionPermissionStatus.fromMap(res);
    } catch (_) {
      return getPermissionsStatus();
    }
  }

  static Future<void> openAppSettings() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod('openAppSettings');
    } catch (_) {}
  }

  static Future<void> showSyncNotification({
    required String title,
    required String body,
  }) async {
    if (!_isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    try {
      await _channel.invokeMethod('showSyncNotification', {
        'title': title,
        'body': body,
      });
    } catch (_) {}
  }

  /// Opens the native Android share sheet with text and an optional attached capture image.
  /// Returns true if the native share sheet opened; false on desktop/test platforms.
  static Future<bool> shareCapture({
    required String text,
    String? subject,
    String? imagePath,
    String? imageBase64,
  }) async {
    if (!_isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }

    String? resolvedPath;
    if (imagePath != null &&
        imagePath.isNotEmpty &&
        File(imagePath).existsSync()) {
      resolvedPath = imagePath;
    } else if (imageBase64 != null && imageBase64.isNotEmpty) {
      try {
        final shareDir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}iris_share',
        );
        if (!shareDir.existsSync()) {
          await shareDir.create(recursive: true);
        }
        final outFile = File(
          '${shareDir.path}${Platform.pathSeparator}share_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        await outFile.writeAsBytes(base64Decode(imageBase64), flush: true);
        resolvedPath = outFile.path;
      } catch (_) {}
    }

    try {
      final ok = await _channel.invokeMethod<bool>('shareContent', {
        'text': text,
        'subject': subject,
        'imagePath': resolvedPath,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}
