import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/nexus_story_repository.dart';
import '../domain/nexus_story_models.dart';
import '../domain/nexus_story_upload.dart';

enum NexusStoryUploadJobPhase {
  queued,
  preparing,
  uploading,
  publishing,
  published,
  failed,
  cancelled,
}

enum NexusStoryUploadFailureKind {
  storage,
  processing,
  transport,
  publishing,
  cancelled,
  unknown,
}

class NexusStoryUploadException implements Exception {
  const NexusStoryUploadException({
    required this.kind,
    required this.message,
    required this.retryable,
    this.cause,
  });

  final NexusStoryUploadFailureKind kind;
  final String message;
  final bool retryable;
  final Object? cause;

  @override
  String toString() =>
      'NexusStoryUploadException($kind, retryable: $retryable, $message)';
}

@immutable
class NexusStoryUploadJobSnapshot {
  const NexusStoryUploadJobSnapshot({
    required this.draft,
    required this.phase,
    required this.progress,
    this.publishedStory,
    this.failure,
  });

  final NexusStoryUploadDraft draft;
  final NexusStoryUploadJobPhase phase;
  final double progress;
  final NexusStoryItem? publishedStory;
  final NexusStoryUploadException? failure;

  bool get canRetry =>
      phase == NexusStoryUploadJobPhase.failed && failure?.retryable == true;
}

class NexusStoryUploadCancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;

  void throwIfCancelled() {
    if (_cancelled) {
      throw const NexusStoryUploadException(
        kind: NexusStoryUploadFailureKind.cancelled,
        message: 'Story upload was cancelled.',
        retryable: false,
      );
    }
  }
}

abstract interface class NexusStoryUploadDraftStore {
  Future<void> save(NexusStoryUploadDraft draft);
  Future<NexusStoryUploadDraft?> load(String draftId);
  Future<List<NexusStoryUploadDraft>> loadAll();
  Future<void> delete(String draftId);
}

abstract interface class NexusStoryMediaUploader {
  Future<NexusStoryMedia> upload({
    required NexusStoryUploadDraft draft,
    required NexusStoryUploadCancellationToken cancellationToken,
    required void Function(double progress) onProgress,
  });
}

class NexusStoryUploadCoordinator {
  NexusStoryUploadCoordinator({
    required NexusStoryUploadDraftStore draftStore,
    required NexusStoryMediaUploader mediaUploader,
    required NexusStoryRepository repository,
  }) : _draftStore = draftStore,
       _mediaUploader = mediaUploader,
       _repository = repository;

  final NexusStoryUploadDraftStore _draftStore;
  final NexusStoryMediaUploader _mediaUploader;
  final NexusStoryRepository _repository;
  final StreamController<NexusStoryUploadJobSnapshot> _events =
      StreamController<NexusStoryUploadJobSnapshot>.broadcast(sync: true);
  final Map<String, NexusStoryUploadDraft> _drafts =
      <String, NexusStoryUploadDraft>{};
  final Map<String, NexusStoryUploadJobSnapshot> _snapshots =
      <String, NexusStoryUploadJobSnapshot>{};
  final Map<String, Future<NexusStoryItem>> _inFlight =
      <String, Future<NexusStoryItem>>{};
  final Map<String, NexusStoryUploadCancellationToken> _tokens =
      <String, NexusStoryUploadCancellationToken>{};

  bool _closed = false;

  Stream<NexusStoryUploadJobSnapshot> get events => _events.stream;

  Map<String, NexusStoryUploadJobSnapshot> get snapshots =>
      Map<String, NexusStoryUploadJobSnapshot>.unmodifiable(_snapshots);

  NexusStoryUploadJobSnapshot? snapshotFor(String draftId) =>
      _snapshots[draftId];

  Future<NexusStoryItem> submit(NexusStoryUploadDraft draft) {
    _ensureOpen();
    final existing = _inFlight[draft.id];
    if (existing != null) return existing;

    final future = _run(draft);
    _inFlight[draft.id] = future;
    return future;
  }

  Future<NexusStoryItem> retry(String draftId) async {
    _ensureOpen();
    final id = draftId.trim();
    final snapshot = _snapshots[id];
    if (snapshot != null && !snapshot.canRetry) {
      throw StateError('Story upload $id is not retryable.');
    }
    final draft = _drafts[id] ?? await _loadDraft(id);
    if (draft == null) {
      throw StateError('Story upload draft $id no longer exists.');
    }
    return submit(draft);
  }

  Future<void> restorePending({bool retryAutomatically = false}) async {
    _ensureOpen();
    final drafts = await _draftStore.loadAll();
    for (final draft in drafts) {
      _drafts[draft.id] = draft;
      _setSnapshot(
        NexusStoryUploadJobSnapshot(
          draft: draft,
          phase: NexusStoryUploadJobPhase.queued,
          progress: 0,
        ),
      );
      if (retryAutomatically) {
        try {
          await submit(draft);
        } on Object {
          // The failed state and typed failure are already published by _run.
        }
      }
    }
  }

