import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/document_models.dart';
import '../workspace_event_processor.dart';

/// Strict, side-effect free decoder for Browser Workspace realtime events.
///
/// WebSocket envelopes have changed shape over time, so routing fields may be
/// carried by `data`, `message`, or `payload` maps and may use snake_case or
/// camelCase. This decoder normalizes those transport details without ever
/// retaining or logging the original envelope (which can contain signed URLs).
final class WorkspaceRealtimeEventDecoder {
  const WorkspaceRealtimeEventDecoder();

  static const int _maximumDepth = 8;
  static const int _maximumMaps = 48;
  static final DateTime _unknownCreatedAt = DateTime.fromMillisecondsSinceEpoch(
    0,
    isUtc: true,
  );

  /// Returns `null` for unrelated events and for malformed supported events.
  WorkspaceBackendEvent? decode(Map<String, dynamic> envelope) {
    final nodes = _collectEnvelopeMaps(envelope);
    final eventType = _decodeEventType(nodes);
    if (eventType == null) return null;

    final chatId = _firstString(nodes, const <String>[
      'chat_id',
      'chatId',
      'conversation_id',
      'conversationId',
      'room_id',
      'roomId',
    ]);
    final messageId = _messageId(nodes);
    if (chatId == null || messageId == null) return null;

    final assetCandidate = _findAssetCandidate(nodes);
    final previousAssetCandidate = _findPreviousAssetCandidate(nodes);
    final previousAssetId = _assetId(
      previousAssetCandidate,
      const <_EnvelopeNode>[],
    );
    final assetId = _assetId(assetCandidate, nodes);
    DocumentAssetVersion? assetVersion;

    if (eventType == WorkspaceBackendEventType.messageAssetReplaced) {
      final asset = assetCandidate?.value;
      if (asset == null) return null;
      final replacementId = _assetId(assetCandidate, const <_EnvelopeNode>[]);
      final revision = _firstIntegerInMap(asset, const <String>[
        'revision',
        'asset_revision',
        'assetRevision',
      ]);
      final checksum = _firstStringInMap(asset, const <String>[
        'checksum',
        'content_hash',
        'contentHash',
        'sha256',
      ], maximumLength: 2048);
      if (replacementId == null ||
          revision == null ||
          revision <= 0 ||
          checksum == null) {
        return null;
      }
      assetVersion = DocumentAssetVersion(
        assetId: replacementId,
        revision: revision,
        checksum: checksum,
        createdAt: _assetCreatedAt(asset, nodes),
      );
    }

    if (eventType == WorkspaceBackendEventType.documentAssetRevoked &&
        assetId == null) {
      return null;
    }

    final explicitEventId = _explicitEventId(envelope, nodes);
    final eventId =
        explicitEventId ??
        _fallbackEventId(
          type: eventType,
          chatId: chatId,
          messageId: messageId,
          previousAssetId: previousAssetId,
          assetId: assetId ?? assetVersion?.assetId,
          revision: assetVersion?.revision,
          checksum: assetVersion?.checksum,
        );

    return WorkspaceBackendEvent(
      eventId: eventId,
      type: eventType,
      chatId: chatId,
      messageId: messageId,
      assetVersion: assetVersion,
      assetId: assetId ?? assetVersion?.assetId,
      previousAssetId: previousAssetId,
    );
  }

  WorkspaceBackendEventType? _decodeEventType(List<_EnvelopeNode> nodes) {
    for (final node in nodes) {
      for (final key in const <String>[
        'event',
        'event_name',
        'eventName',
        'event_type',
        'eventType',
        'type',
      ]) {
        final raw = _safeString(node.value[key], maximumLength: 128);
        if (raw == null) continue;
        switch (_normalizeEventName(raw)) {
          case 'message_asset_replaced':
            return WorkspaceBackendEventType.messageAssetReplaced;
          case 'message_deleted':
            return WorkspaceBackendEventType.messageDeleted;
          case 'document_asset_revoked':
          case 'media_access_revoked':
            return WorkspaceBackendEventType.documentAssetRevoked;
        }
      }
    }
    return null;
  }

