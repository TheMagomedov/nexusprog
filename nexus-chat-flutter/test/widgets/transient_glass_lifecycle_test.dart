import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/pretty_text_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'transient Liquid Glass owns input lifecycle and waits for teardown',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        tester.view.physicalSize = const Size(390, 520);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? result;
        var completed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await PrettyTextDialog.show(
                        context,
                        icon: Icons.vpn_key_rounded,
                        iconColor: Colors.orange,
                        title: 'Join by code',
                        description: 'Paste an invitation code.',
                        maxLength: 160,
                        hint: 'abc123',
                        confirmLabel: 'Join',
                      );
                      completed = true;
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.byType(PrettyTextDialog), findsOneWidget);
        expect(find.byType(UiKitView), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.enterText(find.byType(TextField), 'invite-code');
        await tester.pump();
        await tester.ensureVisible(find.text('Join'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Join'));

        // The normal Navigator result resolves as pop starts. Our public helper
        // deliberately stays pending until the modal subtree is really gone.
        await tester.pump();
        expect(completed, isFalse);
        expect(find.byType(PrettyTextDialog), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpAndSettle();

        expect(find.byType(PrettyTextDialog), findsNothing);
        expect(result, 'invite-code');
        expect(completed, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
