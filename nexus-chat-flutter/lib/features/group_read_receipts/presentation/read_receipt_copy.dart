import 'package:flutter/widgets.dart';

import '../domain/group_read_receipt_models.dart';

/// Small presentation-only copy resolver until the app-wide ARB catalogue
/// owns this feature. It keeps Russian as the product reference while avoiding
/// Russian VoiceOver output for users running Nexus in another locale.
class ReadReceiptCopy {
  const ReadReceiptCopy._(this.isRussian);

  factory ReadReceiptCopy.of(BuildContext context) => ReadReceiptCopy._(
    Localizations.localeOf(context).languageCode.toLowerCase() == 'ru',
  );

  final bool isRussian;

  String get title => isRussian ? 'Прочитали' : 'Read by';
  String get readAll => isRussian ? 'Прочитали все' : 'Read by everyone';
  String count(int read, int eligible) => isRussian
      ? '$read из $eligible участников'
      : '$read of $eligible members';
  String get closeDetails =>
      isRussian ? 'Закрыть сведения о прочтении' : 'Close read details';
  String sort(ReadReceiptSort value) => switch (value) {
    ReadReceiptSort.newest => isRussian ? 'Сначала новые' : 'Newest first',
    ReadReceiptSort.earliest => isRussian ? 'Сначала ранние' : 'Earliest first',
    ReadReceiptSort.name => isRussian ? 'По имени' : 'By name',
  };
  String sortDescription(String value) =>
      isRussian ? 'Сортировка: $value' : 'Sort: $value';

  String get readAggregate => isRussian ? 'Прочитано' : 'Read';
  String contextSemantics(int read, int eligible) => isRussian
      ? 'Прочитали $read из $eligible участников'
      : 'Read by $read of $eligible members';
  String aggregateLimit(int limit) => isRussian
      ? 'Прочитано. Точное время доступно в группах до $limit участников'
      : 'Read. Exact times are available in groups of up to $limit members';
  String get openDetails =>
      isRussian ? 'Открыть сведения о прочтении' : 'Open read details';

  String get searchLabel =>
      isRussian ? 'Поиск среди прочитавших' : 'Search readers';
  String get searchHint =>
      isRussian ? 'Поиск по имени или username' : 'Search by name or username';
  String get clearSearch => isRussian ? 'Очистить поиск' : 'Clear search';

  String readBy(String name, String time) =>
      isRussian ? '$name. Прочитано $time' : '$name read it $time';
  String get openProfile => isRussian ? 'Открыть профиль' : 'Open profile';
  String membership(MembershipState state) => switch (state) {
    MembershipState.active => '',
    MembershipState.left =>
      isRussian ? 'Больше не участник' : 'No longer a member',
    MembershipState.removed =>
      isRussian ? 'Удалённый пользователь' : 'Deleted user',
  };
  String get exactTimeHint => isRussian
      ? 'Дважды нажмите, чтобы показать точное время'
      : 'Double tap to show the exact time';

  String get unread => isRussian ? 'Не прочитали' : 'Unread';
  String get unreadStatus => isRussian ? 'Не прочитано' : 'Unread';
  String unreadCount(int count) => '$unread — $count';
  String unreadHint(bool expanded) => isRussian
      ? (expanded ? 'Скрыть список не прочитавших' : 'Показать не прочитавших')
      : (expanded ? 'Hide unread members' : 'Show unread members');
  String get showMore => isRussian ? 'Показать ещё' : 'Show more';

  String get messageDeleted =>
      isRussian ? 'Сообщение удалено' : 'Message deleted';
  String get loadFailed => isRussian
      ? 'Не удалось загрузить сведения о прочтении'
      : 'Could not load read details';
  String get retry => isRussian ? 'Повторить' : 'Retry';
  String get close => isRussian ? 'Закрыть' : 'Close';
  String get notFound => isRussian ? 'Ничего не найдено' : 'No results';
  String get nobodyRead =>
      isRussian ? 'Пока никто не прочитал' : 'No one has read it yet';
  String get loadingMore =>
      isRussian ? 'Загрузка следующей страницы' : 'Loading the next page';
  String get loading =>
      isRussian ? 'Загрузка сведений о прочтении' : 'Loading read details';
  String exactLimit(int limit) => isRussian
      ? 'Точное время доступно в группах до $limit участников'
      : 'Exact times are available in groups of up to $limit members';
  String get aggregateOnly => isRussian
      ? 'Доступно только общее количество прочитавших'
      : 'Only the total reader count is available';
  String get unavailable => isRussian
      ? 'Сведения о прочтении недоступны'
      : 'Read details are unavailable';

  String messageStatus(int read, int eligible) => isRussian
      ? 'Сообщение прочитали $read из $eligible участников'
      : 'Message read by $read of $eligible members';
  String get exactUnavailable => isRussian
      ? 'Точные сведения недоступны'
      : 'Exact details are unavailable';
}
