import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/nexus_glass.dart';
import '../../nexus_system/tokens.dart';
import '../application/schedule_composer_coordinator.dart';
import '../data/scheduled_message_draft_store.dart';
import '../data/scheduled_message_repository.dart';
import '../domain/schedule_summary_formatter.dart';
import '../domain/scheduled_message_models.dart';

class ScheduledSendContextMenu extends StatelessWidget {
  const ScheduledSendContextMenu({
    super.key,
    required this.onSelected,
    this.allowReminder = true,
    this.allowSendWhenOnline = false,
  });

  final ValueChanged<ScheduledSendMenuAction> onSelected;
  final bool allowReminder;
  final bool allowSendWhenOnline;

  @override
  Widget build(BuildContext context) => NexusGlassContextMenu(
    actions: <NexusGlassContextAction<ScheduledSendMenuAction>>[
      const NexusGlassContextAction(
        label: 'Отправить без звука',
        value: ScheduledSendMenuAction.sendSilently,
        icon: CupertinoIcons.bell_slash,
      ),
      const NexusGlassContextAction(
        label: 'Запланировать сообщение',
        value: ScheduledSendMenuAction.scheduleMessage,
        icon: CupertinoIcons.calendar_badge_plus,
      ),
      if (allowReminder)
        const NexusGlassContextAction(
          label: 'Создать напоминание',
          value: ScheduledSendMenuAction.createReminder,
          icon: CupertinoIcons.alarm,
        ),
      if (allowSendWhenOnline)
        const NexusGlassContextAction(
          label: 'Отправить, когда будет в сети',
          value: ScheduledSendMenuAction.sendWhenOnline,
          icon: CupertinoIcons.person_crop_circle_badge_checkmark,
        ),
    ],
    onSelected: onSelected,
  );
}

Future<ScheduledSendMenuAction?> showScheduledSendContextMenu({
  required BuildContext context,
  required Rect sendButtonFrame,
  bool allowReminder = true,
  bool allowSendWhenOnline = false,
}) {
  HapticFeedback.lightImpact();
  final actions = <NexusGlassContextAction<ScheduledSendMenuAction>>[
    const NexusGlassContextAction(
      label: 'Отправить без звука',
      value: ScheduledSendMenuAction.sendSilently,
      icon: CupertinoIcons.bell_slash,
    ),
    const NexusGlassContextAction(
      label: 'Запланировать сообщение',
      value: ScheduledSendMenuAction.scheduleMessage,
      icon: CupertinoIcons.calendar_badge_plus,
    ),
    if (allowReminder)
      const NexusGlassContextAction(
        label: 'Создать напоминание',
        value: ScheduledSendMenuAction.createReminder,
        icon: CupertinoIcons.alarm,
      ),
    if (allowSendWhenOnline)
      const NexusGlassContextAction(
        label: 'Отправить, когда будет в сети',
        value: ScheduledSendMenuAction.sendWhenOnline,
        icon: CupertinoIcons.person_crop_circle_badge_checkmark,
      ),
  ];
  return showNexusGlassContextMenu(
    context: context,
    anchor: sendButtonFrame,
    actions: actions,
    menuSize: Size(280, actions.length * 48.0),
    barrierOpacity: 0.16,
  );
}

class ScheduleCalendar extends StatelessWidget {
  const ScheduleCalendar({
    super.key,
    required this.selected,
    required this.onSelected,
    this.firstDate,
    this.lastDate,
    this.markedDates = const <DateTime>{},
  });

