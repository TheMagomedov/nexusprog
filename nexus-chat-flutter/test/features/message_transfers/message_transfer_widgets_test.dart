import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/downloads/domain/nexus_download_models.dart';
import 'package:nexus_chat/features/message_transfers/domain/message_transfer_models.dart';
import 'package:nexus_chat/features/message_transfers/presentation/message_transfer_widgets.dart';

MessageTransfer _transfer(
  MessageTransferStage stage, {
  String id = 'transfer-1',
  MessageTransferDirection direction = MessageTransferDirection.upload,
}) {
  final now = DateTime.utc(2026, 7, 14, 12);
  return MessageTransfer(
    id: id,
    transferKey: 'key-$id',
    accountId: 'account-1',
    chatId: 'chat-1',
    clientMessageId: 'client-$id',
    direction: direction,
    contentKind: MessageTransferContentKind.document,
    localFileId: '/tmp/report.pdf',
    displayName: 'report.pdf',
    expectedSize: 110 * 1024 * 1024,
    priority: NexusDownloadPriority.high,
    stage: stage,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('status hierarchy reports bytes, stable speed and ETA separately', () {
    final transfer = _transfer(
      const MessageTransferStage.transferring(
        completedBytes: 14 * 1024 * 1024,
        totalBytes: 110 * 1024 * 1024,
        bytesPerSecond: 2 * 1024 * 1024,
        estimatedRemaining: Duration(seconds: 34),
      ),
    );

    expect(messageTransferStatusLines(transfer), <String>[
      '14.0 МБ из 110 МБ',
      '2.0 МБ/с · осталось 34 сек.',
    ]);
    expect(messageTransferStatusLines(transfer, isRussian: false), <String>[
      '14.0 MB of 110 MB',
      '2.0 MB/s · 34 sec left',
    ]);
  });

  testWidgets('action button morphs without changing its 48pt hit target', (
    tester,
  ) async {
    var action = MessageTransferAction.open;
    var transfer = _transfer(
      const MessageTransferStage.transferring(
        completedBytes: 42,
        totalBytes: 100,
      ),
    );
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return MessageTransferActionButton(
                transfer: transfer,
                onAction: (value) => action = value,
              );
            },
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byType(MessageTransferActionButton)),
      const Size.square(48),
    );
    expect(find.byIcon(CupertinoIcons.xmark), findsOneWidget);
    await tester.tap(find.byType(MessageTransferActionButton));
    expect(action, MessageTransferAction.cancel);

    update(() => transfer = _transfer(const MessageTransferStage.completed()));
    await tester.pumpAndSettle();
    expect(find.byIcon(CupertinoIcons.doc_fill), findsOneWidget);
    expect(
      tester.getSize(find.byType(MessageTransferActionButton)),
      const Size.square(48),
    );
  });

  testWidgets('long press offers pause and cancel without sending on drag', (
    tester,
  ) async {
    MessageTransferAction? action;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MessageTransferActionButton(
              transfer: _transfer(
                const MessageTransferStage.transferring(
                  completedBytes: 30,
                  totalBytes: 100,
                ),
              ),
              onAction: (value) => action = value,
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(MessageTransferActionButton));
    await tester.pumpAndSettle();
    expect(find.text('Поставить на паузу'), findsOneWidget);
    expect(find.text('Отменить отправку'), findsOneWidget);
    expect(action, isNull);

    await tester.tap(find.text('Поставить на паузу'));
    await tester.pumpAndSettle();
    expect(action, MessageTransferAction.pause);
  });

  testWidgets('header publishes a compact live progress affordance', (
    tester,
  ) async {
    var transfer = _transfer(
      const MessageTransferStage.transferring(
        completedBytes: 42,
        totalBytes: 100,
      ),
    );
    late StateSetter update;
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return ChatTransferHeaderStatus(
                transfers: <MessageTransfer>[transfer],
                onTap: () => taps += 1,
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('Отправка файла · 42%'), findsOneWidget);
    await tester.tap(find.byType(ChatTransferHeaderStatus));
    expect(taps, 1);

    update(() {
      transfer = _transfer(
        const MessageTransferStage.transferring(
          completedBytes: 73,
          totalBytes: 100,
        ),
      );
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Отправка файла · 73%'), findsOneWidget);
  });
}
