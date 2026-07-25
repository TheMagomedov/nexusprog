import 'dart:async';

import 'package:flutter/foundation.dart';

enum ScreenCaptureEventType {
  captureStarted,
  captureEnded,
  screenshot,
  mirroringStarted,
}

@immutable
final class ScreenCaptureEvent {
  const ScreenCaptureEvent({required this.type, required this.occurredAt});

  final ScreenCaptureEventType type;
  final DateTime occurredAt;
}

/// Ref-counted ownership prevents one viewer from disabling the native shield
/// while another protected surface is still active.
abstract interface class ScreenCaptureMonitor {
  bool get isCaptured;
  Stream<ScreenCaptureEvent> get events;

  Future<void> acquire(String ownerId);
  Future<void> release(String ownerId);
}

typedef ScreenProtectionSetter = Future<bool> Function(bool enabled);
typedef CaptureStateReader = Future<bool> Function();

/// Adapts the existing platform event map without importing a core service.
/// Integration can inject NativeCallService's setter, state reader and stream.
final class CallbackScreenCaptureMonitor implements ScreenCaptureMonitor {
  CallbackScreenCaptureMonitor({
    required ScreenProtectionSetter setProtectionEnabled,
    required CaptureStateReader readCaptureState,
    required Stream<Map<String, Object?>> platformEvents,
    DateTime Function()? wallClock,
  }) : _setProtectionEnabled = setProtectionEnabled,
       _readCaptureState = readCaptureState,
       _platformEvents = platformEvents,
       _wallClock = wallClock ?? DateTime.now;

  final ScreenProtectionSetter _setProtectionEnabled;
  final CaptureStateReader _readCaptureState;
  final Stream<Map<String, Object?>> _platformEvents;
  final DateTime Function() _wallClock;
  final Set<String> _owners = <String>{};
  final StreamController<ScreenCaptureEvent> _controller =
      StreamController<ScreenCaptureEvent>.broadcast(sync: true);

  StreamSubscription<Map<String, Object?>>? _subscription;
  Future<void> _mutations = Future<void>.value();
  bool _isCaptured = false;
  bool _disposed = false;

  @override
  bool get isCaptured => _isCaptured;

  @override
  Stream<ScreenCaptureEvent> get events => _controller.stream;

  @override
  Future<void> acquire(String ownerId) => _serialize(() async {
    _validateOwner(ownerId);
    if (_disposed) throw StateError('Capture monitor is disposed');
    if (!_owners.add(ownerId)) return;
    if (_owners.length != 1) return;
    final enabled = await _setProtectionEnabled(true);
    if (!enabled) {
      _owners.remove(ownerId);
      throw const ScreenCaptureMonitorException('protection_unavailable');
    }
    _subscription = _platformEvents.listen(_handlePlatformEvent);
    try {
      _isCaptured = await _readCaptureState();
    } on Object {
      await _subscription?.cancel();
      _subscription = null;
      _owners.remove(ownerId);
      await _setProtectionEnabled(false);
      throw const ScreenCaptureMonitorException('capture_state_unavailable');
    }
    if (_isCaptured) {
      _emit(ScreenCaptureEventType.captureStarted);
    }
  });

  @override
  Future<void> release(String ownerId) => _serialize(() async {
    _validateOwner(ownerId);
    if (!_owners.remove(ownerId) || _owners.isNotEmpty) return;
    await _subscription?.cancel();
    _subscription = null;
    _isCaptured = false;
    await _setProtectionEnabled(false);
  });

  Future<void> dispose() => _serialize(() async {
    if (_disposed) return;
    _disposed = true;
    _owners.clear();
    await _subscription?.cancel();
    _subscription = null;
    _isCaptured = false;
    await _setProtectionEnabled(false);
    await _controller.close();
  });

  void _handlePlatformEvent(Map<String, Object?> event) {
    if (_disposed || _owners.isEmpty) return;
    switch (event['type']) {
      case 'screenshot':
        _emit(ScreenCaptureEventType.screenshot);
      case 'capture_changed':
        final captured = event['captured'];
        if (captured is! bool) return;
        _isCaptured = captured;
        _emit(
          captured
              ? ScreenCaptureEventType.captureStarted
              : ScreenCaptureEventType.captureEnded,
        );
      case 'mirroring_started':
        _isCaptured = true;
        _emit(ScreenCaptureEventType.mirroringStarted);
      default:
        // Unknown platform events are intentionally ignored. They must not be
        // reflected or logged because future payloads may contain metadata.
        return;
    }
  }

  void _emit(ScreenCaptureEventType type) {
    if (!_controller.isClosed) {
      _controller.add(
        ScreenCaptureEvent(type: type, occurredAt: _wallClock().toUtc()),
      );
    }
  }

  Future<void> _serialize(Future<void> Function() operation) {
    final next = _mutations.then((_) => operation());
    _mutations = next.catchError((Object _) {});
    return next;
  }
}

final class ScreenCaptureMonitorException implements Exception {
  const ScreenCaptureMonitorException(this.code);
  final String code;

  @override
  String toString() => 'ScreenCaptureMonitorException: $code';
}

void _validateOwner(String value) {
  if (value.trim().isEmpty || value.length > 512) {
    throw ArgumentError.value(value, 'ownerId');
  }
}
