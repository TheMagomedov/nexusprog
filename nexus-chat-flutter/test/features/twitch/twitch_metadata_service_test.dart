import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/features/twitch/twitch.dart';

void main() {
  const parser = TwitchUrlParser();
  final reference = parser.parse('https://twitch.tv/nexus')!;

  test('uses Nexus backend and never sends a Twitch secret', () async {
    late RequestOptions captured;
    late String body;
    final adapter = _Adapter((options, bytes) async {
      captured = options;
      body = utf8.decode(bytes);
      return _json(<String, Object?>{
        'metadata': <String, Object?>{
          'title': 'Production stream',
          'channel_name': 'Nexus',
          'channel_login': 'nexus',
          'thumbnail_url': 'https://static-cdn.jtvnw.net/preview.jpg',
          'live': true,
          'viewer_count': 42,
        },
      });
    });
    final service = DioTwitchMetadataService(dio: _dio(adapter));

    final metadata = await service.resolve(reference);

    expect(captured.path, '/integrations/twitch/resolve');
    expect(captured.headers['X-Nexus-Integration'], 'twitch');
    expect(body, contains('canonical_url'));
    expect(body.toLowerCase(), isNot(contains('client_secret')));
    expect(metadata.live, isTrue);
    expect(metadata.viewerCount, 42);
  });

  test('deduplicates fresh metadata requests', () async {
    var requests = 0;
    final adapter = _Adapter((_, _) async {
      requests++;
      return _json(<String, Object?>{
        'title': 'Cached',
        'channel_name': 'Nexus',
        'live': false,
      });
    });
    final service = DioTwitchMetadataService(dio: _dio(adapter));

    final first = await service.resolve(reference);
    final second = await service.resolve(reference);

    expect(first, second);
    expect(requests, 1);
  });

  test(
    'status endpoint validates login and parses authoritative state',
    () async {
      final adapter = _Adapter((options, _) async {
        expect(
          options.path,
          '/integrations/twitch/channels/nexus_channel/status',
        );
        return _json(<String, Object?>{
          'live': true,
          'started_at': '2026-07-14T09:00:00Z',
        });
      });
      final service = DioTwitchMetadataService(dio: _dio(adapter));

      final status = await service.currentStatus('Nexus_Channel');

      expect(status.live, isTrue);
      expect(status.startedAt, DateTime.utc(2026, 7, 14, 9));
      await expectLater(
        service.currentStatus('../unsafe'),
        throwsA(isA<TwitchMetadataException>()),
      );
    },
  );
}

typedef _Handler =
    Future<ResponseBody> Function(RequestOptions options, Uint8List body);

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final _Handler handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final builder = BytesBuilder(copy: false);
    if (requestStream != null) {
      await for (final bytes in requestStream) {
        builder.add(bytes);
      }
    }
    return handler(options, builder.takeBytes());
  }
}

Dio _dio(HttpClientAdapter adapter) {
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://api.nexus.test',
      validateStatus: (status) => status != null && status < 600,
    ),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);
