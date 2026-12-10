import 'package:web_socket_channel/web_socket_channel.dart';

/// Browser connector: a WebSocket handshake cannot carry an Authorization
/// header, so the short-lived access token is passed as a query parameter.
/// The backend validates it exactly like the header form.
WebSocketChannel connectSocket(Uri uri, {String? token}) {
  final target = token == null
      ? uri
      : uri.replace(queryParameters: {
          ...uri.queryParameters,
          'token': token,
        });
  return WebSocketChannel.connect(target);
}
