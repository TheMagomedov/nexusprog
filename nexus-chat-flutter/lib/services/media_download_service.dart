import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/message.dart';
import '../utils/safe_file_name.dart';
import 'api_client.dart';
import 'media_url_refresh_service.dart';
import 'user_scoped_prefs.dart';

class MediaDownloadService {
  MediaDownloadService._();

  static final MediaDownloadService instance = MediaDownloadService._();

  final Map<String, Future<String?>> _inFlight = {};

  Future<bool> isAutoDownloadEnabled() async {
    final prefs = await UserScopedPrefs.instance();
    return prefs.getBool('auto_download') ?? true;
  }

  Future<Message> downloadMessageMedia(Message message) async {
    if (message.attachments.isEmpty || !await isAutoDownloadEnabled()) {
      return message;
    }

    var changed = false;
    final nextAttachments = <MessageAttachment>[];
    for (var i = 0; i < message.attachments.length; i++) {
      final attachment = message.attachments[i];
      if (!_shouldDownload(attachment)) {
        nextAttachments.add(attachment);
        continue;
      }

      final existingPath = attachment.localPath;
      if (existingPath != null &&
          existingPath.isNotEmpty &&
          File(existingPath).existsSync()) {
        nextAttachments.add(attachment);
        continue;
      }

      final refreshed = await MediaUrlRefreshService.instance.refreshAttachment(
        attachment,
      );
      if (refreshed.url != attachment.url ||
          refreshed.thumbnail != attachment.thumbnail) {
        changed = true;
      }

      final path = await _downloadAttachment(refreshed, message.id, i);
      if (path == null || path.isEmpty) {
        nextAttachments.add(refreshed);
        continue;
      }
      changed = true;
      nextAttachments.add(refreshed.copyWith(localPath: path));
    }

    return changed ? message.copyWith(attachments: nextAttachments) : message;
  }

  Future<List<Message>> downloadMessagesMedia(List<Message> messages) async {
    if (messages.isEmpty || !await isAutoDownloadEnabled()) return messages;
    final result = <Message>[];
    for (final message in messages) {
      result.add(await downloadMessageMedia(message));
    }
    return result;
  }

  bool _shouldDownload(MessageAttachment attachment) {
    // Disappearing media is authorized through a one-shot lease and lives in
    // its own protected store. It must never enter the ordinary Documents
    // cache, even when the user enabled automatic media downloads.
    if (attachment.viewOnce) return false;
    if (attachment.url.isEmpty) return false;
    if (!(attachment.url.startsWith('http://') ||
        attachment.url.startsWith('https://'))) {
      return false;
    }
    final type = attachment.type.trim().toLowerCase();
    return type == 'photo' ||
        type.contains('image') ||
        type.contains('video') ||
        type == 'voice' ||
        type == 'audio' ||
        type.contains('audio');
  }

  Future<String?> _downloadAttachment(
    MessageAttachment attachment,
    String messageId,
    int index,
  ) {
    final key = '${messageId}_${index}_${attachment.url}';
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = _doDownloadAttachment(attachment, messageId, index);
    _inFlight[key] = future;
    future.whenComplete(() => _inFlight.remove(key));
    return future;
  }

  Future<String?> _doDownloadAttachment(
    MessageAttachment attachment,
    String messageId,
    int index,
  ) async {
    try {
      final dir = await _mediaDir();
      final file = File(
        '${dir.path}/${_safeFileName(attachment, messageId, index)}',
      );
      if (file.existsSync() && file.lengthSync() > 0) return file.path;

      final response = await ApiClient.I.dio.download(
        attachment.url,
        file.path,
        deleteOnError: true,
        options: Options(
          responseType: ResponseType.bytes,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 300,
        ),
      );
      if ((response.statusCode ?? 0) >= 200 &&
          (response.statusCode ?? 0) < 300 &&
          file.existsSync() &&
          file.lengthSync() > 0) {
        return file.path;
      }
      if (file.existsSync()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      return null;
    } catch (e) {
      debugPrint('Media auto-download failed: $e');
      return null;
    }
  }

  Future<Directory> _mediaDir() async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}/nexus_media_cache');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  String _safeFileName(
    MessageAttachment attachment,
    String messageId,
    int index,
  ) {
    final safeMessageId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    var key = base64Url.encode(utf8.encode(attachment.url)).replaceAll('=', '');
    if (key.length > 48) key = key.substring(0, 48);
    return '${safeMessageId}_$index$key.${_extensionFor(attachment)}';
  }

  String _extensionFor(MessageAttachment attachment) {
    final fromName = _extensionFromText(attachment.name);
    if (fromName != null) return fromName;
    final fromUrl = _extensionFromText(Uri.tryParse(attachment.url)?.path);
    if (fromUrl != null) return fromUrl;
    final type = attachment.type.trim().toLowerCase();
    if (type == 'photo' || type.contains('image')) return 'jpg';
    if (type.contains('video')) return 'mp4';
    if (type == 'voice' || type == 'audio' || type.contains('audio')) {
      return 'm4a';
    }
    return 'bin';
  }

  String? _extensionFromText(String? value) {
    final ext = safeFileExtensionFromText(value);
    return ext.isEmpty ? null : ext;
  }
}
