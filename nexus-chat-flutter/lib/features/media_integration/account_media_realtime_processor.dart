import 'dart:async';

import '../../services/message_cache_service.dart';
import '../one_time_recorded_notes/integration/one_time_recorded_note_boundary.dart';
import '../video_pip/video_pip_session_store.dart';
import 'versioned_media_event_processor.dart';

typedef NexusActiveVideoRevocation =
    Future<void> Function(String messageId, String reason);
typedef NexusActiveVideoDeletion = Future<void> Function(String messageId);
typedef NexusOneTimeCacheTombstone =
    Future<void> Function(
      String chatId,
      String messageId,
      int version,
      String accountId,
    );

/// Account-lifetime owner for security-sensitive media realtime effects.
///
/// Route-local consumers remain responsible for presentation (viewer close,
/// Dust Snap and list reflow). This processor owns only effects that must still
/// happen after the source route has been disposed: revoking the app-level
/// regular-video session and persisting one-time deletion tombstones.
final class NexusAccountMediaRealtimeProcessor {
  NexusAccountMediaRealtimeProcessor({
    required String accountId,
    NexusVersionedEventProcessor? versionProcessor,
    NexusActiveVideoRevocation? revokeActiveVideo,
    NexusActiveVideoDeletion? deleteActiveVideoSource,
    NexusOneTimeCacheTombstone? tombstoneOneTimeMessage,
  }) : accountId = _requiredIdentifier(accountId, 'accountId'),
       _versionProcessor = versionProcessor ?? NexusVersionedEventProcessor(),
       _revokeActiveVideo = revokeActiveVideo ?? _revokeProductionVideo,
       _deleteActiveVideoSource =
           deleteActiveVideoSource ?? _deleteProductionVideoSource,
       _tombstoneOneTimeMessage =
           tombstoneOneTimeMessage ?? _tombstoneProductionMessage;

  final String accountId;
  final NexusVersionedEventProcessor _versionProcessor;
  final NexusActiveVideoRevocation _revokeActiveVideo;
  final NexusActiveVideoDeletion _deleteActiveVideoSource;
  final NexusOneTimeCacheTombstone _tombstoneOneTimeMessage;
  final Map<String, Future<void>> _effectChains = <String, Future<void>>{};

  bool _disposed = false;

  /// Returns `null` for unrelated, malformed, or explicitly foreign-account
  /// events. Terminal security effects are serialized per message.
  Future<NexusEventApplyResult?> process(Map<String, dynamic> envelope) {
    if (_disposed) return Future<NexusEventApplyResult?>.value();
    final eventName = _eventName(envelope);
    if (eventName == null || !_belongsToCurrentAccount(envelope)) {
      return Future<NexusEventApplyResult?>.value();
    }

    return switch (eventName) {
      'media_access_revoked' => _processMediaAccessRevoked(envelope),
      'message_deleted' => _processMessageDeleted(envelope),
      'one_time_note_consumed' ||
      'one_time_note_deleted' => _processOneTimeTerminal(envelope),
      _ => Future<NexusEventApplyResult?>.value(),
    };
  }

  Future<NexusEventApplyResult?> _processMessageDeleted(
    Map<String, dynamic> envelope,
  ) {
    final flattened = _flatten(envelope);
    final messageId = _firstIdentifier(<Object?>[
      flattened['message_id'],
      flattened['messageId'],
      _map(flattened['message'])?['id'],
      _map(flattened['message'])?['message_id'],
    ]);
    if (messageId == null) return Future<NexusEventApplyResult?>.value();

    final streamId = _streamId(messageId);
    final version = _eventVersion(flattened) ?? 1;
    final event = NexusVersionedRealtimeEvent(
      eventId: _eventId(
        flattened,
        fallback: 'message_deleted:$messageId:$version',
      ),
      streamId: streamId,
      kind: NexusRealtimeEventKind.messageDeleted,
      version: version,
      payload: <String, Object?>{'message_id': messageId},
    );
    final accepted = _versionProcessor.accept(event);
    if (accepted != NexusEventApplyResult.applied) {
      return Future<NexusEventApplyResult?>.value(accepted);
    }
    return _serializeEffect(streamId, () async {
      if (!_disposed) await _deleteActiveVideoSource(messageId);
    }).then((_) => accepted);
  }

