import 'package:flutter/foundation.dart';

enum ScheduledActionType { sendMessage, personalReminder }

enum ScheduledMessageStatus { active, paused, completed, cancelled, failed }

enum ScheduleOccurrenceState { pending, processing, sent, skipped, failed }

enum TimeZonePolicy { followCreatorTimeZone, fixedToOriginalTimeZone }

enum DaylightSavingPolicy { shiftForwardToNextValidTime, skipInvalidOccurrence }

enum AmbiguousTimePolicy { firstOccurrence, secondOccurrence }

enum Weekday {
  monday(DateTime.monday),
  tuesday(DateTime.tuesday),
  wednesday(DateTime.wednesday),
  thursday(DateTime.thursday),
  friday(DateTime.friday),
  saturday(DateTime.saturday),
  sunday(DateTime.sunday);

  const Weekday(this.dateTimeValue);

  final int dateTimeValue;

  static Weekday fromDateTime(int value) =>
      Weekday.values.firstWhere((item) => item.dateTimeValue == value);
}

enum MonthOrdinal { first, second, third, fourth, last }

enum ShortMonthPolicy { useLastDay, skipMonth }

enum RecurrenceFrequency { daily, weekly, monthly, yearly }

@immutable
final class ScheduleOccurrence {
  const ScheduleOccurrence({
    required this.scheduleId,
    required this.sequence,
    required this.scheduledAt,
    required this.idempotencyKey,
    required this.state,
    this.messageId,
    this.failureCode,
  });

  final String scheduleId;
  final int sequence;
  final DateTime scheduledAt;
  final String idempotencyKey;
  final ScheduleOccurrenceState state;
  final String? messageId;
  final String? failureCode;

  Map<String, Object?> toJson() => <String, Object?>{
    'schedule_id': scheduleId,
    'sequence': sequence,
    'scheduled_at': scheduledAt.toUtc().toIso8601String(),
    'idempotency_key': idempotencyKey,
    'state': state.name,
    if (messageId != null) 'message_id': messageId,
    if (failureCode != null) 'failure_code': failureCode,
  };

  factory ScheduleOccurrence.fromJson(Map<String, Object?> json) =>
      ScheduleOccurrence(
        scheduleId: _requiredString(json, 'schedule_id'),
        sequence: _requiredInt(json, 'sequence'),
        scheduledAt: DateTime.parse(
          _requiredString(json, 'scheduled_at'),
        ).toUtc(),
        idempotencyKey: _requiredString(json, 'idempotency_key'),
        state: ScheduleOccurrenceState.values.byName(
          _requiredString(json, 'state'),
        ),
        messageId: json['message_id'] as String?,
        failureCode: json['failure_code'] as String?,
      );

  @override
  bool operator ==(Object other) =>
      other is ScheduleOccurrence &&
      scheduleId == other.scheduleId &&
      sequence == other.sequence &&
      scheduledAt == other.scheduledAt &&
      idempotencyKey == other.idempotencyKey &&
      state == other.state &&
      messageId == other.messageId &&
      failureCode == other.failureCode;

  @override
  int get hashCode => Object.hash(
    scheduleId,
    sequence,
    scheduledAt,
    idempotencyKey,
    state,
    messageId,
    failureCode,
  );
}

@immutable
final class LocalScheduleDate implements Comparable<LocalScheduleDate> {
  const LocalScheduleDate({
    required this.year,
    required this.month,
    required this.day,
    required this.hour,
    required this.minute,
  });

  final int year;
  final int month;
  final int day;
  final int hour;
  final int minute;

  bool get isStructurallyValid {
    if (year < 1 ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      return false;
    }
    return day <= daysInMonth(year, month);
  }

  DateTime get naiveUtc => DateTime.utc(year, month, day, hour, minute);

  LocalScheduleDate copyWith({
    int? year,
    int? month,
    int? day,
    int? hour,
    int? minute,
  }) => LocalScheduleDate(
    year: year ?? this.year,
    month: month ?? this.month,
    day: day ?? this.day,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
  );

