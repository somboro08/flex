import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Mirrors the unread count on the installed app icon.
///
/// Implemented in `MainActivity` through a small MethodChannel backed by
/// ShortcutBadger, so the Android build has no third-party Flutter plugin with
/// Gradle compatibility constraints. Unsupported launchers are a silent no-op.
class LauncherBadge {
  LauncherBadge._();

  static const _channel = MethodChannel('flex/badge');
  static bool? _supported;

  static Future<void> setCount(int count) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      _supported ??=
          await _channel.invokeMethod<bool>('isSupported') ?? false;
      if (_supported != true) return;
      await _channel.invokeMethod<bool>(
        'updateBadge',
        {'count': count < 0 ? 0 : count},
      );
    } catch (e) {
      debugPrint('Launcher badge unavailable: $e');
    }
  }
}
