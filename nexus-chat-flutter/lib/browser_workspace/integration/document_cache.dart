import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../domain/document_models.dart';

class DocumentCacheMetadata {
  const DocumentCacheMetadata({
    required this.assetCacheKey,
    required this.serverMalwareScanComplete,
    required this.e2ee,
    required this.ephemeral,
    required this.createdAt,
    required this.lastAccessedAt,
  });

  final String assetCacheKey;
  final bool serverMalwareScanComplete;
  final bool e2ee;
  final bool ephemeral;
  final DateTime createdAt;
  final DateTime lastAccessedAt;

  DocumentCacheMetadata touch(DateTime now) => DocumentCacheMetadata(
    assetCacheKey: assetCacheKey,
    serverMalwareScanComplete: serverMalwareScanComplete,
    e2ee: e2ee,
    ephemeral: ephemeral,
    createdAt: createdAt,
    lastAccessedAt: now,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'assetCacheKey': assetCacheKey,
    'serverMalwareScanComplete': serverMalwareScanComplete,
    'e2ee': e2ee,
    'ephemeral': ephemeral,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'lastAccessedAt': lastAccessedAt.toUtc().toIso8601String(),
  };

  factory DocumentCacheMetadata.fromJson(Map<String, Object?> json) =>
      DocumentCacheMetadata(
        assetCacheKey: json['assetCacheKey'] as String? ?? '',
        serverMalwareScanComplete:
            json['serverMalwareScanComplete'] as bool? ?? false,
        e2ee: json['e2ee'] as bool? ?? false,
        ephemeral: json['ephemeral'] as bool? ?? false,
        createdAt:
            DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        lastAccessedAt:
            DateTime.tryParse(json['lastAccessedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
}

/// The only filesystem namespace visible to document renderers.
///
/// Production composition places this below
/// `Library/Caches/Nexus/BrowserWorkspace/<opaque account scope>`, which is
/// also the native bridge allowlist. Provider URLs and arbitrary `/tmp` paths
/// are never accepted as local identifiers.
class NexusBrowserDocumentCache {
  NexusBrowserDocumentCache({
    required Directory root,
    required this.maximumBytes,
  }) : _root = root;

  final Directory _root;
  final int maximumBytes;
  String? _canonicalRoot;

  Directory get root => _root;
  Directory get documents => Directory(_join(_root.path, 'documents'));

  Future<void> initialize() async {
    if (maximumBytes < 0) {
      throw ArgumentError.value(maximumBytes, 'maximumBytes');
    }
    await documents.create(recursive: true);
    _canonicalRoot = await _root.resolveSymbolicLinks();
    await _removeAbandonedMetadataWrites();
    await deleteEphemeralFiles();
    await enforceBudget();
  }

  File completedFile({
    required DocumentAssetVersion asset,
    required String fileName,
  }) {
    final digest = sha256.convert(utf8.encode(asset.cacheKey)).toString();
    final extension = _safeExtension(fileName);
    return File(
      _join(documents.path, extension.isEmpty ? digest : '$digest.$extension'),
    );
  }

  File partialFile({
    required DocumentAssetVersion asset,
    required String fileName,
  }) =>
      File('${completedFile(asset: asset, fileName: fileName).path}.download');

  File metadataFile(File file) => File('${file.path}.nexusmeta');

  /// Returns a regular file only when both its lexical and resolved paths are
  /// below this account's controlled root. Symlinks are rejected even when
  /// their destination happens to be inside the root.
  Future<File?> resolveControlledFile(String? identifier) async {
    final raw = identifier?.trim();
    if (raw == null || raw.isEmpty || raw.contains('\u0000')) return null;
    String path;
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.hasScheme) {
      if (uri.scheme != 'file') return null;
      try {
        path = uri.toFilePath();
      } on Object {
        return null;
      }
    } else {
      path = raw;
    }
    if (!File(path).isAbsolute || !_lexicallyInside(path)) return null;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.file) return null;
    try {
      final resolved = await File(path).resolveSymbolicLinks();
      if (!_canonicallyInside(resolved)) return null;
      // Keep the caller-visible lexical spelling (`/var` vs `/private/var` on
      // iOS) after validating the canonical target. Native allowlists perform
      // their own canonical check and persisted identifiers remain stable.
      return File(File(path).absolute.path);
    } on FileSystemException {
      return null;
    }
  }

  Future<File?> reusableFile({
    required DocumentAssetVersion asset,
    required String fileName,
  }) async {
    final candidate = await resolveControlledFile(
      completedFile(asset: asset, fileName: fileName).path,
    );
    if (candidate == null) return null;
    final metadata = await readMetadata(candidate);
    if (metadata == null ||
        metadata.assetCacheKey != asset.cacheKey ||
        metadata.ephemeral) {
      return null;
    }
    if (!await hasExpectedChecksum(candidate, asset.checksum)) {
      await remove(candidate);
      return null;
    }
    await writeMetadata(candidate, metadata.touch(DateTime.now().toUtc()));
    return candidate;
  }

  Future<DocumentCacheMetadata?> readMetadata(File file) async {
    final controlled = await resolveControlledFile(file.path);
    if (controlled == null) return null;
    try {
      final decoded = jsonDecode(await metadataFile(controlled).readAsString());
      if (decoded is! Map<Object?, Object?>) return null;
      return DocumentCacheMetadata.fromJson(
        decoded.map((key, value) => MapEntry('$key', value)),
      );
    } on Object {
      return null;
    }
  }

  Future<void> writeMetadata(File file, DocumentCacheMetadata metadata) async {
    final controlled = await resolveControlledFile(file.path);
    if (controlled == null) {
      throw StateError('document_cache_path_rejected');
    }
    final sidecar = metadataFile(controlled);
    final temporary = File('${sidecar.path}.writing');
    await temporary.writeAsString(jsonEncode(metadata.toJson()), flush: true);
    if (await sidecar.exists()) await sidecar.delete();
    await temporary.rename(sidecar.path);
  }

  Future<bool> hasExpectedChecksum(File file, String checksum) async {
    final expected = checksum.trim().toLowerCase();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expected)) return false;
    try {
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString() == expected;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> remove(File file) async {
    final path = file.path;
    if (!_lexicallyInside(path)) return;
    for (final candidate in <File>[
      file,
      metadataFile(file),
      File('$path.download'),
    ]) {
      try {
        if (await candidate.exists()) await candidate.delete();
      } on FileSystemException {
        // Cache cleanup is best effort and must not escape its namespace.
      }
    }
  }

  Future<void> enforceBudget({String? preservingPath}) async {
    if (maximumBytes == 0) {
      await _deleteAllExcept(preservingPath);
      return;
    }
    final entries = <_CacheEntry>[];
    var total = 0;
    if (!await documents.exists()) return;
    await for (final entity in documents.list(followLinks: false)) {
      if (entity is! File ||
          entity.path.endsWith('.nexusmeta') ||
          entity.path.endsWith('.writing')) {
        continue;
      }
      final controlled = await resolveControlledFile(entity.path);
      if (controlled == null) continue;
      final stat = await controlled.stat();
      total += stat.size;
      final metadata = await readMetadata(controlled);
      entries.add(
        _CacheEntry(
          file: controlled,
          bytes: stat.size,
          lastAccessedAt: metadata?.lastAccessedAt ?? stat.modified.toUtc(),
          ephemeral: metadata?.ephemeral ?? true,
        ),
      );
    }
    entries.sort((a, b) {
      if (a.ephemeral != b.ephemeral) return a.ephemeral ? -1 : 1;
      return a.lastAccessedAt.compareTo(b.lastAccessedAt);
    });
    for (final entry in entries) {
      if (total <= maximumBytes) break;
      if (entry.file.path == preservingPath) continue;
      await remove(entry.file);
      total -= entry.bytes;
    }
  }

  Future<void> deleteEphemeralFiles() async {
    if (!await documents.exists()) return;
    await for (final entity in documents.list(followLinks: false)) {
      if (entity is! File || entity.path.endsWith('.nexusmeta')) continue;
      final controlled = await resolveControlledFile(entity.path);
      if (controlled == null) continue;
      final metadata = await readMetadata(controlled);
      if (metadata?.ephemeral == true) await remove(controlled);
    }
  }

  Future<void> _deleteAllExcept(String? preservingPath) async {
    if (!await documents.exists()) return;
    await for (final entity in documents.list(followLinks: false)) {
      if (entity is! File || entity.path == preservingPath) continue;
      if (_lexicallyInside(entity.path)) {
        try {
          await entity.delete();
        } on FileSystemException {
          // Best effort.
        }
      }
    }
  }

  Future<void> _removeAbandonedMetadataWrites() async {
    if (!await documents.exists()) return;
    await for (final entity in documents.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.writing')) continue;
      if (!_lexicallyInside(entity.path)) continue;
      try {
        await entity.delete();
      } on FileSystemException {
        // Best effort after a process termination during sidecar commit.
      }
    }
  }

  bool _lexicallyInside(String path) {
    final normalizedRoot = _normalize(_root.absolute.path);
    final normalized = _normalize(File(path).absolute.path);
    if (normalized == normalizedRoot ||
        normalized.startsWith('$normalizedRoot${Platform.pathSeparator}')) {
      return true;
    }
    final canonical = _canonicalRoot;
    if (canonical == null) return false;
    final normalizedCanonical = _normalize(canonical);
    return normalized == normalizedCanonical ||
        normalized.startsWith('$normalizedCanonical${Platform.pathSeparator}');
  }

  bool _canonicallyInside(String path) {
    final root = _canonicalRoot;
    if (root == null) return false;
    final normalizedRoot = _normalize(root);
    final normalized = _normalize(path);
    return normalized == normalizedRoot ||
        normalized.startsWith('$normalizedRoot${Platform.pathSeparator}');
  }

  static String _safeExtension(String name) {
    final index = name.lastIndexOf('.');
    if (index < 0 || index == name.length - 1) return '';
    final extension = name.substring(index + 1).toLowerCase();
    return RegExp(r'^[a-z0-9]{1,10}$').hasMatch(extension) ? extension : '';
  }

  static String _normalize(String value) {
    var normalized = value.replaceAll(
      Platform.isWindows ? '/' : '\\',
      Platform.pathSeparator,
    );
    while (normalized.endsWith(Platform.pathSeparator) &&
        normalized.length > 1) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static String _join(String first, String second) =>
      '${first.endsWith(Platform.pathSeparator) ? first.substring(0, first.length - 1) : first}'
      '${Platform.pathSeparator}$second';
}

class _CacheEntry {
  const _CacheEntry({
    required this.file,
    required this.bytes,
    required this.lastAccessedAt,
    required this.ephemeral,
  });

  final File file;
  final int bytes;
  final DateTime lastAccessedAt;
  final bool ephemeral;
}
