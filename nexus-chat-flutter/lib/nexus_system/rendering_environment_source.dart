import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'glass_rendering_budget.dart';

@immutable
class NexusRenderingEnvironment {
  const NexusRenderingEnvironment({
    required this.lowPowerMode,
    required this.reduceTransparency,
    required this.thermalState,
  });

  static const neutral = NexusRenderingEnvironment(
    lowPowerMode: false,
    reduceTransparency: false,
    thermalState: NexusThermalState.nominal,
  );

  final bool lowPowerMode;
  final bool reduceTransparency;
  final NexusThermalState thermalState;

  /// Returns null for incomplete/malformed platform events so a broken native
  /// payload can never overwrite the last known production environment.
  static NexusRenderingEnvironment? tryParse(Object? event) {
    if (event is! Map) return null;
    final lowPowerMode = _strictBool(event['lowPowerMode']);
    final reduceTransparency = _strictBool(event['reduceTransparency']);
    final thermalState = _thermalState(event['thermalState']);
    if (lowPowerMode == null ||
        reduceTransparency == null ||
        thermalState == null) {
      return null;
    }
    return NexusRenderingEnvironment(
      lowPowerMode: lowPowerMode,
      reduceTransparency: reduceTransparency,
      thermalState: thermalState,
    );
  }

  static bool? _strictBool(Object? value) {
    if (value is bool) return value;
    if (value is num && (value == 0 || value == 1)) return value == 1;
    return null;
  }

  static NexusThermalState? _thermalState(Object? value) {
    if (value is num) {
      if (!value.isFinite || value != value.toInt()) return null;
      return switch (value.toInt()) {
        0 => NexusThermalState.nominal,
        1 => NexusThermalState.fair,
        2 => NexusThermalState.serious,
        3 => NexusThermalState.critical,
        // A future native thermal level is treated conservatively.
        _ => NexusThermalState.serious,
      };
    }
    if (value is! String) return null;
    return switch (value.trim().toLowerCase()) {
      'nominal' => NexusThermalState.nominal,
      'fair' => NexusThermalState.fair,
      'serious' => NexusThermalState.serious,
      'critical' => NexusThermalState.critical,
      // The Swift bridge also uses `unknown` for future OS enum cases.
      'unknown' => NexusThermalState.serious,
      _ => null,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NexusRenderingEnvironment &&
          lowPowerMode == other.lowPowerMode &&
          reduceTransparency == other.reduceTransparency &&
          thermalState == other.thermalState;

  @override
  int get hashCode =>
      Object.hash(lowPowerMode, reduceTransparency, thermalState);
}

abstract interface class NexusRenderingEnvironmentSource {
  Stream<NexusRenderingEnvironment> get changes;
}

/// Production source for the narrow iOS glass-rendering EventChannel.
///
/// Other platforms receive one neutral value and do not create a platform
/// channel. [events] and [platform] keep parsing/lifecycle tests deterministic.
class NexusPlatformRenderingEnvironmentSource
    implements NexusRenderingEnvironmentSource {
  const NexusPlatformRenderingEnvironmentSource({
    @visibleForTesting Stream<Object?>? events,
    @visibleForTesting TargetPlatform? platform,
    @visibleForTesting bool? isWeb,
  }) : _events = events,
       _platform = platform,
       _isWeb = isWeb;

  static const channelName = 'com.nexus/glass_environment';
  static const EventChannel _channel = EventChannel(channelName);

  final Stream<Object?>? _events;
  final TargetPlatform? _platform;
  final bool? _isWeb;

  bool get _supportsNativeIOS =>
      !(_isWeb ?? kIsWeb) &&
      (_platform ?? defaultTargetPlatform) == TargetPlatform.iOS;

  @override
  Stream<NexusRenderingEnvironment> get changes {
    if (!_supportsNativeIOS) {
      return Stream<NexusRenderingEnvironment>.value(
        NexusRenderingEnvironment.neutral,
      );
    }
    final rawEvents = _events ?? _channel.receiveBroadcastStream();
    return rawEvents
        .map(NexusRenderingEnvironment.tryParse)
        .where((environment) => environment != null)
        .cast<NexusRenderingEnvironment>()
        .distinct();
  }
}