  LocalScheduleDate addCalendarDays(int count) {
    final value = naiveUtc.add(Duration(days: count));
    return LocalScheduleDate(
      year: value.year,
      month: value.month,
      day: value.day,
      hour: hour,
      minute: minute,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'year': year,
    'month': month,
    'day': day,
    'hour': hour,
    'minute': minute,
  };

  factory LocalScheduleDate.fromJson(Map<String, Object?> json) =>
      LocalScheduleDate(
        year: _requiredInt(json, 'year'),
        month: _requiredInt(json, 'month'),
        day: _requiredInt(json, 'day'),
        hour: _requiredInt(json, 'hour'),
        minute: _requiredInt(json, 'minute'),
      );

  @override
  int compareTo(LocalScheduleDate other) => naiveUtc.compareTo(other.naiveUtc);

  @override
  bool operator ==(Object other) =>
      other is LocalScheduleDate &&
      year == other.year &&
      month == other.month &&
      day == other.day &&
      hour == other.hour &&
      minute == other.minute;

  @override
  int get hashCode => Object.hash(year, month, day, hour, minute);

  static int daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;
}

@immutable
final class ScheduledTextEntity {
  const ScheduledTextEntity({
    required this.type,
    required this.offset,
    required this.length,
    this.data = const <String, String>{},
  });

  final String type;
  final int offset;
  final int length;
  final Map<String, String> data;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': type,
    'offset': offset,
    'length': length,
    'data': data,
  };

  factory ScheduledTextEntity.fromJson(Map<String, Object?> json) =>
      ScheduledTextEntity(
        type: _requiredString(json, 'type'),
        offset: _requiredInt(json, 'offset'),
        length: _requiredInt(json, 'length'),
        data: _stringMap(json['data']),
      );

  @override
  bool operator ==(Object other) =>
      other is ScheduledTextEntity &&
      type == other.type &&
      offset == other.offset &&
      length == other.length &&
      mapEquals(data, other.data);

  @override
  int get hashCode =>
      Object.hash(type, offset, length, Object.hashAll(data.entries));
}

@immutable
final class ScheduledAttachment {
  const ScheduledAttachment({
    required this.assetId,
    required this.kind,
    required this.revision,
    this.fileName,
    this.mimeType,
    this.size,
    this.contentHash,
    this.metadata = const <String, Object?>{},
  });

  /// Durable server asset identifier. Local/temp URLs are deliberately absent.
  final String assetId;
  final String kind;
  final int revision;
  final String? fileName;
  final String? mimeType;
  final int? size;
  final String? contentHash;
  final Map<String, Object?> metadata;

  bool get isDurable => assetId.trim().isNotEmpty && revision > 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'asset_id': assetId,
    'kind': kind,
    'revision': revision,
    if (fileName != null) 'file_name': fileName,
    if (mimeType != null) 'mime_type': mimeType,
    if (size != null) 'size': size,
    if (contentHash != null) 'content_hash': contentHash,
    'metadata': metadata,
  };

  factory ScheduledAttachment.fromJson(Map<String, Object?> json) =>
      ScheduledAttachment(
        assetId: _requiredString(json, 'asset_id'),
        kind: _requiredString(json, 'kind'),
        revision: _requiredInt(json, 'revision'),
        fileName: json['file_name'] as String?,
        mimeType: json['mime_type'] as String?,
        size: _optionalInt(json['size']),
        contentHash: json['content_hash'] as String?,
        metadata: _objectMap(json['metadata']),
      );

  @override
  bool operator ==(Object other) =>
      other is ScheduledAttachment &&
      assetId == other.assetId &&
      kind == other.kind &&
      revision == other.revision &&
      fileName == other.fileName &&
      mimeType == other.mimeType &&
      size == other.size &&
      contentHash == other.contentHash &&
      mapEquals(metadata, other.metadata);

  @override
  int get hashCode => Object.hash(
    assetId,
    kind,
    revision,
    fileName,
    mimeType,
    size,
    contentHash,
    Object.hashAll(metadata.entries),
  );
}