  Future<void> cancel(String draftId, {bool deleteDraft = true}) async {
    final id = draftId.trim();
    _tokens[id]?.cancel();
    final running = _inFlight[id];
    if (running != null) {
      try {
        await running;
      } on Object {
        // Cancellation is reflected through the job snapshot.
      }
    }
    final draft = _drafts[id];
    if (draft != null) {
      _setSnapshot(
        NexusStoryUploadJobSnapshot(
          draft: draft,
          phase: NexusStoryUploadJobPhase.cancelled,
          progress: _snapshots[id]?.progress ?? 0,
          failure: const NexusStoryUploadException(
            kind: NexusStoryUploadFailureKind.cancelled,
            message: 'Story upload was cancelled.',
            retryable: false,
          ),
        ),
      );
    }
    if (deleteDraft) {
      await _draftStore.delete(id);
      _drafts.remove(id);
    }
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    for (final token in _tokens.values) {
      token.cancel();
    }
    final running = _inFlight.values.toList(growable: false);
    for (final future in running) {
      try {
        await future;
      } on Object {
        // Drafts remain persisted for explicit retry after next launch.
      }
    }
    await _events.close();
  }

  Future<NexusStoryItem> _run(NexusStoryUploadDraft draft) async {
    final token = NexusStoryUploadCancellationToken();
    _tokens[draft.id] = token;
    _drafts[draft.id] = draft;

    try {
      try {
        await _draftStore.save(draft);
      } catch (error) {
        throw NexusStoryUploadException(
          kind: NexusStoryUploadFailureKind.storage,
          message: 'Unable to persist story upload draft.',
          retryable: true,
          cause: error,
        );
      }

      _setSnapshot(
        NexusStoryUploadJobSnapshot(
          draft: draft,
          phase: NexusStoryUploadJobPhase.preparing,
          progress: 0,
        ),
      );
      token.throwIfCancelled();

      _setSnapshot(
        NexusStoryUploadJobSnapshot(
          draft: draft,
          phase: NexusStoryUploadJobPhase.uploading,
          progress: 0,
        ),
      );
      final media = await _mediaUploader.upload(
        draft: draft,
        cancellationToken: token,
        onProgress: (progress) {
          if (token.isCancelled || _closed) return;
          final previous = _snapshots[draft.id]?.progress ?? 0;
          final normalized = progress.isFinite
              ? progress.clamp(0.0, 1.0)
              : previous;
          _setSnapshot(
            NexusStoryUploadJobSnapshot(
              draft: draft,
              phase: NexusStoryUploadJobPhase.uploading,
              progress: normalized < previous ? previous : normalized,
            ),
          );
        },
      );
      token.throwIfCancelled();

      _setSnapshot(
        NexusStoryUploadJobSnapshot(
          draft: draft,
          phase: NexusStoryUploadJobPhase.publishing,
          progress: 1,
        ),
      );
      final story = await _repository.publishStory(
        NexusPublishStoryRequest(
          clientStoryId: draft.id,
          media: media,
          caption: draft.caption,
          privacy: draft.privacy,
          lifetime: draft.lifetime,
          pinToProfile: draft.pinToProfile,
        ),
      );
      token.throwIfCancelled();

      _setSnapshot(
        NexusStoryUploadJobSnapshot(
          draft: draft,
          phase: NexusStoryUploadJobPhase.published,
          progress: 1,
          publishedStory: story,
        ),
      );
      await _draftStore.delete(draft.id);
      _drafts.remove(draft.id);
      return story;
    } catch (error) {
      final failure = _normalizeFailure(error);
      _setSnapshot(
        NexusStoryUploadJobSnapshot(
          draft: draft,
          phase: failure.kind == NexusStoryUploadFailureKind.cancelled
              ? NexusStoryUploadJobPhase.cancelled
              : NexusStoryUploadJobPhase.failed,
          progress: _snapshots[draft.id]?.progress ?? 0,
          failure: failure,
        ),
      );
      throw failure;
    } finally {
      _tokens.remove(draft.id);
      _inFlight.remove(draft.id);
    }
  }

  NexusStoryUploadException _normalizeFailure(Object error) {
    if (error is NexusStoryUploadException) return error;
    if (error is NexusStoryRepositoryException) {
      return NexusStoryUploadException(
        kind: NexusStoryUploadFailureKind.publishing,
        message: error.message,
        retryable: error.retryable,
        cause: error,
      );
    }
    return NexusStoryUploadException(
      kind: NexusStoryUploadFailureKind.unknown,
      message: 'Unexpected story upload failure.',
      retryable: false,
      cause: error,
    );
  }

  Future<NexusStoryUploadDraft?> _loadDraft(String id) async {
    try {
      final draft = await _draftStore.load(id);
      if (draft != null) _drafts[id] = draft;
      return draft;
    } catch (error) {
      throw NexusStoryUploadException(
        kind: NexusStoryUploadFailureKind.storage,
        message: 'Unable to load story upload draft.',
        retryable: true,
        cause: error,
      );
    }
  }

  void _setSnapshot(NexusStoryUploadJobSnapshot snapshot) {
    _snapshots[snapshot.draft.id] = snapshot;
    if (!_events.isClosed) _events.add(snapshot);
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Story upload coordinator is closed.');
  }
}
