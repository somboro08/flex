import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'token_storage.dart';
import 'ws_connector_stub.dart'
    if (dart.library.io) 'ws_connector_io.dart'
    if (dart.library.html) 'ws_connector_web.dart';

class WebSocketService {
  static final WebSocketService _instance = WebSocketService._internal();
  factory WebSocketService() => _instance;
  WebSocketService._internal();

  WebSocketChannel? _channel;
  final StreamController<Map<String, dynamic>> _messageController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get stream => _messageController.stream;
  bool get isConnected => _channel != null;

  Future<void> connect() async {
    try {
      final token = await TokenStorage.readAccessToken();
      if (token == null || token.isEmpty) {
        debugPrint('WebSocket: no access token, skipping connection');
        return;
      }

      final baseUrl = ApiClient.getBaseUrl();
      final wsUrl = baseUrl
          .replaceAll('http://', 'ws://')
          .replaceAll('https://', 'wss://');

      // The user identity is derived from the verified JWT on the server; the
      // old ?userId= parameter is ignored by the API.
      final uri = Uri.parse('$wsUrl/ws');
      _channel = connectSocket(uri, token: token);

      _channel!.stream.listen(
        (data) {
          try {
            final Map<String, dynamic> jsonMsg = jsonDecode(data.toString());
            _messageController.add(jsonMsg);
          } catch (e) {
            debugPrint('Error parsing WS message: $e');
          }
        },
        onError: (err) {
          debugPrint('WebSocket error: $err');
          _reconnect();
        },
        onDone: () {
          debugPrint('WebSocket closed');
          _channel = null;
        },
      );
    } catch (e) {
      debugPrint('Failed to connect WebSocket: $e');
    }
  }

  void _reconnect() {
    _channel = null;
    Future.delayed(const Duration(seconds: 5), () {
      connect();
    });
  }

  void sendMessage(String recipientId, String content, {String? listingId}) {
    if (_channel != null) {
      final msg = jsonEncode({
        'type': 'chat',
        'recipientId': recipientId,
        'payload': {
          'content': content,
          'listingId': listingId,
        }
      });
      _channel!.sink.add(msg);
    }
  }

  void disconnect() {
    _channel?.sink.close();
    _channel = null;
  }
}
