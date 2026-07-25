import AVFoundation
import AVKit
import Flutter
import UIKit

/// Native owner for regular-video playback and system Picture in Picture.
///
/// A session owns exactly one AVPlayer and one stable AVPlayerLayer. Flutter
/// platform views only reattach that layer, so fullscreen, route teardown and
/// PiP never create a second decoder or audio stream.
final class NexusVideoPlaybackPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  static let methodChannelName = "com.nexus/video_playback"
  static let eventChannelName = "com.nexus/video_playback/events"
  static let platformViewType = "com.nexus/video_playback/player_layer"

  private let methodChannel: FlutterMethodChannel
  private let eventChannel: FlutterEventChannel
  private let store = NexusVideoSessionStore()
  private var eventSink: FlutterEventSink?

  static func register(with registrar: FlutterPluginRegistrar) {
    _ = install(with: registrar)
  }

  /// AppDelegate retains the returned plugin because PiP must outlive Flutter
  /// routes and platform-view instances.
  static func install(with registrar: FlutterPluginRegistrar) -> NexusVideoPlaybackPlugin {
    let plugin = NexusVideoPlaybackPlugin(messenger: registrar.messenger())
    registrar.addMethodCallDelegate(plugin, channel: plugin.methodChannel)
    registrar.register(
      NexusVideoPlatformViewFactory(store: plugin.store),
      withId: platformViewType
    )
    plugin.eventChannel.setStreamHandler(plugin)
    return plugin
  }

  private init(messenger: FlutterBinaryMessenger) {
    methodChannel = FlutterMethodChannel(
      name: Self.methodChannelName,
      binaryMessenger: messenger
    )
    eventChannel = FlutterEventChannel(
      name: Self.eventChannelName,
      binaryMessenger: messenger
    )
    super.init()
    store.onEvent = { [weak self] event in
      guard let self else { return }
      DispatchQueue.main.async {
        self.eventSink?(event)
      }
    }
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    if let snapshot = store.currentSnapshot {
      events(snapshot)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in
        self?.handle(call, result: result)
      }
      return
    }

    do {
      let arguments = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "isPiPSupported":
        result(AVPictureInPictureController.isPictureInPictureSupported())
      case "pictureInPictureButtonImage":
        let active = try requiredBool(arguments, key: "active")
        let template = active
          ? AVPictureInPictureController.pictureInPictureButtonStopImage
          : AVPictureInPictureController.pictureInPictureButtonStartImage
        let image = template.withTintColor(.white, renderingMode: .alwaysOriginal)
        guard let data = image.pngData() else {
          throw NexusVideoPluginError.unavailable("pip_button_image_unavailable")
        }
        result(FlutterStandardTypedData(bytes: data))
      case "createSession":
        try store.createSession(arguments: arguments)
        result(nil)
      case "play":
        try store.session(arguments: arguments).play()
        result(nil)
      case "pause":
        try store.session(arguments: arguments).pause()
        result(nil)
      case "seek":
        let milliseconds = try requiredNumber(arguments, key: "positionMs").doubleValue
        try store.session(arguments: arguments).seek(milliseconds: milliseconds)
        result(nil)
      case "setRate":
        let rate = try requiredNumber(arguments, key: "rate").floatValue
        try store.session(arguments: arguments).setRate(rate)
        result(nil)
      case "subtitleTracks":
        result(try store.session(arguments: arguments).subtitleTracks())
      case "selectSubtitleTrack":
        let trackID = arguments["trackId"] as? String
        try store.session(arguments: arguments).selectSubtitleTrack(id: trackID)
        result(nil)
      case "startPiP":
        try store.session(arguments: arguments).startPictureInPicture()
        result(nil)
      case "stopPiP":
        try store.session(arguments: arguments).stopPictureInPicture()
        result(nil)
      case "setAutoPiP":
        let enabled = try requiredBool(arguments, key: "enabled")
        try store.session(arguments: arguments).setAutomaticPiP(enabled)
        result(nil)
      case "completeRestore":
        let restored = try requiredBool(arguments, key: "restored")
        try store.session(arguments: arguments).completeRestore(restored: restored)
        result(nil)
      case "isPlayerSurfaceAttached":
        let session = try store.session(arguments: arguments)
        let requireReady = arguments["requireReady"] as? Bool ?? false
        result(requireReady ? session.isPlayerSurfaceReady : session.isPlayerSurfaceAttached)
      case "revokeAccess":
        let reason = (arguments["reason"] as? String) ?? "access_revoked"
        try store.session(arguments: arguments).revokeAccess(reason: reason)
        result(nil)
      case "messageDeleted":
        try store.messageDeleted(arguments: arguments)
        result(nil)
      case "disposeSession":
        try store.disposeSession(arguments: arguments)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch let error as NexusVideoPluginError {
      result(error.flutterError)
    } catch {
      result(
        FlutterError(
          code: "native_video_error",
          message: "Native video operation failed",
          details: nil
        )
      )
    }
  }

  private func requiredNumber(
    _ arguments: [String: Any],
    key: String
  ) throws -> NSNumber {
    guard let value = arguments[key] as? NSNumber else {
      throw NexusVideoPluginError.invalidArguments("Missing \(key)")
    }
    return value
  }

  private func requiredBool(
    _ arguments: [String: Any],
    key: String
  ) throws -> Bool {
    guard let value = arguments[key] as? Bool else {
      throw NexusVideoPluginError.invalidArguments("Missing \(key)")
    }
    return value
  }
}

private enum NexusVideoPluginError: Error {
  case invalidArguments(String)
  case sessionNotFound
  case policyDenied(String)
  case unavailable(String)
  case playbackFailed(String)

  var flutterError: FlutterError {
    switch self {
    case .invalidArguments(let message):
      return FlutterError(code: "invalid_arguments", message: message, details: nil)
    case .sessionNotFound:
      return FlutterError(
        code: "session_not_found",
        message: "Video session is unavailable",
        details: nil
      )
    case .policyDenied(let code):
      return FlutterError(code: code, message: "Video policy denied the operation", details: nil)
    case .unavailable(let code):
      return FlutterError(code: code, message: "Video operation is unavailable", details: nil)
    case .playbackFailed(let code):
      return FlutterError(code: code, message: "Video playback failed", details: nil)
    }
  }
}

