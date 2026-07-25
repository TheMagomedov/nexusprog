import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/media_editor/domain/media_editor_models.dart';
import 'package:nexus_chat/features/media_editor/presentation/media_caption_layouts.dart';

void main() {
  testWidgets(
    'preview renders caption above and below in the requested order',
    (tester) async {
      Future<void> pumpPlacement(MediaCaptionPlacement placement) {
        return tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                child: MediaCaptionPreviewLayout(
                  placement: placement,
                  caption: const Text('Caption'),
                  media: const SizedBox(height: 120),
                ),
              ),
            ),
          ),
        );
      }

      await pumpPlacement(MediaCaptionPlacement.above);
      expect(
        tester.getTopLeft(find.byKey(mediaCaptionLayoutCaptionKey)).dy,
        lessThan(tester.getTopLeft(find.byKey(mediaCaptionLayoutMediaKey)).dy),
      );

      await pumpPlacement(MediaCaptionPlacement.below);
      expect(
        tester.getTopLeft(find.byKey(mediaCaptionLayoutCaptionKey)).dy,
        greaterThan(
          tester.getTopLeft(find.byKey(mediaCaptionLayoutMediaKey)).dy,
        ),
      );
    },
  );

  testWidgets('album owns exactly one caption outside its item grid', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 306,
            child: MediaAlbumMessageLayout(
              placement: MediaCaptionPlacement.above,
              caption: const Text('One album caption'),
              items: const [
                ColoredBox(color: Colors.red),
                ColoredBox(color: Colors.green),
                ColoredBox(color: Colors.blue),
                ColoredBox(color: Colors.orange),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('One album caption'), findsOneWidget);
    expect(find.byKey(mediaCaptionAlbumGridKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(mediaCaptionAlbumGridKey),
        matching: find.text('One album caption'),
      ),
      findsNothing,
    );
    expect(
      tester.getTopLeft(find.byKey(mediaCaptionLayoutCaptionKey)).dy,
      lessThan(tester.getTopLeft(find.byKey(mediaCaptionLayoutMediaKey)).dy),
    );
  });

  testWidgets('no-caption mode does not reserve a caption section', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: MediaMessageLayout(
              mode: MediaMessageLayoutMode.noCaption,
              media: SizedBox(height: 100),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(mediaCaptionLayoutMediaKey), findsOneWidget);
    expect(find.byKey(mediaCaptionLayoutCaptionKey), findsNothing);
  });
}
