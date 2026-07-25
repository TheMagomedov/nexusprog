import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/story.dart';
import 'package:nexus_chat/services/story_service.dart';

final class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions request) handler;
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

ResponseBody _json(int statusCode, Object? body) => ResponseBody.fromBytes(
  utf8.encode(jsonEncode(body)),
  statusCode,
  headers: <String, List<String>>{
    Headers.contentTypeHeader: <String>[Headers.jsonContentType],
  },
);

({StoryService service, _RecordingAdapter adapter}) _fixture() {
  final adapter = _RecordingAdapter(
    (_) async => _json(201, <String, Object?>{
      'id': 'story-1',
      'user_id': 'owner-1',
      'media_type': 'image',
      'created_at': '2026-07-14T09:00:00Z',
      'expires_at': '2026-07-15T09:00:00Z',
    }),
  );
  final dio = Dio(
    BaseOptions(baseUrl: 'https://api.nexus.test', validateStatus: (_) => true),
  )..httpClientAdapter = adapter;
  return (service: StoryService(dio: dio), adapter: adapter);
}

Map<String, dynamic> _payload(_RecordingAdapter adapter) {
  expect(adapter.requests, hasLength(1));
  final request = adapter.requests.single;
  expect(request.method, 'POST');
  expect(request.path, '/stories/');
  return (request.data as Map).cast<String, dynamic>();
}

void main() {
  group('StoryService.createStory audience payload', () {
    const cases =
        <
          ({
            String label,
            String audience,
            List<String> included,
            List<String> excluded,
          })
        >[
          (
            label: 'everyone',
            audience: 'public',
            included: <String>[],
            excluded: <String>['blocked-1'],
          ),
          (
            label: 'contacts',
            audience: 'contacts',
            included: <String>['external-1'],
            excluded: <String>['contact-1', 'contact-2'],
          ),
          (
            label: 'close friends',
            audience: 'close_friends',
            included: <String>[],
            excluded: <String>['close-friend-1'],
          ),
          (
            label: 'selected contacts',
            audience: 'selected',
            included: <String>['selected-1', 'selected-2'],
            excluded: <String>['selected-2'],
          ),
        ];

    for (final testCase in cases) {
      test('${testCase.label} preserves inclusions and exclusions', () async {
        final fixture = _fixture();

        await fixture.service.createStory(
          mediaType: 'image',
          audience: StoryAudienceDraft(
            audience: testCase.audience,
            includeUserIds: testCase.included,
            excludeUserIds: testCase.excluded,
          ),
        );

        final payload = _payload(fixture.adapter);
        expect(payload['audience'], testCase.audience);
        if (testCase.included.isEmpty) {
          expect(payload.containsKey('include_user_ids'), isFalse);
        } else {
          expect(payload['include_user_ids'], testCase.included);
        }
        if (testCase.excluded.isEmpty) {
          expect(payload.containsKey('exclude_user_ids'), isFalse);
        } else {
          expect(payload['exclude_user_ids'], testCase.excluded);
        }
      });
    }
  });

  test('temporary lifetime is clamped to the supported 6...48 hours', () async {
    for (final testCase in <({int requested, int expected})>[
      (requested: -12, expected: 6),
      (requested: 6, expected: 6),
      (requested: 37, expected: 37),
      (requested: 48, expected: 48),
      (requested: 120, expected: 48),
    ]) {
      final fixture = _fixture();

      await fixture.service.createStory(
        mediaType: 'image',
        expiresInHours: testCase.requested,
      );

      expect(
        _payload(fixture.adapter)['expires_in_hours'],
        testCase.expected,
        reason: 'requested ${testCase.requested} hours',
      );
    }
  });

  test('profile permanent omits expiry and always pins the story', () async {
    final fixture = _fixture();

    await fixture.service.createStory(
      mediaType: 'video',
      expiresInHours: 12,
      profilePermanent: true,
      pinToProfile: false,
    );

    final payload = _payload(fixture.adapter);
    expect(payload['profile_permanent'], isTrue);
    expect(payload['pin_to_profile'], isTrue);
    expect(payload.containsKey('expires_in_hours'), isFalse);
  });

  test('reply and sharing permissions are sent independently', () async {
    final fixture = _fixture();

    await fixture.service.createStory(
      mediaType: 'image',
      allowReplies: false,
      allowSharing: false,
    );

    final payload = _payload(fixture.adapter);
    expect(payload['allow_replies'], isFalse);
    expect(payload['allow_sharing'], isFalse);
  });

  test('video mute, cover time, and editable overlays reach backend', () async {
    final fixture = _fixture();
    final overlays = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'overlay-1',
        'kind': 'text',
        'normalized_frame': <String, double>{
          'x': 0.1,
          'y': 0.2,
          'width': 0.6,
          'height': 0.1,
        },
        'rotation': 0.15,
        'scale': 1.2,
        'z_index': 3,
      },
    ];

    await fixture.service.createStory(
      mediaUrl: ' https://cdn.nexus.test/story.mp4 ',
      mediaType: ' VIDEO ',
      durationSeconds: 28,
      muted: true,
      coverTimeSeconds: 4.25,
      overlays: overlays,
    );

    final payload = _payload(fixture.adapter);
    expect(payload['media_url'], 'https://cdn.nexus.test/story.mp4');
    expect(payload['media_type'], 'video');
    expect(payload['duration_seconds'], 28);
    expect(payload['muted'], isTrue);
    expect(payload['cover_time_seconds'], 4.25);
    expect(payload['overlays'], overlays);
  });
}
