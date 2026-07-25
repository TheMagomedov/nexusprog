import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';
import 'package:nexus_chat/models/message.dart';
import 'package:nexus_chat/threads/reply_thread_service.dart';

import 'fake_video_pip_platform.dart';

void main() {
  late _FakeReplyThreadService service;
  late NexusMessageContextPlaybackAccessValidator validator;

  setUp(() {
    service = _FakeReplyThreadService();
    validator = NexusMessageContextPlaybackAccessValidator(service: service);
  });

  test(
    'allows exact accessible message with a regular video attachment',
    () async {
      service.page = _contextPage(_videoMessage());

      final result = await _validate(validator);

      expect(result, NexusPlaybackAccessDecision.allowed);
      expect(service.requests, <String>['chat-1/message-1']);
    },
  );

  test('denies mismatched context target and protected attachment', () async {
    service.page = ThreadMessageContextPage<Message>(
      messages: <Message>[_videoMessage()],
      targetMessageId: 'different-message',
      hasPrevious: false,
      hasNext: false,
    );
    expect(await _validate(validator), NexusPlaybackAccessDecision.denied);

    service.page = _contextPage(
      _videoMessage(
        attachment: const MessageAttachment(
          url: 'https://media.example/video.mp4',
          type: 'video',
          protectedContent: true,
        ),
      ),
    );
    expect(await _validate(validator), NexusPlaybackAccessDecision.denied);
  });

  test('denies view-once and reusable video-note attachments', () async {
    for (final attachment in <MessageAttachment>[
      const MessageAttachment(
        url: 'https://media.example/view-once.mp4',
        type: 'video',
        viewOnce: true,
      ),
      const MessageAttachment(
        url: 'https://media.example/video-note.mp4',
        type: 'video',
        videoCircle: true,
      ),
      const MessageAttachment(
        url: 'https://media.example/cipher.nxenc',
        type: 'video',
        encrypted: true,
      ),
    ]) {
      service.page = _contextPage(_videoMessage(attachment: attachment));
      expect(await _validate(validator), NexusPlaybackAccessDecision.denied);
    }
  });

  test('maps authorization/source errors to denial', () async {
    for (final code in <String>[
      'not_authorized',
      'not_found',
      'source_unavailable',
    ]) {
      service.error = ReplyThreadProtocolException(code);
      expect(await _validate(validator), NexusPlaybackAccessDecision.denied);
    }
  });

  test('maps transport and server failures to unavailable', () async {
    for (final code in <String>['transport_failed', 'request_failed']) {
      service.error = ReplyThreadProtocolException(code);
      expect(
        await _validate(validator),
        NexusPlaybackAccessDecision.unavailable,
      );
    }
  });
}

Future<NexusPlaybackAccessDecision> _validate(
  NexusPlaybackAccessValidator validator,
) => validator.validate(
  sourceContext: testVideoSource,
  asset: testVideoAsset,
  operation: NexusPlaybackAccessOperation.startPictureInPicture,
);

ThreadMessageContextPage<Message> _contextPage(Message message) =>
    ThreadMessageContextPage<Message>(
      messages: <Message>[message],
      targetMessageId: 'message-1',
      hasPrevious: false,
      hasNext: false,
    );

Message _videoMessage({MessageAttachment? attachment}) => Message(
  id: 'message-1',
  chatId: 'chat-1',
  text: '',
  senderId: 'sender-1',
  timestamp: DateTime.utc(2026, 7, 14),
  attachments: <MessageAttachment>[
    attachment ??
        const MessageAttachment(
          url: 'https://media.example/video.mp4',
          type: 'video',
          mimeType: 'video/mp4',
        ),
  ],
);

final class _FakeReplyThreadService implements ReplyThreadService<Message> {
  ThreadMessageContextPage<Message>? page;
  Object? error;
  final List<String> requests = <String>[];

  @override
  Future<ThreadMessageContextPage<Message>> fetchMessageContext({
    required String chatId,
    required String messageId,
  }) async {
    requests.add('$chatId/$messageId');
    final failure = error;
    error = null;
    if (failure != null) throw failure;
    return page!;
  }

  @override
  Future<ThreadPage<Message>> fetchThread({
    required String chatId,
    required String rootMessageId,
    String? cursor,
  }) => throw UnimplementedError();

  @override
  Future<void> markThreadRead({
    required String chatId,
    required String rootMessageId,
    required int upToSequence,
  }) => throw UnimplementedError();

  @override
  Future<Message> sendReply({
    required String chatId,
    required SendThreadReplyRequest request,
  }) => throw UnimplementedError();

  @override
  Future<void> setThreadFollowing({
    required String chatId,
    required String rootMessageId,
    required bool following,
  }) => throw UnimplementedError();

  @override
  Future<void> setThreadMuted({
    required String chatId,
    required String rootMessageId,
    required bool muted,
  }) => throw UnimplementedError();
}
