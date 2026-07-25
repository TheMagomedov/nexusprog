import 'package:flutter/foundation.dart';

typedef ReadReceiptTimeProjector = DateTime Function(DateTime value);

/// Small allocation-free formatter for the compact read-receipt sheet.
/// [project] lets the host apply the account's chosen time zone.
@immutable
class ReadReceiptTimeFormatter {
  const ReadReceiptTimeFormatter({this.locale = 'ru', this.project = _toLocal});

  final String locale;
  final ReadReceiptTimeProjector project;

  String format(DateTime timestamp, {DateTime? now}) {
    final value = project(timestamp);
    final reference = project(now ?? DateTime.now());
    final dayDelta = _dateOnly(reference).difference(_dateOnly(value)).inDays;
    final time = _time(value);
    final isRussian = locale.toLowerCase().startsWith('ru');

    if (dayDelta == 0) {
      return isRussian ? 'сегодня в $time' : 'today at $time';
    }
    if (dayDelta == 1) {
      return isRussian ? 'вчера в $time' : 'yesterday at $time';
    }
    if (dayDelta > 1 && dayDelta < 7) {
      final weekday = isRussian
          ? _weekdaysRu[value.weekday - 1]
          : _weekdaysEn[value.weekday - 1];
      return '$weekday, $time';
    }

    final month = isRussian
        ? _monthsRu[value.month - 1]
        : _monthsEn[value.month - 1];
    final year = value.year == reference.year ? '' : ' ${value.year}';
    return '${value.day} $month$year, $time';
  }

  String formatExact(DateTime timestamp) {
    final value = project(timestamp);
    final sign = value.timeZoneOffset.isNegative ? '-' : '+';
    final offset = value.timeZoneOffset.abs();
    final offsetHours = offset.inHours.toString().padLeft(2, '0');
    final offsetMinutes = (offset.inMinutes % 60).toString().padLeft(2, '0');
    final date =
        '${value.day.toString().padLeft(2, '0')}.'
        '${value.month.toString().padLeft(2, '0')}.${value.year}';
    return '$date, ${_time(value)} UTC$sign$offsetHours:$offsetMinutes';
  }

  static DateTime _toLocal(DateTime value) => value.toLocal();

  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  static String _time(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';

  static const List<String> _weekdaysRu = <String>[
    'понедельник',
    'вторник',
    'среда',
    'четверг',
    'пятница',
    'суббота',
    'воскресенье',
  ];

  static const List<String> _weekdaysEn = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const List<String> _monthsRu = <String>[
    'января',
    'февраля',
    'марта',
    'апреля',
    'мая',
    'июня',
    'июля',
    'августа',
    'сентября',
    'октября',
    'ноября',
    'декабря',
  ];

  static const List<String> _monthsEn = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
}
