import 'package:web_socket_channel/web_socket_channel.dart';

/// Fallback connector for platforms without dart:io or dart:html.
WebSocketChannel connectSocket(Uri uri, {String? token}) {
  final target = token == null
      ? uri
      : uri.replace(queryParameters: {
          ...uri.queryParameters,
          'token': token,
        });
  return WebSocketChannel.connect(target);
}
