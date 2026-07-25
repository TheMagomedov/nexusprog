import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/scheduling/scheduling.dart';

void main() {
  const start = LocalScheduleDate(
    year: 2028,
    month: 2,
    day: 29,
    hour: 9,
    minute: 41,
  );

  test('scheduled message JSON round trip preserves durable content', () {
    final value = ScheduledMessage(
      id: 'schedule-1',
      ownerId: 'owner-1',
      chatId: 'chat-1',
      actionType: ScheduledActionType.sendMessage,
      content: const ScheduledMessageContent(
        text: 'Проверка',
        entities: <ScheduledTextEntity>[
          ScheduledTextEntity(type: 'bold', offset: 0, length: 8),
        ],
        attachments: <ScheduledAttachment>[
          ScheduledAttachment(
            assetId: 'asset-1',
            kind: 'photo',
            revision: 2,
            contentHash: 'sha256',
          ),
        ],
        replyReference: ScheduledMessageReference(
          chatId: 'chat-1',
          messageId: 'message-1',
          revision: 3,
        ),
        sendSilently: true,
        protectContent: true,
      ),
      schedule: const MessageSchedule(
        start: start,
        recurrence: YearlyRecurrence(
          month: 2,
          day: 29,
          shortMonthPolicy: ShortMonthPolicy.skipMonth,
        ),
        endCondition: AfterOccurrencesEndCondition(4),
        timeZoneIdentifier: 'Europe/Moscow',
        ambiguousTimePolicy: AmbiguousTimePolicy.secondOccurrence,
      ),
      status: ScheduledMessageStatus.active,
      createdAt: DateTime.utc(2027),
      updatedAt: DateTime.utc(2027, 2),
      nextOccurrenceAt: DateTime.utc(2028, 2, 29, 6, 41),
      occurrenceCount: 1,
      failureCount: 2,
      version: 7,
    );

    final decoded = jsonDecode(jsonEncode(value.toJson())) as Map;
    final restored = ScheduledMessage.fromJson(
      decoded.map((key, value) => MapEntry(key.toString(), value)),
    );
    expect(restored, value);
    expect(restored.content.allAttachmentsDurable, isTrue);
  });

  test('all recurrence variants have lossless tagged JSON', () {
    final rules = <RecurrenceRule>[
      const DailyRecurrence(interval: 2),
      const WeeklyRecurrence(
        interval: 2,
        weekdays: <Weekday>{Weekday.monday, Weekday.thursday},
      ),
      const MonthlyOnDaysRecurrence(
        days: <int>[1, 15, 31],
        shortMonthPolicy: ShortMonthPolicy.skipMonth,
      ),
      const MonthlyOrdinalRecurrence(
        ordinal: MonthOrdinal.third,
        weekday: Weekday.monday,
      ),
      const YearlyRecurrence(month: 2, day: 29),
      const CustomRecurrence(
        RecurrenceSpecification(
          frequency: RecurrenceFrequency.monthly,
          interval: 2,
          monthDays: <int>[5, 20],
          ordinalWeekdays: <OrdinalWeekday>[
            OrdinalWeekday(
              ordinal: MonthOrdinal.first,
              weekday: Weekday.friday,
            ),
          ],
          months: <int>[1, 3],
        ),
      ),
    ];
    for (final rule in rules) {
      expect(RecurrenceRule.fromJson(rule.toJson()), rule);
    }
  });

  test('occurrence transport model keeps exactly-once sequence and key', () {
    final value = ScheduleOccurrence(
      scheduleId: 'schedule-1',
      sequence: 42,
      scheduledAt: DateTime.utc(2028, 2, 29, 6, 41),
      idempotencyKey: 'schedule-1:42',
      state: ScheduleOccurrenceState.sent,
      messageId: 'message-42',
    );
    expect(ScheduleOccurrence.fromJson(value.toJson()), value);
  });

  test('validator rejects empty content, local assets and invalid rules', () {
    const schedule = MessageSchedule(
      start: start,
      recurrence: WeeklyRecurrence(interval: 0, weekdays: <Weekday>{}),
      endCondition: AfterOccurrencesEndCondition(0),
      timeZoneIdentifier: 'MSK',
    );
    const content = ScheduledMessageContent(
      attachments: <ScheduledAttachment>[
        ScheduledAttachment(assetId: '', kind: 'file', revision: 0),
      ],
    );
    final codes = ScheduledMessageValidator.validate(
      content: content,
      schedule: schedule,
    ).issues.map((item) => item.code);
    expect(codes, contains(ScheduleValidationCode.nonDurableAttachment));
    expect(codes, contains(ScheduleValidationCode.invalidTimeZone));
    expect(codes, contains(ScheduleValidationCode.invalidInterval));
    expect(codes, contains(ScheduleValidationCode.missingWeekday));
    expect(codes, contains(ScheduleValidationCode.invalidEndCondition));
  });

  test('preset twice monthly is explicit rather than ambiguous', () {
    final first = SchedulePresets.build(
      RecurrencePreset.twiceMonthlyFirstAndFifteenth,
      start,
    );
    final second = SchedulePresets.build(
      RecurrencePreset.twiceMonthlyFifthAndTwentieth,
      start,
    );
    expect((first! as MonthlyOnDaysRecurrence).days, <int>[1, 15]);
    expect((second! as MonthlyOnDaysRecurrence).days, <int>[5, 20]);
  });

  test('summary is stable and explains short month behavior', () {
    const schedule = MessageSchedule(
      start: LocalScheduleDate(
        year: 2026,
        month: 11,
        day: 15,
        hour: 9,
        minute: 41,
      ),
      recurrence: MonthlyOnDaysRecurrence(
        days: <int>[1, 31],
        shortMonthPolicy: ShortMonthPolicy.useLastDay,
      ),
      endCondition: AfterOccurrencesEndCondition(10),
      timeZoneIdentifier: 'Europe/Moscow',
    );
    final value = const ScheduleSummaryFormatter().format(schedule);
    expect(value, contains('1-го и 31-го'));
    expect(value, contains('последний день'));
    expect(value, contains('10 отправок'));
  });
}
