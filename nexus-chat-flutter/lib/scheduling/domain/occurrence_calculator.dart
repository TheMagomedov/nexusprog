import 'scheduled_message_models.dart';

enum LocalTimeResolutionKind { exact, gap, ambiguous }

/// Result of resolving a wall-clock value in an IANA time zone.
///
/// Ambiguous instants must be ordered chronologically. A gap may carry the
/// first valid instant after the gap. The scheduler always emits at most one
/// instant for a wall-clock candidate.
final class LocalTimeResolution {
  const LocalTimeResolution.exact(DateTime instant)
    : kind = LocalTimeResolutionKind.exact,
      instants = const <DateTime>[],
      shiftedForwardInstant = instant;

  const LocalTimeResolution.gap({DateTime? shiftedForward})
    : kind = LocalTimeResolutionKind.gap,
      instants = const <DateTime>[],
      shiftedForwardInstant = shiftedForward;

  LocalTimeResolution.ambiguous(DateTime first, DateTime second)
    : kind = LocalTimeResolutionKind.ambiguous,
      instants = <DateTime>[first.toUtc(), second.toUtc()]..sort(),
      shiftedForwardInstant = null;

  final LocalTimeResolutionKind kind;
  final List<DateTime> instants;
  final DateTime? shiftedForwardInstant;

  DateTime? get exactInstant => kind == LocalTimeResolutionKind.exact
      ? shiftedForwardInstant?.toUtc()
      : null;
}

abstract interface class ScheduleTimeZoneResolver {
  LocalTimeResolution resolve(String ianaIdentifier, LocalScheduleDate local);
}

/// Deterministic resolver useful for UTC and non-DST zones. Production clients
/// should inject a resolver backed by the platform tz database, or request
/// occurrence previews from the backend.
final class FixedOffsetScheduleTimeZoneResolver
    implements ScheduleTimeZoneResolver {
  const FixedOffsetScheduleTimeZoneResolver(this.offsets);

  const FixedOffsetScheduleTimeZoneResolver.utc()
    : offsets = const <String, Duration>{
        'UTC': Duration.zero,
        'Etc/UTC': Duration.zero,
      };

  final Map<String, Duration> offsets;

  @override
  LocalTimeResolution resolve(String ianaIdentifier, LocalScheduleDate local) {
    final offset = offsets[ianaIdentifier];
    if (offset == null) {
      throw UnsupportedError(
        'No timezone data for $ianaIdentifier. Use the backend preview or '
        'inject an IANA-aware ScheduleTimeZoneResolver.',
      );
    }
    return LocalTimeResolution.exact(local.naiveUtc.subtract(offset));
  }
}

final class CalculatedScheduleOccurrence {
  const CalculatedScheduleOccurrence({
    required this.sequence,
    required this.localDate,
    required this.instant,
    required this.idempotencyKey,
    this.shiftedForDaylightSaving = false,
    this.usedAmbiguousTime = false,
  });

  final int sequence;
  final LocalScheduleDate localDate;
  final DateTime instant;
  final String idempotencyKey;
  final bool shiftedForDaylightSaving;
  final bool usedAmbiguousTime;
}

enum ScheduleValidationCode {
  invalidStart,
  invalidTimeZone,
  invalidInterval,
  missingWeekday,
  invalidMonthDay,
  invalidMonth,
  invalidEndCondition,
  emptyContent,
  nonDurableAttachment,
}

final class ScheduleValidationIssue {
  const ScheduleValidationIssue(this.code, this.message);
  final ScheduleValidationCode code;
  final String message;
}

final class ScheduleValidationResult {
  const ScheduleValidationResult(this.issues);
  final List<ScheduleValidationIssue> issues;
  bool get isValid => issues.isEmpty;
}

