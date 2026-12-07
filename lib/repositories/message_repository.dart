import 'package:flutter/foundation.dart';
import '../services/api_client.dart';

/// One row of the WhatsApp-style conversation list, computed server-side.
class ConversationSummary {
  final String otherUserId;
  final String otherUserName;
  final String? otherUserPhotoUrl;
  final String? listingId;
  final String listingTitle;
  final String lastMessage;
  final DateTime lastMessageAt;
  final bool lastMessageIsMine;
  final int unreadCount;

  const ConversationSummary({
    required this.otherUserId,
    required this.otherUserName,
    this.otherUserPhotoUrl,
    this.listingId,
    this.listingTitle = '',
    required this.lastMessage,
    required this.lastMessageAt,
    this.lastMessageIsMine = false,
    this.unreadCount = 0,
  });

  factory ConversationSummary.fromMap(Map<String, dynamic> map) {
    return ConversationSummary(
      otherUserId: (map['otherUserId'] ?? '').toString(),
      otherUserName: (map['otherUserName'] ?? '').toString().trim(),
      otherUserPhotoUrl: map['otherUserPhotoUrl'] as String?,
      listingId: map['listingId'] as String?,
      listingTitle: (map['listingTitle'] ?? '').toString(),
      lastMessage: (map['lastMessage'] ?? '').toString(),
      lastMessageAt:
          DateTime.tryParse((map['lastMessageAt'] ?? '').toString())?.toLocal() ??
              DateTime.now(),
      lastMessageIsMine: map['lastMessageIsMine'] == true,
      unreadCount: (map['unreadCount'] as num?)?.toInt() ?? 0,
    );
  }

  String get initials {
    final name = otherUserName.trim();
    if (name.isEmpty) return '?';
    final parts = name.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }
}

class MessageRepository {
  final _api = ApiClient();

  /// Sends a message. Returns the created message map when the API confirms
  /// it, `null` otherwise (the caller keeps the optimistic bubble).
  Future<Map<String, dynamic>?> sendMessage({
    required String recipientId,
    required String content,
    String? listingId,
  }) async {
    try {
      final response = await _api.dio.post('/messages', data: {
        'recipientId': recipientId,
        'content': content,
        if (listingId != null && listingId.isNotEmpty) 'listingId': listingId,
      });
      if (response.statusCode == 201) {
        final data = response.data['data'];
        if (data is Map) return Map<String, dynamic>.from(data);
      }
      return null;
    } catch (e) {
      debugPrint('Error sending message: $e');
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> getConversation(
    String otherUserId, {
    String? listingId,
  }) async {
    try {
      final response = await _api.dio.get(
        '/messages/$otherUserId',
        queryParameters: {
          if (listingId != null && listingId.isNotEmpty)
            'listingId': listingId,
        },
      );
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is List) {
          return data
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      }
      return [];
    } catch (e) {
      debugPrint('Error fetching conversation: $e');
      rethrow;
    }
  }

  Future<List<ConversationSummary>> getConversations() async {
    try {
      final response = await _api.dio.get('/messages/conversations');
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is List) {
          return data
              .whereType<Map>()
              .map((e) =>
                  ConversationSummary.fromMap(Map<String, dynamic>.from(e)))
              .where((c) => c.otherUserId.isNotEmpty)
              .toList();
        }
      }
      return [];
    } catch (e) {
      debugPrint('Error fetching conversations: $e');
      rethrow;
    }
  }

  /// Total unread messages received, used for the tab badge.
  /// Returns `null` on error so callers can keep the last known value.
  Future<int?> getUnreadCount() async {
    try {
      final response = await _api.dio.get('/messages/unread-count');
      if (response.statusCode == 200) {
        final data = response.data['data'];
        if (data is Map && data['count'] is num) {
          return (data['count'] as num).toInt();
        }
      }
      return null;
    } catch (e) {
      debugPrint('Error fetching unread message count: $e');
      return null;
    }
  }
}
