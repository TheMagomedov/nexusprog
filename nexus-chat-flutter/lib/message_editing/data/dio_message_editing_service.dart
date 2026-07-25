import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http_parser/http_parser.dart';

import '../../services/api_client.dart';
import '../domain/message_editing_models.dart';
import 'message_editing_service.dart';

@immutable
class MessageEditingEndpointConfiguration {
  const MessageEditingEndpointConfiguration({this.apiVersionPath = '/v1'});

  final String apiVersionPath;

  String capabilities(String chatId, String messageId) =>
      '$apiVersionPath/chats/${_segment(chatId)}/messages/'
      '${_segment(messageId)}/edit-capabilities';

  String prepareUpload(String chatId, String messageId) =>
      '$apiVersionPath/chats/${_segment(chatId)}/messages/'
      '${_segment(messageId)}/edit-uploads';

  String completeUpload(String sessionId) =>
      '$apiVersionPath/message-edit-uploads/${_segment(sessionId)}/complete';

  String uploadSession(String sessionId) =>
      '$apiVersionPath/message-edit-uploads/${_segment(sessionId)}';

  String revision(String chatId, String messageId) =>
      '$apiVersionPath/chats/${_segment(chatId)}/messages/'
      '${_segment(messageId)}/revision';

  String uncommittedAsset(String assetId) =>
      '$apiVersionPath/message-assets/${_segment(assetId)}/uncommitted';

  static String _segment(String value) {
    final clean = value.trim();
    if (clean.isEmpty) throw const FormatException('Empty endpoint id');
    return Uri.encodeComponent(clean);
  }
}

@immutable
class MessageEditUploadPayload {
  const MessageEditUploadPayload({
    required this.data,
    required this.length,
    required this.contentType,
  });

  final Object data;
  final int length;
  final String contentType;
}

typedef MessageEditUploadPayloadFactory =
    Future<MessageEditUploadPayload> Function(
      Uri localUri,
      PendingMediaMetadata metadata,
    );

