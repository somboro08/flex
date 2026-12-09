import 'package:flutter/foundation.dart';
import '../services/api_client.dart';

class AppNotification {
  final String id;
  final String type;
  final String title;
  final String body;
  final bool isRead;
  final String? refId;
  final DateTime createdAt;

  AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.isRead,
    this.refId,
    required this.createdAt,
  });

  factory AppNotification.fromMap(Map<String, dynamic> json) {
    return AppNotification(
      id: json['id'] ?? '',
      type: json['type'] ?? 'system',
      title: json['title'] ?? '',
      body: json['body'] ?? '',
      isRead: json['isRead'] ?? json['is_read'] ?? false,
      refId: json['refId'] ?? json['ref_id'],
      createdAt:
          DateTime.tryParse(json['createdAt'] ?? json['created_at'] ?? '') ??
              DateTime.now(),
    );
  }

  AppNotification asRead() {
    return AppNotification(
      id: id,
      type: type,
      title: title,
      body: body,
      isRead: true,
      refId: refId,
      createdAt: createdAt,
    );
  }
}

class NotificationRepository {
  final _api = ApiClient();

  Future<List<AppNotification>> getMyNotifications() async {
    try {
      final response = await _api.dio.get('/notifications');
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is List) {
          return data
              .map((item) =>
                  AppNotification.fromMap(item as Map<String, dynamic>))
              .toList();
        }
      }
      return [];
    } catch (e) {
      debugPrint('Error fetching notifications: $e');
      rethrow;
    }
  }

  Future<bool> markRead(String id) async {
    try {
      final response = await _api.dio.put('/notifications/$id/read');
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('Error marking notification read: $e');
      return false;
    }
  }

  Future<bool> markAllRead() async {
    try {
      final response = await _api.dio.put('/notifications/read-all');
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('Error marking all read: $e');
      return false;
    }
  }

  /// Number of unread notifications, used by the home bell badge.
  ///
  /// Returns `null` when the count cannot be fetched so the caller can keep
  /// the last known value instead of clearing the badge on a network error.
  Future<int?> getUnreadCount() async {
    try {
      final response = await _api.dio.get('/notifications/unread-count');
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is Map && data['count'] is num) {
          return (data['count'] as num).toInt();
        }
      }
      return null;
    } catch (e) {
      debugPrint('Error fetching unread count: $e');
      return null;
    }
  }

  /// Stores the FCM token of this device so the backend can push to it.
  Future<bool> registerDeviceToken(
    String token, {
    String platform = 'android',
  }) async {
    try {
      final response = await _api.dio.post(
        '/notifications/device-token',
        data: {'token': token, 'platform': platform},
      );
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      debugPrint('Error registering device token: $e');
      return false;
    }
  }

  /// Removes the FCM token, e.g. on sign out or when permission is revoked.
  Future<bool> unregisterDeviceToken(String token) async {
    try {
      final response = await _api.dio.delete(
        '/notifications/device-token',
        data: {'token': token},
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('Error unregistering device token: $e');
      return false;
    }
  }

  /// Reports whether the server can send pushes and which devices are stored
  /// for the current user. Used by the in-app push diagnostics panel.
  ///
  /// Errors are rethrown so the UI can show the exact API message.
  Future<Map<String, dynamic>> getPushStatus() async {
    final response = await _api.dio.get('/notifications/push-status');
    final data = response.data['data'];
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// Sends a real push to every device of the current user and returns the
  /// per-device FCM result. Errors (for example push not configured on the
  /// server) are rethrown so the diagnostics panel can display them.
  Future<Map<String, dynamic>> sendTestPush() async {
    final response = await _api.dio.post('/notifications/test-push');
    final data = response.data['data'];
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }
}
