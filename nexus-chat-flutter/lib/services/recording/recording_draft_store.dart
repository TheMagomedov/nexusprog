import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../serialized_write_queue.dart';
import 'unified_recorder_models.dart';

typedef RecordingRootDirectoryProvider = Future<Directory> Function();

/// Durable, account- and chat-scoped storage for segmented recorder drafts.
///
/// Every draft owns a directory containing its manifest and media segments.
/// Manifest replacement is performed through a flushed temporary file and an
/// atomic rename on iOS/macOS. A last-known-good backup is retained so an
/// interrupted or corrupt write never destroys a recoverable draft.
class RecordingDraftStore {
  RecordingDraftStore({
    RecordingRootDirectoryProvider? rootDirectoryProvider,
    DateTime Function()? now,
    SerializedWriteQueue? writeQueue,
  }) : _rootDirectoryProvider = rootDirectoryProvider ?? _defaultRootDirectory,
       _now = now ?? DateTime.now,
       _writeQueue = writeQueue ?? _sharedWriteQueue;

  static const String manifestFileName = 'manifest.json';
  static const String backupFileName = 'manifest.backup.json';
  static const String freezeFrameFileName = 'freeze_frame.jpg';
  static const Duration defaultDraftTtl = Duration(hours: 24);
  static final SerializedWriteQueue _sharedWriteQueue = SerializedWriteQueue();
  static const MethodChannel _systemChannel = MethodChannel(
    'com.nexus.nexus_chat/system',
  );

  final RecordingRootDirectoryProvider _rootDirectoryProvider;
  final DateTime Function() _now;
  final SerializedWriteQueue _writeQueue;

