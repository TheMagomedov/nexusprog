import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/replies/presentation/nexus_chat_picker.dart';

void main() {
  final entries = <NexusChatPickerEntry<String>>[
    const NexusChatPickerEntry<String>(
      id: 'ada',
      value: 'ada',
      title: 'Ada Lovelace',
      section: 'Personal',
    ),
    const NexusChatPickerEntry<String>(
      id: 'bob',
      value: 'bob',
      title: 'Bob Group',
      section: 'Groups',
    ),
    const NexusChatPickerEntry<String>(
      id: 'readonly',
      value: 'readonly',
      title: 'Read only',
      canWrite: false,
      disabledReason: 'Cannot write',
    ),
    const NexusChatPickerEntry<String>(
      id: 'protected',
      value: 'protected',
      title: 'Protected',
      allowsCrossChatReferences: false,
      disabledReason: 'Protected content',
    ),
  ];

  testWidgets('unavailable targets are filtered by default', (tester) async {
    final selected = <String>[];
    await tester.pumpWidget(
      _host(NexusChatPicker<String>(items: entries, onSelected: selected.add)),
    );

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('Bob Group'), findsOneWidget);
    expect(find.text('Read only'), findsNothing);
    expect(find.text('Protected'), findsNothing);
    await tester.tap(find.text('Ada Lovelace'));
    expect(selected, <String>['ada']);
  });

  testWidgets('shown unavailable targets remain disabled', (tester) async {
    final selected = <String>[];
    await tester.pumpWidget(
      _host(
        NexusChatPicker<String>(
          items: entries,
          onSelected: selected.add,
          showUnavailable: true,
        ),
      ),
    );

    expect(find.text('Cannot write'), findsOneWidget);
    expect(find.text('Protected content'), findsOneWidget);
    await tester.tap(find.text('Read only'));
    await tester.tap(find.text('Protected'));
    expect(selected, isEmpty);
  });

  testWidgets('search result updates only after debounce', (tester) async {
    final queries = <String>[];
    await tester.pumpWidget(
      _host(
        NexusChatPicker<String>(
          items: entries,
          onSelected: (_) {},
          debounce: const Duration(milliseconds: 200),
          onQueryChanged: queries.add,
        ),
      ),
    );

    await tester.enterText(find.byKey(nexusChatPickerSearchKey), 'bob');
    await tester.pump(const Duration(milliseconds: 199));
    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(queries, <String>['bob']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Ada Lovelace'), findsNothing);
    expect(find.text('Bob Group'), findsOneWidget);
  });

  testWidgets('large target collections are built lazily', (tester) async {
    var built = 0;
    final many = List<NexusChatPickerEntry<int>>.generate(
      500,
      (index) => NexusChatPickerEntry<int>(
        id: '$index',
        value: index,
        title: 'Chat $index',
      ),
    );
    await tester.pumpWidget(
      _host(
        NexusChatPicker<int>(
          items: many,
          onSelected: (_) {},
          itemBuilder: (context, item, enabled, onTap) {
            built++;
            return ListTile(title: Text(item.title), onTap: onTap);
          },
        ),
      ),
    );

    expect(built, lessThan(100));
    expect(find.text('Chat 499'), findsNothing);
  });
}

Widget _host(Widget child) {
  return MaterialApp(
    home: Scaffold(body: SizedBox(width: 390, height: 650, child: child)),
  );
}
