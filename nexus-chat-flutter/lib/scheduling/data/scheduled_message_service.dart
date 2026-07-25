import 'dart:async';

import 'package:dio/dio.dart';

import '../domain/scheduled_message_models.dart';

enum ScheduledServiceErrorCode {
  unsupported,
  offline,
  unauthorized,
  forbidden,
  notFound,
  conflict,
  validation,
  attachmentNotDurable,
  rateLimited,
  server,
  cancelled,
  malformedResponse,
}

final class ScheduledServiceException implements Exception {
  const ScheduledServiceException(
    this.code,
    this.message, {
    this.serverSchedule,
    this.retryAfter,
  });

  final ScheduledServiceErrorCode code;
  final String message;
  final ScheduledMessage? serverSchedule;
  final Duration? retryAfter;

  @override
  String toString() => 'ScheduledServiceException($code, $message)';
}

final class ScheduledMessagingCapabilities {
  const ScheduledMessagingCapabilities({
    required this.available,
    this.supportsReminders = false,
    this.supportsRecurring = false,
    this.supportsSendWhenOnline = false,
    this.supportsMedia = false,
    this.maximumAttachments = 0,
    this.maximumPreviewOccurrences = 20,
  });

  const ScheduledMessagingCapabilities.unavailable()
    : available = false,
      supportsReminders = false,
      supportsRecurring = false,
      supportsSendWhenOnline = false,
      supportsMedia = false,
      maximumAttachments = 0,
      maximumPreviewOccurrences = 0;

  final bool available;
  final bool supportsReminders;
  final bool supportsRecurring;
  final bool supportsSendWhenOnline;
  final bool supportsMedia;
  final int maximumAttachments;
  final int maximumPreviewOccurrences;

  factory ScheduledMessagingCapabilities.fromJson(Map<String, Object?> json) =>
      ScheduledMessagingCapabilities(
        available: json['available'] as bool? ?? false,
        supportsReminders: json['supports_reminders'] as bool? ?? false,
        supportsRecurring: json['supports_recurring'] as bool? ?? false,
        supportsSendWhenOnline:
            json['supports_send_when_online'] as bool? ?? false,
        supportsMedia: json['supports_media'] as bool? ?? false,
        maximumAttachments: (json['maximum_attachments'] as num?)?.toInt() ?? 0,
        maximumPreviewOccurrences:
            (json['maximum_preview_occurrences'] as num?)?.toInt() ?? 20,
      );
}

final class CreateScheduledMessageRequest {
  const CreateScheduledMessageRequest({
    required this.clientRequestId,
    required this.actionType,
    required this.chatId,
    required this.content,
    required this.schedule,
  });

  final String clientRequestId;
  final ScheduledActionType actionType;
  final String? chatId;
  final ScheduledMessageContent content;
  final MessageSchedule schedule;

  Map<String, Object?> toJson() => <String, Object?>{
    'client_request_id': clientRequestId,
    'action_type': actionType.name,
    if (chatId != null) 'chat_id': chatId,
    'content': content.toJson(),
    'schedule': schedule.toJson(),
  };
}

final class UpdateScheduledMessageRequest {
  const UpdateScheduledMessageRequest({
    required this.content,
    required this.schedule,
  });

  final ScheduledMessageContent content;
  final MessageSchedule schedule;

  Map<String, Object?> toJson() => <String, Object?>{
    'content': content.toJson(),
    'schedule': schedule.toJson(),
  };
}

final class ScheduleSendNowReceipt {
  const ScheduleSendNowReceipt({
    required this.scheduleId,
    required this.occurrenceSequence,
    required this.messageId,
    required this.sentAt,
  });

  final String scheduleId;
  final int occurrenceSequence;
  final String messageId;
  final DateTime sentAt;

  factory ScheduleSendNowReceipt.fromJson(Map<String, Object?> json) =>
      ScheduleSendNowReceipt(
        scheduleId: _string(json, 'schedule_id'),
        occurrenceSequence: _integer(json, 'occurrence_sequence'),
        messageId: _string(json, 'message_id'),
        sentAt: DateTime.parse(_string(json, 'sent_at')).toUtc(),
      );
}

abstract interface class ScheduledMessageService {
  Future<ScheduledMessagingCapabilities> fetchCapabilities();

  Future<ScheduledMessage> create(CreateScheduledMessageRequest request);

  Future<ScheduledMessage> update({
    required String scheduleId,
    required UpdateScheduledMessageRequest request,
    required int expectedVersion,
  });

  Future<void> delete({
    required String scheduleId,
    required int expectedVersion,
  });

  Future<ScheduledMessage> pause(String scheduleId);
  Future<ScheduledMessage> resume(String scheduleId);
  Future<ScheduledMessage> skipNext(String scheduleId);
  Future<ScheduleSendNowReceipt> sendNow(String scheduleId);
  Future<List<ScheduledMessage>> fetch({String? chatId});

  /// Backend-authoritative preview using the same tz database as the worker.
  Future<List<DateTime>> previewOccurrences({
    required MessageSchedule schedule,
    required int count,
  });