@immutable
final class ScheduledMessageReference {
  const ScheduledMessageReference({
    required this.chatId,
    required this.messageId,
    this.revision,
  });

  final String chatId;
  final String messageId;
  final int? revision;

  Map<String, Object?> toJson() => <String, Object?>{
    'chat_id': chatId,
    'message_id': messageId,
    if (revision != null) 'revision': revision,
  };

  factory ScheduledMessageReference.fromJson(Map<String, Object?> json) =>
      ScheduledMessageReference(
        chatId: _requiredString(json, 'chat_id'),
        messageId: _requiredString(json, 'message_id'),
        revision: _optionalInt(json['revision']),
      );

  @override
  bool operator ==(Object other) =>
      other is ScheduledMessageReference &&
      chatId == other.chatId &&
      messageId == other.messageId &&
      revision == other.revision;

  @override
  int get hashCode => Object.hash(chatId, messageId, revision);
}

@immutable
final class ScheduledMessageContent {
  const ScheduledMessageContent({
    this.text = '',
    this.entities = const <ScheduledTextEntity>[],
    this.attachments = const <ScheduledAttachment>[],
    this.replyReference,
    this.sendSilently = false,
    this.protectContent = false,
  });

  final String text;
  final List<ScheduledTextEntity> entities;
  final List<ScheduledAttachment> attachments;
  final ScheduledMessageReference? replyReference;
  final bool sendSilently;
  final bool protectContent;

  bool get isEmpty => text.trim().isEmpty && attachments.isEmpty;
  bool get allAttachmentsDurable => attachments.every((item) => item.isDurable);

  ScheduledMessageContent copyWith({
    String? text,
    List<ScheduledTextEntity>? entities,
    List<ScheduledAttachment>? attachments,
    ScheduledMessageReference? replyReference,
    bool clearReplyReference = false,
    bool? sendSilently,
    bool? protectContent,
  }) => ScheduledMessageContent(
    text: text ?? this.text,
    entities: List.unmodifiable(entities ?? this.entities),
    attachments: List.unmodifiable(attachments ?? this.attachments),
    replyReference: clearReplyReference
        ? null
        : replyReference ?? this.replyReference,
    sendSilently: sendSilently ?? this.sendSilently,
    protectContent: protectContent ?? this.protectContent,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'text': text,
    'entities': entities.map((item) => item.toJson()).toList(),
    'attachments': attachments.map((item) => item.toJson()).toList(),
    if (replyReference != null) 'reply_reference': replyReference!.toJson(),
    'send_silently': sendSilently,
    'protect_content': protectContent,
  };

  factory ScheduledMessageContent.fromJson(Map<String, Object?> json) =>
      ScheduledMessageContent(
        text: json['text'] as String? ?? '',
        entities: _mapList(
          json['entities'],
        ).map(ScheduledTextEntity.fromJson).toList(growable: false),
        attachments: _mapList(
          json['attachments'],
        ).map(ScheduledAttachment.fromJson).toList(growable: false),
        replyReference: _nullableMap(json['reply_reference']) == null
            ? null
            : ScheduledMessageReference.fromJson(
                _nullableMap(json['reply_reference'])!,
              ),
        sendSilently: json['send_silently'] as bool? ?? false,
        protectContent: json['protect_content'] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      other is ScheduledMessageContent &&
      text == other.text &&
      listEquals(entities, other.entities) &&
      listEquals(attachments, other.attachments) &&
      replyReference == other.replyReference &&
      sendSilently == other.sendSilently &&
      protectContent == other.protectContent;

  @override
  int get hashCode => Object.hash(
    text,
    Object.hashAll(entities),
    Object.hashAll(attachments),
    replyReference,
    sendSilently,
    protectContent,
  );
}

sealed class RecurrenceEndCondition {
  const RecurrenceEndCondition();

  Map<String, Object?> toJson();

