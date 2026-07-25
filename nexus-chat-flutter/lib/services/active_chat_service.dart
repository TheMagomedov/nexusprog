typedef ActiveChatMessageRevealer = Future<bool> Function(String messageId);

class ActiveChatService {
  ActiveChatService._();

  static String? _activeChatId;
  static ActiveChatMessageRevealer? _messageRevealer;

  static String? get activeChatId => _activeChatId;

  static void enter(String chatId, {ActiveChatMessageRevealer? revealMessage}) {
    if (chatId.trim().isEmpty) return;
    _activeChatId = chatId;
    _messageRevealer = revealMessage;
  }

  /// Loads and reveals a message in the current ChatScreen. The identity is
  /// checked again after the asynchronous scroll so a route switch can never
  /// acknowledge the wrong chat as a completed PiP restore.
  static Future<bool> revealMessage({
    required String chatId,
    required String messageId,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final normalizedMessageId = messageId.trim();
    final revealer = _messageRevealer;
    if (chatId.trim().isEmpty ||
        normalizedMessageId.isEmpty ||
        _activeChatId != chatId ||
        revealer == null) {
      return false;
    }
    try {
      final revealed = await revealer(normalizedMessageId).timeout(timeout);
      return revealed &&
          _activeChatId == chatId &&
          identical(_messageRevealer, revealer);
    } on Object {
      return false;
    }
  }

  static void leave(String chatId) {
    if (_activeChatId == chatId) {
      _activeChatId = null;
      _messageRevealer = null;
    }
  }

  static void clear() {
    _activeChatId = null;
    _messageRevealer = null;
  }
}
