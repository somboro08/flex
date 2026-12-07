import 'dart:async';

import 'package:flutter/foundation.dart';

import '../repositories/message_repository.dart';

/// Shared unread-message state for the messaging tab badge.
///
/// Polls the backend while the user is signed in. A foreground push or a
/// screen opening a conversation can call [refresh] to update it instantly.
class MessageCenter extends ChangeNotifier {
  MessageCenter._();

  static final MessageCenter instance = MessageCenter._();

  final MessageRepository _repo = MessageRepository();

  Timer? _timer;
  int _unreadCount = 0;
  bool _refreshing = false;
  bool _started = false;

  int get unreadCount => _unreadCount;

  void start() {
    if (_started) {
      refresh();
      return;
    }
    _started = true;
    _timer?.cancel();
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => refresh());
  }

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

  /// Optimistically clears the badge after the user opens the list.
  void clear() => _setCount(0);

  void _setCount(int value) {
    final normalized = value < 0 ? 0 : value;
    if (normalized == _unreadCount) return;
    _unreadCount = normalized;
    notifyListeners();
  }
}