  Future<ScheduledMessage> snoozeReminder({
    required String scheduleId,
    required DateTime until,
  });
}

/// Safe default when the repository contains UI before a backend deployment.
/// It never pretends that a future action was registered.
final class UnsupportedScheduledMessageService
    implements ScheduledMessageService {
  const UnsupportedScheduledMessageService();

  Never _unsupported() => throw const ScheduledServiceException(
    ScheduledServiceErrorCode.unsupported,
    'Backend scheduling capability is not available',
  );

  @override
  Future<ScheduledMessagingCapabilities> fetchCapabilities() async =>
      const ScheduledMessagingCapabilities.unavailable();
  @override
  Future<ScheduledMessage> create(
    CreateScheduledMessageRequest request,
  ) async => _unsupported();
  @override
  Future<void> delete({
    required String scheduleId,
    required int expectedVersion,
  }) async => _unsupported();
  @override
  Future<List<ScheduledMessage>> fetch({String? chatId}) async =>
      const <ScheduledMessage>[];
  @override
  Future<ScheduledMessage> pause(String scheduleId) async => _unsupported();
  @override
  Future<List<DateTime>> previewOccurrences({
    required MessageSchedule schedule,
    required int count,
  }) async => _unsupported();
  @override
  Future<ScheduledMessage> resume(String scheduleId) async => _unsupported();
  @override
  Future<ScheduleSendNowReceipt> sendNow(String scheduleId) async =>
      _unsupported();
  @override
  Future<ScheduledMessage> skipNext(String scheduleId) async => _unsupported();
  @override
  Future<ScheduledMessage> snoozeReminder({
    required String scheduleId,
    required DateTime until,
  }) async => _unsupported();
  @override
  Future<ScheduledMessage> update({
    required String scheduleId,
    required UpdateScheduledMessageRequest request,
    required int expectedVersion,
  }) async => _unsupported();
}

abstract interface class ScheduledMessageTransport {
  Future<ScheduledTransportResponse> request({
    required String method,
    required String path,
    Map<String, Object?>? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
  });
}

final class ScheduledTransportResponse {
  const ScheduledTransportResponse({
    required this.statusCode,
    this.body,
    this.headers = const <String, String>{},
  });

  final int statusCode;
  final Object? body;
  final Map<String, String> headers;
}

final class DioScheduledMessageTransport implements ScheduledMessageTransport {
  const DioScheduledMessageTransport(this.dio);
  final Dio dio;

  @override
  Future<ScheduledTransportResponse> request({
    required String method,
    required String path,
    Map<String, Object?>? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
  }) async {
    try {
      final response = await dio.request<Object?>(
        path,
        data: body,
        queryParameters: query,
        options: Options(method: method, headers: headers),
      );
      return ScheduledTransportResponse(
        statusCode: response.statusCode ?? 500,
        body: response.data,
        headers: <String, String>{
          for (final entry in response.headers.map.entries)
            entry.key: entry.value.join(','),
        },
      );
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) {
        throw const ScheduledServiceException(
          ScheduledServiceErrorCode.cancelled,
          'Request cancelled',
        );
      }
      final response = error.response;
      if (response != null) {
        return ScheduledTransportResponse(
          statusCode: response.statusCode ?? 500,
          body: response.data,
        );
      }
      throw ScheduledServiceException(
        ScheduledServiceErrorCode.offline,
        error.type.name,
      );
    }
  }
}

final class HttpScheduledMessageService implements ScheduledMessageService {
  const HttpScheduledMessageService({
    required this.transport,
    this.basePath = '/v1/scheduled-messages',
  });

  final ScheduledMessageTransport transport;
  final String basePath;

  @override
  Future<ScheduledMessagingCapabilities> fetchCapabilities() async {
    final response = await transport.request(
      method: 'GET',
      path: '$basePath/capabilities',
    );
    if (response.statusCode == 404 || response.statusCode == 501) {
      return const ScheduledMessagingCapabilities.unavailable();
    }
    final body = _expectSuccessMap(response);
    return ScheduledMessagingCapabilities.fromJson(body);
  }

  @override
  Future<ScheduledMessage> create(CreateScheduledMessageRequest request) async {
    final response = await transport.request(
      method: 'POST',
      path: basePath,
      body: request.toJson(),
      headers: <String, String>{'Idempotency-Key': request.clientRequestId},
    );
    return ScheduledMessage.fromJson(_expectSuccessMap(response));
  }

  @override
  Future<ScheduledMessage> update({
    required String scheduleId,
    required UpdateScheduledMessageRequest request,
    required int expectedVersion,
  }) async {
    final response = await transport.request(
      method: 'PATCH',
      path: '$basePath/${Uri.encodeComponent(scheduleId)}',
      body: request.toJson(),
      headers: <String, String>{'If-Match': expectedVersion.toString()},
    );
    return ScheduledMessage.fromJson(_expectSuccessMap(response));
  }