private enum NexusVideoSourceKind: String {
  case chatMessage
  case browserTab
  case channelPost
}

private struct NexusVideoSourceContext {
  let kind: NexusVideoSourceKind
  let chatId: String?
  let messageId: String?
  let browserTabId: String?

  static func parse(_ value: Any?) throws -> NexusVideoSourceContext {
    guard let map = value as? [String: Any],
          let rawType = map["type"] as? String,
          let kind = NexusVideoSourceKind(rawValue: rawType) else {
      throw NexusVideoPluginError.invalidArguments("Invalid sourceContext")
    }

    let chatId = normalized(map["chatId"] as? String)
    let messageId = normalized(map["messageId"] as? String)
    let browserTabId = normalized(map["browserTabId"] as? String)
    switch kind {
    case .chatMessage, .channelPost:
      guard chatId != nil, messageId != nil else {
        throw NexusVideoPluginError.invalidArguments("Missing message source identifiers")
      }
    case .browserTab:
      guard browserTabId != nil else {
        throw NexusVideoPluginError.invalidArguments("Missing browser tab identifier")
      }
    }
    return NexusVideoSourceContext(
      kind: kind,
      chatId: chatId,
      messageId: messageId,
      browserTabId: browserTabId
    )
  }

  var safePayload: [String: Any] {
    var payload: [String: Any] = ["type": kind.rawValue]
    if let chatId { payload["chatId"] = chatId }
    if let messageId { payload["messageId"] = messageId }
    if let browserTabId { payload["browserTabId"] = browserTabId }
    return payload
  }

  private static func normalized(_ value: String?) -> String? {
    guard let value else { return nil }
    let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return result.isEmpty ? nil : result
  }
}

private struct NexusVideoAssetDescriptor {
  let url: URL
  let allowsPiP: Bool
  let isProtected: Bool
  let isViewOnce: Bool
  let isEphemeral: Bool
  let isEncrypted: Bool

  static func parse(_ value: Any?) throws -> NexusVideoAssetDescriptor {
    guard let map = value as? [String: Any],
          let rawURL = map["url"] as? String,
          let isLocal = map["isLocal"] as? Bool,
          let allowsPiP = map["allowsPiP"] as? Bool,
          let isProtected = map["isProtected"] as? Bool,
          let isViewOnce = map["isViewOnce"] as? Bool,
          let isEphemeral = map["isEphemeral"] as? Bool,
          let isEncrypted = map["isEncrypted"] as? Bool else {
      throw NexusVideoPluginError.invalidArguments("Incomplete asset policy")
    }

    // One-time and disappearing media must never enter this regular-player
    // pipeline, even when a compromised Flutter caller sets allowsPiP=true.
    guard !isViewOnce, !isEphemeral else {
      throw NexusVideoPluginError.policyDenied("ephemeral_media_forbidden")
    }
    // Ciphertext requires an AVAssetResourceLoader-compatible decrypting
    // source. Never let a direct/malformed MethodChannel call hand it to
    // AVPlayer as though it were an ordinary MP4/HLS URL.
    guard !isEncrypted else {
      throw NexusVideoPluginError.policyDenied(
        "encrypted_asset_requires_compatible_pipeline"
      )
    }

    let url: URL
    if isLocal {
      if let parsed = URL(string: rawURL), parsed.isFileURL {
        url = parsed
      } else {
        url = URL(fileURLWithPath: rawURL)
      }
    } else {
      guard let parsed = URL(string: rawURL),
            let scheme = parsed.scheme?.lowercased(),
            scheme == "https" || scheme == "http" else {
        throw NexusVideoPluginError.invalidArguments("Invalid remote video URL")
      }
      url = parsed
    }

    return NexusVideoAssetDescriptor(
      url: url,
      allowsPiP: allowsPiP,
      isProtected: isProtected,
      isViewOnce: isViewOnce,
      isEphemeral: isEphemeral,
      isEncrypted: isEncrypted
    )
  }

  var allowsPictureInPicture: Bool {
    allowsPiP && !isProtected && !isViewOnce && !isEphemeral && !isEncrypted
  }
}

private final class NexusVideoSessionStore {
  var onEvent: (([String: Any]) -> Void)?

  private(set) var currentSession: NexusNativeVideoSession?
  private var retiredSessions: [String: NexusNativeVideoSession] = [:]
  private var notificationObservers: [NSObjectProtocol] = []

  init() {
    installObservers()
  }

