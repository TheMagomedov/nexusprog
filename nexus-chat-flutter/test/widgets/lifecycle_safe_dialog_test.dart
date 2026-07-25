import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/lifecycle_safe_modal.dart';

void main() {
  testWidgets(
    'safe dialog future completes after reverse transition teardown',
    (tester) async {
      var completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                await showLifecycleSafeDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    content: const Text('Transient content'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                );
                completed = true;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Transient content'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pump();
      expect(completed, isFalse);

      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(find.text('Transient content'), findsNothing);
    },
  );

  testWidgets('safe general dialog waits for its overlay teardown', (
    tester,
  ) async {
    var completed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              await showLifecycleSafeGeneralDialog<void>(
                context: context,
                barrierDismissible: true,
                barrierLabel: 'test-menu',
                pageBuilder: (dialogContext, _, _) => Center(
                  child: Material(
                    child: TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Close menu'),
                    ),
                  ),
                ),
              );
              completed = true;
            },
            child: const Text('Open menu'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close menu'));
    await tester.pump();
    expect(completed, isFalse);
    await tester.pumpAndSettle();
    expect(completed, isTrue);
  });

  testWidgets('safe modal sheet waits for its subtree disposal', (
    tester,
  ) async {
    var completed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              await showLifecycleSafeModalBottomSheet<void>(
                context: context,
                builder: (sheetContext) => SafeArea(
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('Close sheet'),
                  ),
                ),
              );
              completed = true;
            },
            child: const Text('Open sheet'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open sheet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close sheet'));
    await tester.pump();
    expect(completed, isFalse);
    await tester.pumpAndSettle();
    expect(completed, isTrue);
  });
}
