import 'package:flutter/foundation.dart';

import '../domain/group_read_receipt_models.dart';

enum VersionedReceiptApplyResult {
  inserted,
  updated,
  ignoredDuplicate,
  ignoredStale,
  ignoredDeleted,
}

@immutable
class GroupReadReceiptKey {
  const GroupReadReceiptKey(this.chatId, this.messageId);

  final String chatId;
  final String messageId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GroupReadReceiptKey &&
          chatId == other.chatId &&
          messageId == other.messageId;

  @override
  int get hashCode => Object.hash(chatId, messageId);
}

/// Application-scoped, version-aware summary cache. Participant lists are never
/// cached here and are loaded only by an open details coordinator.
class GroupReadReceiptStore extends ChangeNotifier {
  GroupReadReceiptStore();

  static final GroupReadReceiptStore instance = GroupReadReceiptStore();

  final Map<GroupReadReceiptKey, MessageReadReceiptSummary> _summaries =
      <GroupReadReceiptKey, MessageReadReceiptSummary>{};
  final Set<GroupReadReceiptKey> _deleted = <GroupReadReceiptKey>{};
  final Map<GroupReadReceiptKey, ValueNotifier<MessageReadReceiptSummary?>>
  _summaryNotifiers =
      <GroupReadReceiptKey, ValueNotifier<MessageReadReceiptSummary?>>{};

  MessageReadReceiptSummary? summaryFor(String chatId, String messageId) =>
      _summaries[GroupReadReceiptKey(chatId, messageId)];

  bool isSourceDeleted(String chatId, String messageId) =>
      _deleted.contains(GroupReadReceiptKey(chatId, messageId));

  ValueListenable<MessageReadReceiptSummary?> summaryListenable(
    String chatId,
    String messageId,
  ) {
    final key = GroupReadReceiptKey(chatId, messageId);
    return _summaryNotifiers.putIfAbsent(
      key,
      () => ValueNotifier<MessageReadReceiptSummary?>(_summaries[key]),
    );
  }

  VersionedReceiptApplyResult applySummary(MessageReadReceiptSummary summary) {
    final key = GroupReadReceiptKey(summary.chatId, summary.messageId);
    if (_deleted.contains(key)) {
      return VersionedReceiptApplyResult.ignoredDeleted;
    }

    final current = _summaries[key];
    if (current != null) {
      if (summary.version < current.version) {
        return VersionedReceiptApplyResult.ignoredStale;
      }
      if (summary.version == current.version) {
        return VersionedReceiptApplyResult.ignoredDuplicate;
      }
    }

    _summaries[key] = summary;
    _summaryNotifiers[key]?.value = summary;
    notifyListeners();
    return current == null
        ? VersionedReceiptApplyResult.inserted
        : VersionedReceiptApplyResult.updated;
  }

  void markSourceDeleted(String chatId, String messageId) {
    final key = GroupReadReceiptKey(chatId, messageId);
    final changed = _deleted.add(key);
    final removed = _summaries.remove(key) != null;
    _summaryNotifiers[key]?.value = null;
    if (changed || removed) notifyListeners();
  }

  void remove(String chatId, String messageId) {
    final key = GroupReadReceiptKey(chatId, messageId);
    final removed = _summaries.remove(key) != null;
    _deleted.remove(key);
    _summaryNotifiers[key]?.value = null;
    if (removed) notifyListeners();
  }

  void resetForAccountChange() {
    if (_summaries.isEmpty && _deleted.isEmpty) return;
    _summaries.clear();
    _deleted.clear();
    for (final notifier in _summaryNotifiers.values) {
      notifier.value = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    for (final notifier in _summaryNotifiers.values) {
      notifier.dispose();
    }
    _summaryNotifiers.clear();
    super.dispose();
  }
}
