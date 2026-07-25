import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/scheduled_message_models.dart';
import 'scheduled_message_service.dart';

abstract interface class ScheduledMessageCache {
  Future<List<ScheduledMessage>> load();
  Future<void> save(List<ScheduledMessage> messages);
  Future<void> clear();
}

final class MemoryScheduledMessageCache implements ScheduledMessageCache {
  List<ScheduledMessage> _messages = const <ScheduledMessage>[];

  @override
  Future<void> clear() async => _messages = const <ScheduledMessage>[];
  @override
  Future<List<ScheduledMessage>> load() async => List.unmodifiable(_messages);
  @override
  Future<void> save(List<ScheduledMessage> messages) async =>
      _messages = List.unmodifiable(messages);
}

final class SharedPreferencesScheduledMessageCache
    implements ScheduledMessageCache {
  SharedPreferencesScheduledMessageCache({
    required this.accountScope,
    SharedPreferences? preferences,
    Future<SharedPreferences> Function()? preferencesLoader,
    this.schemaVersion = 1,
  }) : assert(accountScope != ''),
       _preferences = preferences == null
           ? (preferencesLoader ?? SharedPreferences.getInstance)()
           : Future<SharedPreferences>.value(preferences);

  final String accountScope;
  final int schemaVersion;
  final Future<SharedPreferences> _preferences;
  Future<void> _tail = Future<void>.value();

  String get _key =>
      'nexus.scheduled_messages.${Uri.encodeComponent(accountScope)}';

  @override
  Future<void> clear() => _serialized(() async {
    await (await _preferences).remove(_key);
  });

  @override
  Future<List<ScheduledMessage>> load() => _serialized(() async {
    final encoded = (await _preferences).getString(_key);
    if (encoded == null) return const <ScheduledMessage>[];
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! Map || decoded['schema_version'] is! num) {
        return const <ScheduledMessage>[];
      }
      if ((decoded['schema_version'] as num).toInt() > schemaVersion) {
        return const <ScheduledMessage>[];
      }
      final items = decoded['items'];
      if (items is! List) return const <ScheduledMessage>[];
      return List.unmodifiable(
        items.whereType<Map>().map(
          (item) => ScheduledMessage.fromJson(<String, Object?>{
            for (final entry in item.entries) entry.key.toString(): entry.value,
          }),
        ),
      );
    } catch (_) {
      return const <ScheduledMessage>[];
    }
  });

  @override
  Future<void> save(List<ScheduledMessage> messages) => _serialized(() async {
    final encoded = jsonEncode(<String, Object?>{
      'schema_version': schemaVersion,
      // Optimistic entries are session state and must not survive a restart.
      'items': messages
          .where((message) => !message.isOptimistic)
          .map((message) => message.toJson())
          .toList(),
    });
    final saved = await (await _preferences).setString(_key, encoded);
    if (!saved) throw StateError('Unable to persist scheduled messages');
  });

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

enum ScheduledRepositoryState { idle, loading, ready, performingAction, failed }

/// Owns the local projection only. Execution remains exclusively on backend.
final class ScheduledMessageRepository extends ChangeNotifier {
  ScheduledMessageRepository({
    required ScheduledMessageService service,
    required ScheduledMessageCache cache,
    required this.ownerId,
    DateTime Function()? clock,
  }) : _service = service,
       _cache = cache,
       _clock = clock ?? DateTime.now;

  final ScheduledMessageService _service;
  final ScheduledMessageCache _cache;
  final String ownerId;
  final DateTime Function() _clock;
  final Map<String, ScheduledMessage> _items = <String, ScheduledMessage>{};
  ScheduledRepositoryState _state = ScheduledRepositoryState.idle;
  ScheduledServiceException? _lastError;
  ScheduledMessagingCapabilities? _capabilities;

  ScheduledRepositoryState get state => _state;
  ScheduledServiceException? get lastError => _lastError;
  ScheduledMessagingCapabilities? get capabilities => _capabilities;
  List<ScheduledMessage> get messages {
    final result = _items.values.toList()
      ..sort((left, right) {
        final l = left.nextOccurrenceAt ?? DateTime.utc(9999);
        final r = right.nextOccurrenceAt ?? DateTime.utc(9999);
        return l.compareTo(r);
      });
    return List.unmodifiable(result);
  }

  List<ScheduledMessage> forChat(String chatId) =>
      List.unmodifiable(messages.where((item) => item.chatId == chatId));

  /// Read through this repository's [Listenable] to drive the compact composer
  /// clock badge without creating a second subscription or polling timer.
  int activeCount({String? chatId}) => _items.values
      .where(
        (item) =>
            item.status == ScheduledMessageStatus.active &&
            (chatId == null || item.chatId == chatId),
      )
      .length;

  Future<void> hydrate() async {
    final cached = await _cache.load();
    _merge(cached, replace: true);
    _state = ScheduledRepositoryState.ready;
    notifyListeners();
  }

  Future<ScheduledMessagingCapabilities> loadCapabilities() async {
    final result = await _service.fetchCapabilities();
    _capabilities = result;
    notifyListeners();
    return result;
  }

