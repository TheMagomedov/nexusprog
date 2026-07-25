import 'package:dio/dio.dart';

import '../domain/nexus_story_models.dart';
import 'nexus_story_repository.dart';

class DioNexusStoryRepository implements NexusStoryRepository {
  DioNexusStoryRepository({required Dio dio, DateTime Function()? clock})
    : _dio = dio,
      _clock = clock ?? (() => DateTime.now().toUtc());

  final Dio _dio;
  final DateTime Function() _clock;

  @override
  Future<NexusStoryRailPage> fetchStoryRail({
    String? cursor,
    int limit = 100,
  }) => _execute('fetchStoryRail', () async {
    if (limit < 1 || limit > 250) {
      throw ArgumentError.value(limit, 'limit', 'Must be between 1 and 250.');
    }
    final response = await _dio.get<dynamic>(
      '/stories/',
      queryParameters: <String, dynamic>{
        'limit': limit,
        if (cursor?.trim().isNotEmpty == true) 'cursor': cursor!.trim(),
      },
    );
    final data = response.data;
    if (data is List) {
      return NexusStoryRailPage(
        groups: _parseGroups(data),
        nextCursor: null,
        serverTime: _clock(),
      );
    }
    if (data is! Map) {
      throw const FormatException('Story rail response must be a list or map.');
    }
    final map = Map<String, dynamic>.from(data);
    final rawGroups = map['groups'] ?? map['items'] ?? map['results'];
    if (rawGroups is! List) {
      throw const FormatException('Story rail response is missing groups.');
    }
    return NexusStoryRailPage(
      groups: _parseGroups(rawGroups),
      nextCursor: _cleanString(map['next_cursor'] ?? map['nextCursor']),
      serverTime:
          _parseDate(map['server_time'] ?? map['serverTime']) ?? _clock(),
    );
  });

  @override
  Future<List<NexusStoryItem>> fetchStories({required String ownerId}) =>
      _execute('fetchStories', () async {
        final id = _requiredIdentifier(ownerId, 'ownerId');
        final response = await _dio.get<dynamic>(
          '/stories/users/${Uri.encodeComponent(id)}',
        );
        final data = response.data;
        final raw = data is List
            ? data
            : data is Map
            ? data['stories']
            : null;
        if (raw is! List) {
          throw const FormatException('Owner stories response is invalid.');
        }
        return List<NexusStoryItem>.unmodifiable(_parseStories(raw));
      });

  @override
  Future<NexusStoryItem> fetchStory({required String storyId}) =>
      _execute('fetchStory', () async {
        final id = _requiredIdentifier(storyId, 'storyId');
        final response = await _dio.get<dynamic>(
          '/stories/${Uri.encodeComponent(id)}',
        );
        return _parseStoryResponse(response.data);
      });

  @override
  Future<NexusStoryItem> publishStory(NexusPublishStoryRequest request) =>
      _execute('publishStory', () async {
        final response = await _dio.post<dynamic>(
          '/stories/',
          data: request.toJson(),
        );
        return _parseStoryResponse(response.data);
      });

  @override
  Future<NexusStoryItem> updatePrivacy({
    required String storyId,
    required NexusStoryPrivacyRule privacy,
    required int expectedVersion,
  }) => _execute('updatePrivacy', () async {
    final id = _requiredIdentifier(storyId, 'storyId');
    if (expectedVersion < 0) {
      throw ArgumentError.value(expectedVersion, 'expectedVersion');
    }
    final response = await _dio.patch<dynamic>(
      '/stories/${Uri.encodeComponent(id)}/privacy',
      data: <String, dynamic>{
        'privacy': privacy.toJson(),
        'expected_version': expectedVersion,
      },
    );
    return _parseStoryResponse(response.data);
  });

  @override
  Future<void> react({required String storyId, required String? reaction}) =>
      _execute('react', () async {
        final id = _requiredIdentifier(storyId, 'storyId');
        final normalized = _cleanString(reaction);
        if (normalized == null) {
          await _dio.delete<dynamic>(
            '/stories/${Uri.encodeComponent(id)}/reaction',
          );
        } else {
          await _dio.post<dynamic>(
            '/stories/${Uri.encodeComponent(id)}/reaction',
            data: <String, dynamic>{
              'reaction': normalized,
              'emoji': normalized,
            },
          );
        }
      });

  @override
  Future<NexusStoryReplyReceipt> reply({
    required String storyId,
    required String text,
  }) => _execute('reply', () async {
    final id = _requiredIdentifier(storyId, 'storyId');
    final normalized = text.trim();
    if (normalized.isEmpty) throw ArgumentError.value(text, 'text');
    final response = await _dio.post<dynamic>(
      '/stories/${Uri.encodeComponent(id)}/reply',
      data: <String, dynamic>{'text': normalized},
    );
    final map = _responseMap(
      response.data,
      wrappers: const <String>['message'],
    );
    return NexusStoryReplyReceipt.fromJson(map);
  });

  @override
  Future<void> registerView({
    required String storyId,
    required Duration watchTime,
  }) => _execute('registerView', () async {
    final id = _requiredIdentifier(storyId, 'storyId');
    if (watchTime.isNegative) {
      throw ArgumentError.value(watchTime, 'watchTime');
    }
    await _dio.post<dynamic>(
      '/stories/${Uri.encodeComponent(id)}/view',
      data: <String, dynamic>{
        'watch_time_seconds':
            watchTime.inMicroseconds / Duration.microsecondsPerSecond,
      },
    );
  });

  @override
  Future<NexusStoryItem> pinToProfile({
    required String storyId,
    required bool pinned,
  }) => _execute('pinToProfile', () async {
    final id = _requiredIdentifier(storyId, 'storyId');
    final response = await _dio.post<dynamic>(
      '/stories/${Uri.encodeComponent(id)}/pin',
      data: <String, dynamic>{'pinned': pinned},
    );
    return _parseStoryResponse(response.data);
  });

