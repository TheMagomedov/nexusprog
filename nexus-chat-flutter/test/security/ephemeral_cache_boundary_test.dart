import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/message.dart';
import 'package:nexus_chat/services/account_scope.dart';
import 'package:nexus_chat/services/media_download_service.dart';
import 'package:nexus_chat/services/media_url_refresh_service.dart';
import 'package:nexus_chat/services/message_cache_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const accountId = 'ephemeral-cache-test-account';
  const chatId = 'direct-chat';

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'auto_download': true,
    });
    AccountScope.I.setCurrentUser(accountId);
    MessageCacheService.setCurrentUser(accountId);
    await MessageCacheService.flushNow();
  });

  tearDown(() async {
    await MessageCacheService.flushNow();
    MessageCacheService.clearCurrentUser();
    AccountScope.I.clear();
  });

  test(
    'ordinary message cache persists only a redacted ephemeral stub',
    () async {
      final message = Message(
        id: 'ephemeral-message',
        chatId: chatId,
        text: 'SECRET_CAPTION_SENTINEL',
        senderId: 'sender',
        timestamp: DateTime.utc(2026, 7, 14, 8),
        attachments: const <MessageAttachment>[
          MessageAttachment(
            url: 'https://private.invalid/SECRET_URL_SENTINEL',
            type: 'image',
            name: 'SECRET_FILENAME_SENTINEL.jpg',
            size: 987654,
            duration: 42,
            thumbnail: 'https://private.invalid/SECRET_THUMB_SENTINEL',
            localPath: '/private/SECRET_PATH_SENTINEL.jpg',
            viewOnce: true,
            viewOnceTtlSeconds: 10,
          ),
        ],
      );

      await MessageCacheService.saveMessages(chatId, <Message>[
        message,
      ], accountId: accountId);

      final preferences = await SharedPreferences.getInstance();
      final raw = preferences
          .getStringList('msg_cache_${accountId}_$chatId')!
          .join();
      for (final secret in const <String>[
        'SECRET_CAPTION_SENTINEL',
        'SECRET_URL_SENTINEL',
        'SECRET_FILENAME_SENTINEL',
        'SECRET_THUMB_SENTINEL',
        'SECRET_PATH_SENTINEL',
      ]) {
        expect(raw, isNot(contains(secret)));
      }

      final restored = await MessageCacheService.loadMessages(
        chatId,
        refreshMediaUrls: false,
        accountId: accountId,
      );
      expect(restored, hasLength(1));
      expect(restored.single.text, isEmpty);
      final attachment = restored.single.attachments.single;
      expect(attachment.viewOnce, isTrue);
      expect(attachment.viewOnceTtlSeconds, 10);
      expect(attachment.url, isEmpty);
      expect(attachment.thumbnail, isNull);
      expect(attachment.localPath, isNull);
      expect(attachment.name, isNull);
      expect(attachment.duration, isNull);
      expect(attachment.size, isNull);
    },
  );

  test('generic ephemeral reply never persists source caption', () async {
    final reply = Message(
      id: 'generic-reply',
      chatId: chatId,
      text: 'safe reply body',
      senderId: 'sender',
      timestamp: DateTime.utc(2026, 7, 14, 8, 1),
      replyToId: 'ephemeral-source',
      replyTo: const MessageReply(
        messageId: 'ephemeral-source',
        senderName: 'Source author',
        text: 'SECRET_REPLY_CAPTION_SENTINEL',
        attachmentType: 'ephemeral_video',
      ),
    );

    await MessageCacheService.saveMessages(chatId, <Message>[
      reply,
    ], accountId: accountId);
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences
        .getStringList('msg_cache_${accountId}_$chatId')!
        .join();
    expect(raw, isNot(contains('SECRET_REPLY_CAPTION_SENTINEL')));

    final restored = await MessageCacheService.loadMessages(
      chatId,
      refreshMediaUrls: false,
      accountId: accountId,
    );
    expect(restored.single.replyTo?.text, 'Исчезающее видео');
  });

  test(
    'shared download and URL refresh pipelines reject ephemeral media',
    () async {
      final message = Message(
        id: 'no-shared-pipeline',
        chatId: chatId,
        text: '',
        senderId: 'sender',
        timestamp: DateTime.utc(2026, 7, 14, 8, 2),
        attachments: const <MessageAttachment>[
          MessageAttachment(
            url: 'https://private.invalid/leased-object',
            type: 'video',
            viewOnce: true,
            viewOnceTtlSeconds: 3,
          ),
        ],
      );

      final downloadResult = await MediaDownloadService.instance
          .downloadMessageMedia(message);
      final refreshResult = await MediaUrlRefreshService.instance
          .refreshMessage(message);

      expect(identical(downloadResult, message), isTrue);
      expect(identical(refreshResult, message), isTrue);
    },
  );
}
