import 'scheduled_message_models.dart';

enum RecurrencePreset {
  never,
  daily,
  weekdays,
  weekly,
  biweekly,
  twiceMonthlyFirstAndFifteenth,
  twiceMonthlyFifthAndTwentieth,
  monthly,
  quarterly,
  semiAnnual,
  yearly,
  custom,
}

abstract final class SchedulePresets {
  static RecurrenceRule? build(
    RecurrencePreset preset,
    LocalScheduleDate start,
  ) => switch (preset) {
    RecurrencePreset.never => null,
    RecurrencePreset.daily => const DailyRecurrence(),
    RecurrencePreset.weekdays => const WeeklyRecurrence(
      weekdays: <Weekday>{
        Weekday.monday,
        Weekday.tuesday,
        Weekday.wednesday,
        Weekday.thursday,
        Weekday.friday,
      },
    ),
    RecurrencePreset.weekly => WeeklyRecurrence(
      weekdays: <Weekday>{Weekday.fromDateTime(start.naiveUtc.weekday)},
    ),
    RecurrencePreset.biweekly => WeeklyRecurrence(
      interval: 2,
      weekdays: <Weekday>{Weekday.fromDateTime(start.naiveUtc.weekday)},
    ),
    RecurrencePreset.twiceMonthlyFirstAndFifteenth =>
      const MonthlyOnDaysRecurrence(days: <int>[1, 15]),
    RecurrencePreset.twiceMonthlyFifthAndTwentieth =>
      const MonthlyOnDaysRecurrence(days: <int>[5, 20]),
    RecurrencePreset.monthly => MonthlyOnDaysRecurrence(days: <int>[start.day]),
    RecurrencePreset.quarterly => MonthlyOnDaysRecurrence(
      interval: 3,
      days: <int>[start.day],
    ),
    RecurrencePreset.semiAnnual => MonthlyOnDaysRecurrence(
      interval: 6,
      days: <int>[start.day],
    ),
    RecurrencePreset.yearly => YearlyRecurrence(
      month: start.month,
      day: start.day,
    ),
    RecurrencePreset.custom => CustomRecurrence(
      RecurrenceSpecification(
        frequency: RecurrenceFrequency.monthly,
        monthDays: <int>[start.day],
      ),
    ),
  };
}

final class ScheduleSummaryFormatter {
  const ScheduleSummaryFormatter();

  String format(MessageSchedule schedule) {
    final time = _time(schedule.start);
    final start = _date(schedule.start);
    final rule = schedule.recurrence;
    final base = switch (rule) {
      null => '$start в $time',
      DailyRecurrence(interval: 1) => 'Каждый день в $time, начиная с $start',
      DailyRecurrence(:final interval) =>
        'Каждые $interval дн. в $time, начиная с $start',
      WeeklyRecurrence(interval: 1, :final weekdays) =>
        _isWeekdays(weekdays)
            ? 'По будням в $time, начиная с $start'
            : 'Каждую неделю: ${_weekdays(weekdays)} в $time',
      WeeklyRecurrence(:final interval, :final weekdays) =>
        'Каждые $interval недели: ${_weekdays(weekdays)} в $time',
      MonthlyOnDaysRecurrence(
        interval: 1,
        :final days,
        :final shortMonthPolicy,
      ) =>
        '${_monthDays(days)} каждого месяца в $time${_shortMonth(shortMonthPolicy, days)}',
      MonthlyOnDaysRecurrence(
        :final interval,
        :final days,
        :final shortMonthPolicy,
      ) =>
        '${_monthDays(days)} каждые $interval мес. в $time${_shortMonth(shortMonthPolicy, days)}',
      MonthlyOrdinalRecurrence(interval: 1, :final ordinal, :final weekday) =>
        '${_ordinal(ordinal)} ${_weekdayGenitive(weekday)} каждого месяца в $time',
      MonthlyOrdinalRecurrence(
        :final interval,
        :final ordinal,
        :final weekday,
      ) =>
        '${_ordinal(ordinal)} ${_weekdayGenitive(weekday)} каждые $interval мес. в $time',
      YearlyRecurrence(interval: 1, :final month, :final day) =>
        'Каждый год ${_dayMonth(day, month)} в $time',
      YearlyRecurrence(:final interval, :final month, :final day) =>
        'Каждые $interval года ${_dayMonth(day, month)} в $time',
      CustomRecurrence(:final specification) =>
        '${_custom(specification)} в $time, начиная с $start',
    };
    return '$base${_end(schedule.endCondition)}';
  }

