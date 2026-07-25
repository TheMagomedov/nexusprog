import 'dart:async';

import 'package:dio/dio.dart';

import '../../../services/api_client.dart';
import '../domain/twitch_models.dart';

abstract interface class TwitchMetadataService {
  Future<TwitchContentMetadata> resolve(TwitchContentReference reference);

  Future<TwitchLiveStatus> currentStatus(String channelLogin);
}

final class TwitchMetadataException implements Exception {
  const TwitchMetadataException(this.code, {this.retryable = false});

  final String code;
  final bool retryable;

  @override
  String toString() => 'TwitchMetadataException($code)';
}

final class DioTwitchMetadataService implements TwitchMetadataService {
  DioTwitchMetadataService({
    Dio? dio,
    this.freshTtl = const Duration(minutes: 1),
    this.staleTtl = const Duration(minutes: 15),
  }) : _dio = dio ?? ApiClient.I.dio;

  static final DioTwitchMetadataService shared = DioTwitchMetadataService();

  final Dio _dio;
  final Duration freshTtl;
  final Duration staleTtl;
  final Map<String, _MetadataCacheEntry> _cache =
      <String, _MetadataCacheEntry>{};
  final Map<String, Future<TwitchContentMetadata>> _inFlight =
      <String, Future<TwitchContentMetadata>>{};

  @override
  Future<TwitchContentMetadata> resolve(
    TwitchContentReference reference,
  ) async {
    final key = '${reference.kind.name}:${reference.identifier}';
    final now = DateTime.now();
    final cached = _cache[key];
    if (cached != null && now.difference(cached.receivedAt) <= freshTtl) {
      return cached.metadata;
    }

    final existing = _inFlight[key];
    if (existing != null) return existing;
    final request = _resolveRemote(reference, cached);
    _inFlight[key] = request;
    try {
      final result = await request;
      _cache[key] = _MetadataCacheEntry(result, DateTime.now());
      return result;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<TwitchContentMetadata> _resolveRemote(
    TwitchContentReference reference,
    _MetadataCacheEntry? cached,
  ) async {
    try {
      final response = await _dio.post<Object?>(
        '/integrations/twitch/resolve',
        data: <String, Object>{'reference': reference.toJson()},
        options: Options(
          contentType: Headers.jsonContentType,
          headers: const <String, Object>{'X-Nexus-Integration': 'twitch'},
        ),
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        throw TwitchMetadataException(
          status == 404 ? 'content_unavailable' : 'metadata_http_$status',
          retryable: status == 408 || status == 429 || status >= 500,
        );
      }
      final body = _map(response.data);
      final payload = body['metadata'] is Map ? _map(body['metadata']) : body;
      return _sanitize(
        TwitchContentMetadata.fromJson(payload, reference: reference),
      );
    } on TwitchMetadataException catch (error) {
      final fallback = _staleFallback(cached);
      if (fallback != null && error.retryable) return fallback;
      rethrow;
    } on DioException catch (error) {
      final fallback = _staleFallback(cached);
      if (fallback != null) return fallback;
      throw TwitchMetadataException(
        'metadata_${error.type.name}',
        retryable: true,
      );
    } on FormatException {
      throw const TwitchMetadataException('invalid_metadata_payload');
    }
  }

  TwitchContentMetadata? _staleFallback(_MetadataCacheEntry? entry) {
    if (entry == null ||
        DateTime.now().difference(entry.receivedAt) > staleTtl) {
      return null;
    }
    return entry.metadata.copyWith(stale: true);
  }

  @override
  Future<TwitchLiveStatus> currentStatus(String channelLogin) async {
    final normalized = channelLogin.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_]{1,25}$').hasMatch(normalized)) {
      throw const TwitchMetadataException('invalid_channel_login');
    }
    try {
      final response = await _dio.get<Object?>(
        '/integrations/twitch/channels/$normalized/status',
        options: Options(
          headers: const <String, Object>{'X-Nexus-Integration': 'twitch'},
        ),
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        throw TwitchMetadataException(
          'status_http_$status',
          retryable: status == 408 || status == 429 || status >= 500,
        );
      }
      final body = _map(response.data);
      return TwitchLiveStatus(
        live: body['live'] == true,
        startedAt: DateTime.tryParse(
          body['started_at']?.toString() ?? '',
        )?.toUtc(),
      );
    } on TwitchMetadataException {
      rethrow;
    } on DioException catch (error) {
      throw TwitchMetadataException(
        'status_${error.type.name}',
        retryable: true,
      );
    }
  }

  static Map<String, Object?> _map(Object? value) {
    if (value is! Map) throw const FormatException('Expected JSON object');
    return <String, Object?>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }

  static TwitchContentMetadata _sanitize(TwitchContentMetadata metadata) {
    String limited(String value, int max) =>
        value.length <= max ? value : value.substring(0, max);
    return TwitchContentMetadata(
      reference: metadata.reference,
      title: limited(metadata.title, 280),
      channelName: limited(metadata.channelName, 100),
      channelLogin: metadata.channelLogin,
      channelAvatarUrl: metadata.channelAvatarUrl,
      thumbnailUrl: metadata.thumbnailUrl,
      gameName: metadata.gameName == null
          ? null
          : limited(metadata.gameName!, 120),
      live: metadata.live,
      viewerCount: metadata.viewerCount,
      startedAt: metadata.startedAt,
      duration: metadata.duration,
      language: metadata.language == null
          ? null
          : limited(metadata.language!, 16),
      stale: metadata.stale,
    );
  }
}

final class _MetadataCacheEntry {
  const _MetadataCacheEntry(this.metadata, this.receivedAt);

  final TwitchContentMetadata metadata;
  final DateTime receivedAt;
}
