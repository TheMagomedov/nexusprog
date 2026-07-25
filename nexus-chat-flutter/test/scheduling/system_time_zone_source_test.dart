import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/scheduling/integration/system_time_zone_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/nexus-schedule-time-zone');

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('reads the native IANA time zone identifier', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'getSystemTimeZoneIdentifier');
          return 'Europe/Moscow';
        });

    const source = PlatformScheduleTimeZoneSource(channel: channel);
    expect(await source.currentIdentifier(), 'Europe/Moscow');
  });

  test(
    'rejects offsets and abbreviations instead of persisting them',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => 'MSK');

      const source = PlatformScheduleTimeZoneSource(channel: channel);
      expect(await source.currentIdentifier(), 'UTC');
    },
  );
}
