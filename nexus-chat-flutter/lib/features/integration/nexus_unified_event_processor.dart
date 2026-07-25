import 'dart:collection';

enum NexusUnifiedEventKind {
  threadReplyAdded,
  threadSummaryUpdated,
  notificationPolicyUpdated,
  notificationPolicyExpired,
  messageTransferUpdated,
  messageTransferCompleted,
  messageTransferFailed,
  messageDeleted,
  forwardCompleted,
  forwardFailed,
  mediaAccessRevoked,
}

class NexusUnifiedEvent {
  const NexusUnifiedEvent({
    required this.eventId,
    required this.accountId,
    required this.kind,
    required this.entityId,
    required this.version,
    this.payload = const <String, Object?>{},
  });

  final String eventId;
  final String accountId;
  final NexusUnifiedEventKind kind;
  final String entityId;
  final int version;
  final Map<String, Object?> payload;
}

typedef NexusUnifiedEventHandler =
    Future<void> Function(NexusUnifiedEvent event);

/// Account-scoped, idempotent and out-of-order safe event router.
class NexusUnifiedEventProcessor {
  NexusUnifiedEventProcessor({
    required this.accountId,
    required Map<NexusUnifiedEventKind, NexusUnifiedEventHandler> handlers,
    this.maximumRememberedEvents = 4096,
  }) : _handlers = Map<NexusUnifiedEventKind, NexusUnifiedEventHandler>.from(
         handlers,
       );

  final String accountId;
  final int maximumRememberedEvents;
  final Map<NexusUnifiedEventKind, NexusUnifiedEventHandler> _handlers;
  final LinkedHashSet<String> _processed = LinkedHashSet<String>();
  final Map<String, int> _versions = <String, int>{};

  Future<bool> apply(NexusUnifiedEvent event) async {
    if (event.accountId != accountId || event.eventId.isEmpty) return false;
    if (_processed.contains(event.eventId)) return false;
    final versionKey = '${event.kind.name}:${event.entityId}';
    final knownVersion = _versions[versionKey] ?? -1;
    if (event.version < knownVersion) {
      _remember(event.eventId);
      return false;
    }
    final handler = _handlers[event.kind];
    if (handler == null) return false;
    await handler(event);
    _versions[versionKey] = event.version;
    _remember(event.eventId);
    return true;
  }

  void _remember(String eventId) {
    _processed.add(eventId);
    while (_processed.length > maximumRememberedEvents) {
      _processed.remove(_processed.first);
    }
  }
}
