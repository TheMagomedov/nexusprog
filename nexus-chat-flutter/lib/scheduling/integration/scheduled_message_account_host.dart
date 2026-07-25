import 'dart:async';

import 'package:flutter/foundation.dart';

import '../application/schedule_composer_coordinator.dart';
import '../data/scheduled_message_draft_store.dart';
import '../data/scheduled_message_repository.dart';
import '../data/scheduled_message_service.dart';
import 'scheduled_message_websocket_processor.dart';

typedef ScheduledMessageServiceFactory =
    ScheduledMessageService Function(String accountId);
typedef ScheduledMessageCacheFactory =
    ScheduledMessageCache Function(String accountId);
typedef ScheduledMessageDraftStoreFactory =
    ScheduledMessageDraftStore Function(String accountId);

/// Optional lifecycle adopted only by services that own account-local
/// resources. A service wrapping the app's shared Dio instance should not
/// implement this contract.
abstract interface class ScheduledMessageServiceLifecycle {
  FutureOr<void> close();
}

enum ScheduledMessageAccountHostState {
  idle,
  initializing,
  ready,
  degraded,
  closing,
  disposed,
}

@immutable
final class ScheduledMessageAccountInitialization {
  const ScheduledMessageAccountInitialization({
    required this.cacheHydrated,
    required this.capabilitiesLoaded,
    required this.networkSynchronized,
    required this.capabilities,
    this.error,
  });

  final bool cacheHydrated;
  final bool capabilitiesLoaded;
  final bool networkSynchronized;
  final ScheduledMessagingCapabilities capabilities;
  final Object? error;

  bool get isDegraded => error != null;
}

/// Shared account owner for scheduling data and realtime projection.
///
/// A host is intentionally independent from any chat route. It initializes at
/// most once, queues realtime events behind that initialization, and closes
/// only after its final lease has been released.
final class ScheduledMessageAccountHost extends ChangeNotifier {
  ScheduledMessageAccountHost._({
    required this.accountId,
    required this.service,
    required this.repository,
    required this.draftStore,
    required void Function(ScheduledMessageAccountHost host) onClosed,
  }) : _onClosed = onClosed {
    events = ScheduledMessageWebSocketEventProcessor(
      repository: repository,
      beforeProcessing: _waitUntilInitialized,
    );
  }

  final String accountId;
  final ScheduledMessageService service;
  final ScheduledMessageRepository repository;
  final ScheduledMessageDraftStore draftStore;
  final void Function(ScheduledMessageAccountHost host) _onClosed;
  late final ScheduledMessageWebSocketEventProcessor events;

  ScheduledMessageAccountHostState _state =
      ScheduledMessageAccountHostState.idle;
  Future<ScheduledMessageAccountInitialization>? _initialization;
  ScheduledMessageAccountInitialization? _initializationResult;
  Future<void>? _closeTask;
  final Completer<void> _closed = Completer<void>();
  int _referenceCount = 0;
  bool _disposeRequested = false;
  bool _registryClosing = false;
  bool _closeScheduled = false;
  Object? _closeError;

  ScheduledMessageAccountHostState get state => _state;
  int get referenceCount => _referenceCount;
  bool get isClosing =>
      _state == ScheduledMessageAccountHostState.closing ||
      _state == ScheduledMessageAccountHostState.disposed;
  bool get isDisposed => _state == ScheduledMessageAccountHostState.disposed;
  ScheduledMessageAccountInitialization? get initializationResult =>
      _initializationResult;
  Object? get closeError => _closeError;
  Future<void> get closed => _closed.future;

  Future<ScheduledMessageAccountInitialization> get ready =>
      _initialization ??= _initialize();

  ScheduledMessageAccountLease _acquire() {
    if (_registryClosing || isClosing) {
      throw StateError('Scheduled account host is closing.');
    }
    _referenceCount += 1;
    _disposeRequested = false;
    unawaited(ready);
    return ScheduledMessageAccountLease._(this);
  }

  void _release() {
    if (_referenceCount <= 0) return;
    _referenceCount -= 1;
    if (_referenceCount == 0) {
      _disposeRequested = true;
      _scheduleCloseWhenSafe();
    }
  }