  String recurrenceLabel(RecurrenceRule? rule) => switch (rule) {
    null => 'Никогда',
    DailyRecurrence(interval: 1) => 'Каждый день',
    WeeklyRecurrence(interval: 1, :final weekdays) when _isWeekdays(weekdays) =>
      'По будням',
    WeeklyRecurrence(interval: 1) => 'Каждую неделю',
    WeeklyRecurrence(interval: 2) => 'Каждые 2 недели',
    MonthlyOnDaysRecurrence(interval: 1, :final days) when days.length == 2 =>
      '${days[0]}-го и ${days[1]}-го числа',
    MonthlyOnDaysRecurrence(interval: 1) => 'Каждый месяц',
    MonthlyOnDaysRecurrence(interval: 3) => 'Каждые 3 месяца',
    MonthlyOnDaysRecurrence(interval: 6) => 'Каждые 6 месяцев',
    YearlyRecurrence(interval: 1) => 'Каждый год',
    _ => 'Настроить',
  };

  static String _time(LocalScheduleDate date) =>
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

  static String _date(LocalScheduleDate date) =>
      _dayMonth(date.day, date.month);

  static String _dayMonth(int day, int month) =>
      '$day ${_months[(month - 1).clamp(0, 11)]}';

  static String _weekdays(Set<Weekday> values) {
    final sorted = values.toList()
      ..sort(
        (left, right) => left.dateTimeValue.compareTo(right.dateTimeValue),
      );
    return sorted.map((item) => _weekdayShort[item]!).join(', ');
  }

  static bool _isWeekdays(Set<Weekday> values) =>
      values.length == 5 &&
      values.containsAll(const <Weekday>{
        Weekday.monday,
        Weekday.tuesday,
        Weekday.wednesday,
        Weekday.thursday,
        Weekday.friday,
      });

  static String _monthDays(List<int> days) {
    final sorted = days.toSet().toList()..sort();
    if (sorted.length == 1) return '${sorted.first}-го числа';
    if (sorted.length == 2) {
      return '${sorted.first}-го и ${sorted.last}-го числа';
    }
    return '${sorted.map((day) => '$day-го').join(', ')} числа';
  }

  static String _shortMonth(ShortMonthPolicy policy, List<int> days) {
    if (!days.any((day) => day > 28)) return '';
    return policy == ShortMonthPolicy.useLastDay
        ? ' (в коротком месяце — в последний день)'
        : ' (короткие месяцы пропускаются)';
  }

  static String _end(RecurrenceEndCondition condition) => switch (condition) {
    NeverEndCondition() => '',
    OnDateEndCondition(:final date) => ' до ${_date(date)}',
    AfterOccurrencesEndCondition(:final count) => ' · $count отправок',
  };

  static String _custom(RecurrenceSpecification value) {
    final interval = value.interval;
    return switch (value.frequency) {
      RecurrenceFrequency.daily =>
        interval == 1 ? 'Каждый день' : 'Каждые $interval дн.',
      RecurrenceFrequency.weekly =>
        'Каждые $interval нед.: ${_weekdays(value.weekdays)}',
      RecurrenceFrequency.monthly when value.monthDays.isNotEmpty =>
        '${_monthDays(value.monthDays)} каждые $interval мес.',
      RecurrenceFrequency.monthly when value.ordinalWeekdays.isNotEmpty =>
        value.ordinalWeekdays
            .map(
              (item) =>
                  '${_ordinal(item.ordinal)} ${_weekdayGenitive(item.weekday)}',
            )
            .join(' и '),
      RecurrenceFrequency.monthly => 'Каждые $interval мес.',
      RecurrenceFrequency.yearly =>
        interval == 1 ? 'Каждый год' : 'Каждые $interval года',
    };
  }

  static String _ordinal(MonthOrdinal value) => switch (value) {
    MonthOrdinal.first => 'Первый',
    MonthOrdinal.second => 'Второй',
    MonthOrdinal.third => 'Третий',
    MonthOrdinal.fourth => 'Четвёртый',
    MonthOrdinal.last => 'Последний',
  };

  static String _weekdayGenitive(Weekday value) => switch (value) {
    Weekday.monday => 'понедельник',
    Weekday.tuesday => 'вторник',
    Weekday.wednesday => 'среду',
    Weekday.thursday => 'четверг',
    Weekday.friday => 'пятницу',
    Weekday.saturday => 'субботу',
    Weekday.sunday => 'воскресенье',
  };

  static const _months = <String>[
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

  static const _weekdayShort = <Weekday, String>{
    Weekday.monday: 'пн',
    Weekday.tuesday: 'вт',
    Weekday.wednesday: 'ср',
    Weekday.thursday: 'чт',
    Weekday.friday: 'пт',
    Weekday.saturday: 'сб',
    Weekday.sunday: 'вс',
  };
}
