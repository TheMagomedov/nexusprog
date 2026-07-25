class UploadLimits {
  static const int maxAvatarBytes = 25 * 1024 * 1024;
  static const int maxMediaBytes = 100 * 1024 * 1024;

  static bool exceedsMediaLimit(int? bytes, {int? maxBytes}) {
    final limit = maxBytes ?? maxMediaBytes;
    return bytes != null && bytes > limit;
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1) {
      final value = mb >= 10 ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1);
      return '$value MB';
    }
    final kb = bytes / 1024;
    if (kb >= 1) {
      final value = kb >= 10 ? kb.toStringAsFixed(0) : kb.toStringAsFixed(1);
      return '$value KB';
    }
    return '$bytes B';
  }
}

class UploadTooLargeException implements Exception {
  final String fileName;
  final int sizeBytes;
  final int maxBytes;

  const UploadTooLargeException({
    required this.fileName,
    required this.sizeBytes,
    this.maxBytes = UploadLimits.maxMediaBytes,
  });

  @override
  String toString() {
    final name = fileName.trim().isEmpty ? 'file' : fileName.trim();
    return '$name is too large (${UploadLimits.formatBytes(sizeBytes)}). '
        'Maximum is ${UploadLimits.formatBytes(maxBytes)}.';
  }
}
