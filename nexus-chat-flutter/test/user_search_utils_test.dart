import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/user_search_utils.dart';

void main() {
  group('normalizeUserSearchInput', () {
    test('cleans mentions copied with quotes and punctuation', () {
      expect(normalizeUserSearchInput(' "@Ramazan," '), 'ramazan');
      expect(normalizeUserSearchInput('\u00AB@Ramazan\u00BB'), 'ramazan');
    });

    test('extracts usernames from Nexus profile links', () {
      expect(
        normalizeUserSearchInput('https://app.nexus-corp.ru/u/Ramazan'),
        'ramazan',
      );
      expect(
        normalizeUserSearchInput('app.nexus-corp.ru/@Ramazan.'),
        'ramazan',
      );
      expect(
        normalizeUserSearchInput(
          'https://app.nexus-corp.ru/web/#/profile/Ramazan',
        ),
        'ramazan',
      );
      expect(normalizeUserSearchInput('nexus://profile/Ramazan'), 'ramazan');
    });
  });
}
