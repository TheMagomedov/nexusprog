import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/forwarding/application/quick_forward_coordinator.dart';
import 'package:nexus_chat/features/forwarding/data/quick_forward_service.dart';
import 'package:nexus_chat/features/forwarding/domain/forward_models.dart';
import 'package:nexus_chat/features/forwarding/domain/quick_forward_models.dart';

class _Service implements QuickForwardService {
  final List<QuickForwardRequest> requests = <QuickForwardRequest>[];
  QuickForwardResult? result;

  @override
  Future<QuickForwardResult> send(QuickForwardRequest request) async {
    requests.add(request);
    return result ??
        QuickForwardResult(
          operationId: request.operationId,
          results: request.destinationChatIds
              .map(
                (id) => QuickForwardDestinationResult(
                  chatId: id,
                  status: QuickForwardDestinationStatus.sent,
                ),
              )
              .toList(),
        );
  }
}

class _DeferredService implements QuickForwardService {
  final List<QuickForwardRequest> requests = <QuickForwardRequest>[];
  final Completer<QuickForwardResult> completer =
      Completer<QuickForwardResult>();

  @override
  Future<QuickForwardResult> send(QuickForwardRequest request) {
    requests.add(request);
    return completer.future;
  }
}

class _SequenceService implements QuickForwardService {
  final List<QuickForwardRequest> requests = <QuickForwardRequest>[];
  final List<QuickForwardResult> results = <QuickForwardResult>[];

  @override
  Future<QuickForwardResult> send(QuickForwardRequest request) async {
    requests.add(request);
    return results.removeAt(0);
  }
}

const _source = ForwardSourceReference(
  id: 'source',
  sourceChatId: 'channel-1',
  sourceMessageId: 'post-1',
  sourceRevision: 7,
  contentType: 'channel_post',
  publicPost: true,
);

const _targets = <QuickForwardDestination>[
  QuickForwardDestination(chatId: 'one', title: 'One', kind: 'personal'),
  QuickForwardDestination(chatId: 'two', title: 'Two', kind: 'group'),
  QuickForwardDestination(
    chatId: 'blocked',
    title: 'Blocked',
    kind: 'channel',
    writable: false,
    disabledReason: 'Read only',
  ),
];

