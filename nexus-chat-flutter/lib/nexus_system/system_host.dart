import 'dart:async';

import 'package:flutter/material.dart';

import '../design_system/nexus_glass.dart';
import '../features/integration/nexus_resource_coordinator.dart';
import '../services/media_session_coordinator.dart';
import 'geometry_registry.dart';
import 'glass_rendering_budget.dart';
import 'interaction_coordinator.dart';
import 'overlay_host.dart';
import 'performance_instrumentation.dart';
import 'rendering_environment_source.dart';

typedef NexusMemoryPressureHandler = FutureOr<void> Function();

/// A disposable registration used by caches and media modules that need to
/// release optional resources when iOS sends a memory warning.
class NexusMemoryPressureRegistration {
  NexusMemoryPressureRegistration._(this._dispose);

  VoidCallback? _dispose;

  void dispose() {
    final callback = _dispose;
    _dispose = null;
    callback?.call();
  }
}

/// Shared runtime for Stories, Replies, attachments and send transitions.
///
/// The controller deliberately owns UI arbitration only. Uploads, drafts and
/// voice playback remain owned by their feature services, so rebuilding the
/// application shell cannot cancel persistent work.
class NexusSystemController {
  NexusSystemController({
    NexusOverlayController? overlays,
    NexusInteractionCoordinator? interactions,
    NexusGeometryRegistry? geometry,
    GlassRenderingBudget? glassBudget,
    NexusPerformanceMonitor? performance,
    MediaSessionCoordinator? mediaSessions,
    NexusResourceCoordinator? resources,
  }) : overlays = overlays ?? NexusOverlayController(),
       interactions = interactions ?? NexusInteractionCoordinator(),
       geometry = geometry ?? NexusGeometryRegistry(),
       glassBudget = glassBudget ?? GlassRenderingBudget(),
       performance = performance ?? NexusPerformanceMonitor(),
       mediaSessions = mediaSessions ?? MediaSessionCoordinator.instance,
       resources = resources ?? NexusResourceCoordinator.instance,
       _ownsOverlays = overlays == null,
       _ownsGeometry = geometry == null,
       _ownsGlassBudget = glassBudget == null,
       _ownsPerformance = performance == null {
    _resourceLowPowerMode = this.resources.snapshot.value.lowPowerMode;
    _resourceThermallyConstrained =
        this.resources.snapshot.value.thermallyConstrained;
    this.overlays.addListener(_synchronizeMetrics);
    this.interactions.snapshot.addListener(_synchronizeMetrics);
    this.geometry.addListener(_synchronizeMetrics);
    this.glassBudget.addListener(_synchronizeMetrics);
    this.mediaSessions.debugSnapshot.addListener(_synchronizeMetrics);
    this.resources.snapshot.addListener(_synchronizeMetrics);
    _synchronizeMetrics();
  }

  final NexusOverlayController overlays;
  final NexusInteractionCoordinator interactions;
  final NexusGeometryRegistry geometry;
  final GlassRenderingBudget glassBudget;
  final NexusPerformanceMonitor performance;
  final MediaSessionCoordinator mediaSessions;
  final NexusResourceCoordinator resources;

  final bool _ownsOverlays;
  final bool _ownsGeometry;
  final bool _ownsGlassBudget;
  final bool _ownsPerformance;
  final Map<int, NexusMemoryPressureHandler> _memoryPressureHandlers =
      <int, NexusMemoryPressureHandler>{};
  int _nextMemoryPressureHandler = 0;
  bool _disposed = false;
  bool _resourceLowPowerMode = false;
  bool _resourceThermallyConstrained = false;

  NexusMemoryPressureRegistration registerMemoryPressureHandler(
    NexusMemoryPressureHandler handler,
  ) {
    _ensureUsable();
    final id = _nextMemoryPressureHandler++;
    _memoryPressureHandlers[id] = handler;
    return NexusMemoryPressureRegistration._(
      () => _memoryPressureHandlers.remove(id),
    );
  }

  /// Requests an interaction permit and presents a z-ordered overlay as one
  /// atomic operation. Revoking the permit automatically removes the overlay.
  Future<NexusOverlayLease?> showOverlay({
    required String id,
    required NexusOverlayLayer layer,
    required NexusActivity activity,
    required WidgetBuilder builder,
    bool opaqueForAccessibility = false,
    VoidCallback? onDismiss,
  }) async {
    _ensureUsable();
    final normalizedId = id.trim();
    if (normalizedId.isEmpty) throw ArgumentError.value(id, 'id');
    if (overlays.contains(normalizedId)) overlays.dismiss(normalizedId);
    final permit = await interactions.request(activity);
    if (_disposed) {
      await permit.release();
      return null;
    }
    if (!permit.granted) return null;

    late final NexusOverlayLease lease;
    lease = NexusOverlayLease._(
      id: normalizedId,
      overlays: overlays,
      permit: permit,
    );
    overlays.show(
      NexusOverlaySpec(
        id: normalizedId,
        layer: layer,
        builder: builder,
        opaqueForAccessibility: opaqueForAccessibility,
        onDismiss: () {
          lease._didDismiss();
          onDismiss?.call();
        },
      ),
    );
    lease._startWatchingRevocation();
    return lease;
  }