  final LocalScheduleDate selected;
  final ValueChanged<LocalScheduleDate> onSelected;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final Set<DateTime> markedDates;

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(firstDate ?? DateTime.now());
    final selectedDate = DateTime(selected.year, selected.month, selected.day);
    return Semantics(
      label:
          'Выбранная дата ${selected.day}.${selected.month}.${selected.year}',
      container: true,
      child: Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: NexusGlassTokens.accent,
            surface: Colors.transparent,
          ),
          datePickerTheme: const DatePickerThemeData(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
          ),
        ),
        child: Stack(
          children: [
            CalendarDatePicker(
              initialDate: selectedDate.isBefore(today) ? today : selectedDate,
              firstDate: today,
              lastDate: lastDate ?? DateTime(today.year + 5, 12, 31),
              onDateChanged: (date) => onSelected(
                selected.copyWith(
                  year: date.year,
                  month: date.month,
                  day: date.day,
                ),
              ),
            ),
            // Existing-schedule dots are deliberately paint-only and do not
            // create 42 additional geometry readers or accessibility nodes.
            if (markedDates.isNotEmpty)
              const Positioned(
                right: 14,
                top: 16,
                child: Icon(
                  CupertinoIcons.smallcircle_fill_circle,
                  size: 12,
                  color: NexusGlassTokens.accent,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ScheduleTimeRow extends StatelessWidget {
  const ScheduleTimeRow({super.key, required this.date, required this.onTap});

  final LocalScheduleDate date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _ScheduleRow(
    icon: CupertinoIcons.clock,
    title: 'Время',
    value:
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
    semanticLabel:
        'Время ${date.hour.toString().padLeft(2, '0')} часов ${date.minute.toString().padLeft(2, '0')} минут',
    onTap: onTap,
  );
}

class RecurrencePicker extends StatelessWidget {
  const RecurrencePicker({
    super.key,
    required this.start,
    required this.selected,
    required this.onSelected,
  });

  final LocalScheduleDate start;
  final RecurrenceRule? selected;
  final ValueChanged<RecurrenceRule?> onSelected;

  @override
  Widget build(BuildContext context) {
    final formatter = const ScheduleSummaryFormatter();
    final options = <RecurrencePreset>[
      RecurrencePreset.never,
      RecurrencePreset.daily,
      RecurrencePreset.weekdays,
      RecurrencePreset.weekly,
      RecurrencePreset.biweekly,
      RecurrencePreset.twiceMonthlyFirstAndFifteenth,
      RecurrencePreset.twiceMonthlyFifthAndTwentieth,
      RecurrencePreset.monthly,
      RecurrencePreset.quarterly,
      RecurrencePreset.semiAnnual,
      RecurrencePreset.yearly,
      RecurrencePreset.custom,
    ];
    return NexusGlassBottomSheet(
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 570),
          child: Column(
            children: [
              const _SheetHandle(),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 6, 20, 12),
                child: Text(
                  'Повторять',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: options.length,
                  itemBuilder: (context, index) {
                    final rule = SchedulePresets.build(options[index], start);
                    final active =
                        formatter.recurrenceLabel(rule) ==
                        formatter.recurrenceLabel(selected);
                    return Material(
                      type: MaterialType.transparency,
                      child: Semantics(
                        selected: active,
                        button: true,
                        label: formatter.recurrenceLabel(rule),
                        child: ListTile(
                          minTileHeight: 48,
                          title: Text(formatter.recurrenceLabel(rule)),
                          trailing: active
                              ? const Icon(
                                  CupertinoIcons.checkmark_circle_fill,
                                  color: NexusGlassTokens.accent,
                                )
                              : null,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            onSelected(rule);
                          },
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CustomRecurrenceEditor extends StatelessWidget {
  const CustomRecurrenceEditor({
    super.key,
    required this.specification,
    required this.onChanged,
  });

  final RecurrenceSpecification specification;
  final ValueChanged<RecurrenceSpecification> onChanged;

  @override
  Widget build(BuildContext context) {
    return NexusGlassSurface(
      padding: const EdgeInsets.all(14),
      borderRadius: BorderRadius.circular(NexusGlassTokens.controlRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Настройка повтора',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: Weekday.values.map((weekday) {
              final selected = specification.weekdays.contains(weekday);
              return ChoiceChip(
                selected: selected,
                label: Text(_weekdayLabel(weekday)),
                onSelected: (value) {
                  final weekdays = {...specification.weekdays};
                  value ? weekdays.add(weekday) : weekdays.remove(weekday);
                  onChanged(
                    _copySpecification(specification, weekdays: weekdays),
                  );
                },
              );
            }).toList(),
          ),
          if (specification.monthDays.any((day) => day > 28)) ...[
            const SizedBox(height: 12),
            SegmentedButton<ShortMonthPolicy>(
              segments: const [
                ButtonSegment(
                  value: ShortMonthPolicy.useLastDay,
                  label: Text('Последний день'),
                ),
                ButtonSegment(
                  value: ShortMonthPolicy.skipMonth,
                  label: Text('Пропустить'),
                ),
              ],
              selected: <ShortMonthPolicy>{specification.shortMonthPolicy},
              onSelectionChanged: (value) => onChanged(
                _copySpecification(
                  specification,
                  shortMonthPolicy: value.first,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class RecurrenceEndEditor extends StatelessWidget {
  const RecurrenceEndEditor({
    super.key,
    required this.condition,
    required this.onChanged,
  });

  final RecurrenceEndCondition condition;
  final ValueChanged<RecurrenceEndCondition> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _EndConditionTile(
        selected: condition is NeverEndCondition,
        label: 'Не заканчивать',
        onTap: () => onChanged(const NeverEndCondition()),
      ),
      _EndConditionTile(
        selected: condition is AfterOccurrencesEndCondition,
        label: 'После N отправок',
        onTap: () => onChanged(const AfterOccurrencesEndCondition(10)),
      ),
      _EndConditionTile(
        selected: condition is OnDateEndCondition,
        label: 'До даты',
        onTap: () {
          final now = DateTime.now().add(const Duration(days: 30));
          onChanged(
            OnDateEndCondition(
              LocalScheduleDate(
                year: now.year,
                month: now.month,
                day: now.day,
                hour: 23,
                minute: 59,
              ),
            ),
          );
        },
      ),
    ],
  );
}

class _EndConditionTile extends StatelessWidget {
  const _EndConditionTile({
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: ListTile(
      onTap: onTap,
      leading: Icon(
        selected ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
        color: selected
            ? NexusGlassTokens.accent
            : NexusGlassTokens.secondaryText,
      ),
      title: Text(label),
      selected: selected,
    ),
  );
}

class TimeZoneSelector extends StatelessWidget {
  const TimeZoneSelector({
    super.key,
    required this.selectedIdentifier,
    required this.onSelected,
    this.identifiers = const <String>[
      'Europe/Moscow',
      'Asia/Dubai',
      'Europe/London',
      'America/New_York',
      'America/Los_Angeles',
      'Asia/Tokyo',
      'UTC',
    ],
  });

  final String selectedIdentifier;
  final List<String> identifiers;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    children: identifiers.map((identifier) {
      final selected = identifier == selectedIdentifier;
      return Material(
        type: MaterialType.transparency,
        child: ListTile(
          title: Text(identifier),
          trailing: selected
              ? const Icon(
                  CupertinoIcons.checkmark,
                  color: NexusGlassTokens.accent,
                )
              : null,
          onTap: () => onSelected(identifier),
        ),
      );
    }).toList(),
  );
}

class ScheduleSummaryView extends StatelessWidget {
  const ScheduleSummaryView({
    super.key,
    required this.schedule,
    this.preview = const <DateTime>[],
  });

  final MessageSchedule schedule;
  final List<DateTime> preview;

  @override
  Widget build(BuildContext context) {
    final summary = const ScheduleSummaryFormatter().format(schedule);
    return Semantics(
      label: summary,
      liveRegion: true,
      child: NexusGlassSurface(
        emphasis: NexusGlassEmphasis.emphasized,
        borderRadius: BorderRadius.circular(NexusGlassTokens.controlRadius),
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(CupertinoIcons.calendar, color: NexusGlassTokens.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    summary,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (preview.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      'Ближайший запуск: ${_formatInstant(preview.first)}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: NexusGlassTokens.secondaryText,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ScheduledMessagesButton extends StatelessWidget {
  const ScheduledMessagesButton({
    super.key,
    required this.count,
    required this.onPressed,
  });

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Запланированные сообщения, $count',
    button: true,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        NexusGlassIconButton(
          icon: CupertinoIcons.calendar,
          onPressed: onPressed,
          tooltip: 'Запланированные сообщения, $count',
          size: 44,
        ),
        if (count > 0)
          Positioned(
            right: -2,
            top: -3,
            child: ExcludeSemantics(
              child: Container(
                constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: const BoxDecoration(
                  color: NexusGlassTokens.accent,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// A compact, non-interactive content preview that preserves the visual link
/// between the composer draft and the schedule being configured.
class ScheduleDraftPreview extends StatelessWidget {
  const ScheduleDraftPreview({super.key, required this.content});

  final ScheduledMessageContent content;

  @override
  Widget build(BuildContext context) {
    final text = content.text.trim();
    final attachmentCount = content.attachments.length;
    final description = text.isNotEmpty
        ? text
        : '$attachmentCount ${_attachmentWord(attachmentCount)}';
    final details = <String>[
      if (attachmentCount > 0)
        '$attachmentCount ${_attachmentWord(attachmentCount)}',
      if (content.replyReference != null) 'ответ на сообщение',
      if (content.sendSilently) 'без звука',
    ];
    return Semantics(
      container: true,
      label: 'Предпросмотр запланированного сообщения. $description',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: NexusGlassTokens.groupedSurface,
          borderRadius: BorderRadius.circular(NexusGlassTokens.controlRadius),
          border: Border.all(color: NexusGlassTokens.border),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(
                  CupertinoIcons.text_bubble,
                  size: 20,
                  color: NexusGlassTokens.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        details.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: NexusGlassTokens.secondaryText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ScheduleOccurrencePreview extends StatelessWidget {
  const ScheduleOccurrencePreview({super.key, required this.occurrences});
  final List<DateTime> occurrences;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Ближайшие запуски',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      for (var i = 0; i < occurrences.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text('${i + 1}. ${_formatInstant(occurrences[i])}'),
        ),
    ],
  );
}

class ScheduleMessageSheet extends StatelessWidget {
  const ScheduleMessageSheet({
    super.key,
    required this.coordinator,
    required this.onClose,
    this.onCreated,
  });

  final ScheduleComposerCoordinator coordinator;
  final VoidCallback onClose;
  final ValueChanged<ScheduledMessage>? onCreated;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: coordinator,
    builder: (context, _) {
      final snapshot = coordinator.snapshot;
      final draft = snapshot.draft;
      if (draft == null) return const SizedBox.shrink();
      final environment = NexusGlassEnvironment.of(context);
      final custom = draft.schedule.recurrence;
      return NexusGlassBottomSheet(
        child: SafeArea(
          top: false,
          child: AnimatedSize(
            duration: NexusMotionTokens.resolved(
              NexusMotionTokens.reflow,
              reduceMotion: environment.reduceMotion,
            ),
            curve: NexusMotionTokens.standard,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.92,
              ),
              child: Column(
                children: [
                  const _SheetHandle(),
                  _ScheduleHeader(
                    title:
                        draft.actionType == ScheduledActionType.personalReminder
                        ? 'Создать напоминание'
                        : 'Запланировать сообщение',
                    onClose: onClose,
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                      children: [
                        ScheduleDraftPreview(content: draft.content),
                        const SizedBox(height: 4),
                        ScheduleCalendar(
                          selected: draft.schedule.start,
                          onSelected: coordinator.selectDate,
                        ),
                        const SizedBox(height: 8),
                        NexusGlassSurface(
                          borderRadius: BorderRadius.circular(
                            NexusGlassTokens.controlRadius,
                          ),
                          child: Column(
                            children: [
                              ScheduleTimeRow(
                                date: draft.schedule.start,
                                onTap: () =>
                                    _showTimePicker(context, coordinator),
                              ),
                              const Divider(height: 1, indent: 48),
                              _ScheduleRow(
                                icon: CupertinoIcons.repeat,
                                title: 'Повторять',
                                value: const ScheduleSummaryFormatter()
                                    .recurrenceLabel(draft.schedule.recurrence),
                                semanticLabel:
                                    'Повторять ${const ScheduleSummaryFormatter().recurrenceLabel(draft.schedule.recurrence)}',
                                onTap: () => _showRecurrencePicker(
                                  context,
                                  coordinator,
                                  draft.schedule.start,
                                  draft.schedule.recurrence,
                                ),
                              ),
                              if (draft.schedule.recurrence != null) ...[
                                const Divider(height: 1, indent: 48),
                                _ScheduleRow(
                                  icon: CupertinoIcons.stop_circle,
                                  title: 'Окончание',
                                  value: _endLabel(draft.schedule.endCondition),
                                  semanticLabel:
                                      'Окончание ${_endLabel(draft.schedule.endCondition)}',
                                  onTap: () => _showEndPicker(
                                    context,
                                    coordinator,
                                    draft.schedule.endCondition,
                                  ),
                                ),
                              ],
                              const Divider(height: 1, indent: 48),
                              _ScheduleRow(
                                icon: CupertinoIcons.globe,
                                title: 'Часовой пояс',
                                value: draft.schedule.timeZoneIdentifier,
                                semanticLabel:
                                    'Часовой пояс ${draft.schedule.timeZoneIdentifier}',
                                onTap: () => _showTimeZonePicker(
                                  context,
                                  coordinator,
                                  draft.schedule.timeZoneIdentifier,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (custom is CustomRecurrence) ...[
                          const SizedBox(height: 12),
                          CustomRecurrenceEditor(
                            specification: custom.specification,
                            onChanged: (value) => coordinator.selectRecurrence(
                              CustomRecurrence(value),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        ScheduleSummaryView(
                          schedule: draft.schedule,
                          preview: snapshot.previewOccurrences,
                        ),
                        if (snapshot.validationIssues.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            snapshot.validationIssues.first.message,
                            style: const TextStyle(
                              color: NexusGlassTokens.destructive,
                            ),
                          ),
                        ],
                        if (snapshot.error != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _friendlyError(snapshot.error!),
                            style: const TextStyle(
                              color: NexusGlassTokens.destructive,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (coordinator.capabilities?.available == false &&
                      snapshot.error == null)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(18, 6, 18, 0),
                      child: Text(
                        'Сервер пока не поддерживает расписания. Черновик сохранён.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: NexusGlassTokens.destructive,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                    child: SizedBox(
                      width: double.infinity,
                      child: NexusGlassButton(
                        onPressed: coordinator.canSubmit
                            ? () async {
                                HapticFeedback.mediumImpact();
                                try {
                                  final result = await coordinator.create();
                                  onCreated?.call(result);
                                } catch (_) {
                                  // Coordinator exposes a privacy-safe error.
                                }
                              }
                            : null,
                        height: 50,
                        emphasis: NexusGlassEmphasis.emphasized,
                        loading:
                            snapshot.phase == ScheduleComposerPhase.creating,
                        loadingSemanticLabel: 'Создание расписания',
                        semanticLabel: _confirmationLabel(draft),
                        child: Text(
                          _confirmationLabel(draft),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class ScheduledMessageCard extends StatelessWidget {
  const ScheduledMessageCard({
    super.key,
    required this.message,
    required this.onMore,
  });

  final ScheduledMessage message;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final next = message.nextOccurrenceAt;
    return NexusGlassSurface(
      padding: const EdgeInsets.all(14),
      borderRadius: BorderRadius.circular(NexusGlassTokens.panelRadius),
      child: Semantics(
        container: true,
        label: next == null
            ? 'Расписание без следующего запуска'
            : 'Следующая отправка ${_formatInstant(next)}',
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              message.actionType == ScheduledActionType.personalReminder
                  ? CupertinoIcons.alarm
                  : CupertinoIcons.paperplane,
              color: NexusGlassTokens.accent,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message.content.text.trim().isEmpty
                        ? '${message.content.attachments.length} вложений'
                        : message.content.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    next == null
                        ? message.status.name
                        : 'Следующая: ${_formatInstant(next)}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: NexusGlassTokens.secondaryText,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    const ScheduleSummaryFormatter().format(message.schedule),
                    style: const TextStyle(
                      fontSize: 12,
                      color: NexusGlassTokens.secondaryText,
                    ),
                  ),
                ],
              ),
            ),
            NexusGlassIconButton(
              icon: CupertinoIcons.ellipsis,
              onPressed: onMore,
              tooltip: 'Действия расписания',
              size: 40,
            ),
          ],
        ),
      ),
    );
  }
}

class ScheduledMessagesScreen extends StatelessWidget {
  const ScheduledMessagesScreen({
    super.key,
    required this.repository,
    this.onEdit,
  });

  final ScheduledMessageRepository repository;
  final ValueChanged<ScheduledMessage>? onEdit;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: repository,
    builder: (context, _) {
      final items = repository.messages;
      return Scaffold(
        backgroundColor: NexusGlassTokens.contentBackground,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    NexusGlassBackButton(
                      onPressed: () => Navigator.maybePop(context),
                    ),
                    const Expanded(
                      child: Text(
                        'Запланированные',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 44),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? const Center(
                        child: Text(
                          'Нет активных расписаний',
                          style: TextStyle(
                            color: NexusGlassTokens.secondaryText,
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        children: _sections(context, items),
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );

  List<Widget> _sections(BuildContext context, List<ScheduledMessage> all) {
    final sections = <String, List<ScheduledMessage>>{
      'Ближайшие': all
          .where(
            (item) =>
                item.status == ScheduledMessageStatus.active &&
                item.schedule.recurrence == null,
          )
          .toList(),
      'Повторяющиеся': all
          .where(
            (item) =>
                item.status == ScheduledMessageStatus.active &&
                item.schedule.recurrence != null,
          )
          .toList(),
      'Приостановленные': all
          .where((item) => item.status == ScheduledMessageStatus.paused)
          .toList(),
      'Завершённые': all
          .where((item) => item.status == ScheduledMessageStatus.completed)
          .toList(),
    };
    return [
      for (final entry in sections.entries)
        if (entry.value.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
            child: Text(
              entry.key,
              style: const TextStyle(
                fontSize: 13,
                color: NexusGlassTokens.secondaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final item in entry.value) ...[
            ScheduledMessageCard(
              message: item,
              onMore: () => _showActions(context, item),
            ),
            const SizedBox(height: 8),
          ],
        ],
    ];
  }

  Future<void> _showActions(
    BuildContext context,
    ScheduledMessage message,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => NexusGlassBottomSheet(
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _SheetHandle(),
              _ActionTile(
                label: 'Изменить',
                icon: CupertinoIcons.pencil,
                value: 'edit',
              ),
              _ActionTile(
                label: message.status == ScheduledMessageStatus.paused
                    ? 'Продолжить'
                    : 'Приостановить',
                icon: message.status == ScheduledMessageStatus.paused
                    ? CupertinoIcons.play
                    : CupertinoIcons.pause,
                value: message.status == ScheduledMessageStatus.paused
                    ? 'resume'
                    : 'pause',
              ),
              _ActionTile(
                label: 'Пропустить следующий запуск',
                icon: CupertinoIcons.forward,
                value: 'skip',
              ),
              _ActionTile(
                label: 'Удалить расписание',
                icon: CupertinoIcons.delete,
                value: 'delete',
                destructive: true,
              ),
            ],
          ),
        ),
      ),
    );
    if (action == 'edit') onEdit?.call(message);
    if (action == 'pause') await repository.pause(message);
    if (action == 'resume') await repository.resume(message);
    if (action == 'skip') await repository.skipNext(message);
    if (action == 'delete' && context.mounted) {
      final confirmed = await showNexusGlassAlert<bool>(
        context: context,
        title: 'Удалить все будущие отправки?',
        message: 'Уже отправленные сообщения останутся в чате.',
        actions: const [
          NexusGlassAction(label: 'Оставить', value: false),
          NexusGlassAction(
            label: 'Удалить расписание',
            value: true,
            role: NexusGlassActionRole.destructive,
          ),
        ],
      );
      if (confirmed == true) await repository.delete(message);
    }
  }
}

class _ScheduleHeader extends StatelessWidget {
  const _ScheduleHeader({required this.title, required this.onClose});
  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
    child: Row(
      children: [
        NexusGlassIconButton(
          icon: CupertinoIcons.xmark,
          onPressed: onClose,
          tooltip: 'Закрыть планирование',
        ),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(width: 44),
      ],
    ),
  );
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.semanticLabel,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String value;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: semanticLabel,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 21, color: NexusGlassTokens.accent),
              const SizedBox(width: 12),
              Expanded(child: Text(title)),
              Flexible(
                child: Text(
                  value,
                  textAlign: TextAlign.end,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: NexusGlassTokens.secondaryText),
                ),
              ),
              const SizedBox(width: 5),
              const Icon(
                CupertinoIcons.chevron_forward,
                size: 15,
                color: NexusGlassTokens.secondaryText,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.label,
    required this.icon,
    required this.value,
    this.destructive = false,
  });
  final String label;
  final IconData icon;
  final String value;
  final bool destructive;
  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: ListTile(
      leading: Icon(
        icon,
        color: destructive ? NexusGlassTokens.destructive : null,
      ),
      title: Text(
        label,
        style: TextStyle(
          color: destructive ? NexusGlassTokens.destructive : null,
        ),
      ),
      onTap: () => Navigator.pop(context, value),
    ),
  );
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 38,
      height: 5,
      margin: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(99),
      ),
    ),
  );
}

Future<void> _showTimePicker(
  BuildContext context,
  ScheduleComposerCoordinator coordinator,
) async {
  final draft = coordinator.snapshot.draft!;
  var selected = DateTime(
    2020,
    1,
    1,
    draft.schedule.start.hour,
    draft.schedule.start.minute,
  );
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (context) => NexusGlassBottomSheet(
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 300,
          child: Column(
            children: [
              const _SheetHandle(),
              Expanded(
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.time,
                  use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
                  initialDateTime: selected,
                  minuteInterval: 1,
                  onDateTimeChanged: (value) => selected = value,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: NexusGlassButton(
                    onPressed: () async {
                      await coordinator.selectTime(
                        hour: selected.hour,
                        minute: selected.minute,
                      );
                      if (context.mounted) Navigator.pop(context);
                    },
                    emphasis: NexusGlassEmphasis.emphasized,
                    child: const Text('Готово'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _showRecurrencePicker(
  BuildContext context,
  ScheduleComposerCoordinator coordinator,
  LocalScheduleDate start,
  RecurrenceRule? selected,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => RecurrencePicker(
      start: start,
      selected: selected,
      onSelected: (value) async {
        await coordinator.selectRecurrence(value);
        if (sheetContext.mounted) Navigator.pop(sheetContext);
      },
    ),
  );
}

Future<void> _showEndPicker(
  BuildContext context,
  ScheduleComposerCoordinator coordinator,
  RecurrenceEndCondition selected,
) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => NexusGlassBottomSheet(
      child: SafeArea(
        top: false,
        child: RecurrenceEndEditor(
          condition: selected,
          onChanged: (value) async {
            await coordinator.selectEndCondition(value);
            if (sheetContext.mounted) Navigator.pop(sheetContext);
          },
        ),
      ),
    ),
  );
}

Future<void> _showTimeZonePicker(
  BuildContext context,
  ScheduleComposerCoordinator coordinator,
  String selected,
) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => NexusGlassBottomSheet(
      child: SafeArea(
        top: false,
        child: TimeZoneSelector(
          selectedIdentifier: selected,
          onSelected: (value) async {
            await coordinator.selectTimeZone(
              identifier: value,
              preserveWallClock: true,
            );
            if (sheetContext.mounted) Navigator.pop(sheetContext);
          },
        ),
      ),
    ),
  );
}

RecurrenceSpecification _copySpecification(
  RecurrenceSpecification value, {
  Set<Weekday>? weekdays,
  ShortMonthPolicy? shortMonthPolicy,
}) => RecurrenceSpecification(
  frequency: value.frequency,
  interval: value.interval,
  weekdays: weekdays ?? value.weekdays,
  monthDays: value.monthDays,
  ordinalWeekdays: value.ordinalWeekdays,
  months: value.months,
  shortMonthPolicy: shortMonthPolicy ?? value.shortMonthPolicy,
);

String _weekdayLabel(Weekday weekday) => switch (weekday) {
  Weekday.monday => 'Пн',
  Weekday.tuesday => 'Вт',
  Weekday.wednesday => 'Ср',
  Weekday.thursday => 'Чт',
  Weekday.friday => 'Пт',
  Weekday.saturday => 'Сб',
  Weekday.sunday => 'Вс',
};

String _endLabel(RecurrenceEndCondition condition) => switch (condition) {
  NeverEndCondition() => 'Не заканчивать',
  AfterOccurrencesEndCondition(:final count) => 'После $count отправок',
  OnDateEndCondition(:final date) =>
    'До ${date.day}.${date.month}.${date.year}',
};

String _confirmationLabel(ScheduledMessageDraft draft) {
  if (draft.actionType == ScheduledActionType.personalReminder) {
    return 'Создать напоминание';
  }
  final date = draft.schedule.start;
  final dayAndMonth = '${date.day} ${_monthGenitive(date.month)}';
  final time =
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  final recurrence = draft.schedule.recurrence;
  if (recurrence == null) return 'Отправить $dayAndMonth в $time';
  final label = const ScheduleSummaryFormatter().recurrenceLabel(recurrence);
  return switch (recurrence) {
    DailyRecurrence(interval: 1) => 'Повторять ежедневно с $dayAndMonth',
    WeeklyRecurrence(interval: 1) when label == 'По будням' =>
      'Повторять по будням с $dayAndMonth',
    _ => '$label с $dayAndMonth',
  };
}

String _attachmentWord(int count) {
  final mod100 = count % 100;
  final mod10 = count % 10;
  if (mod100 >= 11 && mod100 <= 14) return 'вложений';
  if (mod10 == 1) return 'вложение';
  if (mod10 >= 2 && mod10 <= 4) return 'вложения';
  return 'вложений';
}

String _monthGenitive(int month) => const <String>[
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
][(month - 1).clamp(0, 11)];

String _friendlyError(Object error) {
  final value = error.toString();
  if (value.contains('unsupported')) {
    return 'Сервер пока не поддерживает расписания';
  }
  if (value.contains('offline')) return 'Нет соединения. Черновик сохранён.';
  if (value.contains('conflict')) {
    return 'Расписание изменено на другом устройстве';
  }
  return 'Не удалось сохранить расписание';
}

String _formatInstant(DateTime value) {
  final local = value.toLocal();
  return '${local.day.toString().padLeft(2, '0')}.${local.month.toString().padLeft(2, '0')}.${local.year} '
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
