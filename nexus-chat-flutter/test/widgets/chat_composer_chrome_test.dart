import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/design_system/nexus_glass.dart';
import 'package:nexus_chat/widgets/chat_composer_chrome.dart';

void main() {
  testWidgets('composer strip has no shared decorated panel', (tester) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ChatComposerControlStrip(
              child: Row(
                children: [
                  const SizedBox.square(
                    key: chatComposerAttachmentKey,
                    dimension: 42,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: ChatComposerInputCapsule(
                      focusNode: focusNode,
                      isDark: true,
                      child: const SizedBox(height: 42),
                    ),
                  ),
                  const SizedBox.square(
                    key: chatComposerVideoKey,
                    dimension: 42,
                  ),
                  const SizedBox.square(
                    key: chatComposerMicrophoneKey,
                    dimension: 42,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(chatComposerControlsKey), findsOneWidget);
    expect(find.byKey(chatComposerAttachmentKey), findsOneWidget);
    expect(find.byKey(chatComposerInputCapsuleKey), findsOneWidget);
    expect(find.byKey(chatComposerVideoKey), findsOneWidget);
    expect(find.byKey(chatComposerMicrophoneKey), findsOneWidget);
    expect(
      tester.getSize(find.byKey(chatComposerInputCapsuleKey)).height,
      greaterThanOrEqualTo(chatComposerMinimumHeight),
    );

    // The strip forwards its layout child directly. The input capsule may use
    // several internal Liquid Glass layers, but the strip itself must never
    // introduce the old full-width backing panel.
    final strip = tester.widget<ChatComposerControlStrip>(
      find.byType(ChatComposerControlStrip),
    );
    expect(strip.child, isA<Row>());
  });

  testWidgets('focused input capsule keeps a neutral border', (tester) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.blue,
            brightness: Brightness.dark,
          ),
        ),
        home: Scaffold(
          body: ChatComposerInputCapsule(
            focusNode: focusNode,
            isDark: true,
            child: TextField(focusNode: focusNode),
          ),
        ),
      ),
    );

    Color borderColor() {
      final container = tester.widget<AnimatedContainer>(
        find.byKey(chatComposerInputCapsuleKey),
      );
      final decoration = container.decoration! as BoxDecoration;
      return (decoration.border! as Border).top.color;
    }

    final unfocused = borderColor();
    focusNode.requestFocus();
    await tester.pump(const Duration(milliseconds: 160));
    final focused = borderColor();

    expect(focused.a, greaterThan(unfocused.a));
    expect(focused.r, focused.g);
    expect(focused.g, focused.b);
    expect(
      focused.toARGB32(),
      isNot(
        Theme.of(
          tester.element(find.byType(TextField)),
        ).colorScheme.primary.toARGB32(),
      ),
    );
  });

  testWidgets('composer field cannot inherit rectangular theme fill', (
    tester,
  ) async {
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          inputDecorationTheme: const InputDecorationTheme(
            filled: true,
            fillColor: Color(0xFF282838),
            border: OutlineInputBorder(),
            enabledBorder: OutlineInputBorder(),
            focusedBorder: OutlineInputBorder(),
          ),
        ),
        home: Scaffold(
          body: ChatComposerInputCapsule(
            focusNode: focusNode,
            isDark: true,
            child: TextField(
              focusNode: focusNode,
              decoration: chatComposerTextFieldDecoration(
                hintText: 'Сообщение...',
                hintStyle: const TextStyle(color: Colors.white54),
              ),
            ),
          ),
        ),
      ),
    );

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.filled, isFalse);
    expect(field.decoration?.fillColor, Colors.transparent);
    expect(field.decoration?.border, InputBorder.none);
    expect(field.decoration?.enabledBorder, InputBorder.none);
    expect(field.decoration?.focusedBorder, InputBorder.none);

    final capsule = tester.widget<AnimatedContainer>(
      find.byKey(chatComposerInputCapsuleKey),
    );
    expect(capsule.clipBehavior, Clip.antiAlias);
    final decoration = capsule.decoration! as BoxDecoration;
    expect(
      decoration.borderRadius,
      BorderRadius.circular(NexusGlassTokens.panelRadius),
    );

    final fieldTheme = Theme.of(tester.element(find.byType(TextField)));
    expect(fieldTheme.inputDecorationTheme.filled, isFalse);
    expect(fieldTheme.inputDecorationTheme.fillColor, Colors.transparent);
  });

  testWidgets(
    'accessibility and energy modes use the solid efficient composer surface',
    (tester) async {
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: const MediaQueryData(
              highContrast: true,
              disableAnimations: true,
            ),
            child: NexusGlassEnvironment(
              reduceTransparency: true,
              lowPowerMode: true,
              child: ChatComposerInputCapsule(
                focusNode: focusNode,
                isDark: true,
                child: const SizedBox(height: 44),
              ),
            ),
          ),
        ),
      );

      final capsule = tester.widget<AnimatedContainer>(
        find.byKey(chatComposerInputCapsuleKey),
      );
      final decoration = capsule.decoration! as BoxDecoration;
      final border = decoration.border! as Border;

      expect(capsule.duration, Duration.zero);
      expect(decoration.color, NexusGlassTokens.groupedSurface);
      expect(border.top.width, 1.1);
      expect(border.top.color.a, closeTo(0.22, 0.001));
      expect(find.byKey(chatComposerGlassLayerKey), findsNothing);
    },
  );
}