  String? _messageId(List<_EnvelopeNode> nodes) {
    final explicit = _firstString(nodes, const <String>[
      'message_id',
      'messageId',
    ]);
    if (explicit != null) return explicit;
    for (final node in nodes) {
      if (node.role != 'message') continue;
      final id = _firstStringInMap(node.value, const <String>['id']);
      if (id != null) return id;
    }
    return null;
  }

  String? _explicitEventId(
    Map<String, dynamic> root,
    List<_EnvelopeNode> nodes,
  ) {
    final conventional = _firstString(nodes, const <String>[
      'event_id',
      'eventId',
      'event_uuid',
      'eventUuid',
    ], maximumLength: 1024);
    if (conventional != null) return conventional;

    // A generic `id` is only unambiguous on the outer event envelope. Nested
    // `id` values commonly identify a message or an asset.
    return _safeString(root['id'], maximumLength: 1024);
  }

  String _fallbackEventId({
    required WorkspaceBackendEventType type,
    required String chatId,
    required String messageId,
    String? previousAssetId,
    String? assetId,
    int? revision,
    String? checksum,
  }) {
    final canonical = jsonEncode(<Object?>[
      type.name,
      chatId,
      messageId,
      previousAssetId ?? '',
      assetId ?? '',
      revision ?? 0,
      checksum ?? '',
    ]);
    return 'workspace-fallback:${sha256.convert(utf8.encode(canonical))}';
  }

  DateTime _assetCreatedAt(
    Map<String, Object?> asset,
    List<_EnvelopeNode> nodes,
  ) {
    for (final key in const <String>['created_at', 'createdAt']) {
      final value = _parseDate(asset[key]);
      if (value != null) return value;
    }
    for (final node in nodes) {
      for (final key in const <String>[
        'occurred_at',
        'occurredAt',
        'created_at',
        'createdAt',
        'timestamp',
      ]) {
        final value = _parseDate(node.value[key]);
        if (value != null) return value;
      }
    }
    return _unknownCreatedAt;
  }
}

List<_EnvelopeNode> _collectEnvelopeMaps(Map<String, dynamic> root) {
  final result = <_EnvelopeNode>[];
  final pending = Queue<_PendingEnvelopeMap>()
    ..add(_PendingEnvelopeMap(root, role: 'root', depth: 0));
  final seen = HashSet<Object>.identity();

  while (pending.isNotEmpty &&
      result.length < WorkspaceRealtimeEventDecoder._maximumMaps) {
    final current = pending.removeFirst();
    if (!seen.add(current.value)) continue;
    final mapped = _stringKeyedMap(current.value);
    result.add(_EnvelopeNode(mapped, role: current.role));
    if (current.depth >= WorkspaceRealtimeEventDecoder._maximumDepth) {
      continue;
    }
    for (final key in const <String>[
      'data',
      'message',
      'payload',
      'event_data',
      'eventData',
    ]) {
      final nested = current.value[key];
      if (nested is Map) {
        pending.add(
          _PendingEnvelopeMap(
            nested,
            role: _normalizeRole(key),
            depth: current.depth + 1,
          ),
        );
      }
    }
  }
  return result;
}

_AssetCandidate? _findAssetCandidate(List<_EnvelopeNode> nodes) {
  for (final keys in const <List<String>>[
    <String>[
      'new_asset_version',
      'newAssetVersion',
      'replacement_asset_version',
      'replacementAssetVersion',
      'replacement_asset',
      'replacementAsset',
    ],
    <String>['asset_version', 'assetVersion'],
    <String>['asset'],
  ]) {
    for (final node in nodes) {
      for (final key in keys) {
        final value = node.value[key];
        if (value is Map) {
          return _AssetCandidate(_stringKeyedMap(value), allowsGenericId: true);
        }
      }
    }
  }

  for (final node in nodes) {
    final value = node.value;
    final hasAssetId =
        _firstStringInMap(value, const <String>['asset_id', 'assetId']) != null;
    if (hasAssetId) {
      return _AssetCandidate(value, allowsGenericId: false);
    }
  }
  return null;
}

