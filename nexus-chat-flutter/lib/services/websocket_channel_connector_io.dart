import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel connectNexusWebSocket(
  Uri uri, {
  Iterable<String>? protocols,
  Duration? pingInterval,
}) {
  return IOWebSocketChannel.connect(
    uri,
    protocols: protocols?.toList(),
    pingInterval: pingInterval,
  );
}