  @override
  Future<void> delete({
    required String scheduleId,
    required int expectedVersion,
  }) async {
    final response = await transport.request(
      method: 'DELETE',
      path: '$basePath/${Uri.encodeComponent(scheduleId)}',
      headers: <String, String>{'If-Match': expectedVersion.toString()},
    );
    _expectSuccess(response);
  }

  @override
  Future<ScheduledMessage> pause(String scheduleId) =>
      _postAction(scheduleId, 'pause');
  @override
  Future<ScheduledMessage> resume(String scheduleId) =>
      _postAction(scheduleId, 'resume');
  @override
  Future<ScheduledMessage> skipNext(String scheduleId) =>
      _postAction(scheduleId, 'skip-next');

  @override
  Future<ScheduleSendNowReceipt> sendNow(String scheduleId) async {
    final response = await transport.request(
      method: 'POST',
      path: '$basePath/${Uri.encodeComponent(scheduleId)}/send-now',
    );
    return ScheduleSendNowReceipt.fromJson(_expectSuccessMap(response));
  }

  @override
  Future<List<ScheduledMessage>> fetch({String? chatId}) async {
    final response = await transport.request(
      method: 'GET',
      path: basePath,
      query: <String, Object?>{'chat_id': ?chatId},
    );
    final body = _expectSuccess(response);
    final raw = body is Map ? body['items'] : body;
    if (raw is! List) {
      throw const ScheduledServiceException(
        ScheduledServiceErrorCode.malformedResponse,
        'Expected scheduled message list',
      );
    }
    return List<ScheduledMessage>.unmodifiable(
      raw.whereType<Map>().map(
        (item) => ScheduledMessage.fromJson(<String, Object?>{
          for (final entry in item.entries) entry.key.toString(): entry.value,
        }),
      ),
    );
  }

  @override
  Future<List<DateTime>> previewOccurrences({
    required MessageSchedule schedule,
    required int count,
  }) async {
    final response = await transport.request(
      method: 'POST',
      path: '$basePath/preview-occurrences',
      body: <String, Object?>{'schedule': schedule.toJson(), 'count': count},
    );
    final body = _expectSuccess(response);
    final raw = body is Map ? body['occurrences'] : body;
    if (raw is! List) {
      throw const ScheduledServiceException(
        ScheduledServiceErrorCode.malformedResponse,
        'Expected occurrence list',
      );
    }
    return List.unmodifiable(
      raw.whereType<String>().map((item) => DateTime.parse(item).toUtc()),
    );
  }

  @override
  Future<ScheduledMessage> snoozeReminder({
    required String scheduleId,
    required DateTime until,
  }) async {
    final response = await transport.request(
      method: 'POST',
      path: '$basePath/${Uri.encodeComponent(scheduleId)}/snooze',
      body: <String, Object?>{'until': until.toUtc().toIso8601String()},
    );
    return ScheduledMessage.fromJson(_expectSuccessMap(response));
  }

  Future<ScheduledMessage> _postAction(String scheduleId, String action) async {
    final response = await transport.request(
      method: 'POST',
      path: '$basePath/${Uri.encodeComponent(scheduleId)}/$action',
    );
    return ScheduledMessage.fromJson(_expectSuccessMap(response));
  }

  Map<String, Object?> _expectSuccessMap(ScheduledTransportResponse response) {
    final body = _expectSuccess(response);
    if (body is! Map) {
      throw const ScheduledServiceException(
        ScheduledServiceErrorCode.malformedResponse,
        'Expected response object',
      );
    }
    return <String, Object?>{
      for (final entry in body.entries) entry.key.toString(): entry.value,
    };
  }

  Object? _expectSuccess(ScheduledTransportResponse response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.body;
    }
    final body = response.body;
    final map = body is Map
        ? <String, Object?>{
            for (final entry in body.entries) entry.key.toString(): entry.value,
          }
        : const <String, Object?>{};
    final message = map['message'] as String? ?? 'Scheduling request failed';
    final serverSchedule = map['current'] is Map
        ? ScheduledMessage.fromJson(<String, Object?>{
            for (final entry in (map['current'] as Map).entries)
              entry.key.toString(): entry.value,
          })
        : null;
    final code = switch (response.statusCode) {
      401 => ScheduledServiceErrorCode.unauthorized,
      403 => ScheduledServiceErrorCode.forbidden,
      404 => ScheduledServiceErrorCode.notFound,
      409 || 412 => ScheduledServiceErrorCode.conflict,
      413 || 422 => ScheduledServiceErrorCode.validation,
      429 => ScheduledServiceErrorCode.rateLimited,
      501 => ScheduledServiceErrorCode.unsupported,
      _ => ScheduledServiceErrorCode.server,
    };
    throw ScheduledServiceException(
      code,
      message,
      serverSchedule: serverSchedule,
      retryAfter: _retryAfter(response.headers['retry-after']),
    );
  }

  static Duration? _retryAfter(String? raw) {
    final seconds = int.tryParse(raw ?? '');
    return seconds == null ? null : Duration(seconds: seconds);
  }
}

String _string(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('Missing string: $key');
}

int _integer(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is num) return value.toInt();
  throw FormatException('Missing integer: $key');
}