  factory RecurrenceEndCondition.fromJson(Map<String, Object?> json) {
    return switch (_requiredString(json, 'type')) {
      'never' => const NeverEndCondition(),
      'on_date' => OnDateEndCondition(
        LocalScheduleDate.fromJson(_requiredMap(json, 'date')),
      ),
      'after_occurrences' => AfterOccurrencesEndCondition(
        _requiredInt(json, 'count'),
      ),
      final type => throw FormatException('Unknown recurrence end type: $type'),
    };
  }
}

final class NeverEndCondition extends RecurrenceEndCondition {
  const NeverEndCondition();

  @override
  Map<String, Object?> toJson() => const <String, Object?>{'type': 'never'};

  @override
  bool operator ==(Object other) => other is NeverEndCondition;

  @override
  int get hashCode => 0;
}

final class OnDateEndCondition extends RecurrenceEndCondition {
  const OnDateEndCondition(this.date);
  final LocalScheduleDate date;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'on_date',
    'date': date.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is OnDateEndCondition && date == other.date;

  @override
  int get hashCode => date.hashCode;
}

final class AfterOccurrencesEndCondition extends RecurrenceEndCondition {
  const AfterOccurrencesEndCondition(this.count);
  final int count;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'after_occurrences',
    'count': count,
  };

  @override
  bool operator ==(Object other) =>
      other is AfterOccurrencesEndCondition && count == other.count;

  @override
  int get hashCode => count;
}

@immutable
final class OrdinalWeekday {
  const OrdinalWeekday({required this.ordinal, required this.weekday});
  final MonthOrdinal ordinal;
  final Weekday weekday;

  Map<String, Object?> toJson() => <String, Object?>{
    'ordinal': ordinal.name,
    'weekday': weekday.name,
  };

  factory OrdinalWeekday.fromJson(Map<String, Object?> json) => OrdinalWeekday(
    ordinal: MonthOrdinal.values.byName(_requiredString(json, 'ordinal')),
    weekday: Weekday.values.byName(_requiredString(json, 'weekday')),
  );

  @override
  bool operator ==(Object other) =>
      other is OrdinalWeekday &&
      ordinal == other.ordinal &&
      weekday == other.weekday;

  @override
  int get hashCode => Object.hash(ordinal, weekday);
}

@immutable
final class RecurrenceSpecification {
  const RecurrenceSpecification({
    required this.frequency,
    this.interval = 1,
    this.weekdays = const <Weekday>{},
    this.monthDays = const <int>[],
    this.ordinalWeekdays = const <OrdinalWeekday>[],
    this.months = const <int>[],
    this.shortMonthPolicy = ShortMonthPolicy.useLastDay,
  });

  final RecurrenceFrequency frequency;
  final int interval;
  final Set<Weekday> weekdays;
  final List<int> monthDays;
  final List<OrdinalWeekday> ordinalWeekdays;
  final List<int> months;
  final ShortMonthPolicy shortMonthPolicy;

  Map<String, Object?> toJson() => <String, Object?>{
    'frequency': frequency.name,
    'interval': interval,
    'weekdays': weekdays.map((item) => item.name).toList()..sort(),
    'month_days': monthDays,
    'ordinal_weekdays': ordinalWeekdays.map((item) => item.toJson()).toList(),
    'months': months,
    'short_month_policy': shortMonthPolicy.name,
  };