abstract final class ScheduledMessageValidator {
  static ScheduleValidationResult validate({
    required ScheduledMessageContent content,
    required MessageSchedule schedule,
  }) {
    final issues = <ScheduleValidationIssue>[];
    if (content.isEmpty) {
      issues.add(
        const ScheduleValidationIssue(
          ScheduleValidationCode.emptyContent,
          'Сообщение или напоминание не может быть пустым',
        ),
      );
    }
    if (!content.allAttachmentsDurable) {
      issues.add(
        const ScheduleValidationIssue(
          ScheduleValidationCode.nonDurableAttachment,
          'Вложения должны быть загружены в долговременное хранилище',
        ),
      );
    }
    if (!schedule.start.isStructurallyValid) {
      issues.add(
        const ScheduleValidationIssue(
          ScheduleValidationCode.invalidStart,
          'Некорректная дата начала',
        ),
      );
    }
    if (!_looksLikeIanaIdentifier(schedule.timeZoneIdentifier)) {
      issues.add(
        const ScheduleValidationIssue(
          ScheduleValidationCode.invalidTimeZone,
          'Нужен IANA-идентификатор часового пояса',
        ),
      );
    }
    final rule = schedule.recurrence;
    if (rule != null) {
      _validateRule(rule, issues);
    }
    final end = schedule.endCondition;
    if (end case AfterOccurrencesEndCondition(:final count) when count < 1) {
      issues.add(
        const ScheduleValidationIssue(
          ScheduleValidationCode.invalidEndCondition,
          'Количество запусков должно быть больше нуля',
        ),
      );
    } else if (end case OnDateEndCondition(
      :final date,
    ) when !date.isStructurallyValid || date.compareTo(schedule.start) < 0) {
      issues.add(
        const ScheduleValidationIssue(
          ScheduleValidationCode.invalidEndCondition,
          'Дата завершения не может быть раньше начала',
        ),
      );
    }
    return ScheduleValidationResult(List.unmodifiable(issues));
  }

  static bool _looksLikeIanaIdentifier(String value) {
    if (value == 'UTC' || value == 'Etc/UTC') return true;
    final parts = value.split('/');
    return parts.length >= 2 && parts.every((part) => part.trim().isNotEmpty);
  }

  static void _validateRule(
    RecurrenceRule rule,
    List<ScheduleValidationIssue> issues,
  ) {
    if (rule.interval < 1) {
      issues.add(
        const ScheduleValidationIssue(
          ScheduleValidationCode.invalidInterval,
          'Интервал повтора должен быть больше нуля',
        ),
      );
    }
    switch (rule) {
      case WeeklyRecurrence(:final weekdays) when weekdays.isEmpty:
        issues.add(
          const ScheduleValidationIssue(
            ScheduleValidationCode.missingWeekday,
            'Выберите хотя бы один день недели',
          ),
        );
      case MonthlyOnDaysRecurrence(:final days)
          when days.isEmpty || days.any((day) => day < 1 || day > 31):
        issues.add(
          const ScheduleValidationIssue(
            ScheduleValidationCode.invalidMonthDay,
            'Дни месяца должны быть от 1 до 31',
          ),
        );
      case YearlyRecurrence(:final month, :final day)
          when month < 1 || month > 12 || day < 1 || day > 31:
        issues.add(
          const ScheduleValidationIssue(
            ScheduleValidationCode.invalidMonth,
            'Некорректная ежегодная дата',
          ),
        );
      case CustomRecurrence(:final specification):
        if (specification.interval < 1) {
          issues.add(
            const ScheduleValidationIssue(
              ScheduleValidationCode.invalidInterval,
              'Интервал повтора должен быть больше нуля',
            ),
          );
        }
        if (specification.frequency == RecurrenceFrequency.weekly &&
            specification.weekdays.isEmpty) {
          issues.add(
            const ScheduleValidationIssue(
              ScheduleValidationCode.missingWeekday,
              'Выберите дни недели',
            ),
          );
        }
        if (specification.monthDays.any((day) => day < 1 || day > 31)) {
          issues.add(
            const ScheduleValidationIssue(
              ScheduleValidationCode.invalidMonthDay,
              'Дни месяца должны быть от 1 до 31',
            ),
          );
        }
        if (specification.months.any((month) => month < 1 || month > 12)) {
          issues.add(
            const ScheduleValidationIssue(
              ScheduleValidationCode.invalidMonth,
              'Месяц должен быть от 1 до 12',
            ),
          );
        }
      default:
        break;
    }
  }
}

/// Pure candidate generator plus an injected timezone resolver.
///
/// The backend remains authoritative for execution and sequence allocation.
/// This calculator is intended for validation and UI previews. It deliberately
/// does not read the device timezone implicitly.
final class ScheduleOccurrenceCalculator {
  const ScheduleOccurrenceCalculator({
    required this.timeZoneResolver,
    this.maximumScanDays = 366 * 200,
  });

  final ScheduleTimeZoneResolver timeZoneResolver;
  final int maximumScanDays;

