import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/attachments/delegates/nexus_ios_location_attachment_delegate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'parses current location without retaining native-only fields',
    () async {
      final gateway = _FakeLocationGateway(<String, Object?>{
        'currentLocation': <String, Object?>{
          'id': 'current',
          'name': 'Current Location',
          'latitude': 55.7558,
          'longitude': 37.6173,
          'address': 'Moscow',
          'horizontal_accuracy': 42.0,
          'reduced_accuracy': true,
        },
      });
      final delegate = NexusIOSLocationAttachmentDelegate(gateway: gateway);

      final place = await delegate.currentLocation();

      expect(place?.id, 'current');
      expect(place?.name, 'Current Location');
      expect(place?.latitude, 55.7558);
      expect(place?.address, 'Moscow');
      expect(place?.toJson(), isNot(contains('horizontal_accuracy')));
      expect(place?.toJson(), isNot(contains('reduced_accuracy')));
    },
  );

  test(
    'nearby request clamps limits and removes malformed duplicates',
    () async {
      final gateway = _FakeLocationGateway(<String, Object?>{
        'nearbyPlaces': <Object?>[
          <String, Object?>{
            'id': 'one',
            'name': 'One',
            'latitude': 51.5,
            'longitude': -0.12,
            'distance_meters': 11.7,
          },
          <String, Object?>{
            'id': 'one',
            'name': 'Duplicate',
            'latitude': 51.6,
            'longitude': -0.13,
          },
          <String, Object?>{
            'id': 'invalid',
            'name': 'Invalid',
            'latitude': 1000,
            'longitude': -0.13,
          },
        ],
      });
      final delegate = NexusIOSLocationAttachmentDelegate(
        gateway: gateway,
        nearbyRadiusMeters: 100000,
        maxResults: 100,
      );

      final places = await delegate.nearbyPlaces();

      expect(places, hasLength(1));
      expect(places.single.distanceMeters, 12);
      expect(gateway.lastMethod, 'nearbyPlaces');
      expect(gateway.lastArguments, <String, Object?>{
        'radius_meters': 10000,
        'limit': 30,
      });
    },
  );

  test(
    'search trims query and an empty query never invokes native code',
    () async {
      final gateway = _FakeLocationGateway(<String, Object?>{
        'searchPlaces': <Object?>[
          <String, Object?>{
            'name': 'Cafe',
            'latitude': '48.856600',
            'longitude': '2.352200',
          },
        ],
      });
      final delegate = NexusIOSLocationAttachmentDelegate(gateway: gateway);

      expect(await delegate.searchPlaces('   '), isEmpty);
      expect(gateway.invocationCount, 0);

      final places = await delegate.searchPlaces('  cafe  ');
      expect(places.single.id, '48.856600,2.352200');
      expect(gateway.lastArguments?['query'], 'cafe');
    },
  );

  test('sanitizes PlatformException details', () async {
    final delegate = NexusIOSLocationAttachmentDelegate(
      gateway: _ThrowingLocationGateway(
        PlatformException(
          code: 'location_permission_denied',
          message: 'Permission denied',
          details: <String, Object?>{
            'latitude': 55.7558,
            'provider_debug': 'must-not-leak',
          },
        ),
      ),
    );

    await expectLater(
      delegate.currentLocation(),
      throwsA(
        isA<NexusLocationDelegateException>()
            .having((error) => error.code, 'code', 'location_permission_denied')
            .having(
              (error) => error.toString(),
              'message',
              isNot(contains('55.7558')),
            )
            .having(
              (error) => error.toString(),
              'details',
              isNot(contains('must-not-leak')),
            ),
      ),
    );
  });
}

final class _FakeLocationGateway implements NexusLocationPlatformGateway {
  _FakeLocationGateway(this.responses);

  final Map<String, Object?> responses;
  String? lastMethod;
  Map<String, Object?>? lastArguments;
  int invocationCount = 0;

  @override
  Future<Object?> invoke(
    String method, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]) async {
    invocationCount += 1;
    lastMethod = method;
    lastArguments = arguments;
    return responses[method];
  }
}

final class _ThrowingLocationGateway implements NexusLocationPlatformGateway {
  const _ThrowingLocationGateway(this.error);

  final Object error;

  @override
  Future<Object?> invoke(
    String method, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]) async {
    throw error;
  }
}
