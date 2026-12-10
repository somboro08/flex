import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Native connector: the access token travels in the Authorization header so
/// it never appears in a URL or a server access log.
WebSocketChannel connectSocket(Uri uri, {String? token}) {
  return IOWebSocketChannel.connect(
    uri,
    headers: token == null ? null : {'Authorization': 'Bearer $token'},
  );
}