  factory RecurrenceSpecification.fromJson(
    Map<String, Object?> json,
  ) => RecurrenceSpecification(
    frequency: RecurrenceFrequency.values.byName(
      _requiredString(json, 'frequency'),
    ),
    interval: _optionalInt(json['interval']) ?? 1,
    weekdays: _stringList(json['weekdays']).map(Weekday.values.byName).toSet(),
    monthDays: _intList(json['month_days']),
    ordinalWeekdays: _mapList(
      json['ordinal_weekdays'],
    ).map(OrdinalWeekday.fromJson).toList(growable: false),
    months: _intList(json['months']),
    shortMonthPolicy: ShortMonthPolicy.values.byName(
      json['short_month_policy'] as String? ?? ShortMonthPolicy.useLastDay.name,
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is RecurrenceSpecification &&
      frequency == other.frequency &&
      interval == other.interval &&
      setEquals(weekdays, other.weekdays) &&
      listEquals(monthDays, other.monthDays) &&
      listEquals(ordinalWeekdays, other.ordinalWeekdays) &&
      listEquals(months, other.months) &&
      shortMonthPolicy == other.shortMonthPolicy;

  @override
  int get hashCode => Object.hash(
    frequency,
    interval,
    Object.hashAll(weekdays),
    Object.hashAll(monthDays),
    Object.hashAll(ordinalWeekdays),
    Object.hashAll(months),
    shortMonthPolicy,
  );
}

sealed class RecurrenceRule {
  const RecurrenceRule();

  int get interval;
  Map<String, Object?> toJson();

  factory RecurrenceRule.fromJson(Map<String, Object?> json) {
    final interval = _optionalInt(json['interval']) ?? 1;
    return switch (_requiredString(json, 'type')) {
      'daily' => DailyRecurrence(interval: interval),
      'weekly' => WeeklyRecurrence(
        interval: interval,
        weekdays: _stringList(
          json['weekdays'],
        ).map(Weekday.values.byName).toSet(),
      ),
      'monthly_on_days' => MonthlyOnDaysRecurrence(
        interval: interval,
        days: _intList(json['days']),
        shortMonthPolicy: ShortMonthPolicy.values.byName(
          json['short_month_policy'] as String? ??
              ShortMonthPolicy.useLastDay.name,
        ),
      ),
      'monthly_ordinal' => MonthlyOrdinalRecurrence(
        interval: interval,
        ordinal: MonthOrdinal.values.byName(_requiredString(json, 'ordinal')),
        weekday: Weekday.values.byName(_requiredString(json, 'weekday')),
      ),
      'yearly' => YearlyRecurrence(
        interval: interval,
        month: _requiredInt(json, 'month'),
        day: _requiredInt(json, 'day'),
        shortMonthPolicy: ShortMonthPolicy.values.byName(
          json['short_month_policy'] as String? ??
              ShortMonthPolicy.useLastDay.name,
        ),
      ),
      'custom' => CustomRecurrence(
        RecurrenceSpecification.fromJson(_requiredMap(json, 'specification')),
      ),
      final type => throw FormatException('Unknown recurrence type: $type'),
    };
  }
}

final class DailyRecurrence extends RecurrenceRule {
  const DailyRecurrence({this.interval = 1});
  @override
  final int interval;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'daily',
    'interval': interval,
  };

  @override
  bool operator ==(Object other) =>
      other is DailyRecurrence && interval == other.interval;
  @override
  int get hashCode => interval;
}

final class WeeklyRecurrence extends RecurrenceRule {
  const WeeklyRecurrence({this.interval = 1, required this.weekdays});
  @override
  final int interval;
  final Set<Weekday> weekdays;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'weekly',
    'interval': interval,
    'weekdays': weekdays.map((item) => item.name).toList()..sort(),
  };

  @override
  bool operator ==(Object other) =>
      other is WeeklyRecurrence &&
      interval == other.interval &&
      setEquals(weekdays, other.weekdays);
  @override
  int get hashCode => Object.hash(interval, Object.hashAll(weekdays));
}

final class MonthlyOnDaysRecurrence extends RecurrenceRule {
  const MonthlyOnDaysRecurrence({
    this.interval = 1,
    required this.days,
    this.shortMonthPolicy = ShortMonthPolicy.useLastDay,
  });
  @override
  final int interval;
  final List<int> days;
  final ShortMonthPolicy shortMonthPolicy;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'monthly_on_days',
    'interval': interval,
    'days': days,
    'short_month_policy': shortMonthPolicy.name,
  };

  @override
  bool operator ==(Object other) =>
      other is MonthlyOnDaysRecurrence &&
      interval == other.interval &&
      listEquals(days, other.days) &&
      shortMonthPolicy == other.shortMonthPolicy;
  @override
  int get hashCode =>
      Object.hash(interval, Object.hashAll(days), shortMonthPolicy);
}

