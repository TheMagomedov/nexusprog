import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

/// Прогон медиа через компрессию перед загрузкой на сервер.
///
/// Зачем:
///  - На шатком интернете загрузка 12-мегапиксельной фотки или
///    4К-видео встаёт колом и таймаутится.
///  - В roaming/мобильном тарифе — деньги.
///  - На сервере мы всё равно не отдадим оригинал — клиенты увидят
///    отресайзенную версию, так что оригинал в кеше — мёртвый груз.
///
/// Стратегия:
///  - Картинки: max 1600px по длинной стороне, JPEG q=82. Ниже —
///    видно артефакты; выше — особо не выигрываем.
///  - Видео: medium-preset (~720p), bitrate ~2 Mbps. Для звонков
///    качество выше не нужно, для архива — снимайте «Original» отдельно.
///  - Если компрессия упала — отдаём оригинал, чтобы пользователь
///    хотя бы что-то отправил.
class MediaCompressor {
  static const int _maxImageSide = 1600;
  static const int _imageQuality = 82;

  /// Сжимает картинку. Возвращает путь к новому файлу или
  /// исходный путь если компрессия не удалась.
  static Future<File> compressImage(File input) async {
    try {
      final dir = await getTemporaryDirectory();
      final outPath =
          '${dir.path}/cmp_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final result = await FlutterImageCompress.compressAndGetFile(
        input.absolute.path,
        outPath,
        quality: _imageQuality,
        minWidth: _maxImageSide,
        minHeight: _maxImageSide,
        keepExif: false,
        format: CompressFormat.jpeg,
      );
      if (result == null) return input;
      // Если каким-то образом сжатый файл получился больше — вернём оригинал.
      final origLen = await input.length();
      final newLen = await result.length();
      if (newLen >= origLen) return input;
      debugPrint('🖼️ image compress: $origLen → $newLen bytes');
      return File(result.path);
    } catch (e) {
      debugPrint('⚠️ compressImage failed: $e — отдаём оригинал');
      return input;
    }
  }

  /// Сжимает видео. Возвращает путь к новому файлу или исходный.
  static Future<File> compressVideo(
    File input, {
    bool includeAudio = true,
  }) async {
    try {
      final info = await VideoCompress.compressVideo(
        input.absolute.path,
        quality: VideoQuality.MediumQuality,
        deleteOrigin: false,
        includeAudio: includeAudio,
      );
      final outPath = info?.path;
      if (outPath == null) return input;
      final origLen = await input.length();
      final newLen = await File(outPath).length();
      if (newLen >= origLen) return input;
      debugPrint('🎬 video compress: $origLen → $newLen bytes');
      return File(outPath);
    } catch (e) {
      debugPrint('⚠️ compressVideo failed: $e — отдаём оригинал');
      return input;
    }
  }

  /// Снимает превью с видео для отображения в ленте до загрузки.
  static Future<File?> videoThumbnail(File input) async {
    try {
      return await VideoCompress.getFileThumbnail(input.absolute.path);
    } catch (e) {
      debugPrint('⚠️ videoThumbnail failed: $e');
      return null;
    }
  }
}
