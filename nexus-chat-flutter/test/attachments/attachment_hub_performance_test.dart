import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';

void main() {
  testWidgets('rapid dock input converges without duplicate heavy views', (
    tester,
  ) async {
    final coordinator = AttachmentCoordinator(
      chatId: 'performance-chat',
      registry: createDefaultAttachmentModuleRegistry(),
      draftStore: MemoryAttachmentDraftStore(),
      onSend: (_) async => const AttachmentSendResult.accepted(
        clientMessageId: 'performance-message',
      ),
    );
    addTearDown(coordinator.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: NexusGlassEnvironment(
          reduceTransparency: true,
          lowPowerMode: true,
          child: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                NexusAttachmentHubOverlay(coordinator: coordinator),
              ],
            ),
          ),
        ),
      ),
    );
    await coordinator.open(sourceFrame: Rect.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    for (final category in <AttachmentCategory>[
      AttachmentCategory.file,
      AttachmentCategory.poll,
      AttachmentCategory.checklist,
      AttachmentCategory.contact,
      AttachmentCategory.gallery,
    ]) {
      await tester.tap(
        find.byKey(ValueKey<String>('attachment-category-${category.name}')),
      );
      await tester.pump(const Duration(milliseconds: 24));
    }
    await tester.pump(const Duration(milliseconds: 340));

    expect(tester.takeException(), isNull);
    expect(coordinator.category, AttachmentCategory.gallery);
    expect(
      find.byKey(const ValueKey<String>('attachment-category-dock')),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey<AttachmentCategory>(AttachmentCategory.gallery),
      ),
      findsWidgets,
    );
  });
}
