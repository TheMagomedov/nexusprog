import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/group_read_receipts/group_read_receipts.dart';

void main() {
  testWidgets('status button has compact layout, 44pt target and semantics', (
    tester,
  ) async {
    var tapCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: MessageReadStatusButton(
              readCount: 7,
              eligibleCount: 12,
              onPressed: () => tapCount += 1,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final statusFinder = find.byType(MessageReadStatusButton);
    final visualSize = tester.getSize(statusFinder);
    expect(visualSize.height, lessThan(44));
    final hitSize = tester.getSize(
      find.byKey(const Key('message-read-status-hit-target')),
    );
    expect(hitSize, const Size(44, 44));
    expect(
      find.bySemanticsLabel('Сообщение прочитали 7 из 12 участников'),
      findsOneWidget,
    );
    // Exercise the overlay-only portion below the compact footer glyph.
    final visualCenter = tester.getCenter(statusFinder);
    await tester.tapAt(visualCenter + const Offset(0, 18));
    expect(tapCount, 1);

    final dialog = showDialog<void>(
      context: tester.element(statusFinder),
      barrierDismissible: false,
      builder: (context) => const AlertDialog(content: Text('Modal owner')),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(visualCenter);
    expect(tapCount, 1);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    await dialog;

    var adjacentTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  MessageReadStatusButton(
                    readCount: 7,
                    eligibleCount: 12,
                    onPressed: () => tapCount += 1,
                  ),
                  const SizedBox(width: 70),
                  MessageReadStatusButton(
                    readCount: 8,
                    eligibleCount: 12,
                    onPressed: () => tapCount += 1,
                  ),
                ],
              ),
              const SizedBox(height: 22),
              GestureDetector(
                key: const Key('adjacent-message'),
                behavior: HitTestBehavior.opaque,
                onTap: () => adjacentTaps += 1,
                child: const SizedBox(width: 120, height: 44),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.byKey(const Key('message-read-status-hit-overlay')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('message-read-status-hit-target')),
      findsNWidgets(2),
    );
    await tester.tap(find.byKey(const Key('adjacent-message')));
    expect(adjacentTaps, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(
      find.byKey(const Key('message-read-status-hit-target')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('message-read-status-hit-overlay')),
      findsNothing,
    );
  });

  testWidgets('context row presents aggregate fallback without a chevron', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: <Locale>[Locale('ru'), Locale('en')],
        home: Scaffold(
          body: GroupReadContextMenuRow(
            readCount: 80,
            eligibleCount: 101,
            onTap: null,
            exactTimesAvailable: false,
            memberLimit: 64,
          ),
        ),
      ),
    );

    expect(find.text('Прочитано'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    expect(
      find.bySemanticsLabel(
        'Прочитано. Точное время доступно в группах до 64 участников',
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byType(GroupReadContextMenuRow)).height,
      greaterThanOrEqualTo(56),
    );
  });

  testWidgets('presentation copy follows the active app locale', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
        home: const Scaffold(
          body: GroupReadContextMenuRow(
            readCount: 7,
            eligibleCount: 12,
            onTap: null,
          ),
        ),
      ),
    );

    expect(find.text('Read by'), findsOneWidget);
    expect(find.bySemanticsLabel('Read by 7 of 12 members'), findsOneWidget);
  });

  testWidgets('sheet is lazy, searchable, accessible and source-delete safe', (
    tester,
  ) async {
    final semanticsHandle = tester.ensureSemantics();
    final coordinator = GroupReadReceiptCoordinator(
      service: _WidgetService(),
      store: GroupReadReceiptStore(),
      searchDebounce: Duration.zero,
    );
    await coordinator.open(
      chatId: 'chat',
      messageId: 'message',
      visibility: const ReadReceiptVisibilityDecision.exact(),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
        home: Scaffold(
          body: SizedBox(
            height: 760,
            child: GroupReadReceiptSheet(coordinator: coordinator),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    expect(find.text('Прочитали'), findsOneWidget);
    expect(find.text('1 из 35 участников'), findsOneWidget);
    expect(find.byType(ReadReceiptSearchField), findsOneWidget);
    expect(find.text('Моника'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Моника\\. Прочитано')),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), 'никого');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Ничего не найдено'), findsOneWidget);

    coordinator.sourceDeleted(chatId: 'chat', messageId: 'message');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Сообщение удалено'), findsOneWidget);
    semanticsHandle.dispose();
    coordinator.dispose();
  });

  testWidgets('sheet supports Dynamic Type and Reduce Motion', (tester) async {
    final coordinator = GroupReadReceiptCoordinator(
      service: _WidgetService(),
      store: GroupReadReceiptStore(),
    );
    await coordinator.open(
      chatId: 'chat',
      messageId: 'message',
      visibility: const ReadReceiptVisibilityDecision.exact(),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
        home: MediaQuery(
          data: const MediaQueryData(
            textScaler: TextScaler.linear(1.8),
            disableAnimations: true,
            size: Size(390, 844),
          ),
          child: Scaffold(
            body: SizedBox(
              height: 760,
              child: GroupReadReceiptSheet(coordinator: coordinator),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Моника'), findsOneWidget);
    coordinator.dispose();
  });

  testWidgets('sheet and context row fit 320pt width at 200% text scale', (
    tester,
  ) async {
    final coordinator = GroupReadReceiptCoordinator(
      service: _WidgetService(),
      store: GroupReadReceiptStore(),
    );
    await coordinator.open(
      chatId: 'chat',
      messageId: 'message',
      visibility: const ReadReceiptVisibilityDecision.exact(),
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              height: 640,
              child: Column(
                children: <Widget>[
                  const GroupReadContextMenuRow(
                    readCount: 35,
                    eligibleCount: 35,
                    onTap: null,
                  ),
                  Expanded(
                    child: GroupReadReceiptSheet(coordinator: coordinator),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(GroupReadContextMenuRow)).height,
      greaterThanOrEqualTo(44),
    );
    expect(find.text('Моника'), findsOneWidget);
    coordinator.dispose();
  });

  testWidgets('realtime reader animates into the sorted first position', (
    tester,
  ) async {
    var hapticPolicyChecks = 0;
    final store = GroupReadReceiptStore();
    final coordinator = GroupReadReceiptCoordinator(
      service: _WidgetService(),
      store: store,
    );
    await coordinator.open(
      chatId: 'chat',
      messageId: 'message',
      visibility: const ReadReceiptVisibilityDecision.exact(),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const <Locale>[Locale('ru'), Locale('en')],
        home: Scaffold(
          body: GroupReadReceiptSheet(
            coordinator: coordinator,
            canPerformRealtimeHaptic: () {
              hapticPolicyChecks += 1;
              return false;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    coordinator.applyRealtimeUpdate(
      summary: MessageReadReceiptSummary(
        chatId: 'chat',
        messageId: 'message',
        messageSequence: 10,
        eligibleMemberCount: 35,
        readCount: 2,
        unreadCount: 33,
        latestReadAt: DateTime.utc(2026, 7, 14, 12),
        fullyReadAt: null,
        version: 2,
      ),
      newReader: ParticipantReadReceipt(
        id: 'new-reader',
        userId: 'new-reader',
        displayName: 'Новая',
        readAt: DateTime.now().add(const Duration(minutes: 1)),
        membershipState: MembershipState.active,
      ),
    );
    expect(
      coordinator.state.readers.map((reader) => reader.displayName),
      <String>['Новая', 'Моника'],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(
      tester
          .widgetList<ReadReceiptParticipantRow>(
            find.byType(ReadReceiptParticipantRow, skipOffstage: false),
          )
          .map((row) => row.receipt.displayName),
      contains('Новая'),
    );
    expect(find.text('Новая', skipOffstage: false), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Новая', skipOffstage: false)).dy,
      lessThan(tester.getTopLeft(find.text('Моника', skipOffstage: false)).dy),
    );
    expect(find.text('2 из 35 участников'), findsOneWidget);
    expect(hapticPolicyChecks, 1);
    expect(tester.takeException(), isNull);
    coordinator.dispose();
    store.dispose();
  });
}

class _WidgetService implements GroupReadReceiptService {
  @override
  Future<MessageReadReceiptSummary> fetchSummary({
    required String chatId,
    required String messageId,
    CancelToken? cancelToken,
  }) async => MessageReadReceiptSummary(
    chatId: chatId,
    messageId: messageId,
    messageSequence: 10,
    eligibleMemberCount: 35,
    readCount: 1,
    unreadCount: 34,
    latestReadAt: DateTime.utc(2026, 7, 14, 9, 41),
    fullyReadAt: null,
    version: 1,
  );

  @override
  Future<ParticipantReadReceiptPage> fetchReaders({
    required String chatId,
    required String messageId,
    required String? cursor,
    required ReadReceiptSort sort,
    int limit = 50,
    CancelToken? cancelToken,
  }) async => ParticipantReadReceiptPage(
    items: <ParticipantReadReceipt>[
      ParticipantReadReceipt(
        id: 'monica',
        userId: 'monica',
        displayName: 'Моника',
        username: 'monica',
        readAt: DateTime.now().subtract(const Duration(minutes: 3)),
        membershipState: MembershipState.active,
      ),
    ],
    nextCursor: null,
  );

  @override
  Future<UnreadMemberPage> fetchUnreadMembers({
    required String chatId,
    required String messageId,
    required String? cursor,
    int limit = 50,
    CancelToken? cancelToken,
  }) async =>
      const UnreadMemberPage(items: <UnreadParticipant>[], nextCursor: null);

  @override
  Future<ReadCursorAdvanceReceipt> advanceReadCursor({
    required String chatId,
    required String? threadId,
    required int upToSequence,
    required DateTime clientObservedAt,
    required String idempotencyKey,
    CancelToken? cancelToken,
  }) {
    throw UnimplementedError();
  }
}
