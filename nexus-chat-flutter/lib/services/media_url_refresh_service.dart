import 'package:flutter/foundation.dart';

import '../models/message.dart';
import 'api_client.dart';
import 'api_config.dart';

class MediaUrlRefreshService {
  MediaUrlRefreshService._();

  static final MediaUrlRefreshService instance = MediaUrlRefreshService._();
  static const Duration _refreshMargin = Duration(minutes: 5);
  static const Duration _currentSignedUrlMaxAge = Duration(hours: 2);

  final Map<String, Future<String?>> _inFlight = {};

  bool shouldRefresh(String url) {
    final value = url.trim();
    if (value.isEmpty || !_isNexusMediaUrl(value)) return false;

    final uri = Uri.tryParse(value);
    final expiresRaw = uri?.queryParameters['expires'];
    if (expiresRaw == null || expiresRaw.isEmpty) return true;

    final expires = int.tryParse(expiresRaw);
    if (expires == null) return true;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (expires - now > _currentSignedUrlMaxAge.inSeconds) return true;
    return expires - now <= _refreshMargin.inSeconds;
  }

  Future<String> freshUrl(String url) async {
    final value = url.trim();
    if (!shouldRefresh(value)) return url;

    final refreshed = await _refresh(value);
    return refreshed == null || refreshed.isEmpty ? url : refreshed;
  }

  Future<MessageAttachment> refreshAttachment(
    MessageAttachment attachment,
  ) async {
    // Ephemeral URLs are short-lived lease material. Refreshing them through
    // the shared media pipeline could persist/replay a capability outside the
    // protected viewer, so fail closed here.
    if (attachment.viewOnce) return attachment;
    var changed = false;
    var url = attachment.url;
    var thumbnail = attachment.thumbnail;

    if (url.isNotEmpty && shouldRefresh(url)) {
      final fresh = await freshUrl(url);
      if (fresh != url) {
        url = fresh;
        changed = true;
      }
    }

    if (thumbnail != null && thumbnail.isNotEmpty && shouldRefresh(thumbnail)) {
      final fresh = await freshUrl(thumbnail);
      if (fresh != thumbnail) {
        thumbnail = fresh;
        changed = true;
      }
    }

    return changed
        ? attachment.copyWith(url: url, thumbnail: thumbnail)
        : attachment;
  }

  Future<Message> refreshMessage(Message message) async {
    if (message.attachments.isEmpty) return message;
    var changed = false;
    final attachments = <MessageAttachment>[];
    for (final attachment in message.attachments) {
      final next = await refreshAttachment(attachment);
      if (next.url != attachment.url ||
          next.thumbnail != attachment.thumbnail) {
        changed = true;
      }
      attachments.add(next);
    }
    return changed ? message.copyWith(attachments: attachments) : message;
  }

  Future<List<Message>> refreshMessages(List<Message> messages) async {
    if (messages.isEmpty) return messages;
    var changed = false;
    final result = <Message>[];
    for (final message in messages) {
      final next = await refreshMessage(message);
      if (!_sameAttachmentUrls(message, next)) changed = true;
      result.add(next);
    }
    return changed ? result : messages;
  }

  Future<String?> _refresh(String url) {
    final existing = _inFlight[url];
    if (existing != null) return existing;
    final future = _doRefresh(url);
    _inFlight[url] = future;
    future.whenComplete(() => _inFlight.remove(url));
    return future;
  }

  Future<String?> _doRefresh(String url) async {
    try {
      final response = await ApiClient.I.dio.post<dynamic>(
        '/files/media-url/refresh',
        data: {'url': url},
      );
      if ((response.statusCode ?? 0) < 200 ||
          (response.statusCode ?? 0) >= 300) {
        return null;
      }
      final data = response.data;
      if (data is! Map) return null;
      final raw = data['url']?.toString();
      return ApiConfig.absoluteUrl(raw);
    } catch (e) {
      debugPrint('media url refresh failed: $e');
      return null;
    }
  }

  bool _isNexusMediaUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final path = uri.path;
    if (!path.contains('/files/media/') &&
        !path.contains('/static/media/') &&
        !path.contains('/api/files/media/') &&
        !path.contains('/api/static/media/')) {
      return false;
    }

    if (!uri.hasAuthority) return true;
    final apiUri = Uri.tryParse(ApiConfig.baseUrl);
    final apiHost = apiUri?.host.toLowerCase();
    final host = uri.host.toLowerCase();
    return host == apiHost ||
        host == 'app.nexus-corp.ru' ||
        host.endsWith('.nexus-corp.ru');
  }

  bool _sameAttachmentUrls(Message before, Message after) {
    if (before.attachments.length != after.attachments.length) return false;
    for (var i = 0; i < before.attachments.length; i++) {
      final a = before.attachments[i];
      final b = after.attachments[i];
      if (a.url != b.url || a.thumbnail != b.thumbnail) return false;
    }
    return true;
  }
}
