import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_models.dart';
import 'package:nexus_chat/features/stories/domain/nexus_story_upload.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_creator.dart';
import 'package:nexus_chat/features/stories/presentation/nexus_story_editor.dart';

void main() {
  testWidgets('privacy picker exposes four audiences and edits exceptions', (
    tester,
  ) async {
    var privacy = NexusStoryPrivacyRule(audience: NexusStoryAudience.everyone);
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => NexusStoryPrivacyPicker(
            value: privacy,
            onChanged: (value) => setState(() => privacy = value),
            onEditRule: (current) => NexusStoryPrivacyRule(
              audience: current.audience,
              excludedUserIds: const <String>{'blocked-user'},
              allowReplies: current.allowReplies,
              allowSharing: current.allowSharing,
            ),
          ),
        ),
      ),
    );

    for (final audience in NexusStoryAudience.values) {
      expect(
        find.byKey(ValueKey<String>('story-audience-${audience.name}')),
        findsOneWidget,
      );
    }

    await tester.tap(
      find.byKey(const ValueKey<String>('story-audience-closeFriends')),
    );
    await tester.pump();
    expect(privacy.audience, NexusStoryAudience.closeFriends);

    await tester.tap(
      find.byKey(const ValueKey<String>('story-privacy-exceptions')),
    );
    await tester.pump();
    expect(privacy.excludedUserIds, <String>{'blocked-user'});
  });

  testWidgets('lifetime picker supports 6/12/24/48 hours and profile', (
    tester,
  ) async {
    NexusStoryLifetime lifetime = NexusStoryHoursLifetime(24);
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => NexusStoryLifetimePicker(
            value: lifetime,
            onChanged: (value) => setState(() => lifetime = value),
          ),
        ),
      ),
    );

    for (final key in <String>['6h', '12h', '24h', '48h', 'profile']) {
      expect(
        find.byKey(ValueKey<String>('story-lifetime-$key')),
        findsOneWidget,
      );
    }

    await tester.tap(find.byKey(const ValueKey<String>('story-lifetime-48h')));
    await tester.pump();
    expect((lifetime as NexusStoryHoursLifetime).hours, 48);

    await tester.tap(
      find.byKey(const ValueKey<String>('story-lifetime-profile')),
    );
    await tester.pump();
    expect(lifetime, isA<NexusStoryProfilePermanentLifetime>());
  });

  testWidgets('creator delegates Gallery and publishes selected settings', (
    tester,
  ) async {
    NexusStoryCreatorResult? published;
    final asset = _asset();
    await tester.pumpWidget(
      _host(
        NexusStoryCreator(
          onGallery: () async => asset,
          previewBuilder: (_, _) => const ColoredBox(color: Colors.blueGrey),
          onPublish: (result) => published = result,
        ),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('story-source-gallery')),
    );
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      find.byKey(const ValueKey<String>('story-editor-step')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('story-caption')),
      'Nexus caption',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('story-creator-primary')),
    );
    await tester.pump(const Duration(milliseconds: 360));
    expect(
      find.byKey(const ValueKey<String>('story-privacy-step')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('story-audience-closeFriends')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('story-creator-primary')),
    );
    await tester.pump(const Duration(milliseconds: 360));
    expect(
      find.byKey(const ValueKey<String>('story-lifetime-step')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('story-lifetime-12h')));
    await tester.tap(
      find.byKey(const ValueKey<String>('story-creator-primary')),
    );
    await tester.pump(const Duration(milliseconds: 80));

    expect(published, isNotNull);
    expect(published!.asset, asset);
    expect(published!.caption?.plainText, 'Nexus caption');
    expect(published!.privacy.audience, NexusStoryAudience.closeFriends);
    expect((published!.lifetime as NexusStoryHoursLifetime).hours, 12);
  });

  testWidgets('editor entity follows drag and undo restores geometry', (
    tester,
  ) async {
    final controller = NexusStoryEditorController();
    addTearDown(controller.dispose);
    final entity = NexusStoryOverlayEntity(
      id: 'entity-1',
      kind: NexusStoryOverlayKind.text,
      normalizedFrame: const Rect.fromLTWH(.25, .3, .4, .12),
      rotation: 0,
      scale: 1,
      zIndex: 0,
      payload: 'Move me',
    );
    controller.add(entity);
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 320,
          height: 480,
          child: NexusStoryEditorCanvas(
            asset: _asset(),
            controller: controller,
            previewBuilder: (_, _) => const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );

    await tester.drag(
      find.byKey(const ValueKey<String>('story-overlay-entity-1')),
      const Offset(45, 25),
    );
    await tester.pump();
    expect(
      controller.entity('entity-1')!.normalizedFrame,
      isNot(entity.normalizedFrame),
    );

    controller.undo();
    expect(
      controller.entity('entity-1')!.normalizedFrame,
      entity.normalizedFrame,
    );
  });
}

NexusStoryUploadAsset _asset() => NexusStoryUploadAsset(
  localUri: Uri.parse('file:///tmp/story.jpg'),
  type: NexusStoryUploadAssetType.photo,
  width: 1080,
  height: 1920,
);

Widget _host(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: NexusGlassEnvironment(
      reduceTransparency: true,
      child: Scaffold(body: child),
    ),
  );
}
