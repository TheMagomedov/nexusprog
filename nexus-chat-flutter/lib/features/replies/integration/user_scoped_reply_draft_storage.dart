import 'dart:async';

import '../../../services/account_scope.dart';
import '../../../services/user_scoped_prefs.dart';
import '../data/reply_draft_store.dart';

/// Production persistence adapter for Replies 2.0 and ThreadDraftStore.
/// Account/chat scoping remains encoded by [CodecBackedReplyDraftStore]. The
/// adapter deliberately uses the raw preferences key: adding the active-user
/// suffix a second time would make an in-flight account switch redirect a
/// draft. Operations are serialized because callers outside ChatBridge also
/// use this production adapter.
final class UserScopedReplyDraftKeyValueStorage
    implements ReplyDraftKeyValueStorage {
  const UserScopedReplyDraftKeyValueStorage();

  static Future<void> _tail = Future<void>.value();

  bool _belongsToActiveAccount(String key) {
    final parts = key.split(':');
    if (parts.length < 3) return false;
    final encodedAccount = parts[1];
    final account = Uri.decodeComponent(encodedAccount);
    return account.isNotEmpty && account == AccountScope.I.userId;
  }

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _tail = _tail.catchError((_) {}).then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  @override
  Future<String?> read(String key) => _serialized(() async {
    if (!_belongsToActiveAccount(key)) return null;
    final preferences = await UserScopedPrefs.instance();
    if (!_belongsToActiveAccount(key)) return null;
    return preferences.raw.getString(key);
  });

  @override
  Future<void> write(String key, String value) => _serialized(() async {
    if (!_belongsToActiveAccount(key)) return;
    final preferences = await UserScopedPrefs.instance();
    if (!_belongsToActiveAccount(key)) return;
    await preferences.raw.setString(key, value);
  });

  @override
  Future<void> remove(String key) => _serialized(() async {
    if (!_belongsToActiveAccount(key)) return;
    final preferences = await UserScopedPrefs.instance();
    if (!_belongsToActiveAccount(key)) return;
    await preferences.raw.remove(key);
  });
}