void main() {
  test('protected sources never enter quick mode', () {
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: _Service(),
    );

    expect(
      () => coordinator.present(
        source: const ForwardSourceReference(
          id: 'protected',
          sourceChatId: 'channel-1',
          sourceMessageId: 'post-1',
          contentType: 'photo',
          protectedContent: true,
        ),
        destinations: _targets,
      ),
      throwsA(isA<QuickForwardError>()),
    );
  });

  test('selection is multi-target, bounded and excludes read-only chats', () {
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: _Service(),
      maximumRecipients: 1,
    )..present(source: _source, destinations: _targets);

    expect(coordinator.toggleRecipient('one'), isTrue);
    expect(coordinator.toggleRecipient('two'), isFalse);
    expect(coordinator.toggleRecipient('blocked'), isFalse);
    expect(coordinator.state.selectedChatIds, <String>{'one'});
  });

  test('comment remains separate and quick draft keeps attribution', () async {
    final service = _Service();
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: service,
      operationIdFactory: () => 'operation-1',
    )..present(source: _source, destinations: _targets);
    coordinator.toggleRecipient('one');
    coordinator.updateComment('Комментарий');

    final draft = coordinator.buildFlexibleDraft();
    expect(draft.comment, 'Комментарий');
    expect(draft.attribution, ForwardAttributionRequest.showSender);
    final result = await coordinator.send();
    expect(result.isSuccess, isTrue);
    expect(service.requests.single.comment, 'Комментарий');
    expect(service.requests.single.operationId, 'operation-1');
  });

  test(
    'partial result keeps selection and exposes failed recipients',
    () async {
      final service = _Service()
        ..result = const QuickForwardResult(
          operationId: 'operation-1',
          results: <QuickForwardDestinationResult>[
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
      final coordinator = QuickForwardCoordinator(
        accountId: 'account-1',
        service: service,
        operationIdFactory: () => 'operation-1',
      )..present(source: _source, destinations: _targets);
      coordinator.toggleRecipient('one');
      coordinator.toggleRecipient('two');

      final result = await coordinator.send();
      expect(result.isPartial, isTrue);
      expect(coordinator.state.phase, QuickForwardPhase.partiallyCompleted);
      expect(coordinator.state.selectedChatIds, <String>{'one', 'two'});
    },
  );

  test('deleted source invalidates an already open sheet', () {
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: _Service(),
    )..present(source: _source, destinations: _targets);

    coordinator.invalidateDeletedSource();
    expect(coordinator.state.phase, QuickForwardPhase.failed);
    expect(coordinator.state.error?.code, 'source_deleted');
  });

  test('quick mode is limited to channel publications', () {
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: _Service(),
    );
    const ordinaryMessage = ForwardSourceReference(
      id: 'message',
      sourceChatId: 'group-1',
      sourceMessageId: 'message-1',
      contentType: 'text',
    );
    const privateChannelPost = ForwardSourceReference(
      id: 'post',
      sourceChatId: 'private-channel',
      sourceMessageId: 'post-1',
      contentType: 'channel_post',
      channelPost: true,
    );

    expect(
      () =>
          coordinator.present(source: ordinaryMessage, destinations: _targets),
      throwsA(isA<QuickForwardError>()),
    );
    expect(
      () => coordinator.present(
        source: privateChannelPost,
        destinations: _targets,
      ),
      returnsNormally,
    );
  });

  test('repeated send taps share one in-flight idempotent operation', () async {
    final service = _DeferredService();
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: service,
      operationIdFactory: () => 'operation-1',
    )..present(source: _source, destinations: _targets);
    coordinator.toggleRecipient('one');

    final first = coordinator.send();
    final second = coordinator.send();
    expect(identical(first, second), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(service.requests, hasLength(1));
    service.completer.complete(
      const QuickForwardResult(
        operationId: 'operation-1',
        results: <QuickForwardDestinationResult>[
          QuickForwardDestinationResult(
            chatId: 'one',
            status: QuickForwardDestinationStatus.sent,
          ),
        ],
      ),
    );
    await Future.wait(<Future<QuickForwardResult>>[first, second]);
  });

  test('editing a completed draft creates a new operation id', () async {
    final service = _Service();
    var nextId = 0;
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: service,
      operationIdFactory: () => 'operation-${++nextId}',
    )..present(source: _source, destinations: _targets);
    coordinator.toggleRecipient('one');
    await coordinator.send();
    coordinator.updateComment('new comment');
    await coordinator.send();

    expect(service.requests.map((request) => request.operationId), <String>[
      'operation-1',
      'operation-2',
    ]);
  });

  test(
    'retryFailed selects only failed recipients with a fresh operation',
    () async {
      final service = _SequenceService()
        ..results.addAll(<QuickForwardResult>[
          const QuickForwardResult(
            operationId: 'operation-1',
            results: <QuickForwardDestinationResult>[
              QuickForwardDestinationResult(
                chatId: 'one',
                status: QuickForwardDestinationStatus.sent,
              ),
              QuickForwardDestinationResult(
                chatId: 'two',
                status: QuickForwardDestinationStatus.failed,
              ),
            ],
          ),
          const QuickForwardResult(
            operationId: 'operation-2',
            results: <QuickForwardDestinationResult>[
              QuickForwardDestinationResult(
                chatId: 'two',
                status: QuickForwardDestinationStatus.sent,
              ),
            ],
          ),
        ]);
      var nextId = 0;
      final coordinator = QuickForwardCoordinator(
        accountId: 'account-1',
        service: service,
        operationIdFactory: () => 'operation-${++nextId}',
      )..present(source: _source, destinations: _targets);
      coordinator.toggleRecipient('one');
      coordinator.toggleRecipient('two');
      await coordinator.send();

      await coordinator.retryFailed();

      expect(service.requests.last.destinationChatIds, <String>['two']);
      expect(service.requests.last.operationId, 'operation-2');
    },
  );

  test('all recipient failures remain a failed, inspectable result', () async {
    final service = _Service()
      ..result = const QuickForwardResult(
        operationId: 'operation-1',
        results: <QuickForwardDestinationResult>[
          QuickForwardDestinationResult(
            chatId: 'one',
            status: QuickForwardDestinationStatus.failed,
            errorCode: 'cannot_write',
          ),
        ],
      );
    final coordinator = QuickForwardCoordinator(
      accountId: 'account-1',
      service: service,
      operationIdFactory: () => 'operation-1',
    )..present(source: _source, destinations: _targets);
    coordinator.toggleRecipient('one');

    final result = await coordinator.send();

    expect(result.isFailure, isTrue);
    expect(coordinator.state.phase, QuickForwardPhase.failed);
    expect(coordinator.state.result, same(result));
  });
}
