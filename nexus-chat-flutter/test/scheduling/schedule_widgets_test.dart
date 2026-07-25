import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/scheduling/scheduling.dart';

void main() {
  Widget host(Widget child, {double textScale = 1}) => MaterialApp(
    theme: ThemeData.dark(),
    home: NexusGlassEnvironment(
      reduceTransparency: true,
      child: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );

  testWidgets('scheduled button exposes count as one accessibility control', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(ScheduledMessagesButton(count: 3, onPressed: () {})),
    );
    expect(find.text('3'), findsOneWidget);
    expect(
      tester.getSemantics(find.byType(ScheduledMessagesButton)),
      matchesSemantics(label: 'Запланированные сообщения, 3', isButton: true),
    );
  });

  testWidgets('send context menu contains only supported actions', (
    tester,
  ) async {
    ScheduledSendMenuAction? selected;
    await tester.pumpWidget(
      host(
        ScheduledSendContextMenu(
          allowReminder: true,
          allowSendWhenOnline: false,
          onSelected: (value) => selected = value,
        ),
      ),
    );
    expect(find.text('Отправить без звука'), findsOneWidget);
    expect(find.text('Запланировать сообщение'), findsOneWidget);
    expect(find.text('Создать напоминание'), findsOneWidget);
    expect(find.text('Отправить, когда будет в сети'), findsNothing);
    await tester.tap(find.text('Запланировать сообщение'));
    await tester.pump();
    expect(selected, ScheduledSendMenuAction.scheduleMessage);
  });

  testWidgets('recurrence picker announces selection and emits explicit rule', (
    tester,
  ) async {
    RecurrenceRule? selected;
    await tester.pumpWidget(
      host(
        SizedBox(
          height: 700,
          child: RecurrencePicker(
            start: const LocalScheduleDate(
              year: 2027,
              month: 1,
              day: 1,
              hour: 9,
              minute: 0,
            ),
            selected: null,
            onSelected: (value) => selected = value,
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('1-го и 15-го числа'),
      150,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('1-го и 15-го числа'));
    expect(selected, isA<MonthlyOnDaysRecurrence>());
    expect((selected! as MonthlyOnDaysRecurrence).days, <int>[1, 15]);
  });

  testWidgets('sheet keeps draft visible and disables create without backend', (
    tester,
  ) async {
    const service = UnsupportedScheduledMessageService();
    final repository = ScheduledMessageRepository(
      service: service,
      cache: MemoryScheduledMessageCache(),
      ownerId: 'owner',
    );
    final coordinator = ScheduleComposerCoordinator(
      repository: repository,
      service: service,
      draftStore: MemoryScheduledMessageDraftStore(),
    );
    await coordinator.loadCapabilities();
    await coordinator.begin(
      draftId: 'draft',
      chatId: 'chat',
      actionType: ScheduledActionType.sendMessage,
      content: const ScheduledMessageContent(text: 'Черновик останется'),
      initialSchedule: const MessageSchedule(
        start: LocalScheduleDate(
          year: 2030,
          month: 1,
          day: 1,
          hour: 9,
          minute: 0,
        ),
        timeZoneIdentifier: 'Europe/Moscow',
      ),
    );
    await tester.pumpWidget(
      host(
        Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 760,
            child: ScheduleMessageSheet(
              coordinator: coordinator,
              onClose: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Запланировать сообщение'), findsOneWidget);
    expect(find.text('Черновик останется'), findsOneWidget);
    expect(find.textContaining('Сервер пока не поддерживает'), findsOneWidget);
    final button = tester.widget<NexusGlassButton>(
      find.widgetWithText(NexusGlassButton, 'Отправить 1 января в 09:00'),
    );
    expect(button.onPressed, isNull);
    coordinator.dispose();
  });

  testWidgets('draft preview describes attachments without exposing controls', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      host(
        const ScheduleDraftPreview(
          content: ScheduledMessageContent(
            text: 'Отчёт за неделю',
            attachments: <ScheduledAttachment>[
              ScheduledAttachment(
                assetId: 'durable-asset',
                kind: 'document',
                revision: 1,
              ),
            ],
            sendSilently: true,
          ),
        ),
      ),
    );

    expect(find.text('Отчёт за неделю'), findsOneWidget);
    expect(find.text('1 вложение · без звука'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(r'Предпросмотр запланированного сообщения.*Отчёт за неделю'),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('cards survive accessibility text scaling', (tester) async {
    final message = ScheduledMessage(
      id: 'schedule',
      ownerId: 'owner',
      chatId: 'chat',
      actionType: ScheduledActionType.personalReminder,
      content: const ScheduledMessageContent(
        text: 'Очень длинный текст персонального напоминания для проверки',
      ),
      schedule: const MessageSchedule(
        start: LocalScheduleDate(
          year: 2030,
          month: 1,
          day: 1,
          hour: 9,
          minute: 0,
        ),
        recurrence: DailyRecurrence(),
        timeZoneIdentifier: 'Europe/Moscow',
      ),
      status: ScheduledMessageStatus.active,
      createdAt: DateTime.utc(2029),
      updatedAt: DateTime.utc(2029),
      nextOccurrenceAt: DateTime.utc(2030),
    );
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 380,
          child: ScheduledMessageCard(message: message, onMore: () {}),
        ),
        textScale: 2,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Очень длинный'), findsOneWidget);
  });
}
