import 'user_scoped_prefs.dart';

class DraftService {
  DraftService._();
  static final DraftService instance = DraftService._();

  String _key(String chatId) => 'chat_draft_$chatId';

  Future<String> getDraft(String chatId) async {
    final prefs = await UserScopedPrefs.instance();
    return prefs.getString(_key(chatId)) ?? '';
  }

  Future<void> setDraft(String chatId, String text) async {
    final prefs = await UserScopedPrefs.instance();
    final value = text.trimRight();
    if (value.isEmpty) {
      await prefs.remove(_key(chatId));
    } else {
      await prefs.setString(_key(chatId), value);
    }
  }

  Future<void> clearDraft(String chatId) => setDraft(chatId, '');
}
