import 'package:flutter/services.dart';

import '../modules/location_attachment_module.dart';

abstract interface class NexusLocationPlatformGateway {
  Future<Object?> invoke(
    String method, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]);
}

final class MethodChannelNexusLocationGateway
    implements NexusLocationPlatformGateway {
  const MethodChannelNexusLocationGateway();

  static const MethodChannel _channel = MethodChannel(
    'com.nexus/attachment_location',
  );

  @override
  Future<Object?> invoke(
    String method, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]) {
    return _channel.invokeMethod<Object?>(method, arguments);
  }
}

final class NexusLocationDelegateException implements Exception {
  const NexusLocationDelegateException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'NexusLocationDelegateException($code, $message)';
}

/// iOS CoreLocation/MapKit implementation for the attachment location module.
///
/// Coordinates are requested only in response to an explicit module action,
/// are never persisted here, and are not printed in errors or diagnostics.
final class NexusIOSLocationAttachmentDelegate
    implements LocationAttachmentDelegate {
  const NexusIOSLocationAttachmentDelegate({
    NexusLocationPlatformGateway gateway =
        const MethodChannelNexusLocationGateway(),
    this.nearbyRadiusMeters = 2200,
    this.maxResults = 20,
  }) : _gateway = gateway;

  final NexusLocationPlatformGateway _gateway;
  final int nearbyRadiusMeters;
  final int maxResults;

  @override
  Future<ShareablePlace?> currentLocation() async {
    final raw = await _invoke('currentLocation');
    return _parsePlace(raw);
  }

  @override
  Future<List<ShareablePlace>> nearbyPlaces() async {
    final raw = await _invoke('nearbyPlaces', <String, Object?>{
      'radius_meters': nearbyRadiusMeters.clamp(250, 10000),
      'limit': maxResults.clamp(1, 30),
    });
    return _parsePlaces(raw);
  }

  @override
  Future<List<ShareablePlace>> searchPlaces(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return const <ShareablePlace>[];
    final raw = await _invoke('searchPlaces', <String, Object?>{
      'query': clean,
      'limit': maxResults.clamp(1, 30),
    });
    return _parsePlaces(raw);
  }

  Future<Object?> _invoke(
    String method, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]) async {
    try {
      return await _gateway.invoke(method, arguments);
    } on PlatformException catch (error) {
      // Do not forward native details: they may include provider diagnostics.
      throw NexusLocationDelegateException(
        error.code,
        error.message ?? 'Location service is unavailable',
      );
    } on MissingPluginException {
      throw const NexusLocationDelegateException(
        'location_bridge_unavailable',
        'Location service is not available on this platform',
      );
    }
  }

  static List<ShareablePlace> _parsePlaces(Object? raw) {
    if (raw is! List) return const <ShareablePlace>[];
    final places = <ShareablePlace>[];
    final seen = <String>{};
    for (final value in raw) {
      final place = _parsePlace(value);
      if (place != null && seen.add(place.id)) places.add(place);
    }
    return List<ShareablePlace>.unmodifiable(places);
  }

  static ShareablePlace? _parsePlace(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.map<String, Object?>(
      (key, value) => MapEntry(key.toString(), value),
    );
    final latitude = _finiteDouble(map['latitude']);
    final longitude = _finiteDouble(map['longitude']);
    if (latitude == null ||
        longitude == null ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      return null;
    }

    final name = map['name']?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    final nativeId = map['id']?.toString().trim() ?? '';
    final id = nativeId.isNotEmpty
        ? nativeId
        : '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}';
    final address = map['address']?.toString().trim();
    final distance = _finiteDouble(map['distance_meters']);

    return ShareablePlace(
      id: id,
      name: name,
      latitude: latitude,
      longitude: longitude,
      address: address == null || address.isEmpty ? null : address,
      distanceMeters: distance == null || distance < 0
          ? null
          : distance.round(),
    );
  }

  static double? _finiteDouble(Object? value) {
    final parsed = switch (value) {
      num number => number.toDouble(),
      String string => double.tryParse(string),
      _ => null,
    };
    return parsed != null && parsed.isFinite ? parsed : null;
  }
}