  Future<void> synchronize({String? chatId}) async {
    _state = ScheduledRepositoryState.loading;
    _lastError = null;
    notifyListeners();
    try {
      final remote = await _service.fetch(chatId: chatId);
      if (chatId == null) {
        _merge(remote, replace: true);
      } else {
        _items.removeWhere(
          (_, value) => value.chatId == chatId && !value.isOptimistic,
        );
        _merge(remote);
      }
      _state = ScheduledRepositoryState.ready;
      await _cache.save(messages);
    } on ScheduledServiceException catch (error) {
      _lastError = error;
      _state = _items.isEmpty
          ? ScheduledRepositoryState.failed
          : ScheduledRepositoryState.ready;
    } finally {
      notifyListeners();
    }
  }

  Future<ScheduledMessage> createOptimistically(
    CreateScheduledMessageRequest request,
  ) async {
    final now = _clock().toUtc();
    final temporaryId = 'local:${request.clientRequestId}';
    final optimistic = ScheduledMessage(
      id: temporaryId,
      ownerId: ownerId,
      chatId: request.chatId,
      actionType: request.actionType,
      content: request.content,
      schedule: request.schedule,
      status: ScheduledMessageStatus.active,
      createdAt: now,
      updatedAt: now,
      version: 0,
      isOptimistic: true,
    );
    _items[temporaryId] = optimistic;
    _state = ScheduledRepositoryState.performingAction;
    _lastError = null;
    notifyListeners();
    try {
      final created = await _service.create(request);
      _items.remove(temporaryId);
      _items[created.id] = created;
      _state = ScheduledRepositoryState.ready;
      await _cache.save(messages);
      notifyListeners();
      return created;
    } on ScheduledServiceException catch (error) {
      _items.remove(temporaryId);
      _lastError = error;
      _state = ScheduledRepositoryState.failed;
      notifyListeners();
      rethrow;
    }
  }

  Future<ScheduledMessage> update(
    ScheduledMessage current,
    UpdateScheduledMessageRequest request,
  ) async {
    final original = current;
    _items[current.id] = current.copyWith(
      content: request.content,
      schedule: request.schedule,
      updatedAt: _clock().toUtc(),
      isOptimistic: true,
    );
    _state = ScheduledRepositoryState.performingAction;
    notifyListeners();
    try {
      final updated = await _service.update(
        scheduleId: current.id,
        request: request,
        expectedVersion: current.version,
      );
      _items[current.id] = updated;
      _state = ScheduledRepositoryState.ready;
      await _cache.save(messages);
      notifyListeners();
      return updated;
    } on ScheduledServiceException catch (error) {
      _items[current.id] = error.serverSchedule ?? original;
      _lastError = error;
      _state = ScheduledRepositoryState.failed;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> delete(ScheduledMessage message) async {
    _state = ScheduledRepositoryState.performingAction;
    notifyListeners();
    await _performWithRollback<void>(message, () async {
      _items.remove(message.id);
      notifyListeners();
      await _service.delete(
        scheduleId: message.id,
        expectedVersion: message.version,
      );
    });
  }

  Future<ScheduledMessage> pause(ScheduledMessage message) =>
      _replaceAction(message, () => _service.pause(message.id));
  Future<ScheduledMessage> resume(ScheduledMessage message) =>
      _replaceAction(message, () => _service.resume(message.id));
  Future<ScheduledMessage> skipNext(ScheduledMessage message) =>
      _replaceAction(message, () => _service.skipNext(message.id));

  /// Applies idempotent WebSocket projections. Older or duplicate versions
  /// cannot overwrite newer local state.
  Future<void> applyRemoteUpsert(ScheduledMessage message) async {
    final current = _items[message.id];
    if (current != null && current.version > message.version) return;
    if (current != null && current.version == message.version) {
      // A previous projection may already be in memory while its cache write
      // failed. Persist the known version again so a retried WebSocket event
      // can repair durability without mutating or re-notifying the UI.
      await _cache.save(messages);
      return;
    }
    _items[message.id] = message;
    await _cache.save(messages);
    notifyListeners();
  }

  Future<void> applyRemoteDelete(
    String scheduleId, {
    required int version,
  }) async {
    final current = _items[scheduleId];
    if (current == null || current.version <= version) {
      _items.remove(scheduleId);
      await _cache.save(messages);
      notifyListeners();
    }
  }

  Future<ScheduledMessage> _replaceAction(
    ScheduledMessage original,
    Future<ScheduledMessage> Function() operation,
  ) async {
    _state = ScheduledRepositoryState.performingAction;
    notifyListeners();
    return _performWithRollback(original, () async {
      final updated = await operation();
      _items[updated.id] = updated;
      return updated;
    });
  }

  Future<T> _performWithRollback<T>(
    ScheduledMessage original,
    Future<T> Function() operation,
  ) async {
    try {
      final result = await operation();
      _state = ScheduledRepositoryState.ready;
      await _cache.save(messages);
      notifyListeners();
      return result;
    } on ScheduledServiceException catch (error) {
      _items[original.id] = error.serverSchedule ?? original;
      _lastError = error;
      _state = ScheduledRepositoryState.failed;
      notifyListeners();
      rethrow;
    }
  }

  void _merge(Iterable<ScheduledMessage> incoming, {bool replace = false}) {
    final optimistic = _items.values
        .where((item) => item.isOptimistic)
        .toList();
    if (replace) _items.clear();
    for (final message in incoming) {
      final current = _items[message.id];
      if (current == null || current.version <= message.version) {
        _items[message.id] = message;
      }
    }
    for (final message in optimistic) {
      _items.putIfAbsent(message.id, () => message);
    }
  }
}
