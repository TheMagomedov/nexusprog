import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/video_pip/video_pip.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'system-close cooldown is temporary and preserves the ON setting',
    () async {
      SharedPreferences.setMockInitialValues(const <String, Object>{});
      final preferences = NexusPiPPreferences.instance;
      final now = DateTime.utc(2026, 7, 14, 12);

      await preferences.setAutoPiPEnabled(true);
      await preferences.suppressAutoPiPAfterSystemClose(now: now);

      expect(await preferences.isAutoPiPEnabled(), isTrue);
      expect(
        await preferences.isAutoPiPSuppressed(
          now: now.add(const Duration(minutes: 4, seconds: 59)),
        ),
        isTrue,
      );
      expect(
        await preferences.isAutoPiPSuppressed(
          now: now.add(const Duration(minutes: 5)),
        ),
        isFalse,
      );
      expect(await preferences.isAutoPiPEnabled(), isTrue);

      await preferences.suppressAutoPiPAfterSystemClose(now: now);
      await preferences.setAutoPiPEnabled(true);
      expect(
        await preferences.isAutoPiPSuppressed(
          now: now.add(const Duration(seconds: 1)),
        ),
        isFalse,
      );
    },
  );
}
