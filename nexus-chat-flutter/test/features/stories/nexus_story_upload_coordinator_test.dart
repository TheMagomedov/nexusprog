import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/stories/application/nexus_story_upload_coordinator.dart';
import 'package:nexus_chat/features/stories/data/nexus_story_repository.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_upload.dart';

import 'story_test_fixtures.dart';

void main() {
  late _MemoryDraftStore store;
  late _FakeUploader uploader;
  late _FakeRepository repository;
  late NexusStoryUploadCoordinator coordinator;

  setUp(() {
    store = _MemoryDraftStore();
    uploader = _FakeUploader();
    repository = _FakeRepository();
    coordinator = NexusStoryUploadCoordinator(
      draftStore: store,
      mediaUploader: uploader,
      repository: repository,
    );
  });

  tearDown(() async {
    await coordinator.dispose();
  });

  test(
    'persists draft, keeps progress monotonic, publishes and cleans up',
    () async {
      final events = <NexusStoryUploadJobSnapshot>[];
      final subscription = coordinator.events.listen(events.add);
      addTearDown(subscription.cancel);
      uploader.progressValues = <double>[0.4, 0.2, 0.8, 1];
      final draft = storyUploadDraft();

      final published = await coordinator.submit(draft);

      expect(published.id, 'published-draft-1');
      expect(repository.publishCalls, 1);
      expect(store.savedIds, contains(draft.id));
      expect(store.deletedIds, contains(draft.id));
      expect(store.values, isEmpty);
      expect(
        coordinator.snapshotFor(draft.id)?.phase,
        NexusStoryUploadJobPhase.published,
      );
      final uploadProgress = events
          .where((event) => event.phase == NexusStoryUploadJobPhase.uploading)
          .map((event) => event.progress)
          .toList();
      for (var index = 1; index < uploadProgress.length; index++) {
        expect(
          uploadProgress[index],
          greaterThanOrEqualTo(uploadProgress[index - 1]),
        );
      }
    },
  );

  test(
    'retains retryable failed draft and succeeds on explicit retry',
    () async {
      uploader.failuresRemaining = 1;
      final draft = storyUploadDraft(id: 'retry-draft');

      await expectLater(
        coordinator.submit(draft),
        throwsA(
          isA<NexusStoryUploadException>().having(
            (error) => error.retryable,
            'retryable',
            isTrue,
          ),
        ),
      );

      expect(coordinator.snapshotFor(draft.id)?.canRetry, isTrue);
      expect(store.values.containsKey(draft.id), isTrue);

      final published = await coordinator.retry(draft.id);

      expect(published.id, 'published-retry-draft');
      expect(uploader.calls, 2);
      expect(repository.publishCalls, 1);
      expect(store.values, isEmpty);
    },
  );

  test('coalesces duplicate submit calls for the same draft', () async {
    final gate = Completer<void>();
    uploader.gate = gate;
    final draft = storyUploadDraft(id: 'same');

    final first = coordinator.submit(draft);
    final second = coordinator.submit(draft);

    expect(identical(first, second), isTrue);
    gate.complete();
    await Future.wait(<Future<NexusStoryItem>>[first, second]);
    expect(uploader.calls, 1);
    expect(repository.publishCalls, 1);
  });

  test(
    'restores persisted drafts without publishing unless requested',
    () async {
      final draft = storyUploadDraft(id: 'restored');
      store.values[draft.id] = draft;

      await coordinator.restorePending();

      expect(
        coordinator.snapshotFor(draft.id)?.phase,
        NexusStoryUploadJobPhase.queued,
      );
      expect(uploader.calls, 0);
      expect(repository.publishCalls, 0);
    },
  );
}

class _MemoryDraftStore implements NexusStoryUploadDraftStore {
  final Map<String, NexusStoryUploadDraft> values =
      <String, NexusStoryUploadDraft>{};
  final List<String> savedIds = <String>[];
  final List<String> deletedIds = <String>[];

  @override
  Future<void> save(NexusStoryUploadDraft draft) async {
    values[draft.id] = draft;
    savedIds.add(draft.id);
  }

  @override
  Future<NexusStoryUploadDraft?> load(String draftId) async => values[draftId];

  @override
  Future<List<NexusStoryUploadDraft>> loadAll() async => values.values.toList();

  @override
  Future<void> delete(String draftId) async {
    values.remove(draftId);
    deletedIds.add(draftId);
  }
}

class _FakeUploader implements NexusStoryMediaUploader {
  int calls = 0;
  int failuresRemaining = 0;
  List<double> progressValues = <double>[1];
  Completer<void>? gate;

  @override
  Future<NexusStoryMedia> upload({
    required NexusStoryUploadDraft draft,
    required NexusStoryUploadCancellationToken cancellationToken,
    required void Function(double progress) onProgress,
  }) async {
    calls += 1;
    if (gate != null) await gate!.future;
    cancellationToken.throwIfCancelled();
    if (failuresRemaining > 0) {
      failuresRemaining -= 1;
      throw const NexusStoryUploadException(
        kind: NexusStoryUploadFailureKind.transport,
        message: 'Temporary network error.',
        retryable: true,
      );
    }
    for (final progress in progressValues) {
      onProgress(progress);
    }
    return NexusStoryPhoto(
      remoteUri: Uri.parse('https://cdn.nexus.test/${draft.id}.jpg'),
      previewUri: Uri.parse('https://cdn.nexus.test/${draft.id}-preview.jpg'),
      thumbnailUri: Uri.parse('https://cdn.nexus.test/${draft.id}-thumb.jpg'),
      width: draft.asset.width,
      height: draft.asset.height,
    );
  }
}

class _FakeRepository implements NexusStoryRepository {
  int publishCalls = 0;

  @override
  Future<NexusStoryItem> publishStory(NexusPublishStoryRequest request) async {
    publishCalls += 1;
    return storyItem(id: 'published-${request.clientStoryId}');
  }

  @override
  Future<void> deleteStory({required String storyId}) async {}

  @override
  Future<NexusStoryItem> fetchStory({required String storyId}) async =>
      storyItem(id: storyId);

  @override
  Future<NexusStoryRailPage> fetchStoryRail({
    String? cursor,
    int limit = 100,
  }) async => NexusStoryRailPage(
    groups: <NexusStoryOwnerGroup>[],
    nextCursor: null,
    serverTime: storyTestNow,
  );

  @override
  Future<List<NexusStoryItem>> fetchStories({required String ownerId}) async =>
      <NexusStoryItem>[];

  @override
  Future<NexusStoryItem> pinToProfile({
    required String storyId,
    required bool pinned,
  }) async => storyItem(id: storyId);

  @override
  Future<void> react({
    required String storyId,
    required String? reaction,
  }) async {}

  @override
  Future<void> registerView({
    required String storyId,
    required Duration watchTime,
  }) async {}

  @override
  Future<NexusStoryReplyReceipt> reply({
    required String storyId,
    required String text,
  }) async => NexusStoryReplyReceipt(
    messageId: 'message',
    chatId: 'chat',
    createdAt: storyTestNow,
  );

  @override
  Future<NexusStoryShareReceipt> share({
    required String storyId,
    required String targetChatId,
  }) async => NexusStoryShareReceipt(
    targetChatId: targetChatId,
    messageId: 'message',
    sharedAt: storyTestNow,
  );

  @override
  Future<NexusStoryItem> updatePrivacy({
    required String storyId,
    required NexusStoryPrivacyRule privacy,
    required int expectedVersion,
  }) async => storyItem(id: storyId, privacy: privacy);
}
