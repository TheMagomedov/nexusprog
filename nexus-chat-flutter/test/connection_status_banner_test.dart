import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/services/websocket_service.dart';
import 'package:nexus_chat/widgets/connection_status_banner.dart';

void main() {
  Widget host(Widget child) {
    return MaterialApp(
      home: Scaffold(body: SizedBox(width: 360, child: child)),
    );
  }

  testWidgets('hides connected state by default', (tester) async {
    await tester.pumpWidget(
      host(const ConnectionStatusBanner(state: WsConnectionState.connected)),
    );

    expect(find.text('Соединение восстановлено'), findsNothing);
  });

  testWidgets('shows disconnected state with offline queue hint', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const ConnectionStatusBanner(state: WsConnectionState.disconnected)),
    );

    expect(
      find.text('Нет соединения. Сообщения отправятся после восстановления.'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);
    expect(find.byType(NexusGlassSurface), findsOneWidget);
  });

  testWidgets('shows reconnecting state', (tester) async {
    await tester.pumpWidget(
      host(const ConnectionStatusBanner(state: WsConnectionState.reconnecting)),
    );

    expect(find.text('Восстанавливаем соединение...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('reduce transparency keeps the banner but removes live blur', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          child: Scaffold(
            body: SizedBox(
              width: 360,
              child: ConnectionStatusBanner(
                state: WsConnectionState.disconnected,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(NexusGlassSurface), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
