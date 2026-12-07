import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_app_badger/flutter_app_badger.dart';

import '../repositories/notification_repository.dart';

/// Holds the unread notification count shared by the home bell, the
/// notification screen and push messages.
///
/// Polling every 30 seconds keeps the badge reasonably fresh without a
/// WebSocket; a foreground push or an explicit [refresh] updates it instantly.
class NotificationCenter extends ChangeNotifier {
  NotificationCenter._();

  static final NotificationCenter instance = NotificationCenter._();

  final NotificationRepository _repo = NotificationRepository();

  Timer? _timer;
  int _unreadCount = 0;
  bool _refreshing = false;
  bool _started = false;

  int get unreadCount => _unreadCount;

  /// Starts polling. Called by the home screen once the user is signed in.
  void start() {
    if (_started) {
      refresh();
      return;
    }
    _started = true;
    _timer?.cancel();
    refresh();
    _timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => refresh(),
    );
  }

  /// Stops polling and clears the badge (sign out, guest mode).
  void stop() {
    _started = false;
    _timer?.cancel();
    _timer = null;
    _setCount(0);
  }

  Future<void> refresh() async {
    if (!_started || _refreshing) return;
    _refreshing = true;
    try {
      final count = await _repo.getUnreadCount();
      if (count != null) _setCount(count);
    } finally {
      _refreshing = false;
    }
  }

  /// Optimistic update after the user opens a notification.
  void decrement([int by = 1]) {
    _setCount(_unreadCount - by);
  }

  void _setCount(int value) {
    final normalized = value < 0 ? 0 : value;
    if (normalized == _unreadCount) return;
    _unreadCount = normalized;
    notifyListeners();
    _syncLauncherBadge(normalized);
  }

  /// Mirrors the unread count on the installed app icon. Supported launchers
  /// only; failures (unsupported device, missing permission) are silent.
  Future<void> _syncLauncherBadge(int count) async {
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      if (!await FlutterAppBadger.isAppBadgeSupported()) return;
      if (count <= 0) {
        await FlutterAppBadger.removeBadge();
      } else {
        await FlutterAppBadger.updateBadgeCount(count);
      }
    } catch (e) {
      debugPrint('Launcher badge unavailable: $e');
    }
  }
}
