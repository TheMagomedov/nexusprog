import 'dart:convert';

class IncomingCallPayload {
  const IncomingCallPayload._();

  static Map<String, dynamic> normalize(Map<String, dynamic> rawData) {
    final data = <String, dynamic>{};
    var nestedLooksLikeIncomingCall = false;

    for (final container in const [
      'data',
      'payload',
      'call',
      'call_payload',
      'callPayload',
      'nexus_call',
      'nexusCall',
    ]) {
      final nested = _mapFromDynamic(rawData[container]);
      if (nested == null) continue;
      data.addAll(nested);
      nestedLooksLikeIncomingCall =
          nestedLooksLikeIncomingCall || looksLike(nested);
    }

    rawData.forEach((key, value) {
      final keyText = key.toString();
      final nestedEvent = event(data[keyText]);
      final rawEvent = event(value);
      if (nestedLooksLikeIncomingCall &&
          (keyText == 'event' || keyText == 'type' || keyText == 'action') &&
          nestedEvent == 'incoming_call' &&
          rawEvent != 'incoming_call') {
        return;
      }
      data[keyText] = value;
    });
    return data;
  }

  static String firstValue(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      final text = value?.toString().trim() ?? '';
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  static String firstNestedValue(
    Map<String, dynamic> data,
    List<String> containers,
    List<String> keys,
  ) {
    for (final container in containers) {
      final nested = _mapFromDynamic(data[container]);
      if (nested == null) continue;
      final text = firstValue(nested, keys);
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  static String event(Object? value) {
    final raw = value is Map
        ? (value['event'] ??
              value['type'] ??
              value['action'] ??
              value['signal'])
        : value;
    final event = raw?.toString().trim().toLowerCase() ?? '';
    return switch (event) {
      'incomingcall' ||
      'incoming_call' ||
      'incoming_call_event' ||
      'call_incoming' ||
      'call_invite' ||
      'call_invitation' ||
      'call_request' ||
      'call_started' ||
      'call_ringing' => 'incoming_call',
      'call_offer' ||
      'offer' ||
      'sdp_offer' ||
      'session_offer' ||
      'offer_sdp' ||
      'webrtc_offer' => 'incoming_call',
      _ => event,
    };
  }

  static bool looksLike(Map<String, dynamic> data) {
    final normalizedEvent = event(
      data['event'] ?? data['type'] ?? data['action'] ?? data['signal'],
    );
    if (normalizedEvent == 'incoming_call') return true;

    final callId = firstValue(data, const ['call_id', 'callId', 'id']);
    final fromId = firstValue(data, const [
      'from',
      'from_user_id',
      'fromUserId',
      'caller_id',
      'callerId',
      'caller_user_id',
      'callerUserId',
      'sender_id',
      'senderId',
      'user_id',
      'userId',
    ]);

    final hasCallMarker =
        data.containsKey('call_type') ||
        data.containsKey('callType') ||
        data.containsKey('offer_sdp') ||
        data.containsKey('offerSdp') ||
        data.containsKey('sdp') ||
        data.containsKey('offer_type') ||
        data.containsKey('sdp_type') ||
        data.containsKey('expires_at') ||
        data.containsKey('expiresAt') ||
        data.containsKey('delivery_secret') ||
        data.containsKey('deliverySecret') ||
        data.containsKey('call_delivery_secret') ||
        data.containsKey('callDeliverySecret') ||
        data.containsKey('from_display_name') ||
        data.containsKey('caller_name');
    if (callId.isNotEmpty && hasCallMarker) return true;
    if (callId.isEmpty || fromId.isEmpty) return false;
    if (normalizedEvent == 'message' || normalizedEvent == 'session_revoked') {
      return false;
    }
    return hasCallMarker;
  }

  static Map<String, dynamic>? _mapFromDynamic(Object? value) {
    if (value is Map) {
      return value.map((key, val) => MapEntry(key.toString(), val));
    }
    if (value is! String) return null;
    final text = value.trim();
    if (!text.startsWith('{') || !text.endsWith('}')) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        return decoded.map((key, val) => MapEntry(key.toString(), val));
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}
