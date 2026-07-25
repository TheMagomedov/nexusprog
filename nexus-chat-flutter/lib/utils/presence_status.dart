String telegramPresenceStatus({
  required bool isOnline,
  String? lastSeen,
  bool isTyping = false,
  bool isRussian = true,
  bool hidden = false,
  bool unknownAsRecently = true,
}) {
  if (isTyping) return isRussian ? 'печатает...' : 'typing...';
  if (isOnline) return isRussian ? 'в сети' : 'online';
  return telegramLastSeenStatus(
    lastSeen,
    isRussian: isRussian,
    hidden: hidden,
    unknownAsRecently: unknownAsRecently,
  );
}

String telegramLastSeenStatus(
  String? iso, {
  bool isRussian = true,
  bool hidden = false,
  bool unknownAsRecently = true,
}) {
  final text = iso?.trim();
  if (hidden ||
      text == null ||
      text.isEmpty ||
      text == 'null' ||
      text == 'hidden' ||
      text == 'unknown') {
    return unknownAsRecently
        ? (isRussian ? 'был(а) недавно' : 'last seen recently')
        : (isRussian ? 'был(а) давно' : 'last seen long ago');
  }
  final normalized = text.toLowerCase();
  if (normalized == 'online') return isRussian ? 'в сети' : 'online';
  if (normalized == 'offline') {
    return unknownAsRecently
        ? (isRussian ? 'был(а) недавно' : 'last seen recently')
        : (isRussian ? 'был(а) давно' : 'last seen long ago');
  }

  final seenAt = _parseLastSeen(text)?.toLocal();
  if (seenAt == null) {
    return isRussian ? 'был(а) давно' : 'last seen long ago';
  }

  final now = DateTime.now();
  final diff = now.difference(seenAt);
  if (diff.isNegative || diff.inSeconds < 90) {
    return isRussian ? 'был(а) только что' : 'last seen just now';
  }

  final today = DateTime(now.year, now.month, now.day);
  final seenDay = DateTime(seenAt.year, seenAt.month, seenAt.day);
  final dayDiff = today.difference(seenDay).inDays;
  final time = _formatTime(seenAt);

  if (dayDiff == 0) {
    return isRussian ? 'был(а) сегодня в $time' : 'last seen today at $time';
  }
  if (dayDiff == 1) {
    return isRussian ? 'был(а) вчера в $time' : 'last seen yesterday at $time';
  }
  if (dayDiff > 1 && dayDiff < 7) {
    final day = isRussian
        ? _ruWeekdays[seenAt.weekday - 1]
        : _enWeekdays[seenAt.weekday - 1];
    return isRussian ? 'был(а) в $day в $time' : 'last seen $day at $time';
  }
  if (seenAt.year == now.year) {
    final month = isRussian
        ? _ruMonths[seenAt.month - 1]
        : _enMonths[seenAt.month - 1];
    return isRussian
        ? 'был(а) ${seenAt.day} $month в $time'
        : 'last seen $month ${seenAt.day} at $time';
  }

  final date =
      '${seenAt.day.toString().padLeft(2, '0')}.'
      '${seenAt.month.toString().padLeft(2, '0')}.'
      '${seenAt.year}';
  return isRussian ? 'был(а) $date' : 'last seen $date';
}

DateTime? _parseLastSeen(String value) {
  final parsed = DateTime.tryParse(value);
  if (parsed != null) return parsed;

  final timestamp = int.tryParse(value);
  if (timestamp == null) return null;

  // Backend/client caches may store Unix time either in seconds or millis.
  if (timestamp > 100000000000) {
    return DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true);
  }
  if (timestamp > 1000000000) {
    return DateTime.fromMillisecondsSinceEpoch(timestamp * 1000, isUtc: true);
  }
  return null;
}

String _formatTime(DateTime value) {
  return '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}

const _ruWeekdays = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
const _enWeekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

const _ruMonths = [
  'янв',
  'фев',
  'мар',
  'апр',
  'мая',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

const _enMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
