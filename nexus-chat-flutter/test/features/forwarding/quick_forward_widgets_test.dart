import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/forwarding/application/quick_forward_coordinator.dart';
import 'package:nexus_chat/features/forwarding/data/quick_forward_service.dart';
import 'package:nexus_chat/features/forwarding/domain/forward_models.dart';
import 'package:nexus_chat/features/forwarding/domain/quick_forward_models.dart';
import 'package:nexus_chat/features/forwarding/presentation/quick_forward_widgets.dart';

class _UnusedService implements QuickForwardService {
  @override
  Future<QuickForwardResult> send(QuickForwardRequest request) =>
      throw UnimplementedError();
}

class _PartialService implements QuickForwardService {
  @override
  Future<QuickForwardResult> send(QuickForwardRequest request) async =>
      QuickForwardResult(
        operationId: request.operationId,
        results: const <QuickForwardDestinationResult>[
          QuickForwardDestinationResult(
            chatId: 'one',
            status: QuickForwardDestinationStatus.sent,
          ),
          QuickForwardDestinationResult(
            chatId: 'two',
            status: QuickForwardDestinationStatus.failed,
            errorCode: 'cannot_write',
          ),
        ],
      );
}

void main() {
  testWidgets('tap is fast path and long press opens flexible forwarding', (
    tester,
  ) async {
    var taps = 0;
    var longPresses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NexusQuickForwardButton(
            onTap: () => taps += 1,
            onOpenFlexibleForwarding: () => longPresses += 1,
          ),
        ),
      ),
    );

    await tester.tap(find.byType(NexusQuickForwardButton));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(longPresses, 0);

    await tester.longPress(find.byType(NexusQuickForwardButton));
    await tester.pumpAndSettle();
    expect(longPresses, 1);
  });

  testWidgets('disabled quick arrow exposes no action', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NexusQuickForwardButton(
            enabled: false,
            onTap: () => taps += 1,
            onOpenFlexibleForwarding: () {},
          ),
        ),
      ),
    );

    await tester.tap(find.byType(NexusQuickForwardButton));
    expect(taps, 0);
  });

  testWidgets('recipient search matches Russian names by transliteration', (
    tester,
  ) async {
    final coordinator =
        QuickForwardCoordinator(
          accountId: 'account-1',
          service: _UnusedService(),
        )..present(
          source: const ForwardSourceReference(
            id: 'source',
            sourceChatId: 'channel-1',
            sourceMessageId: 'post-1',
            contentType: 'channel_post',
            channelPost: true,
          ),
          destinations: const <QuickForwardDestination>[
            QuickForwardDestination(
              chatId: 'ramazan',
              title: 'Рамазан',
              kind: 'personal',
            ),
            QuickForwardDestination(
              chatId: 'other',
              title: 'Другой',
              kind: 'personal',
            ),
          ],
        );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickForwardSheet(
            coordinator: coordinator,
            sourcePreview: const Text('Публикация'),
            avatarBuilder: (_, destination) => ColoredBox(
              color: destination.chatId == 'ramazan'
                  ? Colors.blue
                  : Colors.green,
            ),
            onOpenFlexibleForwarding: () {},
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(CupertinoSearchTextField), 'ramazan');
    await tester.pump(const Duration(milliseconds: 260));

    expect(find.text('Рамазан'), findsOneWidget);
    expect(find.text('Другой'), findsNothing);
  });

  testWidgets('quick arrow keeps a 48pt target and mirrors in RTL', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: NexusQuickForwardButton(
              onTap: () {},
              onOpenFlexibleForwarding: () {},
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byType(NexusQuickForwardButton)),
      const Size.square(48),
    );
    final transforms = tester
        .widgetList<Transform>(
          find.ancestor(
            of: find.byIcon(CupertinoIcons.arrowshape_turn_up_right_fill),
            matching: find.byType(Transform),
          ),
        )
        .toList(growable: false);
    expect(
      transforms.any((widget) => widget.transform.storage.first < 0),
      isTrue,
    );
  });

  testWidgets('selection survives keyboard focus while source preview yields', (
    tester,
  ) async {
    final coordinator =
        QuickForwardCoordinator(
          accountId: 'account-1',
          service: _UnusedService(),
        )..present(
          source: const ForwardSourceReference(
            id: 'source',
            sourceChatId: 'channel-1',
            sourceMessageId: 'post-1',
            contentType: 'channel_post',
            channelPost: true,
          ),
          destinations: const <QuickForwardDestination>[
            QuickForwardDestination(
              chatId: 'one',
              title: 'Рамазан',
              kind: 'personal',
            ),
          ],
        );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickForwardSheet(
            coordinator: coordinator,
            sourcePreview: const Text('Публикация'),
            avatarBuilder: (_, _) => const ColoredBox(color: Colors.blue),
            onOpenFlexibleForwarding: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Рамазан'));
    await tester.pumpAndSettle();
    expect(coordinator.state.selectedChatIds, <String>{'one'});
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(find.text('Публикация'), findsNothing);
    expect(coordinator.state.selectedChatIds, <String>{'one'});
  });

  testWidgets('partial success remains inspectable and offers failed retry', (
    tester,
  ) async {
    final coordinator =
        QuickForwardCoordinator(
          accountId: 'account-1',
          service: _PartialService(),
        )..present(
          source: const ForwardSourceReference(
            id: 'source',
            sourceChatId: 'channel-1',
            sourceMessageId: 'post-1',
            contentType: 'channel_post',
            channelPost: true,
          ),
          destinations: const <QuickForwardDestination>[
            QuickForwardDestination(
              chatId: 'one',
              title: 'One',
              kind: 'personal',
            ),
            QuickForwardDestination(chatId: 'two', title: 'Two', kind: 'group'),
          ],
          initialSelection: const <String>{'one', 'two'},
        );
    await coordinator.send();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickForwardSheet(
            coordinator: coordinator,
            sourcePreview: const Text('Публикация'),
            avatarBuilder: (_, _) => const ColoredBox(color: Colors.blue),
            onOpenFlexibleForwarding: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Отправлено в 1 из 2 чатов'), findsOneWidget);
    expect(find.text('Повторить'), findsOneWidget);
    expect(coordinator.state.selectedChatIds, <String>{'one', 'two'});
  });
}