_AssetCandidate? _findPreviousAssetCandidate(List<_EnvelopeNode> nodes) {
  for (final node in nodes) {
    for (final key in const <String>[
      'old_asset_version',
      'oldAssetVersion',
      'previous_asset_version',
      'previousAssetVersion',
      'old_asset',
      'oldAsset',
    ]) {
      final value = node.value[key];
      if (value is Map) {
        return _AssetCandidate(_stringKeyedMap(value), allowsGenericId: true);
      }
    }
  }
  return null;
}

String? _assetId(_AssetCandidate? candidate, List<_EnvelopeNode> nodes) {
  if (candidate != null) {
    final keys = <String>['asset_id', 'assetId'];
    if (candidate.allowsGenericId) keys.add('id');
    final value = _firstStringInMap(candidate.value, keys);
    if (value != null) return value;
  }
  return _firstString(nodes, const <String>['asset_id', 'assetId']);
}

String? _firstString(
  Iterable<_EnvelopeNode> nodes,
  List<String> keys, {
  int maximumLength = 512,
}) {
  for (final node in nodes) {
    final value = _firstStringInMap(
      node.value,
      keys,
      maximumLength: maximumLength,
    );
    if (value != null) return value;
  }
  return null;
}

String? _firstStringInMap(
  Map<String, Object?> map,
  List<String> keys, {
  int maximumLength = 512,
}) {
  for (final key in keys) {
    final value = _safeString(map[key], maximumLength: maximumLength);
    if (value != null) return value;
  }
  return null;
}

String? _safeString(Object? value, {required int maximumLength}) {
  if (value is! String && value is! num) return null;
  final result = value.toString().trim();
  if (result.isEmpty ||
      result.length > maximumLength ||
      result.toLowerCase() == 'null') {
    return null;
  }
  return result;
}

int? _firstIntegerInMap(Map<String, Object?> map, List<String> keys) {
  for (final key in keys) {
    final value = _strictInteger(map[key]);
    if (value != null) return value;
  }
  return null;
}

int? _strictInteger(Object? value) {
  if (value is int) return value;
  if (value is num && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  if (value is String) return int.tryParse(value.trim());
  return null;
}

DateTime? _parseDate(Object? value) {
  if (value is DateTime) return value.toUtc();
  if (value is num) return _dateFromEpoch(value.toInt());
  if (value is String) {
    final text = value.trim();
    if (text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed != null) return parsed.toUtc();
    final epoch = int.tryParse(text);
    if (epoch != null) return _dateFromEpoch(epoch);
  }
  return null;
}

DateTime? _dateFromEpoch(int value) {
  final milliseconds = value.abs() < 100000000000 ? value * 1000 : value;
  try {
    return DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
  } on RangeError {
    return null;
  }
}

String _normalizeEventName(String value) => value
    .replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (match) => '${match.group(1)}_${match.group(2)}',
    )
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
    .replaceAll(RegExp(r'^_+|_+$'), '');

String _normalizeRole(String value) => switch (value) {
  'event_data' || 'eventData' => 'data',
  _ => value,
};

Map<String, Object?> _stringKeyedMap(Map<dynamic, dynamic> value) =>
    <String, Object?>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };

final class _EnvelopeNode {
  const _EnvelopeNode(this.value, {required this.role});

  final Map<String, Object?> value;
  final String role;
}

final class _PendingEnvelopeMap {
  const _PendingEnvelopeMap(
    this.value, {
    required this.role,
    required this.depth,
  });

  final Map<dynamic, dynamic> value;
  final String role;
  final int depth;
}

final class _AssetCandidate {
  const _AssetCandidate(this.value, {required this.allowsGenericId});

  final Map<String, Object?> value;
  final bool allowsGenericId;
}