  Future<void> handleMemoryPressure() async {
    if (_disposed) return;
    final handlers = _memoryPressureHandlers.values.toList(growable: false);
    for (final handler in handlers) {
      try {
        await handler();
      } on Object catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'nexus_system',
            context: ErrorDescription('while handling a memory warning'),
          ),
        );
      }
    }
    geometry.clear();
    glassBudget.clear();
    performance.update(cacheSizeBytes: 0, geometries: 0, glassLayers: 0);
  }

  Future<void> handleLifecycle(AppLifecycleState state) async {
    if (_disposed) return;
    switch (state) {
      case AppLifecycleState.detached:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        await mediaSessions.handleBackground(entering: true);
      case AppLifecycleState.resumed:
        await mediaSessions.handleBackground(entering: false);
    }
  }

  void updateRenderingEnvironment({
    bool? lowPowerMode,
    bool? reduceTransparency,
    NexusThermalState? thermalState,
  }) {
    if (_disposed) return;
    glassBudget.updateEnvironment(
      lowPowerMode: lowPowerMode,
      reduceTransparency: reduceTransparency,
      thermalState: thermalState,
    );
    if (lowPowerMode != null) _resourceLowPowerMode = lowPowerMode;
    if (thermalState != null) {
      _resourceThermallyConstrained =
          thermalState == NexusThermalState.serious ||
          thermalState == NexusThermalState.critical;
    }
    unawaited(
      resources.updateEnvironment(
        lowPowerMode: _resourceLowPowerMode,
        thermallyConstrained: _resourceThermallyConstrained,
      ),
    );
  }

  void _synchronizeMetrics() {
    if (_disposed) return;
    final activityNames =
        interactions.snapshot.value.active
            .where((activity) => activity != NexusActivity.idle)
            .map((activity) => activity.name)
            .toList(growable: false)
          ..sort();
    final glass = glassBudget.snapshot;
    final media = mediaSessions.debugSnapshot.value.activity;
    performance.update(
      activity: activityNames.isEmpty ? 'idle' : activityNames.join('+'),
      overlay: overlays.topmost?.id ?? '-',
      overlays: overlays.entries.length,
      geometries: geometry.count,
      glassLayers: glass.largeSheets + glass.controls,
      // Twitch owns the same MediaSession activity as its retained WebView.
      // Counting both stores would report two players for one stream (and one
      // player while the embed is only waiting for a user gesture).
      activePlayers: media.isIdle ? 0 : 1,
    );
  }

  void _ensureUsable() {
    if (_disposed) throw StateError('NexusSystemController is disposed.');
  }

  void dispose() {
    if (_disposed) return;
    // Mark the controller first so an overlay onDismiss callback cannot
    // re-enter this runtime while its listeners and owned stores are being
    // dismantled.
    _disposed = true;
    overlays.removeListener(_synchronizeMetrics);
    interactions.snapshot.removeListener(_synchronizeMetrics);
    geometry.removeListener(_synchronizeMetrics);
    glassBudget.removeListener(_synchronizeMetrics);
    mediaSessions.debugSnapshot.removeListener(_synchronizeMetrics);
    resources.snapshot.removeListener(_synchronizeMetrics);
    _memoryPressureHandlers.clear();
    if (_ownsOverlays) {
      overlays
        ..clear()
        ..dispose();
    }
    if (_ownsGeometry) geometry.dispose();
    if (_ownsGlassBudget) glassBudget.dispose();
    if (_ownsPerformance) performance.dispose();
  }
}

class NexusOverlayLease {
  NexusOverlayLease._({
    required this.id,
    required NexusOverlayController overlays,
    required InteractionPermit permit,
  }) : _overlays = overlays,
       _permit = permit;

  final String id;
  final NexusOverlayController _overlays;
  InteractionPermit? _permit;
  bool _dismissed = false;

  bool get isActive => !_dismissed && (_permit?.isActive ?? false);

  void _startWatchingRevocation() {
    _permit?.revoked.addListener(_handleRevocation);
    if (_permit?.revoked.value == true) _handleRevocation();
  }

  void _handleRevocation() {
    if (_permit?.revoked.value != true) return;
    _overlays.dismiss(id);
  }

  Future<void> dismiss() async {
    if (_dismissed) return;
    _overlays.dismiss(id);
    if (!_dismissed) await _finish();
  }

  void _didDismiss() {
    unawaited(_finish());
  }

  Future<void> _finish() async {
    if (_dismissed) return;
    _dismissed = true;
    final permit = _permit;
    _permit = null;
    permit?.revoked.removeListener(_handleRevocation);
    await permit?.release();
  }
}

class NexusSystemScope extends InheritedWidget {
  const NexusSystemScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final NexusSystemController controller;

  static NexusSystemController of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<NexusSystemScope>();
    assert(scope != null, 'No NexusSystemScope found in this context.');
    return scope!.controller;
  }

  static NexusSystemController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<NexusSystemScope>()
      ?.controller;

  @override
  bool updateShouldNotify(NexusSystemScope oldWidget) =>
      oldWidget.controller != controller;
}