  List<CalculatedScheduleOccurrence> preview({
    required String scheduleId,
    required MessageSchedule schedule,
    required int count,
    DateTime? notBefore,
    int occurredCount = 0,
  }) {
    if (count <= 0) return const <CalculatedScheduleOccurrence>[];
    if (!schedule.start.isStructurallyValid) {
      throw ArgumentError.value(schedule.start, 'schedule.start');
    }
    final end = schedule.endCondition;
    final maximumTotal = switch (end) {
      AfterOccurrencesEndCondition(:final count) => count,
      _ => null,
    };
    if (maximumTotal != null && occurredCount >= maximumTotal) {
      return const <CalculatedScheduleOccurrence>[];
    }

    final threshold = notBefore?.toUtc();
    final results = <CalculatedScheduleOccurrence>[];
    final seenInstants = <int>{};
    var acceptedSequence = occurredCount;
    var candidate = schedule.start;
    var scanned = 0;

    while (scanned <= maximumScanDays && results.length < count) {
      if (_pastLocalEnd(candidate, end)) break;
      if (_matches(schedule, candidate)) {
        final resolved = _resolve(schedule, candidate);
        if (resolved != null &&
            (threshold == null || !resolved.instant.isBefore(threshold)) &&
            seenInstants.add(resolved.instant.microsecondsSinceEpoch)) {
          if (maximumTotal != null && acceptedSequence >= maximumTotal) break;
          acceptedSequence += 1;
          results.add(
            CalculatedScheduleOccurrence(
              sequence: acceptedSequence,
              localDate: candidate,
              instant: resolved.instant,
              idempotencyKey: '$scheduleId:$acceptedSequence',
              shiftedForDaylightSaving: resolved.shifted,
              usedAmbiguousTime: resolved.ambiguous,
            ),
          );
        }
        if (schedule.recurrence == null) break;
      }
      candidate = candidate.addCalendarDays(1);
      scanned += 1;
    }
    if (results.length < count &&
        schedule.recurrence != null &&
        !_pastLocalEnd(candidate, end) &&
        scanned > maximumScanDays) {
      throw StateError('Occurrence preview exceeded the scan safety budget');
    }
    return List.unmodifiable(results);
  }

  _ResolvedOccurrence? _resolve(
    MessageSchedule schedule,
    LocalScheduleDate candidate,
  ) {
    final resolution = timeZoneResolver.resolve(
      schedule.timeZoneIdentifier,
      candidate,
    );
    switch (resolution.kind) {
      case LocalTimeResolutionKind.exact:
        final instant = resolution.exactInstant;
        return instant == null
            ? null
            : _ResolvedOccurrence(
                instant: instant,
                shifted: false,
                ambiguous: false,
              );
      case LocalTimeResolutionKind.gap:
        if (schedule.daylightSavingPolicy ==
            DaylightSavingPolicy.skipInvalidOccurrence) {
          return null;
        }
        final shifted = resolution.shiftedForwardInstant?.toUtc();
        return shifted == null
            ? null
            : _ResolvedOccurrence(
                instant: shifted,
                shifted: true,
                ambiguous: false,
              );
      case LocalTimeResolutionKind.ambiguous:
        if (resolution.instants.isEmpty) return null;
        final index =
            schedule.ambiguousTimePolicy ==
                    AmbiguousTimePolicy.secondOccurrence &&
                resolution.instants.length > 1
            ? 1
            : 0;
        return _ResolvedOccurrence(
          instant: resolution.instants[index].toUtc(),
          shifted: false,
          ambiguous: true,
        );
    }
  }

  bool _pastLocalEnd(
    LocalScheduleDate candidate,
    RecurrenceEndCondition condition,
  ) => switch (condition) {
    OnDateEndCondition(:final date) => candidate.compareTo(date) > 0,
    _ => false,
  };

  bool _matches(MessageSchedule schedule, LocalScheduleDate candidate) {
    if (candidate.compareTo(schedule.start) < 0) return false;
    final rule = schedule.recurrence;
    if (rule == null) return candidate == schedule.start;
    final dayDelta = candidate.naiveUtc
        .difference(schedule.start.naiveUtc)
        .inDays;
    final monthDelta = _monthIndex(candidate) - _monthIndex(schedule.start);
    final yearDelta = candidate.year - schedule.start.year;
    return switch (rule) {
      DailyRecurrence(:final interval) => dayDelta % interval == 0,
      WeeklyRecurrence(:final interval, :final weekdays) =>
        _weekIndex(schedule.start, candidate) % interval == 0 &&
            weekdays.contains(Weekday.fromDateTime(candidate.naiveUtc.weekday)),
      MonthlyOnDaysRecurrence(
        :final interval,
        :final days,
        :final shortMonthPolicy,
      ) =>
        monthDelta >= 0 &&
            monthDelta % interval == 0 &&
            _effectiveMonthDays(
              candidate.year,
              candidate.month,
              days,
              shortMonthPolicy,
            ).contains(candidate.day),
      MonthlyOrdinalRecurrence(
        :final interval,
        :final ordinal,
        :final weekday,
      ) =>
        monthDelta >= 0 &&
            monthDelta % interval == 0 &&
            _ordinalDay(candidate.year, candidate.month, ordinal, weekday) ==
                candidate.day,
      YearlyRecurrence(
        :final interval,
        :final month,
        :final day,
        :final shortMonthPolicy,
      ) =>
        yearDelta >= 0 &&
            yearDelta % interval == 0 &&
            candidate.month == month &&
            _effectiveMonthDays(candidate.year, month, <int>[
              day,
            ], shortMonthPolicy).contains(candidate.day),
      CustomRecurrence(:final specification) => _matchesCustom(
        schedule.start,
        candidate,
        specification,
        dayDelta,
        monthDelta,
        yearDelta,
      ),
    };
  }