final class MonthlyOrdinalRecurrence extends RecurrenceRule {
  const MonthlyOrdinalRecurrence({
    this.interval = 1,
    required this.ordinal,
    required this.weekday,
  });
  @override
  final int interval;
  final MonthOrdinal ordinal;
  final Weekday weekday;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'monthly_ordinal',
    'interval': interval,
    'ordinal': ordinal.name,
    'weekday': weekday.name,
  };

  @override
  bool operator ==(Object other) =>
      other is MonthlyOrdinalRecurrence &&
      interval == other.interval &&
      ordinal == other.ordinal &&
      weekday == other.weekday;
  @override
  int get hashCode => Object.hash(interval, ordinal, weekday);
}

final class YearlyRecurrence extends RecurrenceRule {
  const YearlyRecurrence({
    this.interval = 1,
    required this.month,
    required this.day,
    this.shortMonthPolicy = ShortMonthPolicy.useLastDay,
  });
  @override
  final int interval;
  final int month;
  final int day;
  final ShortMonthPolicy shortMonthPolicy;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'yearly',
    'interval': interval,
    'month': month,
    'day': day,
    'short_month_policy': shortMonthPolicy.name,
  };

  @override
  bool operator ==(Object other) =>
      other is YearlyRecurrence &&
      interval == other.interval &&
      month == other.month &&
      day == other.day &&
      shortMonthPolicy == other.shortMonthPolicy;
  @override
  int get hashCode => Object.hash(interval, month, day, shortMonthPolicy);
}

final class CustomRecurrence extends RecurrenceRule {
  const CustomRecurrence(this.specification);
  final RecurrenceSpecification specification;
  @override
  int get interval => specification.interval;

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'custom',
    'interval': interval,
    'specification': specification.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is CustomRecurrence && specification == other.specification;
  @override
  int get hashCode => specification.hashCode;
}

@immutable
final class MessageSchedule {
  const MessageSchedule({
    required this.start,
    this.recurrence,
    this.endCondition = const NeverEndCondition(),
    required this.timeZoneIdentifier,
    this.timeZonePolicy = TimeZonePolicy.fixedToOriginalTimeZone,
    this.daylightSavingPolicy =
        DaylightSavingPolicy.shiftForwardToNextValidTime,
    this.ambiguousTimePolicy = AmbiguousTimePolicy.firstOccurrence,
  });

  final LocalScheduleDate start;
  final RecurrenceRule? recurrence;
  final RecurrenceEndCondition endCondition;
  final String timeZoneIdentifier;
  final TimeZonePolicy timeZonePolicy;
  final DaylightSavingPolicy daylightSavingPolicy;
  final AmbiguousTimePolicy ambiguousTimePolicy;

  MessageSchedule copyWith({
    LocalScheduleDate? start,
    RecurrenceRule? recurrence,
    bool clearRecurrence = false,
    RecurrenceEndCondition? endCondition,
    String? timeZoneIdentifier,
    TimeZonePolicy? timeZonePolicy,
    DaylightSavingPolicy? daylightSavingPolicy,
    AmbiguousTimePolicy? ambiguousTimePolicy,
  }) => MessageSchedule(
    start: start ?? this.start,
    recurrence: clearRecurrence ? null : recurrence ?? this.recurrence,
    endCondition: endCondition ?? this.endCondition,
    timeZoneIdentifier: timeZoneIdentifier ?? this.timeZoneIdentifier,
    timeZonePolicy: timeZonePolicy ?? this.timeZonePolicy,
    daylightSavingPolicy: daylightSavingPolicy ?? this.daylightSavingPolicy,
    ambiguousTimePolicy: ambiguousTimePolicy ?? this.ambiguousTimePolicy,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'start': start.toJson(),
    if (recurrence != null) 'recurrence': recurrence!.toJson(),
    'end_condition': endCondition.toJson(),
    'time_zone_identifier': timeZoneIdentifier,
    'time_zone_policy': timeZonePolicy.name,
    'daylight_saving_policy': daylightSavingPolicy.name,
    'ambiguous_time_policy': ambiguousTimePolicy.name,
  };

