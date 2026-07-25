import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http_parser/http_parser.dart';

import 'api_client.dart';
import 'api_config.dart';
import 'media_compressor.dart';
import 'upload_limits.dart';

class FileService {
  static const _uploadTimeout = Duration(seconds: 120);
  static const _retryDelays = [
    Duration(milliseconds: 450),
    Duration(milliseconds: 1400),
  ];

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
    bool compress = true,
    MediaUploadQuality quality = MediaUploadQuality.balanced,
    int? maxBytes,
    ValueChanged<double>? onProgress,
    CancelToken? cancelToken,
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
        compress: compress,
        quality: quality,
      );
      if (cancelToken?.isCancelled == true) return null;
      onProgress?.call(0.18);

      final mimeparts = resolvedMime.split('/');
      final mediaType = mimeparts.length == 2
          ? MediaType(mimeparts[0], mimeparts[1])
          : MediaType('application', 'octet-stream');

      final ext = _extensionForUpload(file, toUpload, resolvedMime, type);

      final fileSize = await toUpload.length();
      if (UploadLimits.exceedsMediaLimit(fileSize, maxBytes: maxBytes)) {
        throw UploadTooLargeException(
          fileName: _fileNameFromPath(file.path),
          sizeBytes: fileSize,
          maxBytes: maxBytes ?? UploadLimits.maxMediaBytes,
        );
      }
      debugPrint(
        '📤 uploadFile | type=$type mime=$resolvedMime '
        'size=${(fileSize / 1024).toStringAsFixed(1)}KB',
      );

      final response = await _retryUpload(
        cancelToken: cancelToken,
        request: () async {
          final form = FormData.fromMap({
            'file': await MultipartFile.fromFile(
              toUpload.path,
              filename: '${DateTime.now().millisecondsSinceEpoch}.$ext',
              contentType: mediaType,
            ),
          });
          return ApiClient.I.dio.post<dynamic>(
            '/files/upload',
            data: form,
            options: Options(
              sendTimeout: _uploadTimeout,
              receiveTimeout: _uploadTimeout,
            ),
            cancelToken: cancelToken,
            onSendProgress: (sent, total) {
              if (total <= 0) return;
              final uploadProgress = (sent / total).clamp(0.0, 1.0);
              onProgress?.call(0.18 + uploadProgress * 0.82);
            },
          );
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
    } on UploadTooLargeException {
      rethrow;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        debugPrint('uploadFile cancelled');
        return null;
      }
      debugPrint('❌ uploadFile: ${e.type} ${e.message}');
      return null;
    } catch (e, stack) {
      debugPrint('❌ uploadFile: $e\n$stack');
      return null;
    }
  }

  Future<String?> uploadBytes(
    Uint8List bytes, {
    required String fileName,
    required String type,
    required String mimeType,
    int? maxBytes,
    ValueChanged<double>? onProgress,
    CancelToken? cancelToken,
  }) async {
    try {
      if (bytes.isEmpty) return null;
      if (UploadLimits.exceedsMediaLimit(bytes.length, maxBytes: maxBytes)) {
        throw UploadTooLargeException(
          fileName: fileName,
          sizeBytes: bytes.length,
          maxBytes: maxBytes ?? UploadLimits.maxMediaBytes,
        );
      }
      final resolvedMime = _fixMimeType(mimeType, type);
      final mimeparts = resolvedMime.split('/');
      final mediaType = mimeparts.length == 2
          ? MediaType(mimeparts[0], mimeparts[1])
          : MediaType('application', 'octet-stream');
      final ext =
          _extensionFromName(fileName) ?? _extensionForType(type, resolvedMime);
      final safeName = _safeFileName(fileName, ext);

      onProgress?.call(0.03);
      final response = await _retryUpload(
        cancelToken: cancelToken,
        request: () {
          final form = FormData.fromMap({
            'file': MultipartFile.fromBytes(
              bytes,
              filename: safeName,
              contentType: mediaType,
            ),
          });
          return ApiClient.I.dio.post<dynamic>(
            '/files/upload',
            data: form,
            options: Options(
              sendTimeout: _uploadTimeout,
              receiveTimeout: _uploadTimeout,
            ),
            cancelToken: cancelToken,
            onSendProgress: (sent, total) {
              if (total <= 0) return;
              onProgress?.call((sent / total).clamp(0.0, 1.0));
            },
          );
        },
      );

      if ((response.statusCode == 200 || response.statusCode == 201) &&
          response.data is Map) {
        final data = (response.data as Map).cast<String, dynamic>();
        final absoluteUrl = ApiConfig.absoluteUrl(data['url']?.toString());
        if (absoluteUrl != null && absoluteUrl.isNotEmpty) {
          onProgress?.call(1);
          return absoluteUrl;
        }
      }
      return null;
    } on UploadTooLargeException {
      rethrow;
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return null;
      debugPrint('uploadBytes failed: ${e.type} ${e.message}');
      return null;
    } catch (e, stack) {
      debugPrint('uploadBytes failed: $e\n$stack');
      return null;
    }
  }

  Future<Response<dynamic>> _retryUpload({
    required Future<Response<dynamic>> Function() request,
    CancelToken? cancelToken,
  }) async {
    for (var attempt = 0; attempt <= _retryDelays.length; attempt++) {
      try {
        final response = await request();
        final retryable = _isRetryableUploadStatus(response.statusCode);
        if (!retryable || attempt >= _retryDelays.length) {
          return response;
        }
        await Future<void>.delayed(_retryDelays[attempt]);
      } on DioException catch (e) {
        if (CancelToken.isCancel(e) || cancelToken?.isCancelled == true) {
          rethrow;
        }
        final canRetry = _isRetryableUploadError(e);
        if (!canRetry || attempt >= _retryDelays.length) {
          rethrow;
        }
        await Future<void>.delayed(_retryDelays[attempt]);
      }
    }
    throw StateError('unreachable upload retry state');
  }

  bool _isRetryableUploadStatus(int? status) =>
      status == 408 || status == 429 || (status != null && status >= 500);

  bool _isRetryableUploadError(DioException e) {
    final status = e.response?.statusCode;
    return e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        (e.type == DioExceptionType.badResponse &&
            _isRetryableUploadStatus(status));
  }

  String _fixMimeType(String mimeType, String type) {
    if ((type == 'voice' || type == 'audio') && mimeType == 'audio/m4a') {
      return 'audio/mp4';
    }
    return mimeType;
  }

  String _extensionForUpload(
    File original,
    File upload,
    String mime,
    String type,
  ) {
    String? extFromPath(String path) {
      final name = path.split('/').last.split('\\').last;
      if (!name.contains('.')) return null;
      final ext = name.split('.').last.toLowerCase();
      return RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext) ? ext : null;
    }

    final uploadExt = extFromPath(upload.path);
    if (uploadExt != null && uploadExt != 'tmp') return uploadExt;
    final originalExt = extFromPath(original.path);
    if (originalExt != null) return originalExt;
    if (type == 'image' || mime.startsWith('image/')) return 'jpg';
    if (type == 'video' || mime.startsWith('video/')) return 'mp4';
    if (type == 'voice' || type == 'audio' || mime.startsWith('audio/')) {
      return 'm4a';
    }
    return 'bin';
  }

  String? _extensionFromName(String name) {
    final clean = name.trim();
    if (!clean.contains('.')) return null;
    final ext = clean.split('.').last.toLowerCase();
    return RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext) ? ext : null;
  }

  String _extensionForType(String type, String mime) {
    if (type == 'image' || mime.startsWith('image/')) return 'jpg';
    if (type == 'video' || mime.startsWith('video/')) return 'mp4';
    if (type == 'voice' || type == 'audio' || mime.startsWith('audio/')) {
      if (mime.contains('wav')) return 'wav';
      if (mime.contains('mpeg')) return 'mp3';
      if (mime.contains('ogg')) return 'ogg';
      return 'm4a';
    }
    if (mime.contains('pdf')) return 'pdf';
    return 'bin';
  }

  String _safeFileName(String name, String ext) {
    final clean = name
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    if (clean.isEmpty) {
      return '${DateTime.now().millisecondsSinceEpoch}.$ext';
    }
    if (_extensionFromName(clean) != null) return clean;
    return '$clean.$ext';
  }

  String _fileNameFromPath(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty || parts.last.trim().isEmpty ? 'file' : parts.last;
  }

  Future<File> _maybeCompress(
    File file,
    String type,
    String mime, {
    bool includeAudio = true,
    bool compress = true,
    MediaUploadQuality quality = MediaUploadQuality.balanced,
  }) async {
    if (!compress) return file;
    if (type == 'image' || mime.startsWith('image/')) {
      return MediaCompressor.compressImage(file, quality: quality);
    }
    if (type == 'video' || mime.startsWith('video/')) {
      return MediaCompressor.compressVideo(
        file,
        includeAudio: includeAudio,
        quality: quality,
      );
    }
    return file;
  }
}
