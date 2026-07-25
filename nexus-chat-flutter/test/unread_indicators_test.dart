import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/utils/unread_indicators.dart';

void main() {
  test('totalUnreadCount ignores zero and negative values', () {
    expect(totalUnreadCount([0, 3, -2, 5]), 8);
  });

  test('unreadDocumentTitle shows count only when unread is positive', () {
    expect(unreadDocumentTitle(0), 'Nexus Chat');
    expect(unreadDocumentTitle(-1), 'Nexus Chat');
    expect(unreadDocumentTitle(7), '(7) Nexus Chat');
  });

  test('unreadDocumentTitle trims custom title and keeps fallback', () {
    expect(unreadDocumentTitle(2, baseTitle: '  Nexus Web  '), '(2) Nexus Web');
    expect(unreadDocumentTitle(2, baseTitle: '   '), '(2) Nexus Chat');
  });
}