  @override
  Future<void> deleteStory({required String storyId}) =>
      _execute('deleteStory', () async {
        final id = _requiredIdentifier(storyId, 'storyId');
        await _dio.delete<dynamic>('/stories/${Uri.encodeComponent(id)}');
      });

  @override
  Future<NexusStoryShareReceipt> share({
    required String storyId,
    required String targetChatId,
  }) => _execute('share', () async {
    final id = _requiredIdentifier(storyId, 'storyId');
    final chatId = _requiredIdentifier(targetChatId, 'targetChatId');
    final response = await _dio.post<dynamic>(
      '/stories/${Uri.encodeComponent(id)}/share',
      data: <String, dynamic>{'target_chat_id': chatId},
    );
    final map = _responseMap(
      response.data,
      wrappers: const <String>['message'],
    );
    return NexusStoryShareReceipt.fromJson(<String, dynamic>{
      ...map,
      'target_chat_id': map['target_chat_id'] ?? chatId,
    });
  });

  Future<T> _execute<T>(String operation, Future<T> Function() request) async {
    try {
      return await request();
    } on NexusStoryRepositoryException {
      rethrow;
    } on DioException catch (error) {
      throw _mapDioError(operation, error);
    } on FormatException catch (error) {
      throw NexusStoryRepositoryException(
        kind: NexusStoryFailureKind.invalidResponse,
        operation: operation,
        message: error.message,
        retryable: false,
        cause: error,
      );
    } on ArgumentError {
      rethrow;
    } catch (error) {
      throw NexusStoryRepositoryException(
        kind: NexusStoryFailureKind.unknown,
        operation: operation,
        message: 'Unexpected story operation failure.',
        retryable: false,
        cause: error,
      );
    }
  }

  NexusStoryRepositoryException _mapDioError(
    String operation,
    DioException error,
  ) {
    if (error.type == DioExceptionType.cancel) {
      return NexusStoryRepositoryException(
        kind: NexusStoryFailureKind.cancelled,
        operation: operation,
        message: 'Story request was cancelled.',
        retryable: false,
        cause: error,
      );
    }

    final status = error.response?.statusCode;
    final body = error.response?.data;
    final serverCode = body is Map
        ? _cleanString(body['code'] ?? body['error_code'])
        : null;
    final serverMessage = body is Map
        ? _cleanString(body['message'] ?? body['detail'] ?? body['error'])
        : null;
    final normalizedCode = serverCode?.toLowerCase();

    final kind = switch (normalizedCode) {
      'privacy_revoked' ||
      'access_revoked' => NexusStoryFailureKind.privacyRevoked,
      'protected_content' ||
      'sharing_disabled' => NexusStoryFailureKind.protectedContent,
      _ => switch (status) {
        400 || 422 => NexusStoryFailureKind.validation,
        401 => NexusStoryFailureKind.unauthenticated,
        403 => NexusStoryFailureKind.forbidden,
        404 => NexusStoryFailureKind.notFound,
        409 || 412 => NexusStoryFailureKind.conflict,
        410 => NexusStoryFailureKind.expired,
        429 => NexusStoryFailureKind.rateLimited,
        _ when status != null && status >= 500 => NexusStoryFailureKind.server,
        _
            when error.type == DioExceptionType.connectionError ||
                error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.receiveTimeout ||
                error.type == DioExceptionType.sendTimeout =>
          NexusStoryFailureKind.network,
        _ => NexusStoryFailureKind.unknown,
      },
    };
    final retryable =
        kind == NexusStoryFailureKind.network ||
        kind == NexusStoryFailureKind.rateLimited ||
        kind == NexusStoryFailureKind.server;
    return NexusStoryRepositoryException(
      kind: kind,
      operation: operation,
      message: serverMessage ?? error.message ?? 'Story request failed.',
      retryable: retryable,
      statusCode: status,
      serverCode: serverCode,
      cause: error,
    );
  }

  List<NexusStoryOwnerGroup> _parseGroups(List<dynamic> raw) {
    return raw
        .whereType<Map>()
        .map(
          (group) =>
              NexusStoryOwnerGroup.fromJson(Map<String, dynamic>.from(group)),
        )
        .toList(growable: false);
  }

  List<NexusStoryItem> _parseStories(List<dynamic> raw) {
    return raw
        .whereType<Map>()
        .map(
          (story) => NexusStoryItem.fromJson(Map<String, dynamic>.from(story)),
        )
        .toList(growable: false);
  }

  NexusStoryItem _parseStoryResponse(Object? data) {
    return NexusStoryItem.fromJson(
      _responseMap(data, wrappers: const <String>['story', 'item']),
    );
  }

  Map<String, dynamic> _responseMap(
    Object? data, {
    required List<String> wrappers,
  }) {
    if (data is! Map) throw const FormatException('Expected object response.');
    final map = Map<String, dynamic>.from(data);
    for (final key in wrappers) {
      final nested = map[key];
      if (nested is Map) return Map<String, dynamic>.from(nested);
    }
    return map;
  }
}

String _requiredIdentifier(String value, String name) {
  final normalized = value.trim();
  if (normalized.isEmpty) throw ArgumentError.value(value, name);
  return normalized;
}

String? _cleanString(Object? value) {
  final normalized = value?.toString().trim();
  if (normalized == null || normalized.isEmpty || normalized == 'null') {
    return null;
  }
  return normalized;
}

DateTime? _parseDate(Object? value) {
  if (value is DateTime) return value.toUtc();
  return DateTime.tryParse(value?.toString() ?? '')?.toUtc();
}
