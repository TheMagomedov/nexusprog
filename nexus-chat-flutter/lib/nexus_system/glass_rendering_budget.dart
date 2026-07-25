import 'package:flutter/foundation.dart';

enum NexusGlassQuality { dynamic, simplified, solid }

enum NexusThermalState { nominal, fair, serious, critical }

@immutable
class GlassRenderingSnapshot {
  const GlassRenderingSnapshot({
    required this.quality,
    required this.largeSheets,
    required this.controls,
    required this.containers,
  });

  final NexusGlassQuality quality;
  final int largeSheets;
  final int controls;
  final int containers;
}

class GlassRenderingLease {
  GlassRenderingLease._({
    required this.id,
    required this.granted,
    required this.quality,
    required VoidCallback release,
  }) : _release = release;

  final String id;
  final bool granted;
  final NexusGlassQuality quality;
  final VoidCallback _release;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _release();
  }
}

class GlassRenderingBudget extends ChangeNotifier {
  GlassRenderingBudget({this.maxLargeSheets = 1, this.maxControls = 8});

  final int maxLargeSheets;
  final int maxControls;
  final Map<String, ({bool large, String? container})> _leases = {};
  bool _lowPowerMode = false;
  bool _reduceTransparency = false;
  NexusThermalState _thermalState = NexusThermalState.nominal;

  NexusGlassQuality get quality {
    if (_reduceTransparency || _thermalState == NexusThermalState.critical) {
      return NexusGlassQuality.solid;
    }
    if (_lowPowerMode ||
        _thermalState == NexusThermalState.serious ||
        _thermalState == NexusThermalState.fair) {
      return NexusGlassQuality.simplified;
    }
    return NexusGlassQuality.dynamic;
  }

  GlassRenderingSnapshot get snapshot {
    final containers = _leases.values
        .map((value) => value.container)
        .whereType<String>()
        .toSet();
    return GlassRenderingSnapshot(
      quality: quality,
      largeSheets: _leases.values.where((value) => value.large).length,
      controls: _effectiveControlCount,
      containers: containers.length,
    );
  }

  int get _effectiveControlCount {
    final standalone = _leases.values
        .where((value) => !value.large && value.container == null)
        .length;
    final containers = _leases.values
        .where((value) => !value.large)
        .map((value) => value.container)
        .whereType<String>()
        .toSet()
        .length;
    return standalone + containers;
  }

  GlassRenderingLease acquire({
    required String id,
    bool largeSheet = false,
    String? containerId,
  }) {
    if (id.trim().isEmpty) throw ArgumentError.value(id, 'id');
    final existing = _leases[id];
    if (existing != null) {
      return GlassRenderingLease._(
        id: id,
        granted: true,
        quality: quality,
        release: () => release(id),
      );
    }
    final largeCount = _leases.values.where((value) => value.large).length;
    final nextControlCount =
        !largeSheet &&
            containerId != null &&
            _leases.values.any((value) => value.container == containerId)
        ? _effectiveControlCount
        : _effectiveControlCount + (largeSheet ? 0 : 1);
    final granted = largeSheet
        ? largeCount < maxLargeSheets
        : nextControlCount <= maxControls;
    if (granted) {
      _leases[id] = (large: largeSheet, container: containerId);
      notifyListeners();
    }
    return GlassRenderingLease._(
      id: id,
      granted: granted,
      quality: granted ? quality : NexusGlassQuality.solid,
      release: () => release(id),
    );
  }

  void release(String id) {
    if (_leases.remove(id) != null) notifyListeners();
  }

  void updateEnvironment({
    bool? lowPowerMode,
    bool? reduceTransparency,
    NexusThermalState? thermalState,
  }) {
    final nextLowPower = lowPowerMode ?? _lowPowerMode;
    final nextReduceTransparency = reduceTransparency ?? _reduceTransparency;
    final nextThermal = thermalState ?? _thermalState;
    if (nextLowPower == _lowPowerMode &&
        nextReduceTransparency == _reduceTransparency &&
        nextThermal == _thermalState) {
      return;
    }
    _lowPowerMode = nextLowPower;
    _reduceTransparency = nextReduceTransparency;
    _thermalState = nextThermal;
    notifyListeners();
  }

  void clear() {
    if (_leases.isEmpty) return;
    _leases.clear();
    notifyListeners();
  }
}
