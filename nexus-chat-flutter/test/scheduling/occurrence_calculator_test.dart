import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/scheduling/scheduling.dart';

void main() {
  const resolver = FixedOffsetScheduleTimeZoneResolver(<String, Duration>{
    'Europe/Moscow': Duration(hours: 3),
    'UTC': Duration.zero,
  });
  const calculator = ScheduleOccurrenceCalculator(timeZoneResolver: resolver);

  MessageSchedule schedule(
    RecurrenceRule? rule, {
    LocalScheduleDate start = const LocalScheduleDate(
      year: 2026,
      month: 1,
      day: 1,
      hour: 9,
      minute: 41,
    ),
    RecurrenceEndCondition end = const NeverEndCondition(),
    DaylightSavingPolicy daylight =
        DaylightSavingPolicy.shiftForwardToNextValidTime,
    AmbiguousTimePolicy ambiguous = AmbiguousTimePolicy.firstOccurrence,
    String zone = 'Europe/Moscow',
  }) => MessageSchedule(
    start: start,
    recurrence: rule,
    endCondition: end,
    timeZoneIdentifier: zone,
    daylightSavingPolicy: daylight,
    ambiguousTimePolicy: ambiguous,
  );

  test('one-time and daily previews use UTC instants and stable keys', () {
    final one = calculator.preview(
      scheduleId: 's',
      schedule: schedule(null),
      count: 3,
    );
    expect(one, hasLength(1));
    expect(one.single.instant, DateTime.utc(2026, 1, 1, 6, 41));
    expect(one.single.idempotencyKey, 's:1');

    final daily = calculator.preview(
      scheduleId: 'daily',
      schedule: schedule(const DailyRecurrence(interval: 2)),
      count: 3,
    );
    expect(daily.map((item) => item.localDate.day), <int>[1, 3, 5]);
  });

  test('weekdays and biweekly use calendar week anchors', () {
    final weekdays = calculator.preview(
      scheduleId: 'weekday',
      schedule: schedule(
        const WeeklyRecurrence(
          weekdays: <Weekday>{
            Weekday.monday,
            Weekday.tuesday,
            Weekday.wednesday,
            Weekday.thursday,
            Weekday.friday,
          },
        ),
        start: const LocalScheduleDate(
          year: 2026,
          month: 1,
          day: 2,
          hour: 8,
          minute: 0,
        ),
      ),
      count: 4,
    );
    expect(weekdays.map((item) => item.localDate.day), <int>[2, 5, 6, 7]);

    final biweekly = calculator.preview(
      scheduleId: 'biweekly',
      schedule: schedule(
        const WeeklyRecurrence(
          interval: 2,
          weekdays: <Weekday>{Weekday.monday},
        ),
        start: const LocalScheduleDate(
          year: 2026,
          month: 1,
          day: 5,
          hour: 8,
          minute: 0,
        ),
      ),
      count: 3,
    );
    expect(biweekly.map((item) => item.localDate.day), <int>[5, 19, 2]);
    expect(biweekly.last.localDate.month, 2);
  });

  test('twice monthly ordering and 31st policies are deterministic', () {
    final twice = calculator.preview(
      scheduleId: 'twice',
      schedule: schedule(const MonthlyOnDaysRecurrence(days: <int>[15, 1])),
      count: 4,
    );
    expect(
      twice.map((item) => '${item.localDate.month}-${item.localDate.day}'),
      <String>['1-1', '1-15', '2-1', '2-15'],
    );

    final useLast = calculator.preview(
      scheduleId: 'last',
      schedule: schedule(
        const MonthlyOnDaysRecurrence(
          days: <int>[31],
          shortMonthPolicy: ShortMonthPolicy.useLastDay,
        ),
        start: const LocalScheduleDate(
          year: 2026,
          month: 1,
          day: 31,
          hour: 10,
          minute: 0,
        ),
      ),
      count: 3,
    );
    expect(useLast.map((item) => item.localDate.day), <int>[31, 28, 31]);

    final skip = calculator.preview(
      scheduleId: 'skip',
      schedule: schedule(
        const MonthlyOnDaysRecurrence(
          days: <int>[31],
          shortMonthPolicy: ShortMonthPolicy.skipMonth,
        ),
        start: const LocalScheduleDate(
          year: 2026,
          month: 1,
          day: 31,
          hour: 10,
          minute: 0,
        ),
      ),
      count: 3,
    );
    expect(skip.map((item) => item.localDate.month), <int>[1, 3, 5]);
  });

  test('leap-year yearly February 29 can skip or use last day', () {
    final skipped = calculator.preview(
      scheduleId: 'leap-skip',
      schedule: schedule(
        const YearlyRecurrence(
          month: 2,
          day: 29,
          shortMonthPolicy: ShortMonthPolicy.skipMonth,
        ),
        start: const LocalScheduleDate(
          year: 2024,
          month: 2,
          day: 29,
          hour: 9,
          minute: 0,
        ),
      ),
      count: 2,
    );
    expect(skipped.map((item) => item.localDate.year), <int>[2024, 2028]);

    final shifted = calculator.preview(
      scheduleId: 'leap-last',
      schedule: schedule(
        const YearlyRecurrence(month: 2, day: 29),
        start: const LocalScheduleDate(
          year: 2024,
          month: 2,
          day: 29,
          hour: 9,
          minute: 0,
        ),
      ),
      count: 3,
    );
    expect(shifted.map((item) => item.localDate.day), <int>[29, 28, 28]);
  });

  test('ordinal and two ordinal weekdays custom rule work', () {
    final values = calculator.preview(
      scheduleId: 'ordinal',
      schedule: schedule(
        const CustomRecurrence(
          RecurrenceSpecification(
            frequency: RecurrenceFrequency.monthly,
            ordinalWeekdays: <OrdinalWeekday>[
              OrdinalWeekday(
                ordinal: MonthOrdinal.first,
                weekday: Weekday.monday,
              ),
              OrdinalWeekday(
                ordinal: MonthOrdinal.third,
                weekday: Weekday.monday,
              ),
            ],
          ),
        ),
      ),
      count: 4,
    );
    expect(values.map((item) => item.localDate.day), <int>[5, 19, 2, 16]);
  });

  test('custom yearly without month list stays on the starting month', () {
    final values = calculator.preview(
      scheduleId: 'custom-yearly',
      schedule: schedule(
        const CustomRecurrence(
          RecurrenceSpecification(
            frequency: RecurrenceFrequency.yearly,
            monthDays: <int>[10],
          ),
        ),
        start: const LocalScheduleDate(
          year: 2026,
          month: 4,
          day: 10,
          hour: 9,
          minute: 0,
        ),
      ),
      count: 3,
    );
    expect(
      values.map((item) => '${item.localDate.year}-${item.localDate.month}'),
      <String>['2026-4', '2027-4', '2028-4'],
    );
  });

  test('end date is inclusive and occurrence count includes prior sends', () {
    final byDate = calculator.preview(
      scheduleId: 'end-date',
      schedule: schedule(
        const DailyRecurrence(),
        end: const OnDateEndCondition(
          LocalScheduleDate(year: 2026, month: 1, day: 3, hour: 9, minute: 41),
        ),
      ),
      count: 10,
    );
    expect(byDate, hasLength(3));

    final byCount = calculator.preview(
      scheduleId: 'end-count',
      schedule: schedule(
        const DailyRecurrence(),
        end: const AfterOccurrencesEndCondition(4),
      ),
      count: 10,
      occurredCount: 2,
    );
    expect(byCount.map((item) => item.sequence), <int>[3, 4]);
  });

  test('DST gap shifts or skips according to explicit policy', () {
    final shifting = ScheduleOccurrenceCalculator(
      timeZoneResolver: _DstResolver(),
    );
    const start = LocalScheduleDate(
      year: 2026,
      month: 3,
      day: 29,
      hour: 2,
      minute: 30,
    );
    final shifted = shifting.preview(
      scheduleId: 'gap',
      schedule: schedule(null, start: start, zone: 'Europe/Test'),
      count: 1,
    );
    expect(shifted.single.shiftedForDaylightSaving, isTrue);
    expect(shifted.single.instant, DateTime.utc(2026, 3, 29, 1));

    final skipped = shifting.preview(
      scheduleId: 'gap-skip',
      schedule: schedule(
        null,
        start: start,
        zone: 'Europe/Test',
        daylight: DaylightSavingPolicy.skipInvalidOccurrence,
      ),
      count: 1,
    );
    expect(skipped, isEmpty);
  });

  test('DST duplicate selects one documented instant and never duplicates', () {
    final resolving = ScheduleOccurrenceCalculator(
      timeZoneResolver: _DstResolver(),
    );
    const start = LocalScheduleDate(
      year: 2026,
      month: 10,
      day: 25,
      hour: 2,
      minute: 30,
    );
    final first = resolving.preview(
      scheduleId: 'duplicate',
      schedule: schedule(null, start: start, zone: 'Europe/Test'),
      count: 2,
    );
    final second = resolving.preview(
      scheduleId: 'duplicate-second',
      schedule: schedule(
        null,
        start: start,
        zone: 'Europe/Test',
        ambiguous: AmbiguousTimePolicy.secondOccurrence,
      ),
      count: 2,
    );
    expect(first, hasLength(1));
    expect(first.single.instant, DateTime.utc(2026, 10, 25, 0, 30));
    expect(second.single.instant, DateTime.utc(2026, 10, 25, 1, 30));
    expect(first.single.usedAmbiguousTime, isTrue);
  });

  test('unknown IANA identifier cannot silently use device offset', () {
    expect(
      () => calculator.preview(
        scheduleId: 'bad-zone',
        schedule: schedule(null, zone: 'America/New_York'),
        count: 1,
      ),
      throwsUnsupportedError,
    );
  });
}

final class _DstResolver implements ScheduleTimeZoneResolver {
  @override
  LocalTimeResolution resolve(String ianaIdentifier, LocalScheduleDate local) {
    if (local.year == 2026 &&
        local.month == 3 &&
        local.day == 29 &&
        local.hour == 2) {
      return LocalTimeResolution.gap(
        shiftedForward: DateTime.utc(2026, 3, 29, 1),
      );
    }
    if (local.year == 2026 &&
        local.month == 10 &&
        local.day == 25 &&
        local.hour == 2) {
      return LocalTimeResolution.ambiguous(
        DateTime.utc(2026, 10, 25, 0, 30),
        DateTime.utc(2026, 10, 25, 1, 30),
      );
    }
    return LocalTimeResolution.exact(local.naiveUtc);
  }
}
