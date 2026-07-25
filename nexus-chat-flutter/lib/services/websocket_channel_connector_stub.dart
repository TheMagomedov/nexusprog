import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel connectNexusWebSocket(
  Uri uri, {
  Iterable<String>? protocols,
  Duration? pingInterval,
}) {
  return WebSocketChannel.connect(uri, protocols: protocols?.toList());
}