  void _requestRegistryClose() {
    _registryClosing = true;
    _disposeRequested = true;
    if (_referenceCount == 0) _scheduleCloseWhenSafe();
  }

  Future<void> _waitUntilInitialized() async {
    await ready;
  }

  Future<ScheduledMessageAccountInitialization> _initialize() async {
    _setState(ScheduledMessageAccountHostState.initializing);
    var cacheHydrated = false;
    var capabilitiesLoaded = false;
    var networkSynchronized = false;
    var capabilities = const ScheduledMessagingCapabilities.unavailable();
    Object? firstError;

    try {
      await repository.hydrate();
      cacheHydrated = true;
    } on Object catch (error) {
      firstError = error;
    }

    try {
      capabilities = await repository.loadCapabilities();
      capabilitiesLoaded = true;
      if (capabilities.available) {
        await repository.synchronize();
        final synchronizationError = repository.lastError;
        if (synchronizationError == null) {
          networkSynchronized = true;
        } else {
          firstError ??= synchronizationError;
        }
      }
    } on Object catch (error) {
      firstError ??= error;
    }

    final result = ScheduledMessageAccountInitialization(
      cacheHydrated: cacheHydrated,
      capabilitiesLoaded: capabilitiesLoaded,
      networkSynchronized: networkSynchronized,
      capabilities: capabilities,
      error: firstError,
    );
    _initializationResult = result;
    if (!isClosing) {
      _setState(
        result.isDegraded
            ? ScheduledMessageAccountHostState.degraded
            : ScheduledMessageAccountHostState.ready,
      );
    }
    if (_disposeRequested && _referenceCount == 0) {
      _scheduleCloseWhenSafe();
    }
    return result;
  }

  void _scheduleCloseWhenSafe() {
    if (_closeScheduled || isClosing || !_disposeRequested) return;
    _closeScheduled = true;
    scheduleMicrotask(() async {
      try {
        await ready;
        await events.idle;
        if (!_disposeRequested || _referenceCount != 0 || isClosing) return;
        await _closeNow();
      } finally {
        _closeScheduled = false;
        if (_disposeRequested && _referenceCount == 0 && !isClosing) {
          _scheduleCloseWhenSafe();
        }
      }
    });
  }

  Future<void> _closeNow() {
    final existing = _closeTask;
    if (existing != null) return existing;
    _setState(ScheduledMessageAccountHostState.closing);
    final task = () async {
      Object? firstCloseError;
      Future<void> closeStep(FutureOr<void> Function() operation) async {
        try {
          await operation();
        } on Object catch (error) {
          firstCloseError ??= error;
        }
      }

      try {
        await closeStep(events.close);
        await closeStep(repository.dispose);
        final Object lifecycle = service;
        if (lifecycle is ScheduledMessageServiceLifecycle) {
          await closeStep(lifecycle.close);
        }
      } finally {
        _closeError = firstCloseError;
        _state = ScheduledMessageAccountHostState.disposed;
        notifyListeners();
        super.dispose();
        _onClosed(this);
        if (!_closed.isCompleted) {
          _closed.complete();
        }
      }
    }();
    _closeTask = task;
    return task;
  }

  void _setState(ScheduledMessageAccountHostState value) {
    if (isDisposed) return;
    _state = value;
    notifyListeners();
  }
}

/// A ref-counted view over an account host.
///
/// Leases are idempotently releasable. Per-chat composer coordinators are
/// created from the shared service/repository/draft store and remain owned by
/// their caller.
final class ScheduledMessageAccountLease {
  ScheduledMessageAccountLease._(this._host);

  final ScheduledMessageAccountHost _host;
  bool _released = false;

  String get accountId => _host.accountId;
  bool get isReleased => _released;

  ScheduledMessageService get service {
    _ensureActive();
    return _host.service;
  }

  ScheduledMessageRepository get repository {
    _ensureActive();
    return _host.repository;
  }

  ScheduledMessageDraftStore get draftStore {
    _ensureActive();
    return _host.draftStore;
  }