  Future<NexusEventApplyResult?> _processMediaAccessRevoked(
    Map<String, dynamic> envelope,
  ) {
    final flattened = _flatten(envelope);
    final messageId = _firstIdentifier(<Object?>[
      flattened['message_id'],
      flattened['messageId'],
      _map(flattened['message'])?['id'],
      _map(flattened['message'])?['message_id'],
    ]);
    if (messageId == null) return Future<NexusEventApplyResult?>.value();

    final streamId = _streamId(messageId);
    final version = _eventVersion(flattened) ?? 1;
    final event = NexusVersionedRealtimeEvent(
      eventId: _eventId(
        flattened,
        fallback: 'media_access_revoked:$messageId:$version',
      ),
      streamId: streamId,
      kind: NexusRealtimeEventKind.mediaAccessRevoked,
      version: version,
      payload: <String, Object?>{'message_id': messageId},
    );
    final accepted = _versionProcessor.accept(event);
    if (accepted != NexusEventApplyResult.applied) {
      return Future<NexusEventApplyResult?>.value(accepted);
    }
    final reason = _safeReason(flattened['reason']);
    return _serializeEffect(streamId, () async {
      if (!_disposed) await _revokeActiveVideo(messageId, reason);
    }).then((_) => accepted);
  }

  Future<NexusEventApplyResult?> _processOneTimeTerminal(
    Map<String, dynamic> envelope,
  ) {
    OneTimeNoteRealtimeEvent? terminal;
    try {
      terminal = OneTimeRecordedNoteBoundary.parseRealtimeEvent(envelope);
    } on Object {
      return Future<NexusEventApplyResult?>.value();
    }
    if (terminal == null ||
        (terminal.type != OneTimeNoteRealtimeEventType.consumed &&
            terminal.type != OneTimeNoteRealtimeEventType.deleted)) {
      return Future<NexusEventApplyResult?>.value();
    }

    final flattened = _flatten(envelope);
    final chatId =
        terminal.message?.chatId ??
        _firstIdentifier(<Object?>[
          flattened['chat_id'],
          flattened['chatId'],
          flattened['conversation_id'],
          _map(flattened['message'])?['chat_id'],
          _map(flattened['message'])?['chatId'],
        ]);
    if (chatId == null) return Future<NexusEventApplyResult?>.value();

    final streamId = _streamId(terminal.messageId);
    final kind = terminal.type == OneTimeNoteRealtimeEventType.consumed
        ? NexusRealtimeEventKind.oneTimeNoteConsumed
        : NexusRealtimeEventKind.oneTimeNoteDeleted;
    final event = NexusVersionedRealtimeEvent(
      eventId: _eventId(
        flattened,
        fallback:
            '${terminal.type.wireName}:${terminal.messageId}:${terminal.version}',
      ),
      streamId: streamId,
      kind: kind,
      version: terminal.version,
      payload: <String, Object?>{
        'chat_id': chatId,
        'message_id': terminal.messageId,
      },
    );
    final accepted = _versionProcessor.accept(event);
    if (accepted != NexusEventApplyResult.applied) {
      return Future<NexusEventApplyResult?>.value(accepted);
    }
    return _serializeEffect(streamId, () async {
      if (_disposed) return;
      await _tombstoneOneTimeMessage(
        chatId,
        terminal!.messageId,
        terminal.version,
        accountId,
      );
    }).then((_) => accepted);
  }

  Future<void> _serializeEffect(
    String streamId,
    Future<void> Function() effect,
  ) {
    final previous = _effectChains[streamId] ?? Future<void>.value();
    final next = previous.catchError((Object _) {}).then((_) => effect());
    late final Future<void> tracked;
    tracked = next.whenComplete(() {
      if (identical(_effectChains[streamId], tracked)) {
        _effectChains.remove(streamId);
      }
    });
    _effectChains[streamId] = tracked;
    return tracked;
  }

