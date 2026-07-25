import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/screens/qr_profile_screen.dart';

void main() {
  testWidgets('QR profile exposes accessible controls and selected color', (
    tester,
  ) async {
    const channel = MethodChannel('com.nexus.nexus_chat/system');
    MethodCall? renderCall;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'renderProfileQr') {
        renderCall = call;
        return base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        );
      }
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ru'),
        supportedLocales: [Locale('ru')],
        localizationsDelegates: [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: QrProfileScreen(
          userId: 'user-42',
          displayName: 'Test User',
          username: 'test_user',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Закрыть'), findsOneWidget);
    expect(find.bySemanticsLabel('Поделиться'), findsOneWidget);
    expect(find.bySemanticsLabel('Сканировать QR-код'), findsOneWidget);
    expect(find.text('@test_user'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-qr-image')), findsOneWidget);
    expect(renderCall?.arguments, {
      'payload': 'https://app.nexus-corp.ru/user/user-42',
      'color': '#102A9F',
    });

    final avatarRect = tester.getRect(
      find.byKey(const ValueKey('profile-qr-avatar-badge')),
    );
    final cardRect = tester.getRect(
      find.byKey(const ValueKey('profile-qr-white-card')),
    );
    expect(avatarRect.top, lessThan(cardRect.top));
    expect(avatarRect.bottom, greaterThan(cardRect.top));

    final blue = find.bySemanticsLabel('Синий цвет QR-кода');
    final green = find.bySemanticsLabel('Зелёный цвет QR-кода');
    expect(
      tester.getSemantics(blue).flagsCollection.isSelected,
      ui.Tristate.isTrue,
    );
    expect(
      tester.getSemantics(green).flagsCollection.isSelected,
      ui.Tristate.isFalse,
    );

    await tester.tap(green);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester.getSemantics(green).flagsCollection.isSelected,
      ui.Tristate.isTrue,
    );
  });

  testWidgets('QR actions grow for accessibility text sizes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ru'),
        supportedLocales: [Locale('ru')],
        localizationsDelegates: [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2.2)),
          child: QrProfileScreen(userId: 'user-42', displayName: 'Test User'),
        ),
      ),
    );
    await tester.pump();

    final scan = find.bySemanticsLabel('Сканировать QR-код');
    expect(scan, findsOneWidget);
    expect(tester.getSize(scan).height, greaterThan(54));
    expect(tester.takeException(), isNull);
  });
}
