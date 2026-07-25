import '../../services/user_scoped_prefs.dart';

abstract interface class NexusPiPSuppressionStore {
  Future<bool> isAutoPiPSuppressed({DateTime? now});

  Future<void> suppressAutoPiPAfterSystemClose({
    DateTime? now,
    Duration cooldown = const Duration(minutes: 5),
  });

  Future<void> clearAutoPiPSuppression();
}

/// Account-scoped product setting for native automatic Picture in Picture.
/// A missing value is intentionally off: playback must not unexpectedly
/// continue outside Nexus before the user opts in.
final class NexusPiPPreferences implements NexusPiPSuppressionStore {
  const NexusPiPPreferences._();

  static const NexusPiPPreferences instance = NexusPiPPreferences._();
  static const String _key = 'video_auto_picture_in_picture';
  static const String _suppressedUntilKey =
      'video_auto_picture_in_picture_suppressed_until_ms';
  static const Duration systemCloseCooldown = Duration(minutes: 5);

  Future<bool> isAutoPiPEnabled() async {
    final preferences = await UserScopedPrefs.instance();
    return preferences.getBool(_key) ?? false;
  }

  Future<void> setAutoPiPEnabled(bool enabled) async {
    final preferences = await UserScopedPrefs.instance();
    await preferences.setBool(_key, enabled);
    // Moving the switch is an explicit decision. In particular, turning it on
    // again must override a previous system-close cooldown without rewriting
    // the persisted setting behind the user's back.
    await preferences.remove(_suppressedUntilKey);
  }

  @override
  Future<bool> isAutoPiPSuppressed({DateTime? now}) async {
    final preferences = await UserScopedPrefs.instance();
    final suppressedUntilMs = preferences.getInt(_suppressedUntilKey);
    if (suppressedUntilMs == null) return false;
    final effectiveNow = now ?? DateTime.now();
    final suppressedUntil = DateTime.fromMillisecondsSinceEpoch(
      suppressedUntilMs,
    );
    if (suppressedUntil.isAfter(effectiveNow)) return true;
    await preferences.remove(_suppressedUntilKey);
    return false;
  }

  @override
  Future<void> suppressAutoPiPAfterSystemClose({
    DateTime? now,
    Duration cooldown = systemCloseCooldown,
  }) async {
    if (cooldown <= Duration.zero) {
      throw ArgumentError.value(cooldown, 'cooldown', 'must be positive');
    }
    final preferences = await UserScopedPrefs.instance();
    final suppressedUntil = (now ?? DateTime.now()).add(cooldown);
    await preferences.setInt(
      _suppressedUntilKey,
      suppressedUntil.millisecondsSinceEpoch,
    );
  }

  @override
  Future<void> clearAutoPiPSuppression() async {
    final preferences = await UserScopedPrefs.instance();
    await preferences.remove(_suppressedUntilKey);
  }
}
