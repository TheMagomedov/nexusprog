import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef NativeCallActionHandler =
    Future<void> Function(Map<String, dynamic> data);

class NativeCallService {
  NativeCallService._();

  static const MethodChannel _channel = MethodChannel(
    'com.nexus.nexus_chat/system',
  );

  static bool _configured = false;

  static Future<void> configure({
    required NativeCallActionHandler onAction,
  }) async {
    if (_configured) return;
    _configured = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'callAction') {
        final data = _toMap(call.arguments);
        if (data != null) await onAction(data);
      }
    });
    try {
      final initial = await _channel.invokeMethod<dynamic>(
        'consumeInitialCallAction',
      );
      final data = _toMap(initial);
      if (data != null) await onAction(data);
    } catch (e) {
      debugPrint('📞 native call initial action error: $e');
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

  static Map<String, dynamic>? _toMap(dynamic value) {
    if (value is! Map) return null;
    return value.map((key, val) => MapEntry(key.toString(), val));
  }
}
