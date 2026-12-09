import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Thin bridge to Android's NotificationManager.
///
/// It is used for two things FCM does not cover by itself:
/// - displaying a notification in the system tray when a push arrives while
///   the app is in the foreground (Android only auto-displays background
///   notification messages);
/// - reading the real system permission and opening the app notification
///   settings when the user denied them once.
class NativeNotificationService {
  NativeNotificationService._();

  static final NativeNotificationService instance =
      NativeNotificationService._();

  static const _channel = MethodChannel('flex/notifications');

  void Function(String route)? _onTap;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Registers the callback used when the user taps a notification created by
  /// [show]. Must be called once after the router is ready.
  void setOnTap(void Function(String route)? onTap) {
    _onTap = onTap;
    if (!_isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationTap') {
        final route = call.arguments?.toString();
        if (route != null && route.isNotEmpty) {
          _onTap?.call(route);
        }
      }
    });
  }

  Future<bool> areNotificationsEnabled() async {
    if (!_isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('areNotificationsEnabled') ??
          true;
    } catch (e) {
      debugPrint('Native notification status unavailable: $e');
      return true;
    }
  }

  Future<bool> show({
    required String title,
    required String body,
    String? route,
  }) async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('show', {
            'title': title,
            'body': body,
            if (route != null && route.isNotEmpty) 'route': route,
          }) ??
          false;
    } catch (e) {
      debugPrint('Native notification show failed: $e');
      return false;
    }
  }

  Future<void> openSettings() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod('openSettings');
    } catch (e) {
      debugPrint('Unable to open notification settings: $e');
    }
  }

  /// Returns the route carried by the notification that launched the activity,
  /// then clears it so it is handled only once.
  Future<String?> consumeLaunchRoute() async {
    if (!_isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('consumeLaunchRoute');
    } catch (e) {
      return null;
    }
  }
}