/// Global host for overlays that cross Navigator routes. The existing bottom
/// tab bar remains inside [child] with its exact layout and dimensions.
class NexusSystemHost extends StatefulWidget {
  const NexusSystemHost({
    super.key,
    required this.child,
    this.controller,
    this.renderingEnvironmentSource,
    this.showPerformanceOverlay = false,
  });

  final Widget child;
  final NexusSystemController? controller;
  final NexusRenderingEnvironmentSource? renderingEnvironmentSource;
  final bool showPerformanceOverlay;

  @override
  State<NexusSystemHost> createState() => _NexusSystemHostState();
}

class _NexusSystemHostState extends State<NexusSystemHost>
    with WidgetsBindingObserver {
  late NexusSystemController _controller;
  late bool _ownsController;
  late NexusRenderingEnvironmentSource _renderingEnvironmentSource;
  StreamSubscription<NexusRenderingEnvironment>? _renderingSubscription;
  NexusRenderingEnvironment? _lastRenderingEnvironment;
  int _renderingSubscriptionGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _replaceController(widget.controller);
    _renderingEnvironmentSource =
        widget.renderingEnvironmentSource ??
        const NexusPlatformRenderingEnvironmentSource();
    _startRenderingEnvironmentSubscription();
    _controller.performance.startFrameCollection();
  }

  @override
  void didUpdateWidget(NexusSystemHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _controller.performance.stopFrameCollection();
      if (_ownsController) _controller.dispose();
      _replaceController(widget.controller);
      _applyRenderingEnvironment(_lastRenderingEnvironment);
      _controller.performance.startFrameCollection();
    }
    if (!identical(
      oldWidget.renderingEnvironmentSource,
      widget.renderingEnvironmentSource,
    )) {
      _renderingEnvironmentSource =
          widget.renderingEnvironmentSource ??
          const NexusPlatformRenderingEnvironmentSource();
      _restartRenderingEnvironmentSubscription();
    }
  }

  void _replaceController(NexusSystemController? value) {
    _ownsController = value == null;
    // The application shell shares one process-wide arbiter with coordinators
    // that can run outside a BuildContext. Explicit controllers remain
    // isolated for previews, tests and secondary scenes.
    _controller =
        value ??
        NexusSystemController(
          interactions: NexusInteractionCoordinator.instance,
        );
  }

  void _startRenderingEnvironmentSubscription() {
    final generation = ++_renderingSubscriptionGeneration;
    _renderingSubscription = _renderingEnvironmentSource.changes.listen(
      (environment) {
        if (!mounted || generation != _renderingSubscriptionGeneration) {
          return;
        }
        _lastRenderingEnvironment = environment;
        _applyRenderingEnvironment(environment);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!mounted || generation != _renderingSubscriptionGeneration) {
          return;
        }
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'nexus_system',
            context: ErrorDescription(
              'while observing the iOS glass rendering environment',
            ),
          ),
        );
      },
    );
  }

  void _restartRenderingEnvironmentSubscription() {
    final generation = ++_renderingSubscriptionGeneration;
    final previous = _renderingSubscription;
    _renderingSubscription = null;
    if (previous == null) {
      _startRenderingEnvironmentSubscription();
      return;
    }
    unawaited(
      previous.cancel().whenComplete(() {
        if (!mounted || generation != _renderingSubscriptionGeneration) {
          return;
        }
        _startRenderingEnvironmentSubscription();
      }),
    );
  }

  void _applyRenderingEnvironment(NexusRenderingEnvironment? environment) {
    if (environment == null) return;
    _controller.updateRenderingEnvironment(
      lowPowerMode: environment.lowPowerMode,
      reduceTransparency: environment.reduceTransparency,
      thermalState: environment.thermalState,
    );
  }

  @override
  void didHaveMemoryPressure() {
    unawaited(_controller.handleMemoryPressure());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(_controller.handleLifecycle(state));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _renderingSubscriptionGeneration++;
    unawaited(_renderingSubscription?.cancel());
    _renderingSubscription = null;
    _controller.performance.stopFrameCollection();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller.glassBudget,
      builder: (context, _) {
        final glassQuality = _controller.glassBudget.quality;
        return NexusGlassEnvironment(
          reduceTransparency: glassQuality == NexusGlassQuality.solid,
          lowPowerMode: glassQuality != NexusGlassQuality.dynamic,
          child: NexusSystemScope(
            controller: _controller,
            child: NexusOverlayHost(
              controller: _controller.overlays,
              layers: <NexusLayerChild>[
                NexusLayerChild(
                  id: 'application',
                  layer: NexusOverlayLayer.screenContent,
                  child: widget.child,
                ),
                if (widget.showPerformanceOverlay)
                  NexusLayerChild(
                    id: 'performance-debug',
                    layer: NexusOverlayLayer.systemCritical,
                    child: NexusPerformanceDebugOverlay(
                      monitor: _controller.performance,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
