import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

enum MediaUploadQuality { original, high, balanced, dataSaver }

class MediaCompressor {
  static const int _minUsefulVideoCompressionBytes = 3 * 1024 * 1024;

  static Future<File> compressImage(
    File input, {
    MediaUploadQuality quality = MediaUploadQuality.balanced,
  }) async {
    if (quality == MediaUploadQuality.original) return input;
    try {
      final profile = _imageProfile(quality);
      final dir = await getTemporaryDirectory();
      final outPath =
          '${dir.path}/cmp_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final result = await FlutterImageCompress.compressAndGetFile(
        input.absolute.path,
        outPath,
        quality: profile.quality,
        minWidth: profile.maxSide,
        minHeight: profile.maxSide,
        keepExif: quality == MediaUploadQuality.high,
        format: CompressFormat.jpeg,
      );
      if (result == null) return input;
      final origLen = await input.length();
      final newLen = await result.length();
      if (newLen >= origLen) return input;
      debugPrint('image compress: $origLen -> $newLen bytes');
      return File(result.path);
    } catch (e) {
      debugPrint('compressImage failed: $e');
      return input;
    }
  }

  static Future<File> compressVideo(
    File input, {
    bool includeAudio = true,
    MediaUploadQuality quality = MediaUploadQuality.balanced,
  }) async {
    if (quality == MediaUploadQuality.original) return input;
    try {
      final origLen = await input.length();
      if (origLen < _minUsefulVideoCompressionBytes &&
          quality != MediaUploadQuality.dataSaver) {
        return input;
      }
      final info = await VideoCompress.compressVideo(
        input.absolute.path,
        quality: _videoQuality(quality),
        deleteOrigin: false,
        includeAudio: includeAudio,
      );
      final outPath = info?.path;
      if (outPath == null) return input;
      final output = File(outPath);
      final newLen = await output.length();
      if (newLen >= origLen) return input;
      debugPrint('video compress: $origLen -> $newLen bytes');
      return output;
    } catch (e) {
      debugPrint('compressVideo failed: $e');
      return input;
    }
  }

  static Future<File?> videoThumbnail(File input) async {
    try {
      return await VideoCompress.getFileThumbnail(input.absolute.path);
    } catch (e) {
      debugPrint('videoThumbnail failed: $e');
      return null;
    }
  }

  static _ImageCompressionProfile _imageProfile(MediaUploadQuality quality) {
    switch (quality) {
      case MediaUploadQuality.high:
        return const _ImageCompressionProfile(maxSide: 2400, quality: 92);
      case MediaUploadQuality.balanced:
        return const _ImageCompressionProfile(maxSide: 1800, quality: 86);
      case MediaUploadQuality.dataSaver:
        return const _ImageCompressionProfile(maxSide: 1280, quality: 76);
      case MediaUploadQuality.original:
        return const _ImageCompressionProfile(maxSide: 4096, quality: 100);
    }
  }

  static VideoQuality _videoQuality(MediaUploadQuality quality) {
    switch (quality) {
      case MediaUploadQuality.high:
        return VideoQuality.Res1920x1080Quality;
      case MediaUploadQuality.balanced:
        return VideoQuality.Res1280x720Quality;
      case MediaUploadQuality.dataSaver:
        return VideoQuality.LowQuality;
      case MediaUploadQuality.original:
        return VideoQuality.DefaultQuality;
    }
  }
}

class _ImageCompressionProfile {
  final int maxSide;
  final int quality;

  const _ImageCompressionProfile({
    required this.maxSide,
    required this.quality,
  });
}