  factory MessageSchedule.fromJson(Map<String, Object?> json) {
    final recurrence = _nullableMap(json['recurrence']);
    return MessageSchedule(
      start: LocalScheduleDate.fromJson(_requiredMap(json, 'start')),
      recurrence: recurrence == null
          ? null
          : RecurrenceRule.fromJson(recurrence),
      endCondition: RecurrenceEndCondition.fromJson(
        _requiredMap(json, 'end_condition'),
      ),
      timeZoneIdentifier: _requiredString(json, 'time_zone_identifier'),
      timeZonePolicy: TimeZonePolicy.values.byName(
        json['time_zone_policy'] as String? ??
            TimeZonePolicy.fixedToOriginalTimeZone.name,
      ),
      daylightSavingPolicy: DaylightSavingPolicy.values.byName(
        json['daylight_saving_policy'] as String? ??
            DaylightSavingPolicy.shiftForwardToNextValidTime.name,
      ),
      ambiguousTimePolicy: AmbiguousTimePolicy.values.byName(
        json['ambiguous_time_policy'] as String? ??
            AmbiguousTimePolicy.firstOccurrence.name,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MessageSchedule &&
      start == other.start &&
      recurrence == other.recurrence &&
      endCondition == other.endCondition &&
      timeZoneIdentifier == other.timeZoneIdentifier &&
      timeZonePolicy == other.timeZonePolicy &&
      daylightSavingPolicy == other.daylightSavingPolicy &&
      ambiguousTimePolicy == other.ambiguousTimePolicy;
  @override
  int get hashCode => Object.hash(
    start,
    recurrence,
    endCondition,
    timeZoneIdentifier,
    timeZonePolicy,
    daylightSavingPolicy,
    ambiguousTimePolicy,
  );
}

@immutable
final class ScheduledMessage {
  const ScheduledMessage({
    required this.id,
    required this.ownerId,
    required this.chatId,
    required this.actionType,
    required this.content,
    required this.schedule,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.nextOccurrenceAt,
    this.lastOccurrenceAt,
    this.occurrenceCount = 0,
    this.failureCount = 0,
    this.version = 1,
    this.isOptimistic = false,
  });

  final String id;
  final String ownerId;
  final String? chatId;
  final ScheduledActionType actionType;
  final ScheduledMessageContent content;
  final MessageSchedule schedule;
  final ScheduledMessageStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? nextOccurrenceAt;
  final DateTime? lastOccurrenceAt;
  final int occurrenceCount;
  final int failureCount;
  final int version;
  final bool isOptimistic;

  ScheduledMessage copyWith({
    String? id,
    ScheduledMessageContent? content,
    MessageSchedule? schedule,
    ScheduledMessageStatus? status,
    DateTime? updatedAt,
    DateTime? nextOccurrenceAt,
    bool clearNextOccurrence = false,
    DateTime? lastOccurrenceAt,
    bool clearLastOccurrence = false,
    int? occurrenceCount,
    int? failureCount,
    int? version,
    bool? isOptimistic,
  }) => ScheduledMessage(
    id: id ?? this.id,
    ownerId: ownerId,
    chatId: chatId,
    actionType: actionType,
    content: content ?? this.content,
    schedule: schedule ?? this.schedule,
    status: status ?? this.status,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    nextOccurrenceAt: clearNextOccurrence
        ? null
        : nextOccurrenceAt ?? this.nextOccurrenceAt,
    lastOccurrenceAt: clearLastOccurrence
        ? null
        : lastOccurrenceAt ?? this.lastOccurrenceAt,
    occurrenceCount: occurrenceCount ?? this.occurrenceCount,
    failureCount: failureCount ?? this.failureCount,
    version: version ?? this.version,
    isOptimistic: isOptimistic ?? this.isOptimistic,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'owner_id': ownerId,
    if (chatId != null) 'chat_id': chatId,
    'action_type': actionType.name,
    'content': content.toJson(),
    'schedule': schedule.toJson(),
    'status': status.name,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    if (nextOccurrenceAt != null)
      'next_occurrence_at': nextOccurrenceAt!.toUtc().toIso8601String(),
    if (lastOccurrenceAt != null)
      'last_occurrence_at': lastOccurrenceAt!.toUtc().toIso8601String(),
    'occurrence_count': occurrenceCount,
    'failure_count': failureCount,
    'version': version,
  };

  factory ScheduledMessage.fromJson(Map<String, Object?> json) =>
      ScheduledMessage(
        id: _requiredString(json, 'id'),
        ownerId: _requiredString(json, 'owner_id'),
        chatId: json['chat_id'] as String?,
        actionType: ScheduledActionType.values.byName(
          _requiredString(json, 'action_type'),
        ),
        content: ScheduledMessageContent.fromJson(
          _requiredMap(json, 'content'),
        ),
        schedule: MessageSchedule.fromJson(_requiredMap(json, 'schedule')),
        status: ScheduledMessageStatus.values.byName(
          _requiredString(json, 'status'),
        ),
        createdAt: DateTime.parse(_requiredString(json, 'created_at')).toUtc(),
        updatedAt: DateTime.parse(_requiredString(json, 'updated_at')).toUtc(),
        nextOccurrenceAt: _optionalDate(json['next_occurrence_at']),
        lastOccurrenceAt: _optionalDate(json['last_occurrence_at']),
        occurrenceCount: _optionalInt(json['occurrence_count']) ?? 0,
        failureCount: _optionalInt(json['failure_count']) ?? 0,
        version: _optionalInt(json['version']) ?? 1,
      );

  @override
  bool operator ==(Object other) =>
      other is ScheduledMessage &&
      id == other.id &&
      ownerId == other.ownerId &&
      chatId == other.chatId &&
      actionType == other.actionType &&
      content == other.content &&
      schedule == other.schedule &&
      status == other.status &&
      createdAt == other.createdAt &&
      updatedAt == other.updatedAt &&
      nextOccurrenceAt == other.nextOccurrenceAt &&
      lastOccurrenceAt == other.lastOccurrenceAt &&
      occurrenceCount == other.occurrenceCount &&
      failureCount == other.failureCount &&
      version == other.version &&
      isOptimistic == other.isOptimistic;
  @override
  int get hashCode => Object.hash(
    id,
    ownerId,
    chatId,
    actionType,
    content,
    schedule,
    status,
    createdAt,
    updatedAt,
    nextOccurrenceAt,
    lastOccurrenceAt,
    occurrenceCount,
    failureCount,
    version,
    isOptimistic,
  );
}

int _requiredInt(Map<String, Object?> json, String key) =>
    _optionalInt(json[key]) ?? (throw FormatException('Missing integer: $key'));
int? _optionalInt(Object? value) =>
    value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
String _requiredString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('Missing string: $key');
}

Map<String, Object?> _requiredMap(Map<String, Object?> json, String key) =>
    _nullableMap(json[key]) ?? (throw FormatException('Missing object: $key'));
Map<String, Object?>? _nullableMap(Object? value) => value is Map
    ? <String, Object?>{
        for (final entry in value.entries) entry.key.toString(): entry.value,
      }
    : null;
List<Map<String, Object?>> _mapList(Object? value) => value is List
    ? value
          .map(_nullableMap)
          .whereType<Map<String, Object?>>()
          .toList(growable: false)
    : const <Map<String, Object?>>[];
List<String> _stringList(Object? value) => value is List
    ? value.whereType<String>().toList(growable: false)
    : const <String>[];
List<int> _intList(Object? value) => value is List
    ? value.map(_optionalInt).whereType<int>().toList(growable: false)
    : const <int>[];
Map<String, String> _stringMap(Object? value) => value is Map
    ? <String, String>{
        for (final entry in value.entries)
          entry.key.toString(): entry.value.toString(),
      }
    : const <String, String>{};
Map<String, Object?> _objectMap(Object? value) =>
    _nullableMap(value) ?? const <String, Object?>{};
DateTime? _optionalDate(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;