  deinit {
    for observer in notificationObservers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  var currentSnapshot: [String: Any]? {
    currentSession?.stateEvent()
  }

  func createSession(arguments: [String: Any]) throws {
    guard let sessionId = normalized(arguments["sessionId"] as? String) else {
      throw NexusVideoPluginError.invalidArguments("Missing sessionId")
    }
    let source = try NexusVideoSourceContext.parse(arguments["sourceContext"])
    let asset = try NexusVideoAssetDescriptor.parse(arguments["asset"])
    let autoPiP = arguments["autoPiPEnabled"] as? Bool ?? false

    if let existing = currentSession {
      retire(existing, reason: "replaced")
    }
    let session = NexusNativeVideoSession(
      id: sessionId,
      source: source,
      asset: asset,
      autoPiPEnabled: autoPiP,
      onEvent: { [weak self] event in self?.onEvent?(event) }
    )
    currentSession = session
    session.prepare()
  }

  func session(arguments: [String: Any]) throws -> NexusNativeVideoSession {
    guard let sessionId = normalized(arguments["sessionId"] as? String),
          let session = currentSession,
          session.id == sessionId else {
      throw NexusVideoPluginError.sessionNotFound
    }
    return session
  }

  func disposeSession(arguments: [String: Any]) throws {
    let session = try self.session(arguments: arguments)
    currentSession = nil
    retire(session, reason: "disposed")
  }

  func messageDeleted(arguments: [String: Any]) throws {
    let sessionId = normalized(arguments["sessionId"] as? String)
    let messageId = normalized(arguments["messageId"] as? String)
    guard sessionId != nil || messageId != nil else {
      throw NexusVideoPluginError.invalidArguments("Missing deletion identifier")
    }
    guard let session = currentSession else { return }
    let matchesSession = sessionId == session.id
    let matchesMessage = messageId != nil && messageId == session.source.messageId
    guard matchesSession || matchesMessage else { return }
    session.revokeAccess(reason: "message_deleted")
  }

  private func retire(_ session: NexusNativeVideoSession, reason: String) {
    session.dispose(reason: reason)
    retiredSessions[session.id] = session
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak session] in
      guard let self, let session else { return }
      if self.retiredSessions[session.id] === session {
        self.retiredSessions.removeValue(forKey: session.id)
      }
    }
  }

  private func installObservers() {
    let center = NotificationCenter.default
    notificationObservers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] notification in
        self?.currentSession?.handleInterruption(notification)
      }
    )
    notificationObservers.append(
      center.addObserver(
        forName: AVAudioSession.routeChangeNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] notification in
        self?.currentSession?.handleRouteChange(notification)
      }
    )
    notificationObservers.append(
      center.addObserver(
        forName: AVAudioSession.mediaServicesWereResetNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] _ in
        self?.currentSession?.handleMediaServicesReset()
      }
    )
    notificationObservers.append(
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.currentSession?.handleApplicationDidEnterBackground()
      }
    )
    notificationObservers.append(
      center.addObserver(
        forName: UIApplication.willEnterForegroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.currentSession?.handleApplicationWillEnterForeground()
      }
    )
  }

  private func normalized(_ value: String?) -> String? {
    guard let value else { return nil }
    let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return result.isEmpty ? nil : result
  }
}

private enum NexusNativePlaybackState: String {
  case idle
  case loading
  case ready
  case playing
  case paused
  case buffering
  case completed
  case failed
}

private enum NexusNativePiPState: String {
  case unsupported
  case unavailable
  case idle
  case preparing
  case possible
  case starting
  case active
  case suspended
  case restoring
  case stopping
  case stopped
  case failed
}

/// Pure policy seam for the background PiP watchdog. Keeping the decision
/// independent from AVKit makes the safety invariant unit-testable: a
/// transitional `.starting` state is never evidence that a system PiP window
/// exists. Only `AVPictureInPictureController.isPictureInPictureActive` is.
enum NexusPiPWatchdogStartOrigin: String {
  case manual
  case automatic
}

struct NexusPiPBackgroundWatchdogPolicy {
  static let timeoutMilliseconds = 1_200

  static func shouldArm(
    controllerIsActive: Bool,
    origin: NexusPiPWatchdogStartOrigin,
    startIsInFlight: Bool,
    automaticPiPEnabled: Bool,
    pictureInPictureAllowed: Bool,
    playbackIsPlaying: Bool
  ) -> Bool {
    guard !controllerIsActive else { return false }
    // AVKit may move the player away from `.playing` while it is beginning
    // the transition. Once `willStart`/a manual request exists, keep watching
    // that in-flight attempt instead of mistaking the transient state for
    // either success or an ineligible automatic request.
    if startIsInFlight { return true }
    switch origin {
    case .manual:
      // A manual request may cross the background boundary even when the
      // automatic preference is off. It still needs the same hard safety
      // deadline until AVKit confirms a real PiP window.
      return true
    case .automatic:
      return automaticPiPEnabled &&
        pictureInPictureAllowed &&
        playbackIsPlaying
    }
  }

  static func didReachHardTimeout(controllerIsActive: Bool) -> Bool {
    !controllerIsActive
  }

  static func errorCode(for origin: NexusPiPWatchdogStartOrigin) -> String {
    switch origin {
    case .manual: return "pip_start_timeout"
    case .automatic: return "auto_pip_start_timeout"
    }
  }
}

private struct NexusPiPStartAttempt {
  let id: UInt64
  let origin: NexusPiPWatchdogStartOrigin
}

