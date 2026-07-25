import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/attachment_hub.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';

void main() {
  testWidgets('hub opens in-page and exposes all six categories', (
    tester,
  ) async {
    final coordinator = _coordinator();
    addTearDown(coordinator.dispose);
    await tester.pumpWidget(_Harness(coordinator: coordinator));

    await coordinator.open(sourceFrame: const Rect.fromLTWH(12, 720, 44, 44));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(
      find.byKey(const ValueKey<String>('attachment-origin-bridge')),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey<String>('nexus-attachment-hub-overlay')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('attachment-category-dock')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('attachment-sheet-surface')),
      findsOneWidget,
    );
    // The large content layer stays flat and efficient; Liquid Glass remains
    // on the dock, close and send controls instead of blurring the whole sheet.
    expect(find.byType(NexusGlassBottomSheet), findsNothing);
    for (final category in AttachmentCategory.values) {
      expect(
        find.byKey(ValueKey<String>('attachment-category-${category.name}')),
        findsOneWidget,
      );
    }
    expect(find.text('Галерея'), findsWidgets);
    expect(find.byType(BlockSemantics), findsAtLeast(1));
    final hasModalRouteSemantics = tester
        .widgetList<Semantics>(find.byType(Semantics))
        .any(
          (semantics) =>
              semantics.properties.scopesRoute == true &&
              semantics.properties.namesRoute == true,
        );
    expect(hasModalRouteSemantics, isTrue);
  });

  testWidgets('poll draft validates and bridges optimistic send', (
    tester,
  ) async {
    AttachmentSendRequest? sentRequest;
    final coordinator = _coordinator(
      onSend: (request) async {
        sentRequest = request;
        return const AttachmentSendResult.accepted(
          clientMessageId: 'optimistic-poll-1',
          closeSheet: false,
        );
      },
    );
    addTearDown(coordinator.dispose);
    await tester.pumpWidget(_Harness(coordinator: coordinator));
    await coordinator.open(sourceFrame: const Rect.fromLTWH(10, 700, 44, 44));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(
      find.byKey(const ValueKey<String>('attachment-category-poll')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    final poll =
        coordinator.moduleFor(AttachmentCategory.poll) as PollAttachmentModule;
    poll.questionController.text = 'Куда пойдём?';
    poll.optionControllers[0].text = 'Парк';
    poll.optionControllers[1].text = 'Кино';
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('attachment-send-button')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('attachment-send-button')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(sentRequest?.category, AttachmentCategory.poll);
    expect(sentRequest?.attachments.single.sendPayload.type, 'poll');
    expect(coordinator.state, isA<AttachmentSheetPresented>());
  });

  testWidgets('selected dock blob stretches then settles at the new category', (
    tester,
  ) async {
    final coordinator = _coordinator();
    addTearDown(coordinator.dispose);
    await tester.pumpWidget(_Harness(coordinator: coordinator));
    await coordinator.open(sourceFrame: const Rect.fromLTWH(12, 720, 44, 44));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final blob = find.byKey(
      const ValueKey<String>('attachment-selection-blob'),
    );
    final restingWidth = tester.getSize(blob).width;

    await tester.tap(
      find.byKey(const ValueKey<String>('attachment-category-file')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(blob).width, greaterThan(restingWidth));

    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.getSize(blob).width, closeTo(restingWidth, 0.01));
    expect(coordinator.category, AttachmentCategory.file);
  });

  testWidgets('edit mode dock renders only allowed attachment categories', (
    tester,
  ) async {
    final coordinator = _coordinator();
    addTearDown(coordinator.dispose);
    await tester.pumpWidget(_Harness(coordinator: coordinator));

    await coordinator.open(
      sourceFrame: const Rect.fromLTWH(12, 720, 44, 44),
      category: AttachmentCategory.file,
      allowedCategories: const <AttachmentCategory>[
        AttachmentCategory.gallery,
        AttachmentCategory.file,
      ],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    expect(
      find.byKey(const ValueKey<String>('attachment-category-gallery')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('attachment-category-file')),
      findsOneWidget,
    );
    for (final category in const <AttachmentCategory>[
      AttachmentCategory.location,
      AttachmentCategory.poll,
      AttachmentCategory.checklist,
      AttachmentCategory.contact,
    ]) {
      expect(
        find.byKey(ValueKey<String>('attachment-category-${category.name}')),
        findsNothing,
      );
    }
    expect(coordinator.category, AttachmentCategory.file);
    expect(
      tester
          .widget<Semantics>(
            find
                .ancestor(
                  of: find.byKey(
                    const ValueKey<String>('attachment-category-file'),
                  ),
                  matching: find.byType(Semantics),
                )
                .first,
          )
          .properties
          .selected,
      isTrue,
    );
  });

  testWidgets('reduce motion and transparency retain identical controls', (
    tester,
  ) async {
    final coordinator = _coordinator();
    addTearDown(coordinator.dispose);
    await tester.pumpWidget(
      _Harness(
        coordinator: coordinator,
        reduceTransparency: true,
        disableAnimations: true,
      ),
    );
    await coordinator.open(sourceFrame: Rect.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));

    expect(
      find.byKey(const ValueKey<String>('attachment-selection-blob')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('attachment-category-contact')),
      findsOneWidget,
    );
  });

  testWidgets('shared transition wraps only the leading selection tile', (
    tester,
  ) async {
    final registry = AttachmentSourceGeometryRegistry();
    addTearDown(registry.dispose);
    final attachments = <PreparedAttachment>[
      _preparedAttachment('first'),
      _preparedAttachment('second'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: AttachmentSelectionStrip(
            attachments: attachments,
            geometryRegistry: registry,
            onPreview: (_) {},
            leadingTransitionSourceBuilder: (child) => SizedBox(
              key: const ValueKey<String>('leading-transition-source'),
              child: child,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('leading-transition-source')),
      findsOneWidget,
    );
    expect(
      tester.getSize(
        find.byKey(const ValueKey<String>('leading-transition-source')),
      ),
      const Size(54, 54),
    );
    expect(registry.frameFor('first')?.size, const Size(54, 54));
    expect(registry.frameFor('second')?.size, const Size(54, 54));
  });
}

PreparedAttachment _preparedAttachment(String id) => PreparedAttachment(
  id: id,
  category: AttachmentCategory.gallery,
  preview: AttachmentPreview(
    kind: AttachmentPreviewKind.image,
    title: '$id.jpg',
  ),
  sendPayload: AttachmentSendPayload(type: 'image'),
);

AttachmentCoordinator _coordinator({AttachmentSendCallback? onSend}) {
  return AttachmentCoordinator(
    chatId: 'widget-chat',
    registry: createDefaultAttachmentModuleRegistry(),
    draftStore: MemoryAttachmentDraftStore(),
    onSend:
        onSend ??
        (_) async => const AttachmentSendResult.accepted(
          clientMessageId: 'optimistic-message',
        ),
  );
}

class _Harness extends StatelessWidget {
  const _Harness({
    required this.coordinator,
    this.reduceTransparency = true,
    this.disableAnimations = false,
  });

  final AttachmentCoordinator coordinator;
  final bool reduceTransparency;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(390, 844),
          devicePixelRatio: 1,
          disableAnimations: disableAnimations,
        ),
        child: NexusGlassEnvironment(
          reduceTransparency: reduceTransparency,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              children: [
                const SizedBox.expand(),
                NexusAttachmentHubOverlay(
                  coordinator: coordinator,
                  isRussian: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
