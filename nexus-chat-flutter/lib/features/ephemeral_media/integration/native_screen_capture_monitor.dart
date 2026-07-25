import '../../../services/native_call_service.dart';
import '../application/screen_capture_monitor.dart';

/// Stable native owner shared by every disappearing-media viewer.
///
/// [CallbackScreenCaptureMonitor] keeps its own logical-owner set, while the
/// iOS bridge sees a single feature owner. This means a message coordinator can
/// acquire with its message id without allowing another protected feature to
/// disable the shield accidentally.
const String ephemeralMediaScreenSecurityOwner = 'ephemeral-media-viewer';

/// Process-wide protected-surface monitor shared by every ephemeral viewer.
///
/// The native bridge ref-counts by [ephemeralMediaScreenSecurityOwner], so
/// constructing independent logical monitors would let one viewer release the
/// shield while another is still active. Production composition must use this
/// shared instance; focused tests can continue to use the factory below.
final CallbackScreenCaptureMonitor sharedNativeEphemeralScreenCaptureMonitor =
    createNativeEphemeralScreenCaptureMonitor();

abstract interface class EphemeralNativeScreenCaptureApi {
  Stream<Map<String, Object?>> get events;

  Future<bool> setProtected({required bool enabled, required String owner});

  Future<bool> isCaptured();
}

final class NativeCallServiceEphemeralScreenCaptureApi
    implements EphemeralNativeScreenCaptureApi {
  const NativeCallServiceEphemeralScreenCaptureApi();

  @override
  Stream<Map<String, Object?>> get events => NativeCallService
      .screenSecurityEvents
      .map((event) => Map<String, Object?>.unmodifiable(event));

  @override
  Future<bool> isCaptured() => NativeCallService.isScreenCaptured();

  @override
  Future<bool> setProtected({required bool enabled, required String owner}) =>
      NativeCallService.setScreenSecurityEnabled(enabled, owner: owner);
}

/// Production capture monitor wired to Nexus' existing native screen-security
/// bridge. Screenshot events are detection-after-the-fact; active recording
/// and mirroring are represented by the capture state.
CallbackScreenCaptureMonitor createNativeEphemeralScreenCaptureMonitor({
  EphemeralNativeScreenCaptureApi api =
      const NativeCallServiceEphemeralScreenCaptureApi(),
  DateTime Function()? wallClock,
}) => CallbackScreenCaptureMonitor(
  setProtectionEnabled: (enabled) => api.setProtected(
    enabled: enabled,
    owner: ephemeralMediaScreenSecurityOwner,
  ),
  readCaptureState: api.isCaptured,
  platformEvents: api.events,
  wallClock: wallClock,
);