  bool _matchesCustom(
    LocalScheduleDate start,
    LocalScheduleDate candidate,
    RecurrenceSpecification specification,
    int dayDelta,
    int monthDelta,
    int yearDelta,
  ) {
    final weekday = Weekday.fromDateTime(candidate.naiveUtc.weekday);
    final monthAllowed = specification.months.isEmpty
        ? specification.frequency != RecurrenceFrequency.yearly ||
              candidate.month == start.month
        : specification.months.contains(candidate.month);
    if (!monthAllowed) return false;
    switch (specification.frequency) {
      case RecurrenceFrequency.daily:
        return dayDelta % specification.interval == 0 &&
            (specification.weekdays.isEmpty ||
                specification.weekdays.contains(weekday));
      case RecurrenceFrequency.weekly:
        return _weekIndex(start, candidate) % specification.interval == 0 &&
            specification.weekdays.contains(weekday);
      case RecurrenceFrequency.monthly:
        if (monthDelta < 0 || monthDelta % specification.interval != 0) {
          return false;
        }
        final effectiveDays = _effectiveMonthDays(
          candidate.year,
          candidate.month,
          specification.monthDays,
          specification.shortMonthPolicy,
        );
        final direct = effectiveDays.contains(candidate.day);
        final ordinal = specification.ordinalWeekdays.any(
          (rule) =>
              _ordinalDay(
                candidate.year,
                candidate.month,
                rule.ordinal,
                rule.weekday,
              ) ==
              candidate.day,
        );
        return direct || ordinal;
      case RecurrenceFrequency.yearly:
        if (yearDelta < 0 || yearDelta % specification.interval != 0) {
          return false;
        }
        final days = specification.monthDays.isEmpty
            ? <int>[start.day]
            : specification.monthDays;
        return _effectiveMonthDays(
          candidate.year,
          candidate.month,
          days,
          specification.shortMonthPolicy,
        ).contains(candidate.day);
    }
  }

  static int _monthIndex(LocalScheduleDate value) =>
      value.year * 12 + value.month - 1;

  static int _weekIndex(LocalScheduleDate start, LocalScheduleDate candidate) {
    final startDate = DateTime.utc(start.year, start.month, start.day);
    final startMonday = startDate.subtract(
      Duration(days: startDate.weekday - 1),
    );
    final candidateDate = DateTime.utc(
      candidate.year,
      candidate.month,
      candidate.day,
    );
    return candidateDate.difference(startMonday).inDays ~/ 7;
  }

  static Set<int> _effectiveMonthDays(
    int year,
    int month,
    Iterable<int> desired,
    ShortMonthPolicy policy,
  ) {
    final maximum = LocalScheduleDate.daysInMonth(year, month);
    final result = <int>{};
    for (final day in desired) {
      if (day >= 1 && day <= maximum) {
        result.add(day);
      } else if (day > maximum && policy == ShortMonthPolicy.useLastDay) {
        result.add(maximum);
      }
    }
    return result;
  }

  static int _ordinalDay(
    int year,
    int month,
    MonthOrdinal ordinal,
    Weekday weekday,
  ) {
    final maximum = LocalScheduleDate.daysInMonth(year, month);
    if (ordinal == MonthOrdinal.last) {
      final lastWeekday = DateTime.utc(year, month, maximum).weekday;
      final backwards = (lastWeekday - weekday.dateTimeValue) % 7;
      return maximum - backwards;
    }
    final firstWeekday = DateTime.utc(year, month).weekday;
    final first = 1 + (weekday.dateTimeValue - firstWeekday) % 7;
    return first + ordinal.index * 7;
  }
}

final class _ResolvedOccurrence {
  const _ResolvedOccurrence({
    required this.instant,
    required this.shifted,
    required this.ambiguous,
  });
  final DateTime instant;
  final bool shifted;
  final bool ambiguous;
}