/// Production implementation of the versioned message-revision contract.
///
/// Authenticated JSON calls use [ApiClient]'s Dio by default. Signed byte
/// uploads intentionally use a separate Dio without application interceptors,
/// preventing Nexus cookies/bearer tokens from leaking to storage hosts.
final class DioMessageEditingService implements MessageEditingService {
  DioMessageEditingService({
    Dio? dio,
    Dio? uploadDio,
    this.endpoints = const MessageEditingEndpointConfiguration(),
    MessageEditUploadPayloadFactory? uploadPayloadFactory,
    DateTime Function()? clock,
    this.allowInsecureUploadUrls = false,
    this.allowUploadAuthorizationHeader = false,
  }) : _dio = dio ?? ApiClient.I.dio,
       _uploadDio =
           uploadDio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               sendTimeout: const Duration(minutes: 10),
               receiveTimeout: const Duration(minutes: 2),
               validateStatus: (status) => status != null && status < 600,
             ),
           ),
       _uploadPayloadFactory = uploadPayloadFactory ?? _defaultUploadPayload,
       _clock = clock ?? DateTime.now;

  final Dio _dio;
  final Dio _uploadDio;
  final MessageEditingEndpointConfiguration endpoints;
  final MessageEditUploadPayloadFactory _uploadPayloadFactory;
  final DateTime Function() _clock;
  final bool allowInsecureUploadUrls;
  final bool allowUploadAuthorizationHeader;

  @override
  Future<MessageEditCapabilities> fetchCapabilities({
    required String chatId,
    required String messageId,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        endpoints.capabilities(chatId, messageId),
        options: Options(
          headers: const <String, String>{'Accept': Headers.jsonContentType},
        ),
      );
      final body = _successMap(response, operation: 'fetch_capabilities');
      return MessageEditCapabilities.fromJson(
        _nestedMap(body, const <String>['capabilities']) ?? body,
      );
    } on FormatException {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Сервер вернул повреждённые права редактирования',
      );
    } on DioException catch (error) {
      throw _mapDioError(error, operation: 'fetch_capabilities');
    }
  }

  @override
  Future<MessageEditUploadSession> prepareMediaUpload(
    PrepareMessageEditUploadRequest request,
  ) async {
    try {
      final response = await _dio.post<dynamic>(
        endpoints.prepareUpload(request.chatId, request.messageId),
        data: request.toJson(),
        options: Options(
          contentType: Headers.jsonContentType,
          headers: <String, String>{
            'Accept': Headers.jsonContentType,
            'Idempotency-Key': request.idempotencyKey,
            'X-Nexus-Idempotency-Key': request.idempotencyKey,
          },
        ),
      );
      final body = _successMap(
        response,
        operation: 'prepare_upload',
        expected: const <int>{200, 201},
      );
      return MessageEditUploadSession.fromJson(
        _nestedMap(body, const <String>['upload_session', 'session']) ?? body,
      );
    } on FormatException {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Сервер вернул повреждённую сессию загрузки',
      );
    } on DioException catch (error) {
      throw _mapDioError(error, operation: 'prepare_upload');
    }
  }

  @override
  Future<MessageMediaItem> uploadMedia({
    required MessageEditUploadSession session,
    required Uri localUri,
    required PendingMediaMetadata metadata,
    required String clientAssetId,
    MessageEditUploadProgressCallback? onProgress,
  }) async {
    if (!_clock().isBefore(session.expiresAt)) {
      throw const MessageEditFailure(
        MessageEditFailureCode.uploadFailed,
        'Сессия загрузки истекла',
        retryable: true,
      );
    }
    _validateUploadUrl(session.uploadUrl);
    final method = session.method.toUpperCase();
    if (!const <String>{'PUT', 'POST', 'PATCH'}.contains(method)) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Сервер вернул неподдерживаемый способ загрузки',
      );
    }
    late final MessageEditUploadPayload payload;
    try {
      payload = await _uploadPayloadFactory(localUri, metadata);
    } on MessageEditFailure {
      rethrow;
    } on Object {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Не удалось прочитать локальный файл',
      );
    }
    if (payload.length != metadata.byteSize ||
        payload.length > session.maximumBytes) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Размер подготовленного файла не совпадает',
      );
    }

    try {
      final uploadResponse = await _uploadDio.requestUri<dynamic>(
        session.uploadUrl,
        data: payload.data,
        options: Options(
          method: method,
          contentType: payload.contentType,
          headers: <String, Object?>{
            ..._safeUploadHeaders(session.headers),
            Headers.contentLengthHeader: payload.length,
          },
          responseType: ResponseType.json,
        ),
        onSendProgress: (sent, total) {
          final denominator = total > 0 ? total : payload.length;
          if (denominator > 0) {
            onProgress?.call((sent / denominator).clamp(0.0, 1.0));
          }
        },
      );
      _ensureSuccess(
        uploadResponse,
        operation: 'upload_bytes',
        expected: const <int>{200, 201, 202, 204},
      );
      final inline = _tryResponseMap(uploadResponse.data);
      final inlineAsset = inline == null ? null : _assetMap(inline);
      if (inlineAsset != null) {
        return _mediaItem(
          inlineAsset,
          fallbackClientAssetId: clientAssetId,
          fallbackMetadata: metadata,
        );
      }

      // Object-storage PUT normally returns no JSON. The authenticated
      // completion endpoint verifies checksum/magic bytes and creates the
      // durable asset reference before the message revision can commit.
      final completion = await _dio.post<dynamic>(
        endpoints.completeUpload(session.id),
        data: <String, Object?>{
          'session_id': session.id,
          'client_asset_id': clientAssetId,
          'metadata': metadata.toJson(),
        },
        options: Options(
          contentType: Headers.jsonContentType,
          headers: <String, String>{
            'Accept': Headers.jsonContentType,
            'Idempotency-Key': 'complete:${session.id}',
          },
        ),
      );
      final body = _successMap(
        completion,
        operation: 'complete_upload',
        expected: const <int>{200, 201},
      );
      return _mediaItem(
        _assetMap(body) ?? body,
        fallbackClientAssetId: clientAssetId,
        fallbackMetadata: metadata,
      );
    } on DioException catch (error) {
      throw _mapDioError(error, operation: 'upload_media');
    } on FormatException {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Сервер не подтвердил неизменяемую версию вложения',
      );
    }
  }

  @override
  Future<MessageEditCommitResult> commitEdit({
    required CommitMessageEditRequest request,
    required int expectedRevision,
    required String idempotencyKey,
  }) async {
    if (expectedRevision < 0 || idempotencyKey.trim().isEmpty) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidContent,
        'Некорректная версия редактирования',
      );
    }
    final body = <String, Object?>{
      ...request.toJson(),
      'expected_revision': expectedRevision,
      'idempotency_key': idempotencyKey,
    };
    try {
      final response = await _dio.patch<dynamic>(
        endpoints.revision(request.chatId, request.messageId),
        data: body,
        options: Options(
          contentType: Headers.jsonContentType,
          headers: <String, String>{
            'Accept': Headers.jsonContentType,
            'If-Match': '"revision-$expectedRevision"',
            'X-Nexus-Expected-Revision': expectedRevision.toString(),
            'Idempotency-Key': idempotencyKey,
            'X-Nexus-Idempotency-Key': idempotencyKey,
          },
        ),
      );
      if (response.statusCode == 409 || response.statusCode == 412) {
        throw _conflictFailure(response.data);
      }
      final responseBody = _successMap(
        response,
        operation: 'commit_edit',
        expected: const <int>{200},
      );
      final messageMap =
          _nestedMap(responseBody, const <String>[
            'message',
            'current_message',
            'snapshot',
          ]) ??
          responseBody;
      final snapshot = EditableMessageSnapshot.fromJson(messageMap);
      final rawEvents = responseBody['asset_events'];
      final events = <MessageAssetReplacedEvent>[];
      if (rawEvents is List) {
        for (final raw in rawEvents) {
          final map = _objectMapOrNull(raw);
          if (map != null) events.add(MessageAssetReplacedEvent.fromJson(map));
        }
      }
      return MessageEditCommitResult(message: snapshot, assetEvents: events);
    } on MessageEditFailure {
      rethrow;
    } on DioException catch (error) {
      if (error.response?.statusCode == 409 ||
          error.response?.statusCode == 412) {
        throw _conflictFailure(error.response?.data);
      }
      throw _mapDioError(error, operation: 'commit_edit');
    } on FormatException {
      throw const MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Сервер вернул повреждённую ревизию сообщения',
      );
    }
  }

  @override
  Future<void> cancelUpload({required String sessionId}) async {
    try {
      final response = await _dio.delete<dynamic>(
        endpoints.uploadSession(sessionId),
        options: Options(
          headers: const <String, String>{'Accept': Headers.jsonContentType},
        ),
      );
      _ensureSuccess(
        response,
        operation: 'cancel_upload',
        expected: const <int>{200, 202, 204, 404},
      );
    } on DioException catch (error) {
      throw _mapDioError(error, operation: 'cancel_upload');
    }
  }

  @override
  Future<void> releaseUncommittedAsset({required String assetId}) async {
    try {
      final response = await _dio.delete<dynamic>(
        endpoints.uncommittedAsset(assetId),
        options: Options(
          headers: const <String, String>{'Accept': Headers.jsonContentType},
        ),
      );
      _ensureSuccess(
        response,
        operation: 'release_asset',
        expected: const <int>{200, 202, 204, 404},
      );
    } on DioException catch (error) {
      throw _mapDioError(error, operation: 'release_asset');
    }
  }

  static Future<MessageEditUploadPayload> _defaultUploadPayload(
    Uri localUri,
    PendingMediaMetadata metadata,
  ) async {
    if (localUri.scheme != 'file' ||
        localUri.hasQuery ||
        localUri.hasFragment ||
        localUri.userInfo.isNotEmpty) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Файл нужно скопировать в защищённое хранилище Nexus',
      );
    }
    MediaType? contentType;
    try {
      contentType = MediaType.parse(metadata.mimeType);
    } on FormatException {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Некорректный MIME-тип файла',
      );
    }
    final file = await MultipartFile.fromFile(
      localUri.toFilePath(),
      filename: metadata.fileName,
      contentType: contentType,
    );
    return MessageEditUploadPayload(
      data: file.finalize(),
      length: file.length,
      contentType: metadata.mimeType,
    );
  }

  void _validateUploadUrl(Uri uri) {
    final secure = uri.scheme == 'https' && uri.host.isNotEmpty;
    final allowedTestUrl =
        allowInsecureUploadUrls &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!secure && !allowedTestUrl) {
      throw const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Небезопасный адрес загрузки отклонён',
      );
    }
  }

  Map<String, Object?> _safeUploadHeaders(Map<String, String> source) {
    final result = <String, Object?>{};
    for (final entry in source.entries) {
      final name = entry.key.trim();
      final lower = name.toLowerCase();
      if (name.isEmpty ||
          lower == 'cookie' ||
          lower == 'proxy-authorization' ||
          lower == 'x-nexus-auth' ||
          (!allowUploadAuthorizationHeader && lower == 'authorization')) {
        continue;
      }
      result[name] = entry.value;
    }
    return result;
  }

  static Map<String, Object?> _successMap(
    Response<dynamic> response, {
    required String operation,
    Set<int> expected = const <int>{200},
  }) {
    _ensureSuccess(response, operation: operation, expected: expected);
    final body = _tryResponseMap(response.data);
    if (body == null) {
      throw MessageEditFailure(
        MessageEditFailureCode.invariantViolation,
        'Сервер вернул пустой ответ ($operation)',
      );
    }
    return _nestedMap(body, const <String>['data']) ?? body;
  }

  static void _ensureSuccess(
    Response<dynamic> response, {
    required String operation,
    required Set<int> expected,
  }) {
    final status = response.statusCode ?? 0;
    if (expected.contains(status)) return;
    throw _statusFailure(status, response.data, operation: operation);
  }

  static MessageEditFailure _statusFailure(
    int status,
    Object? data, {
    required String operation,
  }) {
    final body = _tryResponseMap(data);
    final code = body?['code']?.toString().toLowerCase();
    final serverMessage = body?['message']?.toString().trim();
    if (status == 409 || status == 412 || code == 'revision_conflict') {
      return _conflictFailure(data);
    }
    if (status == 401 || status == 403 || status == 404) {
      return MessageEditFailure(
        MessageEditFailureCode.permissionDenied,
        serverMessage?.isNotEmpty == true
            ? serverMessage!
            : 'Нет прав на редактирование сообщения',
      );
    }
    if (status == 413) {
      return const MessageEditFailure(
        MessageEditFailureCode.invalidAsset,
        'Вложение превышает допустимый размер',
      );
    }
    if (status == 422) {
      return MessageEditFailure(
        code == 'edit_window_expired'
            ? MessageEditFailureCode.editWindowExpired
            : MessageEditFailureCode.invalidContent,
        serverMessage?.isNotEmpty == true
            ? serverMessage!
            : 'Сервер отклонил изменения',
      );
    }
    if (status >= 500) {
      return const MessageEditFailure(
        MessageEditFailureCode.network,
        'Сервис редактирования временно недоступен',
        retryable: true,
      );
    }
    return MessageEditFailure(
      MessageEditFailureCode.unknown,
      'Не удалось выполнить редактирование ($operation)',
      retryable: status == 408 || status == 429,
    );
  }

  static MessageEditFailure _mapDioError(
    DioException error, {
    required String operation,
  }) {
    final response = error.response;
    if (response != null) {
      return _statusFailure(
        response.statusCode ?? 0,
        response.data,
        operation: operation,
      );
    }
    if (error.type == DioExceptionType.cancel) {
      return const MessageEditFailure(
        MessageEditFailureCode.cancelled,
        'Редактирование отменено',
      );
    }
    return const MessageEditFailure(
      MessageEditFailureCode.network,
      'Нет соединения с сервером',
      retryable: true,
    );
  }

  static MessageEditFailure _conflictFailure(Object? data) {
    EditableMessageSnapshot? remote;
    try {
      final body = _tryResponseMap(data);
      final payload = body == null
          ? null
          : _nestedMap(body, const <String>['data', 'error']) ?? body;
      final candidate = payload == null
          ? null
          : _nestedMap(payload, const <String>[
              'current_message',
              'current_revision',
              'message',
            ]);
      if (candidate != null) {
        remote = EditableMessageSnapshot.fromJson(candidate);
      }
    } on Object {
      remote = null;
    }
    return MessageEditFailure(
      MessageEditFailureCode.conflict,
      'Сообщение было изменено на другом устройстве',
      remoteMessage: remote,
    );
  }

  static MessageMediaItem _mediaItem(
    Map<String, Object?> raw, {
    required String fallbackClientAssetId,
    required PendingMediaMetadata fallbackMetadata,
  }) {
    final normalized = Map<String, Object?>.of(raw);
    normalized['client_asset_id'] ??= fallbackClientAssetId;
    normalized['kind'] ??= fallbackMetadata.kind.name;
    normalized['mime_type'] ??= fallbackMetadata.mimeType;
    normalized['file_name'] ??= fallbackMetadata.fileName;
    normalized['byte_size'] ??= fallbackMetadata.byteSize;
    normalized['width'] ??= fallbackMetadata.width;
    normalized['height'] ??= fallbackMetadata.height;
    normalized['duration_ms'] ??= fallbackMetadata.durationMilliseconds;
    normalized['encrypted'] ??= fallbackMetadata.encrypted;
    normalized['protected'] ??= fallbackMetadata.protected;
    normalized['remote_reference'] ??=
        normalized['display_url'] ?? normalized['url'];
    if (normalized['asset_version'] == null && normalized['asset_id'] != null) {
      normalized['asset_version'] = <String, Object?>{
        'asset_id': normalized['asset_id'],
        'revision': normalized['asset_revision'] ?? 1,
        'checksum': normalized['checksum'] ?? '',
        'created_at':
            normalized['created_at'] ??
            DateTime.now().toUtc().toIso8601String(),
      };
    }
    return MessageMediaItem.fromJson(normalized);
  }

  static Map<String, Object?>? _assetMap(Map<String, Object?> body) =>
      _nestedMap(body, const <String>['asset', 'media', 'attachment']);

  static Map<String, Object?>? _tryResponseMap(Object? value) {
    if (value is Map<String, Object?>) return value;
    if (value is Map) {
      return value.map((key, item) => MapEntry(key.toString(), item));
    }
    return null;
  }

  static Map<String, Object?>? _objectMapOrNull(Object? value) =>
      _tryResponseMap(value);

  static Map<String, Object?>? _nestedMap(
    Map<String, Object?> source,
    List<String> keys,
  ) {
    for (final key in keys) {
      final map = _objectMapOrNull(source[key]);
      if (map != null) return map;
    }
    return null;
  }
}