private final class NexusNativeVideoSession: NSObject,
  AVPictureInPictureControllerDelegate
{
  // AVAudioSession is intentionally not configured or deactivated here.
  // AppDelegate's com.nexus/media_session bridge is the sole native owner;
  // this object owns only AVPlayer, its stable layer, and system PiP.
  let id: String
  let source: NexusVideoSourceContext
  let player: AVPlayer
  let playerLayer: AVPlayerLayer

  private let assetDescriptor: NexusVideoAssetDescriptor
  private let onEvent: ([String: Any]) -> Void
  private var pipController: AVPictureInPictureController?
  private var playbackState: NexusNativePlaybackState = .idle
  private var pipState: NexusNativePiPState = .idle
  private var autoPiPEnabled: Bool
  private var accessRevoked = false
  private var preferredRate: Float = 1
  private var wasPlayingBeforeInterruption = false
  private var itemStatusObservation: NSKeyValueObservation?
  private var timeControlObservation: NSKeyValueObservation?
  private var externalPlaybackObservation: NSKeyValueObservation?
  private var pipPossibleObservation: NSKeyValueObservation?
  private var periodicTimeObserver: Any?
  private var endObserver: NSObjectProtocol?
  private var pendingRestoreCompletion: ((Bool) -> Void)?
  private var restoreTimeout: DispatchWorkItem?
  private var backgroundPiPFallback: DispatchWorkItem?
  private var backgroundPiPWatchdogAttemptID: UInt64?
  private var nextPiPStartAttemptID: UInt64 = 0
  private var pendingPiPStartAttempt: NexusPiPStartAttempt?
  private var rejectedPiPStartAttemptID: UInt64?
  private var rejectedPiPStartErrorCode: String?
  private var forcedPiPStopErrorCode: String?
  private var disposed = false

  init(
    id: String,
    source: NexusVideoSourceContext,
    asset: NexusVideoAssetDescriptor,
    autoPiPEnabled: Bool,
    onEvent: @escaping ([String: Any]) -> Void
  ) {
    self.id = id
    self.source = source
    assetDescriptor = asset
    self.autoPiPEnabled = autoPiPEnabled
    self.onEvent = onEvent
    player = AVPlayer(playerItem: AVPlayerItem(url: asset.url))
    playerLayer = AVPlayerLayer()
    super.init()
    playerLayer.player = player
    playerLayer.videoGravity = .resizeAspect
    player.automaticallyWaitsToMinimizeStalling = true
    player.actionAtItemEnd = .pause
  }

  func prepare() {
    guard !disposed, let item = player.currentItem else { return }
    playbackState = .loading
    configurePictureInPicture()
    observe(item: item)
    emitState()
    emitPlayback()
  }

  func attachPlayerLayer(to containerLayer: CALayer, frame: CGRect) {
    guard !disposed else { return }
    let didAttach = playerLayer.superlayer !== containerLayer
    if playerLayer.superlayer !== containerLayer {
      playerLayer.removeFromSuperlayer()
      containerLayer.addSublayer(playerLayer)
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    playerLayer.frame = frame
    CATransaction.commit()
    if didAttach {
      refreshAutomaticPiPEligibility()
      emitState()
    }
  }

  func detachPlayerLayer(from containerLayer: CALayer) {
    if playerLayer.superlayer === containerLayer {
      playerLayer.removeFromSuperlayer()
      refreshAutomaticPiPEligibility()
      emitState()
    }
  }

  var isPlayerSurfaceAttached: Bool {
    playerLayer.superlayer != nil
  }

  var isPlayerSurfaceReady: Bool {
    isPlayerSurfaceAttached &&
      playerLayer.bounds.width > 0 &&
      playerLayer.bounds.height > 0 &&
      player.currentItem?.status == .readyToPlay &&
      playerLayer.isReadyForDisplay
  }

  func play() throws {
    try requirePlayableAccess()
    if playbackState == .completed {
      player.seek(to: .zero)
    }
    player.playImmediately(atRate: preferredRate)
    refreshAutomaticPiPEligibility()
  }

  func pause() throws {
    try requirePlayableAccess()
    player.pause()
    refreshAutomaticPiPEligibility()
  }

  func seek(milliseconds: Double) throws {
    try requirePlayableAccess()
    guard milliseconds.isFinite, milliseconds >= 0 else {
      throw NexusVideoPluginError.invalidArguments("Invalid seek position")
    }
    let target = CMTime(seconds: milliseconds / 1_000, preferredTimescale: 600)
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
  }

  func setRate(_ rate: Float) throws {
    try requirePlayableAccess()
    guard rate.isFinite, rate >= 0.5, rate <= 2 else {
      throw NexusVideoPluginError.invalidArguments("Playback rate must be between 0.5 and 2")
    }
    preferredRate = rate
    if player.timeControlStatus == .playing {
      player.rate = rate
    }
    emitPlayback()
  }

  func subtitleTracks() throws -> [[String: Any]] {
    try requirePlayableAccess()
    guard let item = player.currentItem, item.status == .readyToPlay else {
      throw NexusVideoPluginError.unavailable("subtitle_tracks_not_ready")
    }
    guard let group = item.asset.mediaSelectionGroup(
      forMediaCharacteristic: .legible
    ) else {
      return []
    }
    let selected = item.currentMediaSelection.selectedMediaOption(in: group)
    return group.options.enumerated().map { index, option in
      var payload: [String: Any] = [
        "id": "legible-\(index)",
        "displayName": option.displayName,
        "isSelected": option === selected,
      ]
      if let languageCode = option.locale?.identifier, !languageCode.isEmpty {
        payload["languageCode"] = languageCode
      }
      return payload
    }
  }

  func selectSubtitleTrack(id trackID: String?) throws {
    try requirePlayableAccess()
    guard let item = player.currentItem, item.status == .readyToPlay else {
      throw NexusVideoPluginError.unavailable("subtitle_tracks_not_ready")
    }
    guard let group = item.asset.mediaSelectionGroup(
      forMediaCharacteristic: .legible
    ) else {
      if trackID == nil { return }
      throw NexusVideoPluginError.unavailable("subtitle_tracks_unavailable")
    }
    guard let trackID, !trackID.isEmpty else {
      item.select(nil, in: group)
      emitPlayback()
      return
    }
    let prefix = "legible-"
    guard trackID.hasPrefix(prefix),
          let index = Int(trackID.dropFirst(prefix.count)),
          group.options.indices.contains(index) else {
      throw NexusVideoPluginError.invalidArguments("Unknown subtitle track")
    }
    item.select(group.options[index], in: group)
    emitPlayback()
  }

  func startPictureInPicture() throws {
    try requirePlayableAccess()
    guard pictureInPictureAllowed else {
      throw NexusVideoPluginError.policyDenied("pip_policy_denied")
    }
    guard !player.isExternalPlaybackActive else {
      throw NexusVideoPluginError.unavailable("external_playback_active")
    }
    guard let controller = pipController else {
      throw NexusVideoPluginError.unavailable("pip_unsupported")
    }
    guard !controller.isPictureInPictureActive,
          pipState != .starting else {
      throw NexusVideoPluginError.unavailable("pip_already_active")
    }
    guard controller.isPictureInPicturePossible else {
      throw NexusVideoPluginError.unavailable("pip_not_possible")
    }
    _ = beginPiPStartAttempt(origin: .manual)
    pipState = .starting
    emitState()
    controller.startPictureInPicture()
  }

  func stopPictureInPicture() throws {
    guard let controller = pipController else {
      throw NexusVideoPluginError.unavailable("pip_unsupported")
    }
    if controller.isPictureInPictureActive {
      pipState = .stopping
      emitState()
      controller.stopPictureInPicture()
    } else {
      rejectPendingPiPStartAttempt()
      cancelBackgroundPiPWatchdog()
      pipState = .stopped
      emitState()
    }
  }

  func setAutomaticPiP(_ enabled: Bool) throws {
    try requirePlayableAccess()
    if enabled && !pictureInPictureAllowed {
      throw NexusVideoPluginError.policyDenied("pip_policy_denied")
    }
    if enabled {
      guard #available(iOS 14.2, *) else {
        throw NexusVideoPluginError.unavailable("auto_pip_requires_ios_14_2")
      }
    }
    autoPiPEnabled = enabled
    refreshAutomaticPiPEligibility()
    emitState(extra: ["autoPiPEnabled": enabled])
  }

  func completeRestore(restored: Bool) {
    restoreTimeout?.cancel()
    restoreTimeout = nil
    guard let completion = pendingRestoreCompletion else { return }
    pendingRestoreCompletion = nil
    // A navigation callback alone is insufficient: AVKit expects the player UI
    // to be configured before the completion handler returns true. Keep PiP
    // active when Flutter has not actually reattached this session's layer.
    let didRestoreSurface = restored && isPlayerSurfaceAttached
    pipState = didRestoreSurface ? .stopping : .active
    if restored && !didRestoreSurface {
      emitState(errorCode: "restore_surface_missing")
    } else {
      emitState()
    }
    completion(didRestoreSurface)
  }

  func revokeAccess(reason: String) {
    guard !accessRevoked else { return }
    accessRevoked = true
    autoPiPEnabled = false
    refreshAutomaticPiPEligibility()
    pendingRestoreCompletion?(false)
    pendingRestoreCompletion = nil
    restoreTimeout?.cancel()
    restoreTimeout = nil
    cancelBackgroundPiPWatchdog()
    pendingPiPStartAttempt = nil
    rejectedPiPStartAttemptID = nil
    rejectedPiPStartErrorCode = nil
    forcedPiPStopErrorCode = nil
    player.pause()
    if pipController?.isPictureInPictureActive == true {
      pipController?.stopPictureInPicture()
    }
    player.replaceCurrentItem(with: nil)
    playerLayer.player = nil
    playbackState = .failed
    pipState = .stopped
    emit(
      event: "accessRevoked",
      extra: ["reason": sanitizedReason(reason)]
    )
    emitPlayback(errorCode: sanitizedReason(reason))
    emitState(errorCode: sanitizedReason(reason))
  }

  func dispose(reason: String) {
    guard !disposed else { return }
    disposed = true
    autoPiPEnabled = false
    refreshAutomaticPiPEligibility()
    pendingRestoreCompletion?(false)
    pendingRestoreCompletion = nil
    restoreTimeout?.cancel()
    restoreTimeout = nil
    cancelBackgroundPiPWatchdog()
    pendingPiPStartAttempt = nil
    rejectedPiPStartAttemptID = nil
    rejectedPiPStartErrorCode = nil
    forcedPiPStopErrorCode = nil
    player.pause()
    if pipController?.isPictureInPictureActive == true {
      pipController?.stopPictureInPicture()
    }
    invalidateObservers()
    player.replaceCurrentItem(with: nil)
    playerLayer.player = nil
    playerLayer.removeFromSuperlayer()
    emit(event: "sessionDisposed", extra: ["reason": sanitizedReason(reason)])
  }

  func handleInterruption(_ notification: Notification) {
    guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
    switch type {
    case .began:
      wasPlayingBeforeInterruption = player.timeControlStatus == .playing
      player.pause()
      refreshAutomaticPiPEligibility()
      emit(event: "interruption", extra: ["phase": "began"])
      emitPlayback()
    case .ended:
      let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
      let shouldResume = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
        .contains(.shouldResume)
      // Do not resume loudly on our own. Flutter may offer an explicit resume
      // using this safe policy signal.
      emit(
        event: "interruption",
        extra: [
          "phase": "ended",
          "mayResume": shouldResume && wasPlayingBeforeInterruption,
        ]
      )
      wasPlayingBeforeInterruption = false
    @unknown default:
      break
    }
  }

  func handleRouteChange(_ notification: Notification) {
    guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
          let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
    if reason == .oldDeviceUnavailable {
      player.pause()
      refreshAutomaticPiPEligibility()
      emitPlayback()
    }
    emit(
      event: "routeChanged",
      extra: [
        "reason": routeReasonName(reason),
        "paused": reason == .oldDeviceUnavailable,
      ]
    )
  }

  func handleMediaServicesReset() {
    player.pause()
    emit(event: "interruption", extra: ["phase": "mediaServicesReset"])
    emitPlayback(errorCode: "media_services_reset")
  }

  func handleApplicationDidEnterBackground() {
    guard !disposed, !accessRevoked else { return }
    cancelBackgroundPiPWatchdog()

    let controllerIsActive =
      pipController?.isPictureInPictureActive == true
    if controllerIsActive {
      pendingPiPStartAttempt = nil
      rejectedPiPStartAttemptID = nil
      rejectedPiPStartErrorCode = nil
      pipState = .active
      emitState()
      return
    }

    let existingAttempt: NexusPiPStartAttempt?
    if let pendingPiPStartAttempt,
       rejectedPiPStartAttemptID != pendingPiPStartAttempt.id {
      existingAttempt = pendingPiPStartAttempt
    } else {
      existingAttempt = nil
    }
    let origin = existingAttempt?.origin ?? .automatic
    let shouldArm = NexusPiPBackgroundWatchdogPolicy.shouldArm(
      controllerIsActive: controllerIsActive,
      origin: origin,
      startIsInFlight: existingAttempt != nil || pipState == .starting,
      automaticPiPEnabled: autoPiPEnabled,
      pictureInPictureAllowed: pictureInPictureAllowed,
      playbackIsPlaying: player.timeControlStatus == .playing
    )
    guard shouldArm else {
      // Background audio without an active system PiP surface is not a legal
      // playback mode for regular chat video.
      if player.timeControlStatus == .playing {
        player.pause()
        emitPlayback()
      }
      if existingAttempt?.origin == .automatic {
        rejectPendingPiPStartAttempt()
      }
      return
    }

    let attempt = existingAttempt ?? beginPiPStartAttempt(origin: .automatic)
    armBackgroundPiPWatchdog(for: attempt)
  }

  func handleApplicationWillEnterForeground() {
    cancelBackgroundPiPWatchdog()
  }

  @discardableResult
  private func beginPiPStartAttempt(
    origin: NexusPiPWatchdogStartOrigin
  ) -> NexusPiPStartAttempt {
    cancelBackgroundPiPWatchdog()
    nextPiPStartAttemptID &+= 1
    let attempt = NexusPiPStartAttempt(
      id: nextPiPStartAttemptID,
      origin: origin
    )
    pendingPiPStartAttempt = attempt
    rejectedPiPStartAttemptID = nil
    rejectedPiPStartErrorCode = nil
    forcedPiPStopErrorCode = nil
    return attempt
  }

  private func rejectPendingPiPStartAttempt(
    errorCode: String = "pip_start_cancelled"
  ) {
    guard let attempt = pendingPiPStartAttempt else { return }
    rejectedPiPStartAttemptID = attempt.id
    rejectedPiPStartErrorCode = errorCode
  }

  private func cancelBackgroundPiPWatchdog() {
    backgroundPiPFallback?.cancel()
    backgroundPiPFallback = nil
    backgroundPiPWatchdogAttemptID = nil
  }

  private func armBackgroundPiPWatchdog(for attempt: NexusPiPStartAttempt) {
    cancelBackgroundPiPWatchdog()
    backgroundPiPWatchdogAttemptID = attempt.id
    let timeoutMilliseconds =
      NexusPiPBackgroundWatchdogPolicy.timeoutMilliseconds
    let watchdog = DispatchWorkItem { [weak self] in
      guard let self,
            !self.disposed,
            !self.accessRevoked,
            self.backgroundPiPWatchdogAttemptID == attempt.id else {
        return
      }
      self.backgroundPiPFallback = nil
      self.backgroundPiPWatchdogAttemptID = nil

      let controllerIsActive =
        self.pipController?.isPictureInPictureActive == true
      guard NexusPiPBackgroundWatchdogPolicy.didReachHardTimeout(
        controllerIsActive: controllerIsActive
      ) else {
        // The AVKit property is the factual success signal. Normalize local
        // state even if the delegate delivery is a few run-loop turns late.
        self.pendingPiPStartAttempt = nil
        self.rejectedPiPStartAttemptID = nil
        self.rejectedPiPStartErrorCode = nil
        self.pipState = .active
        self.emitState()
        return
      }
      guard self.pendingPiPStartAttempt?.id == attempt.id else { return }

      // `.starting` is deliberately not exempted here. At the hard deadline
      // there is no system PiP surface, so continuing the player would be
      // hidden background audio. Latch the attempt ID so a late `didStart`
      // callback is immediately stopped instead of reviving playback.
      self.rejectedPiPStartAttemptID = attempt.id
      let errorCode = NexusPiPBackgroundWatchdogPolicy.errorCode(
        for: attempt.origin
      )
      self.rejectedPiPStartErrorCode = errorCode
      self.player.pause()
      if self.playbackState != .completed {
        self.playbackState = .paused
      }
      self.pipState = .failed
      self.refreshAutomaticPiPEligibility()
      let diagnostics: [String: Any] = [
        "operation": "startPictureInPicture",
        "startOrigin": attempt.origin.rawValue,
        "timeoutMs": timeoutMilliseconds,
      ]
      self.emitPlayback(errorCode: errorCode)
      self.emitState(errorCode: errorCode, extra: diagnostics)
      self.emit(
        event: "error",
        extra: diagnostics.merging(["errorCode": errorCode]) { _, new in new }
      )
    }
    backgroundPiPFallback = watchdog
    DispatchQueue.main.asyncAfter(
      deadline: .now() + .milliseconds(timeoutMilliseconds),
      execute: watchdog
    )
  }

  func stateEvent(
    errorCode: String? = nil,
    extra: [String: Any] = [:]
  ) -> [String: Any] {
    var values: [String: Any] = [
      "pipState": pipState.rawValue,
      "pipPossible": pipController?.isPictureInPicturePossible ?? false,
      "pipSupported": AVPictureInPictureController.isPictureInPictureSupported(),
      "autoPiPEnabled": autoPiPEnabled,
      "accessRevoked": accessRevoked,
      "externalPlaybackActive": player.isExternalPlaybackActive,
      "surfaceAttached": isPlayerSurfaceAttached,
    ]
    if let errorCode { values["errorCode"] = errorCode }
    for (key, value) in extra { values[key] = value }
    return eventPayload(event: "state", extra: values)
  }

  private var pictureInPictureAllowed: Bool {
    guard assetDescriptor.allowsPictureInPicture,
          !accessRevoked,
          !disposed,
          player.currentItem?.asset.hasProtectedContent != true else {
      return false
    }
    return true
  }

  private func requirePlayableAccess() throws {
    guard !disposed, !accessRevoked, player.currentItem != nil else {
      throw NexusVideoPluginError.policyDenied("access_revoked")
    }
  }

  private func configurePictureInPicture() {
    guard AVPictureInPictureController.isPictureInPictureSupported(),
          assetDescriptor.allowsPictureInPicture else {
      pipState = AVPictureInPictureController.isPictureInPictureSupported()
        ? .unavailable
        : .unsupported
      return
    }

    let controller: AVPictureInPictureController?
    if #available(iOS 15.0, *) {
      let contentSource = AVPictureInPictureController.ContentSource(
        playerLayer: playerLayer
      )
      controller = AVPictureInPictureController(contentSource: contentSource)
    } else {
      controller = AVPictureInPictureController(playerLayer: playerLayer)
    }
    pipController = controller
    controller?.delegate = self
    if #available(iOS 14.0, *) {
      controller?.requiresLinearPlayback = false
    }
    pipState = controller == nil ? .unavailable : .preparing
    refreshAutomaticPiPEligibility()
    if let controller {
      pipPossibleObservation = controller.observe(
        \.isPictureInPicturePossible,
        options: [.initial, .new]
      ) { [weak self] controller, _ in
        DispatchQueue.main.async {
          guard let self, !self.disposed else { return }
          if controller.isPictureInPicturePossible,
             self.pipState != .active,
             self.pipState != .starting,
             self.pipState != .restoring,
             self.pipState != .stopping,
             self.pipState != .failed {
            self.pipState = .possible
          } else if !controller.isPictureInPicturePossible,
                    self.pipState == .possible {
            self.pipState = .preparing
          }
          self.emitState()
        }
      }
    }
  }

  private func observe(item: AVPlayerItem) {
    itemStatusObservation = item.observe(\.status, options: [.initial, .new]) {
      [weak self] item, _ in
      DispatchQueue.main.async {
        self?.handleItemStatus(item)
      }
    }
    timeControlObservation = player.observe(
      \.timeControlStatus,
      options: [.initial, .new]
    ) { [weak self] player, _ in
      DispatchQueue.main.async {
        self?.handleTimeControlStatus(player.timeControlStatus)
      }
    }
    externalPlaybackObservation = player.observe(
      \.isExternalPlaybackActive,
      options: [.initial, .new]
    ) { [weak self] _, _ in
      DispatchQueue.main.async {
        guard let self, !self.disposed else { return }
        self.refreshAutomaticPiPEligibility()
        self.emitState()
      }
    }
    periodicTimeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
      queue: .main
    ) { [weak self] _ in
      self?.emitPlayback()
    }
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      self.playbackState = .completed
      self.refreshAutomaticPiPEligibility()
      self.emitPlayback()
    }
  }

  private func invalidateObservers() {
    itemStatusObservation?.invalidate()
    itemStatusObservation = nil
    timeControlObservation?.invalidate()
    timeControlObservation = nil
    externalPlaybackObservation?.invalidate()
    externalPlaybackObservation = nil
    pipPossibleObservation?.invalidate()
    pipPossibleObservation = nil
    if let periodicTimeObserver {
      player.removeTimeObserver(periodicTimeObserver)
      self.periodicTimeObserver = nil
    }
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
      self.endObserver = nil
    }
  }

  private func handleItemStatus(_ item: AVPlayerItem) {
    guard !disposed else { return }
    switch item.status {
    case .unknown:
      playbackState = .loading
      emitPlayback()
    case .readyToPlay:
      if item.asset.hasProtectedContent && assetDescriptor.allowsPictureInPicture {
        pipState = .unavailable
        emitState(errorCode: "protected_asset")
      }
      if player.timeControlStatus != .playing {
        playbackState = .ready
      }
      emitPlayback()
      emitState()
    case .failed:
      playbackState = .failed
      emitPlayback(
        errorCode: "player_item_failed",
        nativeError: item.error as NSError?
      )
    @unknown default:
      playbackState = .failed
      emitPlayback(errorCode: "unknown_player_item_state")
    }
  }

  private func handleTimeControlStatus(_ status: AVPlayer.TimeControlStatus) {
    guard !disposed, playbackState != .completed else { return }
    switch status {
    case .paused:
      if player.currentItem?.status == .readyToPlay {
        playbackState = .paused
      }
    case .waitingToPlayAtSpecifiedRate:
      playbackState = .buffering
    case .playing:
      playbackState = .playing
    @unknown default:
      playbackState = .failed
    }
    refreshAutomaticPiPEligibility()
    emitPlayback()
  }

  private func refreshAutomaticPiPEligibility() {
    if #available(iOS 14.2, *) {
      pipController?.canStartPictureInPictureAutomaticallyFromInline =
        autoPiPEnabled &&
        pictureInPictureAllowed &&
        isPlayerSurfaceAttached &&
        !player.isExternalPlaybackActive &&
        player.timeControlStatus == .playing
    }
  }

  private func emitPlayback(
    errorCode: String? = nil,
    nativeError: NSError? = nil
  ) {
    guard !disposed || errorCode != nil else { return }
    var values: [String: Any] = [
      "playbackState": playbackState.rawValue,
      "positionMs": milliseconds(player.currentTime()),
      "durationMs": milliseconds(player.currentItem?.duration ?? .zero),
      "rate": Double(player.rate == 0 ? preferredRate : player.rate),
    ]
    if player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
       let reason = player.reasonForWaitingToPlay {
      values["waitingReason"] = waitingReasonName(reason)
    }
    if let errorCode { values["errorCode"] = errorCode }
    if let nativeError {
      values["nativeDomain"] = nativeError.domain
      values["nativeCode"] = nativeError.code
    }
    emit(event: "playback", extra: values)
  }

  private func emitState(
    errorCode: String? = nil,
    extra: [String: Any] = [:]
  ) {
    onEvent(stateEvent(errorCode: errorCode, extra: extra))
  }

  private func emit(event: String, extra: [String: Any] = [:]) {
    onEvent(eventPayload(event: event, extra: extra))
  }

  private func eventPayload(event: String, extra: [String: Any]) -> [String: Any] {
    var payload: [String: Any] = [
      "event": event,
      "sessionId": id,
      "sourceContext": source.safePayload,
    ]
    for (key, value) in extra { payload[key] = value }
    // Deliberately never include assetDescriptor.url, signed URLs or headers.
    return payload
  }

  private func milliseconds(_ time: CMTime) -> Int64 {
    let seconds = CMTimeGetSeconds(time)
    guard seconds.isFinite, seconds >= 0 else { return 0 }
    return Int64((seconds * 1_000).rounded())
  }

  private func sanitizedReason(_ value: String) -> String {
    switch value {
    case "access_revoked", "message_deleted", "rights_changed", "logout":
      return value
    default:
      return "access_revoked"
    }
  }

  private func routeReasonName(_ reason: AVAudioSession.RouteChangeReason) -> String {
    switch reason {
    case .newDeviceAvailable: return "newDeviceAvailable"
    case .oldDeviceUnavailable: return "oldDeviceUnavailable"
    case .categoryChange: return "categoryChange"
    case .override: return "override"
    case .wakeFromSleep: return "wakeFromSleep"
    case .noSuitableRouteForCategory: return "noSuitableRoute"
    case .routeConfigurationChange: return "routeConfigurationChange"
    case .unknown: return "unknown"
    @unknown default: return "unknown"
    }
  }

  private func waitingReasonName(_ reason: AVPlayer.WaitingReason) -> String {
    switch reason {
    case .toMinimizeStalls: return "minimizeStalls"
    case .evaluatingBufferingRate: return "evaluatingBufferingRate"
    case .noItemToPlay: return "noItemToPlay"
    default: return "unknown"
    }
  }

  // MARK: AVPictureInPictureControllerDelegate

  func pictureInPictureControllerWillStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    let attempt = pendingPiPStartAttempt ??
      beginPiPStartAttempt(origin: .automatic)
    if rejectedPiPStartAttemptID == attempt.id {
      let errorCode = rejectedPiPStartErrorCode ??
        NexusPiPBackgroundWatchdogPolicy.errorCode(for: attempt.origin)
      player.pause()
      if playbackState != .completed {
        playbackState = .paused
      }
      pipState = .failed
      emitPlayback(errorCode: errorCode)
      emitState(errorCode: errorCode)
      return
    }
    pipState = .starting
    emitState()
  }

  func pictureInPictureControllerDidStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    cancelBackgroundPiPWatchdog()
    if let attempt = pendingPiPStartAttempt,
       rejectedPiPStartAttemptID == attempt.id {
      let errorCode = rejectedPiPStartErrorCode ??
        NexusPiPBackgroundWatchdogPolicy.errorCode(for: attempt.origin)
      pendingPiPStartAttempt = nil
      rejectedPiPStartAttemptID = nil
      rejectedPiPStartErrorCode = nil
      forcedPiPStopErrorCode = errorCode
      player.pause()
      if playbackState != .completed {
        playbackState = .paused
      }
      // Never publish `.active` for a start that arrived after its hard
      // deadline. Stop the system window immediately and keep Flutter in the
      // safe failed state with the player paused.
      pipState = .failed
      emitPlayback(errorCode: errorCode)
      emitState(
        errorCode: errorCode,
        extra: ["latePiPStartRejected": true]
      )
      pictureInPictureController.stopPictureInPicture()
      return
    }
    pendingPiPStartAttempt = nil
    rejectedPiPStartAttemptID = nil
    rejectedPiPStartErrorCode = nil
    forcedPiPStopErrorCode = nil
    pipState = .active
    emitState()
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    cancelBackgroundPiPWatchdog()
    pendingPiPStartAttempt = nil
    rejectedPiPStartAttemptID = nil
    rejectedPiPStartErrorCode = nil
    forcedPiPStopErrorCode = nil
    pipState = .failed
    if UIApplication.shared.applicationState != .active {
      player.pause()
      if playbackState != .completed {
        playbackState = .paused
      }
      emitPlayback(errorCode: "pip_start_failed")
    }
    let native = error as NSError
    emitState(
      errorCode: "pip_start_failed",
      extra: ["nativeDomain": native.domain, "nativeCode": native.code]
    )
  }

  func pictureInPictureControllerWillStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    if let forcedPiPStopErrorCode {
      pipState = .failed
      emitState(errorCode: forcedPiPStopErrorCode)
      return
    }
    pipState = .stopping
    emitState()
  }

  func pictureInPictureControllerDidStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    if let forcedPiPStopErrorCode {
      self.forcedPiPStopErrorCode = nil
      player.pause()
      if playbackState != .completed {
        playbackState = .paused
      }
      pipState = .failed
      emitPlayback(errorCode: forcedPiPStopErrorCode)
      emitState(errorCode: forcedPiPStopErrorCode)
      return
    }
    pipState = .stopped
    emitState()
    // A system close does not request UI restoration. If no Flutter surface is
    // attached at that point, continuing audio would create a hidden player.
    if playerLayer.superlayer == nil {
      player.pause()
      emitPlayback()
    }
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
      completionHandler: @escaping (Bool) -> Void
  ) {
    pendingRestoreCompletion?(false)
    restoreTimeout?.cancel()
    pendingRestoreCompletion = completionHandler
    pipState = .restoring
    emit(
      event: "restoreRequested",
      extra: ["restoreTimeoutMs": 8_000]
    )
    emitState()

    let timeout = DispatchWorkItem { [weak self] in
      guard let self, let completion = self.pendingRestoreCompletion else { return }
      self.pendingRestoreCompletion = nil
      self.restoreTimeout = nil
      completion(false)
      self.pipState = .failed
      self.emitState(errorCode: "restore_timeout")
    }
    restoreTimeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
  }
}

