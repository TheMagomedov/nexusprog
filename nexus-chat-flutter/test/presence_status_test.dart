import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/utils/presence_status.dart';

void main() {
  group('telegramPresenceStatus', () {
    test('shows typing before online state', () {
      expect(
        telegramPresenceStatus(isOnline: true, isTyping: true),
        'печатает...',
      );
    });

    test('shows online for active peer', () {
      expect(telegramPresenceStatus(isOnline: true), 'в сети');
    });

    test('uses Telegram-like fallback for hidden or unknown last seen', () {
      expect(telegramPresenceStatus(isOnline: false), 'был(а) недавно');
      expect(
        telegramPresenceStatus(isOnline: false, lastSeen: 'hidden'),
        'был(а) недавно',
      );
    });
  });

  group('telegramLastSeenStatus', () {
    test('formats recent timestamp as just now', () {
      final recentSeconds =
          DateTime.now()
              .subtract(const Duration(seconds: 30))
              .toUtc()
              .millisecondsSinceEpoch ~/
          1000;

      expect(
        telegramLastSeenStatus(recentSeconds.toString()),
        'был(а) только что',
      );
    });

    test('formats visible today timestamp with time', () {
      final today = DateTime.now().subtract(const Duration(minutes: 10));

      expect(
        telegramLastSeenStatus(today.toIso8601String()),
        startsWith('был(а) сегодня в '),
      );
    });

    test('formats visible yesterday timestamp', () {
      final now = DateTime.now();
      final yesterdayNoon = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(days: 1)).add(const Duration(hours: 12));

      expect(
        telegramLastSeenStatus(yesterdayNoon.toIso8601String()),
        startsWith('был(а) вчера в '),
      );
    });
  });
}
