import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/widgets/status_editor_sheet.dart';

void main() {
  Widget app(Widget home) => MaterialApp(
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: ThemeData.dark(useMaterial3: true),
    home: home,
  );

  testWidgets('status editor saves trimmed text and exposes actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    String? result;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  result = await StatusEditorSheet.show(
                    context,
                    title: 'Свой статус',
                    description: 'Появится рядом с вашим именем.',
                    initial: '',
                    hint: '🌴 На пляже',
                  );
                },
                child: const Text('Открыть'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();

    expect(find.text('Свой статус'), findsOneWidget);
    expect(find.text('Сохранить'), findsOneWidget);
    expect(find.text('Отмена'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.enterText(find.byType(TextField), '  На связи  ');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(result, 'На связи');
    expect(tester.takeException(), isNull);
  });

  testWidgets('status editor remains scrollable with large Dynamic Type', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      app(
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: Scaffold(
            body: StatusEditorSheet(
              title: 'Свой статус',
              description: 'Появится рядом с вашим именем.',
              initial: 'На связи',
              hint: '🌴 На пляже',
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(find.text('Отмена'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