  bool _belongsToCurrentAccount(Map<String, dynamic> envelope) {
    final flattened = _flatten(envelope);
    final explicitAccount = _firstIdentifier(<Object?>[
      flattened['account_id'],
      flattened['accountId'],
      flattened['target_account_id'],
      flattened['targetAccountId'],
    ]);
    return explicitAccount == null || explicitAccount == accountId;
  }

  String _streamId(String messageId) => '$accountId:message:$messageId';

  int versionForMessage(String messageId) =>
      _versionProcessor.versionFor(_streamId(messageId));

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _versionProcessor.clear();
  }

  static Future<void> _revokeProductionVideo(
    String messageId,
    String reason,
  ) async {
    final store = NexusVideoSessionStore.instance;
    final session = store.activeSession;
    if (session == null || session.sourceContext.messageId != messageId) return;
    try {
      await store.revokeAccess(reason: reason);
    } on Object {
      // Revocation is fail-closed. Even if the native revoke callback fails,
      // disposing the sole session prevents hidden PiP/audio from surviving.
      await store.close();
    }
  }

  static Future<void> _deleteProductionVideoSource(String messageId) async {
    final store = NexusVideoSessionStore.instance;
    final session = store.activeSession;
    if (session == null || session.sourceContext.messageId != messageId) return;
    try {
      await store.handleMessageDeleted(messageId);
    } on Object {
      await store.close();
    }
  }

  static Future<void> _tombstoneProductionMessage(
    String chatId,
    String messageId,
    int version,
    String accountId,
  ) => MessageCacheService.tombstoneOneTimeMessage(
    chatId,
    messageId,
    version: version,
    accountId: accountId,
  );
}

String? _eventName(Map<String, dynamic> envelope) {
  final flattened = _flatten(envelope);
  final raw = flattened['event'] ?? flattened['type'];
  final value = raw?.toString().trim().toLowerCase();
  return value == null || value.isEmpty ? null : value;
}

Map<String, Object?> _flatten(Map<String, dynamic> envelope) {
  final result = <String, Object?>{...envelope};
  final data = _map(envelope['data']);
  if (data != null) result.addAll(data);
  return result;
}

Map<String, Object?>? _map(Object? value) {
  if (value is! Map) return null;
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is String) result[entry.key as String] = entry.value;
  }
  return result;
}

String _eventId(Map<String, Object?> payload, {required String fallback}) =>
    _firstIdentifier(<Object?>[
      payload['event_id'],
      payload['eventId'],
      payload['idempotency_key'],
      payload['idempotencyKey'],
    ]) ??
    fallback;

int? _eventVersion(Map<String, Object?> payload) {
  for (final candidate in <Object?>[
    payload['version'],
    payload['message_version'],
    payload['messageVersion'],
    _map(payload['message'])?['version'],
  ]) {
    if (candidate is int && candidate > 0) return candidate;
    final parsed = int.tryParse(candidate?.toString() ?? '');
    if (parsed != null && parsed > 0) return parsed;
  }
  return null;
}

String _safeReason(Object? value) {
  final reason = value?.toString().trim() ?? '';
  if (reason.isEmpty || reason.length > 128 || reason.contains('\u0000')) {
    return 'media_access_revoked';
  }
  return reason;
}

String? _firstIdentifier(Iterable<Object?> values) {
  for (final value in values) {
    final candidate = value?.toString().trim() ?? '';
    if (candidate.isNotEmpty &&
        candidate.length <= 512 &&
        !candidate.contains('\u0000')) {
      return candidate;
    }
  }
  return null;
}

String _requiredIdentifier(String value, String name) {
  final normalized = _firstIdentifier(<Object?>[value]);
  if (normalized == null) throw ArgumentError.value(value, name);
  return normalized;
}
