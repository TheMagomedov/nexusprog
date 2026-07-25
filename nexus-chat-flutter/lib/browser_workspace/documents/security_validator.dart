import 'package:flutter/foundation.dart';

enum DocumentSecurityFailure {
  tooLarge,
  empty,
  extensionMimeMismatch,
  magicBytesMismatch,
  checksumMismatch,
  archiveBomb,
  archivePathTraversal,
  activeContent,
  malwareScanRequired,
}

@immutable
class DocumentSecurityResult {
  const DocumentSecurityResult.safe() : failure = null;
  const DocumentSecurityResult.rejected(this.failure);

  final DocumentSecurityFailure? failure;
  bool get isSafe => failure == null;
}

@immutable
class ArchiveEntryMetadata {
  const ArchiveEntryMetadata({
    required this.path,
    required this.compressedBytes,
    required this.uncompressedBytes,
  });

  final String path;
  final int compressedBytes;
  final int uncompressedBytes;
}

class DocumentSecurityValidator {
  const DocumentSecurityValidator({
    this.maximumBytes = 1024 * 1024 * 1024,
    this.maximumArchiveEntries = 10000,
    this.maximumArchiveExpansionRatio = 100,
  });

  final int maximumBytes;
  final int maximumArchiveEntries;
  final int maximumArchiveExpansionRatio;

  DocumentSecurityResult validateHeader({
    required String fileName,
    required String? mimeType,
    required int size,
    required List<int> prefix,
    required bool serverMalwareScanComplete,
    required bool e2ee,
  }) {
    if (size <= 0) {
      return const DocumentSecurityResult.rejected(
        DocumentSecurityFailure.empty,
      );
    }
    if (size > maximumBytes) {
      return const DocumentSecurityResult.rejected(
        DocumentSecurityFailure.tooLarge,
      );
    }
    if (!e2ee && !serverMalwareScanComplete) {
      return const DocumentSecurityResult.rejected(
        DocumentSecurityFailure.malwareScanRequired,
      );
    }
    final extension = _extension(fileName);
    if (!_mimeCompatible(extension, mimeType)) {
      return const DocumentSecurityResult.rejected(
        DocumentSecurityFailure.extensionMimeMismatch,
      );
    }
    if (!_magicCompatible(extension, prefix)) {
      return const DocumentSecurityResult.rejected(
        DocumentSecurityFailure.magicBytesMismatch,
      );
    }
    return const DocumentSecurityResult.safe();
  }

  DocumentSecurityResult validateArchive(List<ArchiveEntryMetadata> entries) {
    if (entries.length > maximumArchiveEntries) {
      return const DocumentSecurityResult.rejected(
        DocumentSecurityFailure.archiveBomb,
      );
    }
    var compressed = 0;
    var uncompressed = 0;
    for (final entry in entries) {
      final normalized = entry.path.replaceAll('\\', '/');
      if (normalized.startsWith('/') ||
          normalized.split('/').contains('..') ||
          RegExp(r'^[A-Za-z]:/').hasMatch(normalized)) {
        return const DocumentSecurityResult.rejected(
          DocumentSecurityFailure.archivePathTraversal,
        );
      }
      compressed += entry.compressedBytes.clamp(0, maximumBytes);
      uncompressed += entry.uncompressedBytes.clamp(0, maximumBytes + 1);
      if (uncompressed > maximumBytes ||
          (compressed > 0 &&
              uncompressed / compressed > maximumArchiveExpansionRatio)) {
        return const DocumentSecurityResult.rejected(
          DocumentSecurityFailure.archiveBomb,
        );
      }
    }
    return const DocumentSecurityResult.safe();
  }

  String _extension(String name) {
    final index = name.lastIndexOf('.');
    return index < 0 ? '' : name.substring(index + 1).toLowerCase();
  }

  bool _mimeCompatible(String extension, String? mimeType) {
    if (mimeType == null ||
        mimeType.isEmpty ||
        mimeType == 'application/octet-stream') {
      return true;
    }
    final mime = mimeType.toLowerCase();
    return switch (extension) {
      'pdf' => mime == 'application/pdf',
      'txt' || 'md' || 'json' || 'xml' || 'csv' =>
        mime.startsWith('text/') ||
            mime == 'application/json' ||
            mime.endsWith('/xml'),
      'docx' || 'xlsx' || 'pptx' || 'zip' =>
        mime.contains('zip') ||
            mime.contains('officedocument') ||
            mime.contains('spreadsheet') ||
            mime.contains('presentation'),
      'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' => mime.startsWith('image/'),
      _ => true,
    };
  }

  bool _magicCompatible(String extension, List<int> prefix) {
    bool starts(List<int> signature) =>
        prefix.length >= signature.length &&
        listEquals(prefix.take(signature.length).toList(), signature);
    return switch (extension) {
      'pdf' => starts(const [0x25, 0x50, 0x44, 0x46]),
      'docx' || 'xlsx' || 'pptx' || 'zip' =>
        starts(const [0x50, 0x4B, 0x03, 0x04]) ||
            starts(const [0x50, 0x4B, 0x05, 0x06]) ||
            starts(const [0x50, 0x4B, 0x07, 0x08]),
      'jpg' || 'jpeg' => starts(const [0xFF, 0xD8, 0xFF]),
      'png' => starts(const [0x89, 0x50, 0x4E, 0x47]),
      'gif' => starts(const [0x47, 0x49, 0x46, 0x38]),
      _ => true,
    };
  }
}
