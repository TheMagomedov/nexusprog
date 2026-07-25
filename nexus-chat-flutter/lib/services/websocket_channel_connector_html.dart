import 'package:web_socket_channel/html.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel connectNexusWebSocket(
  Uri uri, {
  Iterable<String>? protocols,
  Duration? pingInterval,
}) {
  return HtmlWebSocketChannel.connect(
    uri.toString(),
    protocols: protocols?.toList(),
  );
}