  static Future<Directory> _defaultRootDirectory() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}recording_drafts_v1',
    );
    await directory.create(recursive: true);
    if (Platform.isIOS) {
      try {
        await _systemChannel.invokeMethod<void>(
          'protectRecordingDraftDirectory',
          <String, Object>{'path': directory.path},
        );
      } on MissingPluginException {
        // Backward-compatible with an older host during a rolling upgrade.
        // Same-directory atomic writes still inherit the container default.
      }
    }
    return directory;
  }

  Future<RecordingDraft> createDraft({
    required String accountId,
    required String chatId,
    required ComposerCaptureMode kind,
  }) async {
    _validateScope(accountId, chatId);
    final now = _now().toUtc();
    final draft = RecordingDraft(
      id: _newId(now),
      accountId: accountId.trim(),
      chatId: chatId.trim(),
      kind: kind,
      segments: const <RecordingSegment>[],
      accumulatedDuration: Duration.zero,
      waveformSamples: const <double>[],
      createdAt: now,
      lastModifiedAt: now,
      status: RecordingDraftStatus.recording,
    );
    await saveDraft(draft);
    return draft;
  }

  Future<void> saveDraft(RecordingDraft draft) {
    _validateScope(draft.accountId, draft.chatId);
    if (draft.id.trim().isEmpty) {
      throw const FormatException('Draft id cannot be empty');
    }
    for (final segment in draft.segments) {
      if (segment.kind != draft.kind) {
        throw StateError('Cannot mix voice and video-note segments');
      }
      if (!segment.isUsable) {
        throw StateError('Cannot persist an empty recording segment');
      }
    }

    final normalized = draft.segments.isEmpty
        ? draft
        : draft.copyWith(accumulatedDuration: draft.calculatedDuration);
    return _writeQueue.run(draft.accountId, () => _writeManifest(normalized));
  }

  Future<RecordingDraft?> loadDraft({
    required String accountId,
    required String chatId,
    required String draftId,
  }) async {
    _validateScope(accountId, chatId);
    await _writeQueue.wait(accountId);
    final directory = await draftDirectory(
      accountId: accountId,
      chatId: chatId,
      draftId: draftId,
    );
    return _readManifest(
      directory,
      expectedAccountId: accountId,
      expectedChatId: chatId,
    );
  }

  Future<List<RecordingDraft>> listDrafts({
    required String accountId,
    required String chatId,
  }) async {
    _validateScope(accountId, chatId);
    await _writeQueue.wait(accountId);
    final directory = await _chatDirectory(accountId, chatId);
    if (!await directory.exists()) return const <RecordingDraft>[];

    final drafts = <RecordingDraft>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final draft = await _readManifest(
        entity,
        expectedAccountId: accountId,
        expectedChatId: chatId,
      );
      if (draft != null) drafts.add(draft);
    }
    drafts.sort((a, b) => b.lastModifiedAt.compareTo(a.lastModifiedAt));
    return List<RecordingDraft>.unmodifiable(drafts);
  }

  Future<RecordingDraft?> latestRecoverableDraft({
    required String accountId,
    required String chatId,
    ComposerCaptureMode? kind,
  }) async {
    final drafts = await listDrafts(accountId: accountId, chatId: chatId);
    for (final draft in drafts) {
      if (kind != null && draft.kind != kind) continue;
      if (draft.status == RecordingDraftStatus.paused ||
          draft.status == RecordingDraftStatus.previewing ||
          draft.status == RecordingDraftStatus.failed ||
          draft.status == RecordingDraftStatus.recording) {
        return draft;
      }
    }
    return null;
  }

  /// Reserves the next deterministic segment path inside a draft directory.
  /// The recorder owns writing/closing the returned file.
  Future<File> allocateSegmentFile(RecordingDraft draft, {int? index}) async {
    final directory = await draftDirectory(
      accountId: draft.accountId,
      chatId: draft.chatId,
      draftId: draft.id,
    );
    await directory.create(recursive: true);
    final segmentIndex = index ?? draft.segments.length;
    if (segmentIndex < 0) throw RangeError.value(segmentIndex, 'index');
    final extension = draft.kind == ComposerCaptureMode.voice ? 'm4a' : 'mp4';
    final serial = segmentIndex.toString().padLeft(3, '0');
    return File(
      '${directory.path}${Platform.pathSeparator}segment_$serial.$extension',
    );
  }

  /// Returns the draft-owned freeze-frame path used by a paused video note.
  /// Keeping the frame in the draft directory makes cancel/sent/TTL cleanup
  /// remove it together with segments and composed previews.
  Future<File> allocateFreezeFrameFile(RecordingDraft draft) async {
    if (draft.kind != ComposerCaptureMode.videoNote) {
      throw StateError('Only video-note drafts can own a freeze frame');
    }
    final directory = await draftDirectory(
      accountId: draft.accountId,
      chatId: draft.chatId,
      draftId: draft.id,
    );
    await directory.create(recursive: true);
    return File(
      '${directory.path}${Platform.pathSeparator}$freezeFrameFileName',
    );
  }

  Future<Directory> draftDirectory({
    required String accountId,
    required String chatId,
    required String draftId,
  }) async {
    _validateScope(accountId, chatId);
    final safeDraftId = _safeDraftId(draftId);
    final chatDirectory = await _chatDirectory(accountId, chatId);
    return Directory(
      '${chatDirectory.path}${Platform.pathSeparator}$safeDraftId',
    );
  }

  Future<void> deleteDraft({
    required String accountId,
    required String chatId,
    required String draftId,
  }) {
    _validateScope(accountId, chatId);
    return _writeQueue.run(accountId, () async {
      final directory = await draftDirectory(
        accountId: accountId,
        chatId: chatId,
        draftId: draftId,
      );
      if (!await directory.exists()) return;
      final draft = await _readManifest(
        directory,
        expectedAccountId: accountId,
        expectedChatId: chatId,
      );
      await _deleteDraftDirectory(directory, draft);
    });
  }

  /// Deletes unfinished drafts whose last mutation is older than [ttl].
  ///
  /// Recent corrupt manifests are deliberately retained: a subsequent launch
  /// can still recover their backup. Old corrupt directories use filesystem
  /// modification time and are cleaned only after the same TTL.
  Future<int> cleanupExpired({
    Duration ttl = defaultDraftTtl,
    String? accountId,
  }) async {
    if (ttl.isNegative) throw ArgumentError.value(ttl, 'ttl');
    final root = await _rootDirectoryProvider();
    if (!await root.exists()) return 0;
    final cutoff = _now().toUtc().subtract(ttl);
    var removed = 0;

    final accountDirectories = <Directory>[];
    if (accountId != null && accountId.trim().isNotEmpty) {
      accountDirectories.add(
        Directory(
          '${root.path}${Platform.pathSeparator}accounts'
          '${Platform.pathSeparator}${_scopeComponent(accountId)}',
        ),
      );
    } else {
      final accounts = Directory(
        '${root.path}${Platform.pathSeparator}accounts',
      );
      if (!await accounts.exists()) return 0;
      await for (final entity in accounts.list(followLinks: false)) {
        if (entity is Directory) accountDirectories.add(entity);
      }
    }

    for (final accountDirectory in accountDirectories) {
      final queueScope = accountId != null && accountId.trim().isNotEmpty
          ? accountId.trim()
          : (_accountIdFromDirectory(accountDirectory) ??
                'recording-cleanup:${accountDirectory.absolute.path}');
      var accountRemoved = 0;
      // The app and the one-time residue cleaner own separate store instances.
      // Default stores share this queue, so TTL deletion cannot race a manifest
      // commit for the same account and remove a just-paused draft.
      await _writeQueue.run(queueScope, () async {
        if (!await accountDirectory.exists()) return;
        accountRemoved = await _cleanupAccountDirectory(
          accountDirectory,
          cutoff,
        );
      });
      removed += accountRemoved;
    }
    return removed;
  }

  /// Fail-closed process/account lifecycle cleanup for a view-once send that
  /// crashed after the user pressed Send. Paused/recording drafts are still
  /// author-owned previews and remain recoverable; finalizing/uploading drafts
  /// may have crossed the encryption/commit boundary and are removed.
  Future<int> cleanupOneTimeSendResidue({
    required String accountId,
    bool includeAuthorDrafts = false,
  }) async {
    final normalizedAccount = accountId.trim();
    if (normalizedAccount.isEmpty) {
      throw ArgumentError.value(accountId, 'accountId');
    }
    var removed = 0;
    await _writeQueue.run(normalizedAccount, () async {
      final root = await _rootDirectoryProvider();
      final chats = Directory(
        '${root.path}${Platform.pathSeparator}accounts'
        '${Platform.pathSeparator}${_scopeComponent(normalizedAccount)}'
        '${Platform.pathSeparator}chats',
      );
      if (!await chats.exists()) return;
      await for (final chat in chats.list(followLinks: false)) {
        if (chat is! Directory) continue;
        await for (final draftDirectory in chat.list(followLinks: false)) {
          if (draftDirectory is! Directory) continue;
          final draft = await _readManifest(
            draftDirectory,
            expectedAccountId: normalizedAccount,
          );
          final isSensitiveSend =
              draft?.playbackPolicy == RecordedNotePlaybackPolicy.viewOnce &&
              (includeAuthorDrafts ||
                  draft?.status == RecordingDraftStatus.finalizing ||
                  draft?.status == RecordingDraftStatus.uploading);
          if (!isSensitiveSend) {
            continue;
          }
          await _deleteDraftDirectory(draftDirectory, draft);
          removed += 1;
        }
      }
    });
    return removed;
  }

  Future<int> _cleanupAccountDirectory(
    Directory accountDirectory,
    DateTime cutoff,
  ) async {
    var removed = 0;
    final chats = Directory(
      '${accountDirectory.path}${Platform.pathSeparator}chats',
    );
    if (!await chats.exists()) return 0;
    await for (final chatEntity in chats.list(followLinks: false)) {
      if (chatEntity is! Directory) continue;
      await for (final draftEntity in chatEntity.list(followLinks: false)) {
        if (draftEntity is! Directory) continue;
        final draft = await _readManifest(draftEntity);
        DateTime modified;
        if (draft != null) {
          modified = draft.lastModifiedAt.toUtc();
        } else {
          try {
            modified = (await draftEntity.stat()).modified.toUtc();
          } on FileSystemException {
            continue;
          }
        }
        if (modified.isAfter(cutoff)) continue;
        await _deleteDraftDirectory(draftEntity, draft);
        removed++;
      }
    }
    return removed;
  }

  Future<Directory> _chatDirectory(String accountId, String chatId) async {
    final root = await _rootDirectoryProvider();
    return Directory(
      '${root.path}${Platform.pathSeparator}accounts'
      '${Platform.pathSeparator}${_scopeComponent(accountId)}'
      '${Platform.pathSeparator}chats'
      '${Platform.pathSeparator}${_scopeComponent(chatId)}',
    );
  }

  Future<void> _writeManifest(RecordingDraft draft) async {
    final directory = await draftDirectory(
      accountId: draft.accountId,
      chatId: draft.chatId,
      draftId: draft.id,
    );
    await directory.create(recursive: true);
    final manifest = File(
      '${directory.path}${Platform.pathSeparator}$manifestFileName',
    );
    final backup = File(
      '${directory.path}${Platform.pathSeparator}$backupFileName',
    );
    await _deleteStaleManifestFiles(directory);

    if (await manifest.exists()) {
      try {
        // Do not replace a good backup with corrupt primary data.
        final previous = await manifest.readAsString();
        RecordingDraft.decode(previous);
        await _atomicWriteString(backup, previous, label: 'backup');
      } on Object {
        // Keep the last-known-good backup.
      }
    }

    await _atomicWriteString(manifest, draft.encode(), label: 'manifest');
  }

  Future<void> _atomicWriteString(
    File target,
    String contents, {
    required String label,
  }) async {
    final directory = target.parent;
    final token = _newId(_now().toUtc());
    final temporary = File(
      '${directory.path}${Platform.pathSeparator}.$label.$token.tmp',
    );
    final displaced = File(
      '${directory.path}${Platform.pathSeparator}.$label.$token.previous.tmp',
    );

    // The temp file is created in the same Application Support directory as
    // its target. On Apple platforms it therefore inherits the directory's
    // data-protection class, and same-directory rename preserves it. On other
    // filesystems this remains a portable flushed atomic-replace strategy.
    var targetDisplaced = false;
    try {
      await temporary.writeAsString(contents, flush: true);
      try {
        await temporary.rename(target.path);
      } on FileSystemException {
        // Some filesystems do not replace an existing target with rename.
        // Move the last committed file aside first, then roll it back if
        // installing the new commit fails; never delete the only good copy.
        if (await target.exists()) {
          await target.rename(displaced.path);
          targetDisplaced = true;
        }
        try {
          await temporary.rename(target.path);
        } on Object {
          if (targetDisplaced &&
              !await target.exists() &&
              await displaced.exists()) {
            await displaced.rename(target.path);
            targetDisplaced = false;
          }
          rethrow;
        }
      }
    } finally {
      if (await temporary.exists()) await temporary.delete();
      if (targetDisplaced &&
          await target.exists() &&
          await displaced.exists()) {
        await displaced.delete();
      }
    }
  }

  Future<void> _deleteStaleManifestFiles(Directory directory) async {
    if (!await directory.exists()) return;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      final stale =
          (name.startsWith('.manifest.') || name.startsWith('.backup.')) &&
          name.endsWith('.tmp');
      if (stale) await _deleteFileBestEffort(entity);
    }
  }

  Future<void> _deleteDraftDirectory(
    Directory directory,
    RecordingDraft? draft,
  ) async {
    final legacyFreezeFrame = draft?.lastVideoFramePath;
    if (await directory.exists()) await directory.delete(recursive: true);
    if (legacyFreezeFrame == null || legacyFreezeFrame.trim().isEmpty) return;

    // Current freeze frames are draft-owned and disappear recursively above.
    // Older builds stored camera snapshots in the app temp directory; clean
    // only that narrowly-scoped image path, never an arbitrary manifest path.
    final frame = File(legacyFreezeFrame);
    if (_isInside(frame.absolute.path, directory.absolute.path) ||
        !_isSafeLegacyFreezeFrame(frame)) {
      return;
    }
    await _deleteFileBestEffort(frame);
  }

  bool _isSafeLegacyFreezeFrame(File file) {
    final extension = file.path.split('.').last.toLowerCase();
    if (!const <String>{'jpg', 'jpeg', 'png', 'heic'}.contains(extension)) {
      return false;
    }
    return _isInside(file.absolute.path, Directory.systemTemp.absolute.path);
  }

  static bool _isInside(String candidate, String directory) {
    final prefix = directory.endsWith(Platform.pathSeparator)
        ? directory
        : '$directory${Platform.pathSeparator}';
    return candidate == directory || candidate.startsWith(prefix);
  }

  static Future<void> _deleteFileBestEffort(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Cleanup is retried by the next save/TTL sweep.
    }
  }

  Future<RecordingDraft?> _readManifest(
    Directory directory, {
    String? expectedAccountId,
    String? expectedChatId,
  }) async {
    final candidates = <File>[
      File('${directory.path}${Platform.pathSeparator}$manifestFileName'),
      File('${directory.path}${Platform.pathSeparator}$backupFileName'),
    ];
    for (final candidate in candidates) {
      if (!await candidate.exists()) continue;
      try {
        final draft = RecordingDraft.decode(await candidate.readAsString());
        if (expectedAccountId != null &&
            draft.accountId.trim() != expectedAccountId.trim()) {
          continue;
        }
        if (expectedChatId != null &&
            draft.chatId.trim() != expectedChatId.trim()) {
          continue;
        }
        return draft;
      } on Object {
        // Try the backup; never clear a directory because one read failed.
      }
    }
    return null;
  }

  static void _validateScope(String accountId, String chatId) {
    if (accountId.trim().isEmpty) {
      throw const FormatException('accountId cannot be empty');
    }
    if (chatId.trim().isEmpty) {
      throw const FormatException('chatId cannot be empty');
    }
  }

  static String _scopeComponent(String value) =>
      base64Url.encode(utf8.encode(value.trim())).replaceAll('=', '');

  static String? _accountIdFromDirectory(Directory directory) {
    final segments = directory.uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    if (segments.isEmpty) return null;
    final encoded = segments.last;
    try {
      final padded = encoded.padRight(
        encoded.length + ((4 - encoded.length % 4) % 4),
        '=',
      );
      final decoded = utf8.decode(base64Url.decode(padded)).trim();
      return decoded.isEmpty ? null : decoded;
    } on Object {
      return null;
    }
  }

  static String _safeDraftId(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty ||
        !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(normalized)) {
      throw const FormatException('Invalid draft id');
    }
    return normalized;
  }

  static String _newId(DateTime now) {
    final random = Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return '${now.microsecondsSinceEpoch.toRadixString(36)}_'
        '${base64Url.encode(bytes).replaceAll('=', '')}';
  }
}
