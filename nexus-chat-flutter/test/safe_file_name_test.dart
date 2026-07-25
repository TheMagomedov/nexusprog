import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/utils/safe_file_name.dart';

void main() {
  group('safeFileExtensionFromText', () {
    test('extracts extension from url path with query and hash', () {
      expect(
        safeFileExtensionFromText(
          'https://app.nexus-corp.ru/api/static/media/photo.final.JPG?token=1#x',
        ),
        'jpg',
      );
    });

    test('rejects unsafe or empty extensions', () {
      expect(safeFileExtensionFromText('file.'), isEmpty);
      expect(safeFileExtensionFromText('file.exe<script>'), isEmpty);
    });
  });

  group('safeDownloadFileName', () {
    test('keeps only base name and removes path traversal', () {
      expect(
        safeDownloadFileName(
          '../../secret/photo.png',
          fallbackExtension: 'jpg',
        ),
        'photo.png',
      );
    });

    test('replaces filesystem-invalid characters', () {
      expect(
        safeDownloadFileName('bad:name*with?chars', fallbackExtension: 'jpg'),
        'bad_name_with_chars.jpg',
      );
    });

    test('uses fallback when raw name is empty', () {
      expect(
        safeDownloadFileName(
          '',
          fallbackStem: 'nexus-file',
          fallbackExtension: '.webm',
        ),
        'nexus-file.webm',
      );
    });

    test('protects reserved Windows device names', () {
      expect(safeDownloadFileName('CON', fallbackExtension: 'txt'), '_CON.txt');
    });

    test('preserves extension while truncating long names', () {
      final name = safeDownloadFileName(
        '${'a' * 120}.png',
        fallbackExtension: 'jpg',
        maxLength: 40,
      );

      expect(name.length, lessThanOrEqualTo(40));
      expect(name.endsWith('.png'), isTrue);
    });
  });
}
