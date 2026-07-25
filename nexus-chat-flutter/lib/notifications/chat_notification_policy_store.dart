import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../services/user_scoped_prefs.dart';
import 'chat_notification_policy.dart';

abstract interface class ChatNotificationPolicyPersistence {
  Future<ChatNotificationPolicy?> read(String accountId, String chatId);
  Future<void> write(ChatNotificationPolicy policy);
  Future<ChatSwipeDefaultAction> readSwipeAction(String accountId);
  Future<void> writeSwipeAction(
    String accountId,
    ChatSwipeDefaultAction action,
  );
}

class UserScopedChatNotificationPolicyPersistence
    implements ChatNotificationPolicyPersistence {
  static String _policyKey(String accountId, String chatId) =>
      'chat_notification_policy_${Uri.encodeComponent(accountId)}_${Uri.encodeComponent(chatId)}';

  static String _swipeKey(String accountId) =>
      'chat_swipe_default_${Uri.encodeComponent(accountId)}';

  @override
  Future<ChatNotificationPolicy?> read(String accountId, String chatId) async {
    final prefs = await UserScopedPrefs.instance();
    final raw = prefs.getString(_policyKey(accountId, chatId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      final policy = ChatNotificationPolicy.fromJson(
        Map<String, dynamic>.from(data),
      );
      if (policy.accountId != accountId || policy.chatId != chatId) return null;
      return policy;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(ChatNotificationPolicy policy) async {
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(
      _policyKey(policy.accountId, policy.chatId),
      jsonEncode(policy.toJson()),
    );
  }

  @override
  Future<ChatSwipeDefaultAction> readSwipeAction(String accountId) async {
    final prefs = await UserScopedPrefs.instance();
    final name = prefs.getString(_swipeKey(accountId));
    return ChatSwipeDefaultAction.values.firstWhere(
      (value) => value.name == name,
      orElse: () => ChatSwipeDefaultAction.mute,
    );
  }

  @override
  Future<void> writeSwipeAction(
    String accountId,
    ChatSwipeDefaultAction action,
  ) async {
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(_swipeKey(accountId), action.name);
  }
}

class ChatNotificationPolicyStore extends ChangeNotifier {
  ChatNotificationPolicyStore({ChatNotificationPolicyPersistence? persistence})
    : _persistence =
          persistence ?? UserScopedChatNotificationPolicyPersistence();

  final ChatNotificationPolicyPersistence _persistence;
  final Map<String, ChatNotificationPolicy> _policies =
      <String, ChatNotificationPolicy>{};
  final Map<String, ChatSwipeDefaultAction> _swipeActions =
      <String, ChatSwipeDefaultAction>{};

  static String _key(String accountId, String chatId) =>
      '$accountId\u0000$chatId';

  ChatNotificationPolicy? policyFor(String accountId, String chatId) =>
      _policies[_key(accountId, chatId)];

  ChatSwipeDefaultAction swipeActionFor(String accountId) =>
      _swipeActions[accountId] ?? ChatSwipeDefaultAction.mute;

  Future<ChatNotificationPolicy?> hydrate(
    String accountId,
    String chatId,
  ) async {
    final cached = await _persistence.read(accountId, chatId);
    if (cached == null) return null;
    final key = _key(accountId, chatId);
    final current = _policies[key];
    if (current == null || cached.version >= current.version) {
      _policies[key] = cached;
      notifyListeners();
    }
    return _policies[key];
  }

  Future<ChatSwipeDefaultAction> hydrateSwipeAction(String accountId) async {
    final action = await _persistence.readSwipeAction(accountId);
    _swipeActions[accountId] = action;
    notifyListeners();
    return action;
  }

  Future<void> setSwipeAction(
    String accountId,
    ChatSwipeDefaultAction action,
  ) async {
    _swipeActions[accountId] = action;
    notifyListeners();
    await _persistence.writeSwipeAction(accountId, action);
  }

  Future<bool> put(
    ChatNotificationPolicy policy, {
    bool allowOlderVersion = false,
  }) async {
    final key = _key(policy.accountId, policy.chatId);
    final current = _policies[key];
    if (!allowOlderVersion &&
        current != null &&
        policy.version < current.version) {
      return false;
    }
    if (current == policy) return false;
    _policies[key] = policy;
    notifyListeners();
    await _persistence.write(policy);
    return true;
  }

  void clearAccountFromMemory(String accountId) {
    _policies.removeWhere((key, _) => key.startsWith('$accountId\u0000'));
    _swipeActions.remove(accountId);
    notifyListeners();
  }
}
