import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/ephemeral_media/ephemeral_media.dart';

final class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(int status, Object? body) => ResponseBody.fromBytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);

Dio _dioWith(_RecordingAdapter adapter) {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://api.example.test',
      validateStatus: (status) => status != null && status < 600,
    ),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

void main() {
  test(
    'open lease sends stable idempotency headers and parses strictly',
    () async {
      final adapter = _RecordingAdapter((_) async {
        return _jsonResponse(200, <String, Object?>{
          'lease_id': 'lease-1',
          'encrypted_url': 'https://cdn.example.test/cipher.bin',
          'wrapped_key': 'wrapped-key',
          'key_id': 'key-1',
          'policy': <String, Object?>{'type': 'timed', 'seconds': 10},
          'lease_expires_at': '2026-07-14T12:01:00Z',
          'server_deadline': null,
          'version': 4,
          'contract_revision': 2,
        });
      });
      final service = DioEphemeralMediaLeaseService(dio: _dioWith(adapter));

      final lease = await service.requestOpenLease(
        messageId: 'message/with slash',
        deviceSessionId: 'device-1',
        idempotencyKey: 'idempotency-key-0001',
        expectedMessageVersion: 4,
      );

      expect(lease.leaseId, 'lease-1');
      expect(lease.policy, TimedEphemeralPolicy(10));
      expect(lease.serverDeadline, isNull);
      final request = adapter.requests.single;
      expect(
        request.path,
        '/ephemeral-media/message%2Fwith%20slash/open-lease',
      );
      expect(request.headers['Idempotency-Key'], 'idempotency-key-0001');
      expect(request.headers['X-Nexus-Operation'], 'open_lease');
      expect(request.data, <String, Object?>{
        'device_session_id': 'device-1',
        'expected_message_version': 4,
      });
    },
  );

  test('open lease rejects HTTP URLs and incomplete revision 2 payloads', () {
    final insecure = <String, Object?>{
      'lease_id': 'lease-1',
      'encrypted_url': 'http://cdn.example.test/cipher.bin',
      'wrapped_key': 'wrapped-key',
      'policy': <String, Object?>{'type': 'timed', 'seconds': 10},
      'server_deadline': '2026-07-14T12:00:10Z',
      'version': 1,
    };
    expect(
      () => EphemeralOpenLease.fromJson(insecure),
      throwsA(
        isA<EphemeralProtocolException>().having(
          (error) => error.code,
          'code',
          'invalid_encrypted_url',
        ),
      ),
    );

    final timedWithoutViewingDeadline = Map<String, Object?>.of(insecure)
      ..['encrypted_url'] = 'https://cdn.example.test/cipher.bin'
      ..remove('server_deadline');
    expect(
      EphemeralOpenLease.fromJson(timedWithoutViewingDeadline).serverDeadline,
      isNull,
    );

    final missingLeaseExpiry = Map<String, Object?>.of(
      timedWithoutViewingDeadline,
    )..['contract_revision'] = 2;
    expect(
      () => EphemeralOpenLease.fromJson(missingLeaseExpiry),
      throwsA(isA<EphemeralProtocolException>()),
    );
  });

  test(
    'view-started sends monotonic first-frame tick and returns deadline',
    () async {
      final adapter = _RecordingAdapter((_) async {
        return _jsonResponse(200, <String, Object?>{
          'state': 'viewing',
          'server_started_at': '2026-07-14T12:00:00Z',
          'server_deadline': '2026-07-14T12:00:10Z',
          'version': 5,
          'contract_revision': 2,
        });
      });
      final service = DioEphemeralMediaLeaseService(dio: _dioWith(adapter));

      final receipt = await service.confirmViewStarted(
        messageId: 'message-1',
        leaseId: 'lease-1',
        firstFrameClientMonotonic: const Duration(milliseconds: 8421834),
        idempotencyKey: 'idempotency-key-0006',
      );

      expect(receipt.version, 5);
      expect(receipt.serverDeadline, DateTime.utc(2026, 7, 14, 12, 0, 10));
      expect(adapter.requests.single.data, <String, Object?>{
        'lease_id': 'lease-1',
        'first_frame_client_monotonic_ms': 8421834,
      });
    },
  );

  test('security event sends no device fingerprint', () async {
    final adapter = _RecordingAdapter((_) async => _jsonResponse(204, null));
    final dio = _dioWith(adapter);
    final leaseService = DioEphemeralMediaLeaseService(dio: dio);
    final securityService = DioEphemeralMediaSecurityEventService(dio: dio);

    await leaseService.markConsumed(
      messageId: 'message-1',
      leaseId: 'lease-1',
      reason: EphemeralConsumeReason.screenshot,
      idempotencyKey: 'idempotency-key-0002',
    );
    await securityService.recordSecurityEvent(
      messageId: 'message-1',
      leaseId: 'lease-1',
      type: EphemeralSecurityEventType.screenshotDetected,
      occurredAt: DateTime.utc(2026, 7, 14),
      idempotencyKey: 'idempotency-key-0003',
    );

    final securityBody = adapter.requests.last.data! as Map<String, Object?>;
    expect(securityBody['event'], 'screenshot_detected');
    expect(securityBody, isNot(contains('device_model')));
    expect(securityBody, isNot(contains('device_name')));
    expect(securityBody, isNot(contains('encrypted_url')));
  });

  test('arbitrary 409 is not treated as consumed acknowledgement', () async {
    final adapter = _RecordingAdapter(
      (_) async =>
          _jsonResponse(409, <String, Object?>{'code': 'lease_conflict'}),
    );
    final service = DioEphemeralMediaLeaseService(dio: _dioWith(adapter));

    await expectLater(
      service.markConsumed(
        messageId: 'message-1',
        leaseId: 'lease-1',
        reason: EphemeralConsumeReason.viewerClosed,
        idempotencyKey: 'idempotency-key-0007',
        lastKnownVersion: 5,
      ),
      throwsA(
        isA<EphemeralProtocolException>()
            .having((error) => error.code, 'code', 'lease_conflict')
            .having((error) => error.statusCode, 'statusCode', 409),
      ),
    );
  });

  test(
    'HTTP failures expose sanitized code but never response content',
    () async {
      const secretBody = 'wrapped-key-do-not-log';
      final adapter = _RecordingAdapter(
        (_) async =>
            _jsonResponse(403, <String, Object?>{'detail': secretBody}),
      );
      final service = DioEphemeralMediaLeaseService(dio: _dioWith(adapter));

      Object? caught;
      try {
        await service.requestOpenLease(
          messageId: 'message-1',
          deviceSessionId: 'device-1',
          idempotencyKey: 'idempotency-key-0004',
        );
      } on Object catch (error) {
        caught = error;
      }

      expect(caught, isA<EphemeralProtocolException>());
      expect((caught! as EphemeralProtocolException).code, 'not_authorized');
      expect(caught.toString(), isNot(contains(secretBody)));
    },
  );

  test(
    'transport exceptions are sanitized before leaving the service',
    () async {
      const secret = 'https://cdn.example.test/private-token';
      final adapter = _RecordingAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          message: secret,
        );
      });
      final service = DioEphemeralMediaLeaseService(dio: _dioWith(adapter));

      Object? caught;
      try {
        await service.requestOpenLease(
          messageId: 'message-1',
          deviceSessionId: 'device-1',
          idempotencyKey: 'idempotency-key-0005',
        );
      } on Object catch (error) {
        caught = error;
      }

      expect(caught, isA<EphemeralProtocolException>());
      expect((caught! as EphemeralProtocolException).code, 'transport_failed');
      expect(caught.toString(), isNot(contains(secret)));
    },
  );
}
