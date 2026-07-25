import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef NativeCallActionHandler =
    Future<void> Function(Map<String, dynamic> data);
typedef NativeNotificationTapHandler =
    Future<void> Function(Map<String, dynamic> data);
typedef NativeInviteLinkHandler =
    Future<void> Function(Map<String, dynamic> data);
typedef NativeWebLoginLinkHandler =
    Future<void> Function(Map<String, dynamic> data);
typedef NativeVoipTokenHandler = Future<void> Function(String token);
typedef NativeApnsTokenHandler = Future<void> Function(String token);

class NativeCallService {
  NativeCallService._();

  static const MethodChannel _channel = MethodChannel(
    'com.nexus.nexus_chat/system',
  );

  static bool _configured = false;
  static NativeCallActionHandler? _callActionHandler;
  static final StreamController<Map<String, dynamic>> _callActionCtrl =
      StreamController<Map<String, dynamic>>.broadcast();
  static final StreamController<Map<String, dynamic>> _screenSecurityCtrl =
      StreamController<Map<String, dynamic>>.broadcast();

  static Stream<Map<String, dynamic>> get callActions => _callActionCtrl.stream;
  static Stream<Map<String, dynamic>> get screenSecurityEvents =>
      _screenSecurityCtrl.stream;

  static Future<void> configure({
    required NativeCallActionHandler onAction,
    NativeNotificationTapHandler? onNotificationTap,
    NativeInviteLinkHandler? onInviteLink,
    NativeWebLoginLinkHandler? onWebLoginLink,
    NativeVoipTokenHandler? onVoipToken,
    NativeApnsTokenHandler? onApnsToken,
  }) async {
    if (_configured) return;
    _configured = true;
    _callActionHandler = onAction;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'callAction') {
        final data = _toMap(call.arguments);
        if (data != null) {
          await _dispatchCallAction(data);
        }
      } else if (call.method == 'notificationTap') {
        final data = _toMap(call.arguments);
        if (data != null) await onNotificationTap?.call(data);
      } else if (call.method == 'inviteLink') {
        final data = _toMap(call.arguments);
        if (data != null) await onInviteLink?.call(data);
      } else if (call.method == 'webLoginLink') {
        final data = _toMap(call.arguments);
        if (data != null) await onWebLoginLink?.call(data);
      } else if (call.method == 'voipTokenUpdated') {
        final token = _tokenFromNative(call.arguments);
        if (token != null) await onVoipToken?.call(token);
      } else if (call.method == 'apnsTokenUpdated') {
        final token = _tokenFromNative(call.arguments);
        if (token != null) await onApnsToken?.call(token);
      } else if (call.method == 'screenSecurityEvent') {
        final data = _toMap(call.arguments);
        if (data != null && !_screenSecurityCtrl.isClosed) {
          _screenSecurityCtrl.add(Map<String, dynamic>.unmodifiable(data));
        }
      }
    });

    await _announceCallActionHandlerReady();
    await drainPendingCallActions();

    // Legacy single-item handoff. New native builds expose the durable queue
    // through drainPendingCallActions and keep entries until the explicit
    // event_id/action/call_id acknowledgement.
    try {
      final initial = await _channel.invokeMethod<dynamic>(
        'consumeInitialCallAction',
      );
      final data = _toMap(initial);
      if (data != null) {
        await _dispatchCallAction(data);
      }
    } catch (e) {
      debugPrint('📞 native call initial action error: $e');
    }
    try {
      final initial = await _channel.invokeMethod<dynamic>(
        'consumeInitialNotificationTap',
      );
      final data = _toMap(initial);
      if (data != null) await onNotificationTap?.call(data);
    } catch (e) {
      debugPrint('native notification initial tap error: $e');
    }
    try {
      final initial = await _channel.invokeMethod<dynamic>(
        'consumeInitialInviteLink',
      );
      final data = _toMap(initial);
      if (data != null) await onInviteLink?.call(data);
    } catch (e) {
      debugPrint('native invite initial link error: $e');
    }
    try {
      final initial = await _channel.invokeMethod<dynamic>(
        'consumeInitialWebLoginLink',
      );
      final data = _toMap(initial);
      if (data != null) await onWebLoginLink?.call(data);
    } catch (e) {
      debugPrint('native web login initial link error: $e');
    }
    if (onVoipToken != null) {
      final token = await consumePendingVoipToken();
      if (token != null) await onVoipToken(token);
    }
  }

  static Future<bool> showSystemIncomingCall(Map<String, dynamic> data) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'showSystemIncomingCall',
        data.map((key, value) => MapEntry(key, value?.toString() ?? '')),
      );
      return ok ?? false;
    } catch (e) {
      debugPrint('📞 showSystemIncomingCall error: $e');
      return false;
    }
  }

  static Future<void> startCallRingtone() async {
    try {
      await _channel.invokeMethod<bool>('startCallRingtone');
    } catch (e) {
      debugPrint('📞 startCallRingtone error: $e');
    }
  }

  static Future<void> stopCallRingtone() async {
    try {
      await _channel.invokeMethod<bool>('stopCallRingtone');
    } catch (e) {
      debugPrint('📞 stopCallRingtone error: $e');
    }
  }

  static Future<void> dismissSystemIncomingCall(String callId) async {
    if (callId.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('dismissSystemIncomingCall', {
        'callId': callId.trim(),
      });
    } catch (e) {
      debugPrint('📞 dismissSystemIncomingCall error: $e');
    }
  }

  static Future<void> endSystemCall(
    String callId, {
    String reason = 'ended',
  }) async {
    final cleanCallId = callId.trim();
    if (kIsWeb || cleanCallId.isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('endSystemCall', {
        'callId': cleanCallId,
        'reason': reason,
      });
    } catch (e) {
      debugPrint('📞 endSystemCall error: $e');
    }
  }

  /// Completes the native action that is waiting for Dart/WebRTC. This does
  /// not remove the durable event from the native queue.
  static Future<bool> completeCallAction({
    required String eventId,
    required String action,
    required String callId,
    required bool success,
    String? errorCode,
    String? errorMessage,
    Map<String, Object?> result = const <String, Object?>{},
  }) async {
    final cleanEventId = eventId.trim();
    final cleanAction = action.trim().toLowerCase();
    final cleanCallId = callId.trim();
    if (kIsWeb ||
        cleanEventId.isEmpty ||
        cleanAction.isEmpty ||
        cleanCallId.isEmpty) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('completeCallAction', {
            'event_id': cleanEventId,
            'action': cleanAction,
            'call_id': cleanCallId,
            'success': success,
            if (errorCode?.trim().isNotEmpty == true)
              'error_code': errorCode!.trim(),
            if (errorMessage?.trim().isNotEmpty == true)
              'error_message': errorMessage!.trim(),
            if (result.isNotEmpty) 'result': result,
          }) ??
          false;
    } catch (e) {
      debugPrint('native call action completion error: $e');
      return false;
    }
  }

  /// Removes a successfully and finally handled event from the native queue.
  static Future<bool> markCallActionHandled({
    required String eventId,
    required String action,
    required String callId,
  }) async {
    final cleanEventId = eventId.trim();
    final cleanAction = action.trim().toLowerCase();
    final cleanCallId = callId.trim();
    if (kIsWeb ||
        cleanEventId.isEmpty ||
        cleanAction.isEmpty ||
        cleanCallId.isEmpty) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('markCallActionHandled', {
            'event_id': cleanEventId,
            'action': cleanAction,
            'call_id': cleanCallId,
          }) ??
          false;
    } catch (e) {
      debugPrint('native call action ack error: $e');
      return false;
    }
  }

  static Future<int> drainPendingCallActions() async {
    if (kIsWeb || _callActionHandler == null) return 0;
    try {
      final value = await _channel.invokeMethod<dynamic>(
        'drainPendingCallActions',
      );
      final actions = _callActionMaps(value);
      for (final action in actions) {
        await _dispatchCallAction(action);
      }
      return actions.length;
    } catch (e) {
      debugPrint('native call action queue drain error: $e');
      return 0;
    }
  }

  static Future<Map<String, dynamic>?> consumePendingCallAction() async {
    if (kIsWeb) return null;
    try {
      final initial = await _channel.invokeMethod<dynamic>(
        'consumeInitialCallAction',
      );
      final data = _toMap(initial);
      if (data != null) {
        await _dispatchCallAction(data);
      }
      return data;
    } catch (e) {
      debugPrint('native call pending action error: $e');
      return null;
    }
  }

  static Future<String?> consumePendingVoipToken() async {
    if (kIsWeb) return null;
    try {
      final value = await _channel.invokeMethod<dynamic>(
        'consumePendingVoipToken',
      );
      return _tokenFromNative(value);
    } catch (e) {
      debugPrint('native voip token consume error: $e');
      return null;
    }
  }

  static Future<bool> setScreenSecurityEnabled(
    bool enabled, {
    String owner = 'legacy',
  }) async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>('setScreenSecurity', {
            'enabled': enabled,
            'owner': owner,
          }) ??
          false;
    } catch (e) {
      debugPrint('screen security toggle error: $e');
      return false;
    }
  }

  static Future<bool> isScreenCaptured() async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>('isScreenCaptured') ?? false;
    } catch (e) {
      debugPrint('screen capture state error: $e');
      return false;
    }
  }

  static Future<void> _announceCallActionHandlerReady() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>('setCallActionHandlerReady', {
        'ready': true,
        'protocol_version': 2,
      });
    } catch (e) {
      // Older native builds do not expose the durable action queue. The
      // legacy consumeInitialCallAction fallback below remains available.
      debugPrint('native call handler readiness error: $e');
    }
  }

  static Future<void> _dispatchCallAction(Map<String, dynamic> rawData) async {
    final handler = _callActionHandler;
    if (handler == null) return;
    final data = _normalizeCallAction(rawData);
    _emitCallAction(data);
    await handler(data);
  }

  static Map<String, dynamic> _normalizeCallAction(
    Map<String, dynamic> rawData,
  ) {
    final data = Map<String, dynamic>.from(rawData);
    final eventId = _firstString(data, const ['event_id', 'eventId']);
    var action = _firstString(data, const [
      'action',
      'call_action',
      'callAction',
    ]).toLowerCase();
    if (action == 'open' || action == 'incoming' || action == 'incoming_call') {
      action = 'delivered';
    }
    final callId = _firstString(data, const ['call_id', 'callId']);
    final fromUserId = _firstString(data, const [
      'from_user_id',
      'fromUserId',
      'peer_id',
      'peerId',
      'from',
    ]);
    final callType = _firstString(data, const ['call_type', 'callType']);

    if (eventId.isNotEmpty) data['event_id'] = eventId;
    if (action.isNotEmpty) {
      data['action'] = action;
      data['call_action'] = action;
    }
    if (callId.isNotEmpty) data['call_id'] = callId;
    if (fromUserId.isNotEmpty) data['from_user_id'] = fromUserId;
    if (callType.isNotEmpty) data['call_type'] = callType;
    return Map<String, dynamic>.unmodifiable(data);
  }

  static List<Map<String, dynamic>> _callActionMaps(dynamic value) {
    if (value is List) {
      return value.map(_toMap).whereType<Map<String, dynamic>>().toList();
    }
    final map = _toMap(value);
    if (map == null) return const [];
    final nested = map['events'] ?? map['actions'] ?? map['items'];
    if (nested is List) {
      return nested.map(_toMap).whereType<Map<String, dynamic>>().toList();
    }
    return [map];
  }

  static String _firstString(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static Map<String, dynamic>? _toMap(dynamic value) {
    if (value is! Map) return null;
    return value.map((key, val) => MapEntry(key.toString(), val));
  }

  static String? _tokenFromNative(dynamic value) {
    if (value is String) {
      final token = value.trim();
      return token.isEmpty ? null : token;
    }
    if (value is Map) {
      final token = value['token']?.toString().trim() ?? '';
      return token.isEmpty ? null : token;
    }
    return null;
  }

  static void _emitCallAction(Map<String, dynamic> data) {
    if (_callActionCtrl.isClosed) return;
    _callActionCtrl.add(Map<String, dynamic>.unmodifiable(data));
  }
}
