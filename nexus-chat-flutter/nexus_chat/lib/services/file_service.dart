import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http_parser/http_parser.dart';

import 'api_client.dart';
import 'api_config.dart';
import 'media_compressor.dart';

class FileService {
  static const _uploadTimeout = Duration(seconds: 120);

  // ════════════════════════════════════════════════════════
  // 📁 Загрузка медиафайла
  // Идёт через [ApiClient.I.dio], так что 401 на загрузке
  // тоже корректно ретраится после refresh-token.
  // ════════════════════════════════════════════════════════
  Future<String?> uploadFile(
    File file, {
    required String type,
    required String mimeType,
    String? bucket, // оставлен для совместимости
    bool includeAudio = true,
    ValueChanged<double>? onProgress,
  }) async {
    try {
      final resolvedMime = _fixMimeType(mimeType, type);
      onProgress?.call(0.03);

      // Перед загрузкой сжимаем картинки/видео. Голос/файлы оставляем
      // как есть — вoice уже opus, документы трогать нельзя.
      final toUpload = await _maybeCompress(
        file,
        type,
        resolvedMime,
        includeAudio: includeAudio,
      );
      onProgress?.call(0.18);

      final mimeparts = resolvedMime.split('/');
      final mediaType = mimeparts.length == 2
          ? MediaType(mimeparts[0], mimeparts[1])
          : MediaType('application', 'octet-stream');

      final filename = toUpload.path.split('/').last;
      final ext = filename.contains('.')
          ? filename.split('.').last.toLowerCase()
          : 'bin';

      final fileSize = await toUpload.length();
      debugPrint(
        '📤 uploadFile | type=$type mime=$resolvedMime '
        'size=${(fileSize / 1024).toStringAsFixed(1)}KB',
      );

      final form = FormData.fromMap({
        'file': await MultipartFile.fromFile(
          toUpload.path,
          filename: '${DateTime.now().millisecondsSinceEpoch}.$ext',
          contentType: mediaType,
        ),
      });

      final response = await ApiClient.I.dio.post<dynamic>(
        '/files/upload',
        data: form,
        options: Options(
          sendTimeout: _uploadTimeout,
          receiveTimeout: _uploadTimeout,
        ),
        onSendProgress: (sent, total) {
          if (total <= 0) return;
          final uploadProgress = (sent / total).clamp(0.0, 1.0);
          onProgress?.call(0.18 + uploadProgress * 0.82);
        },
      );

      debugPrint(
        '📤 uploadFile ответ: ${response.statusCode} | ${response.data}',
      );

      if ((response.statusCode == 200 || response.statusCode == 201) &&
          response.data is Map) {
        final data = (response.data as Map).cast<String, dynamic>();
        final rawUrl = data['url']?.toString();
        final absoluteUrl = ApiConfig.absoluteUrl(rawUrl);
        if (absoluteUrl != null && absoluteUrl.isNotEmpty) {
          debugPrint('✅ uploadFile OK | url=$absoluteUrl');
          onProgress?.call(1);
          return absoluteUrl;
        }
      }

      debugPrint('❌ uploadFile: сервер вернул ${response.statusCode}');
      return null;
    } on DioException catch (e) {
      debugPrint('❌ uploadFile: ${e.type} ${e.message}');
      return null;
    } catch (e, stack) {
      debugPrint('❌ uploadFile: $e\n$stack');
      return null;
    }
  }

  String _fixMimeType(String mimeType, String type) {
    if ((type == 'voice' || type == 'audio') && mimeType == 'audio/m4a') {
      return 'audio/mp4';
    }
    return mimeType;
  }

  Future<File> _maybeCompress(
    File file,
    String type,
    String mime, {
    bool includeAudio = true,
  }) async {
    if (type == 'image' || mime.startsWith('image/')) {
      return MediaCompressor.compressImage(file);
    }
    if (type == 'video' || mime.startsWith('video/')) {
      return MediaCompressor.compressVideo(file, includeAudio: includeAudio);
    }
    return file;
  }
}