private final class NexusVideoPlatformViewFactory: NSObject, FlutterPlatformViewFactory {
  private weak var store: NexusVideoSessionStore?

  init(store: NexusVideoSessionStore) {
    self.store = store
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    let sessionId = (args as? [String: Any])?["sessionId"] as? String
    let session = store?.currentSession
    let matchingSession = session?.id == sessionId ? session : nil
    return NexusVideoPlatformView(frame: frame, session: matchingSession)
  }
}

private final class NexusVideoPlatformView: NSObject, FlutterPlatformView {
  private let containerView: NexusVideoLayerContainerView

  init(frame: CGRect, session: NexusNativeVideoSession?) {
    containerView = NexusVideoLayerContainerView(frame: frame, session: session)
    super.init()
  }

  func view() -> UIView { containerView }
}

private final class NexusVideoLayerContainerView: UIView {
  private weak var session: NexusNativeVideoSession?

  init(frame: CGRect, session: NexusNativeVideoSession?) {
    self.session = session
    super.init(frame: frame)
    backgroundColor = .black
    isOpaque = true
    session?.attachPlayerLayer(to: layer, frame: bounds)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is unavailable")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    session?.attachPlayerLayer(to: layer, frame: bounds)
  }

  deinit {
    session?.detachPlayerLayer(from: layer)
  }
}