  ScheduledMessageWebSocketEventProcessor get events {
    _ensureActive();
    return _host.events;
  }

  ScheduledMessageAccountHostState get hostState => _host.state;
  int get sharedReferenceCount => _host.referenceCount;

  Future<ScheduledMessageAccountInitialization> get ready {
    _ensureActive();
    return _host.ready;
  }

  ScheduleComposerCoordinator createComposerCoordinator() {
    _ensureActive();
    return ScheduleComposerCoordinator(
      repository: _host.repository,
      service: _host.service,
      draftStore: _host.draftStore,
    );
  }

  void release() {
    if (_released) return;
    _released = true;
    _host._release();
  }

  void _ensureActive() {
    if (_released) throw StateError('Scheduled account lease was released.');
    if (_host.isClosing) throw StateError('Scheduled account host is closing.');
  }
}

/// Registry that guarantees one live scheduling host per exact account id.
final class ScheduledMessageAccountRegistry {
  ScheduledMessageAccountRegistry({
    required ScheduledMessageServiceFactory serviceFactory,
    ScheduledMessageCacheFactory? cacheFactory,
    ScheduledMessageDraftStoreFactory? draftStoreFactory,
  }) : _serviceFactory = serviceFactory,
       _cacheFactory =
           cacheFactory ??
           ((accountId) =>
               SharedPreferencesScheduledMessageCache(accountScope: accountId)),
       _draftStoreFactory =
           draftStoreFactory ??
           ((accountId) => SharedPreferencesScheduledMessageDraftStore(
             accountScope: accountId,
           ));

  final ScheduledMessageServiceFactory _serviceFactory;
  final ScheduledMessageCacheFactory _cacheFactory;
  final ScheduledMessageDraftStoreFactory _draftStoreFactory;
  final Map<String, ScheduledMessageAccountHost> _hosts =
      <String, ScheduledMessageAccountHost>{};
  bool _closing = false;

  int get activeAccountCount => _hosts.length;
  bool get isClosing => _closing;

  int referenceCount(String accountId) =>
      _hosts[_normalizeAccountId(accountId)]?.referenceCount ?? 0;

  Future<ScheduledMessageAccountLease> acquire({
    required String accountId,
  }) async {
    final normalized = _normalizeAccountId(accountId);
    while (true) {
      if (_closing) throw StateError('Scheduled account registry is closing.');
      final existing = _hosts[normalized];
      if (existing != null && existing.isClosing) {
        try {
          await existing.closed;
        } on Object {
          // Closing errors belong to the retired host. A fresh host may still
          // be acquired for the same authenticated account.
        }
        continue;
      }
      final host = existing ?? _createHost(normalized);
      try {
        return host._acquire();
      } on StateError {
        await host.closed;
      }
    }
  }

  ScheduledMessageAccountHost _createHost(String accountId) {
    final service = _serviceFactory(accountId);
    final host = ScheduledMessageAccountHost._(
      accountId: accountId,
      service: service,
      repository: ScheduledMessageRepository(
        service: service,
        cache: _cacheFactory(accountId),
        ownerId: accountId,
      ),
      draftStore: _draftStoreFactory(accountId),
      onClosed: (closedHost) {
        if (identical(_hosts[accountId], closedHost)) {
          _hosts.remove(accountId);
        }
      },
    );
    _hosts[accountId] = host;
    return host;
  }

  /// Prevents new leases and closes every host after its existing consumers
  /// release their leases. The returned future intentionally waits for them.
  Future<void> close() async {
    if (!_closing) {
      _closing = true;
      for (final host in _hosts.values.toList(growable: false)) {
        host._requestRegistryClose();
      }
    }
    final hosts = _hosts.values.toList(growable: false);
    await Future.wait<void>(
      hosts.map((host) async {
        try {
          await host.closed;
        } on Object {
          // All hosts must receive the close request even if one optional
          // service lifecycle reports an error.
        }
      }),
    );
  }

  String _normalizeAccountId(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(value, 'accountId', 'Must not be empty.');
    }
    return normalized;
  }
}
