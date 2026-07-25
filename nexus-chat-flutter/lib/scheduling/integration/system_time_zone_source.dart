import 'package:flutter/services.dart';

abstract interface class ScheduleTimeZoneSource {
  /// Returns an IANA identifier such as `Europe/Moscow`, never a UTC offset.
  Future<String> currentIdentifier();
}

final class PlatformScheduleTimeZoneSource implements ScheduleTimeZoneSource {
  const PlatformScheduleTimeZoneSource({
    MethodChannel channel = const MethodChannel('com.nexus.nexus_chat/system'),
  }) : _channel = channel;

  final MethodChannel _channel;

  @override
  Future<String> currentIdentifier() async {
    try {
      final value = await _channel.invokeMethod<String>(
        'getSystemTimeZoneIdentifier',
      );
      final normalized = value?.trim();
      if (normalized != null &&
          normalized.isNotEmpty &&
          _looksLikeIanaIdentifier(normalized)) {
        return normalized;
      }
    } on MissingPluginException {
      // Tests and non-iOS platforms use the deterministic fallback below.
    } on PlatformException {
      // Never replace an IANA zone with a transient numeric UTC offset.
    }
    return 'UTC';
  }

  static bool _looksLikeIanaIdentifier(String value) =>
      value == 'UTC' ||
      (value.contains('/') &&
          !value.contains(' ') &&
          !value.startsWith('+') &&
          !value.startsWith('-'));
}
