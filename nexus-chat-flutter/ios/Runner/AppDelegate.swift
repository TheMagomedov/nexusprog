import Flutter
import FirebaseMessaging
import AVFoundation
import CallKit
import CoreImage
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var didRegisterNativeGlassEffectView = false
  private var didRegisterEphemeralMediaBridge = false
  private var didRegisterAttachmentLocationBridge = false
  private var didRegisterBrowserWorkspaceBridge = false
  private let browserWorkspaceFileResolver = NexusWorkspaceFileResolver()
  private var glassEnvironmentBridge: NexusGlassEnvironmentBridge?
  private var nexusVideoPlaybackPlugin: NexusVideoPlaybackPlugin?
  private var nexusOneTimeMediaPlugin: NexusOneTimeMediaPlugin?
  private var nexusTwitchPlayerPlugin: NexusTwitchPlayerPlugin?
  private var nexusMessageTransferPlugin: NexusMessageTransferPlugin?
  private var systemChannel: FlutterMethodChannel?
  private var systemChannels: [ObjectIdentifier: FlutterMethodChannel] = [:]
  private var mediaSessionChannel: FlutterMethodChannel?
  private var mediaSessionActivityKey: String?
  private var mediaSessionActivityKind: String?
  private var mediaSessionVideoOwnershipId: String?
  private var mediaSessionIsBackgrounded = false
  private var mediaSessionObservers: [NSObjectProtocol] = []
  private let mediaSessionCallObserver = CXCallObserver()
  private var voiceNowPlayingChannel: FlutterMethodChannel?
  private var voiceNowPlayingCommandTargets: [(MPRemoteCommand, Any)] = []
  private var voiceNowPlayingHasContent = false
  private var voiceNowPlayingIsPlaying = false
  private lazy var nativeCallService: IosNativeCallService = {
    let service = IosNativeCallService()
    service.onRequiresFlutterRuntime = { [weak self] in
      self?.ensureFlutterRuntimeForCallBridge()
    }
    return service
  }()
  private var pendingNotificationTap: [String: String]?
  private var pendingInviteLink: [String: String]?
  private var pendingWebLoginLink: [String: String]?
  private var screenSecurityEnabled = false
  private var screenSecurityOwners: Set<String> = []
  private weak var screenCaptureShieldView: UIView?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Registering against FlutterAppDelegate's registry eagerly creates and
    // runs Flutter's launch engine (headless-capable). The storyboard
    // FlutterViewController later adopts this same engine via takeLaunchEngine,
    // so terminated VoIP delivery does not create a competing Dart isolate.
    GeneratedPluginRegistrant.register(with: self)
    registerNativeGlassEffectView(with: self)
    registerEphemeralMediaBridge(with: self)
    registerAttachmentLocationBridge(with: self)
    registerBrowserWorkspaceBridge(with: self)
    registerGlassEnvironmentBridge(with: self)
    registerNexusVideoPlaybackPlugin(with: self)
    registerNexusOneTimeMediaPlugin(with: self)
    registerNexusTwitchPlayerPlugin(with: self)
    registerNexusMessageTransferPlugin(with: self)
    configureSystemChannel(with: self)
    configureMediaSessionChannel(with: self)
    configureVoiceNowPlayingChannel(with: self)
    nativeCallService.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ application: UIApplication,
    handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @escaping () -> Void
  ) {
    if nexusMessageTransferPlugin?.handleBackgroundEvents(
      identifier: identifier,
      completionHandler: completionHandler
    ) == true {
      return
    }
    super.application(
      application,
      handleEventsForBackgroundURLSession: identifier,
      completionHandler: completionHandler
    )
  }

  override func application(
    _ application: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if handleDeepLink(url) {
      return true
    }
    return super.application(application, open: url, options: options)
  }

  override func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
  ) -> Bool {
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
       let url = userActivity.webpageURL,
       handleDeepLink(url) {
      return true
    }
    return super.application(
      application,
      continue: userActivity,
      restorationHandler: restorationHandler
    )
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Plugins were registered on the launch engine in didFinishLaunching.
    // Rebind app-owned channels only; registering plugins twice can create
    // duplicate PushKit/Firebase/WebRTC delegates on the same engine.
    registerNativeGlassEffectView(with: engineBridge.pluginRegistry)
    registerEphemeralMediaBridge(with: engineBridge.pluginRegistry)
    registerAttachmentLocationBridge(with: engineBridge.pluginRegistry)
    registerBrowserWorkspaceBridge(with: engineBridge.pluginRegistry)
    registerGlassEnvironmentBridge(with: engineBridge.pluginRegistry)
    registerNexusVideoPlaybackPlugin(with: engineBridge.pluginRegistry)
    registerNexusOneTimeMediaPlugin(with: engineBridge.pluginRegistry)
    registerNexusTwitchPlayerPlugin(with: engineBridge.pluginRegistry)
    registerNexusMessageTransferPlugin(with: engineBridge.pluginRegistry)
    configureSystemChannel(with: engineBridge.pluginRegistry)
    configureMediaSessionChannel(with: engineBridge.pluginRegistry)
    configureVoiceNowPlayingChannel(with: engineBridge.pluginRegistry)
  }

  private func registerNativeGlassEffectView(with registry: FlutterPluginRegistry) {
    if didRegisterNativeGlassEffectView {
      return
    }
    guard let registrar = registry.registrar(forPlugin: "NativeGlassEffectView") else {
      return
    }
    registrar.register(
      NativeGlassEffectViewFactory(messenger: registrar.messenger()),
      withId: "nexus/native_glass_effect"
    )
    didRegisterNativeGlassEffectView = true
  }

  private func registerEphemeralMediaBridge(
    with registry: FlutterPluginRegistry
  ) {
    // `didFinishLaunching` and `didInitializeImplicitFlutterEngine` both point
    // at the launch engine. Flutter asserts before returning a registrar when
    // the same plugin key is requested twice, so the guard must live outside
    // `EphemeralMediaNativeBridge.register(with:)`.
    guard !didRegisterEphemeralMediaBridge else { return }
    EphemeralMediaNativeBridge.register(with: registry)
    didRegisterEphemeralMediaBridge = true
  }

  private func registerNexusVideoPlaybackPlugin(
    with registry: FlutterPluginRegistry
  ) {
    guard nexusVideoPlaybackPlugin == nil else { return }
    guard let registrar = registry.registrar(
      forPlugin: "NexusVideoPlaybackPlugin"
    ) else { return }
    nexusVideoPlaybackPlugin = NexusVideoPlaybackPlugin.install(
      with: registrar
    )
  }

  private func registerNexusOneTimeMediaPlugin(
    with registry: FlutterPluginRegistry
  ) {
    guard nexusOneTimeMediaPlugin == nil else { return }
    guard let registrar = registry.registrar(
      forPlugin: "NexusOneTimeMediaPlugin"
    ) else { return }
    nexusOneTimeMediaPlugin = NexusOneTimeMediaPlugin.install(with: registrar)
  }

  private func registerNexusTwitchPlayerPlugin(
    with registry: FlutterPluginRegistry
  ) {
    guard nexusTwitchPlayerPlugin == nil else { return }
    guard let registrar = registry.registrar(
      forPlugin: "NexusTwitchPlayerPlugin"
    ) else { return }
    nexusTwitchPlayerPlugin = NexusTwitchPlayerPlugin.install(with: registrar)
  }

  private func registerNexusMessageTransferPlugin(
    with registry: FlutterPluginRegistry
  ) {
    guard nexusMessageTransferPlugin == nil else { return }
    guard let registrar = registry.registrar(
      forPlugin: "NexusMessageTransferPlugin"
    ) else { return }
    nexusMessageTransferPlugin = NexusMessageTransferPlugin.install(
      with: registrar
    )
  }

  private func registerAttachmentLocationBridge(
    with registry: FlutterPluginRegistry
  ) {
    if didRegisterAttachmentLocationBridge {
      return
    }
    NexusAttachmentLocationBridge.register(with: registry)
    didRegisterAttachmentLocationBridge = true
  }

  private func registerBrowserWorkspaceBridge(
    with registry: FlutterPluginRegistry
  ) {
    guard !didRegisterBrowserWorkspaceBridge else { return }
    guard let registrar = registry.registrar(
      forPlugin: "NexusBrowserWorkspaceBridge"
    ) else { return }
    NexusBrowserWorkspaceBridge.register(
      with: registrar,
      fileResolver: browserWorkspaceFileResolver
    )
    didRegisterBrowserWorkspaceBridge = true
  }

  private func registerGlassEnvironmentBridge(
    with registry: FlutterPluginRegistry
  ) {
    guard glassEnvironmentBridge == nil else {
      return
    }
    guard let registrar = registry.registrar(
      forPlugin: "NexusGlassEnvironmentBridge"
    ) else {
      return
    }
    glassEnvironmentBridge = NexusGlassEnvironmentBridge(
      messenger: registrar.messenger()
    )
  }

  private func configureSystemChannel(with registry: FlutterPluginRegistry) {
    // The storyboard FlutterViewController adopts the launch engine that was
    // already configured in didFinishLaunching. Asking that same engine for
    // the NexusSystemChannel registrar twice is a fatal duplicate-plugin-key
    // assertion, so retain and reuse the existing channel.
    if systemChannel != nil {
      return
    }
    guard let registrar = registry.registrar(forPlugin: "NexusSystemChannel") else {
      return
    }
    let messenger = registrar.messenger()
    let messengerId = ObjectIdentifier(messenger as AnyObject)
    if let existingChannel = systemChannels[messengerId] {
      systemChannel = existingChannel
      nativeCallService.attach(channel: existingChannel)
      return
    }

    let channel = FlutterMethodChannel(
      name: "com.nexus.nexus_chat/system",
      binaryMessenger: messenger
    )
    systemChannel = channel
    systemChannels[messengerId] = channel
    nativeCallService.attach(channel: channel)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }

      if self.nativeCallService.handle(call, from: channel, result: result) {
        return
      }

      switch call.method {
      case "consumeInitialNotificationTap":
        result(self.consume(&self.pendingNotificationTap))
      case "consumeInitialInviteLink":
        result(self.consume(&self.pendingInviteLink))
      case "consumeInitialWebLoginLink":
        result(self.consume(&self.pendingWebLoginLink))
      case "consumePendingPushToken":
        // FCM token is owned by firebase_messaging. Returning nil avoids
        // registering an APNs token as if it were an FCM token.
        result(nil)
      case "registerForRemoteNotifications":
        DispatchQueue.main.async {
          UIApplication.shared.registerForRemoteNotifications()
        }
        result(true)
      case "setScreenSecurity":
        let enabled = self.boolArgument(call.arguments, key: "enabled")
        let owner = ((call.arguments as? [String: Any])?["owner"] as? String)?
          .trimmingCharacters(in: .whitespacesAndNewlines)
        self.setScreenSecurityOwner(
          owner?.isEmpty == false ? owner! : "legacy",
          enabled: enabled
        )
        result(true)
      case "isScreenCaptured":
        result(UIScreen.main.isCaptured)
      case "getSystemTimeZoneIdentifier":
        result(TimeZone.current.identifier)
      case "startCallRingtone", "stopCallRingtone":
        result(true)
      case "renderProfileQr":
        self.renderProfileQr(call.arguments, result: result)
      case "shareProfileLinks":
        self.shareProfileLinks(call.arguments, result: result)
      case "composeRecordingSegments":
        self.composeRecordingSegments(call.arguments, result: result)
      case "protectRecordingDraftDirectory":
        self.protectRecordingDraftDirectory(call.arguments, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Unified media session

  private func configureMediaSessionChannel(with registry: FlutterPluginRegistry) {
    // didFinishLaunching and didInitializeImplicitFlutterEngine both refer to
    // the launch engine. Retaining the first channel avoids a duplicate
    // registrar key and guarantees a single AVAudioSession owner.
    guard mediaSessionChannel == nil else {
      return
    }
    guard let registrar = registry.registrar(forPlugin: "NexusMediaSessionChannel") else {
      return
    }

    let channel = FlutterMethodChannel(
      name: "com.nexus/media_session",
      binaryMessenger: registrar.messenger()
    )
    mediaSessionChannel = channel
    installMediaSessionObserversIfNeeded()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "request":
        result(self.requestMediaSession(call.arguments))
      case "release":
        result(self.releaseMediaSession(call.arguments))
      case "background":
        self.mediaSessionIsBackgrounded = self.boolArgument(
          call.arguments,
          key: "entering"
        )
        result(self.mediaSessionSnapshot(configured: true))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func requestMediaSession(_ arguments: Any?) -> [String: Any] {
    guard let map = arguments as? [String: Any],
          let kind = map["kind"] as? String,
          !kind.isEmpty else {
      return mediaSessionSnapshot(
        configured: false,
        error: "Missing media activity kind"
      )
    }

    if kind == "idle" {
      return deactivateMediaSessionIfAllowed(clearOwner: true)
    }

    guard let activityKey = mediaSessionKey(kind: kind, arguments: map) else {
      return mediaSessionSnapshot(
        configured: false,
        error: "Missing media activity identifier"
      )
    }

    // CallKit/WebRTC owns AVAudioSession while a call is active. Changing its
    // category or deactivating it here would break two-way call audio.
    guard !isCallKitAudioSessionActive else {
      return mediaSessionSnapshot(
        configured: false,
        error: "CallKit audio session is active",
        extra: ["call_active": true]
      )
    }

    if mediaSessionActivityKey == activityKey {
      // iOS can deactivate the session during a recoverable interruption even
      // though Dart deliberately retains the AVPlayer/PiP ownership permit.
      // Reassert activation without changing category/options, which preserves
      // the AirPlay route and never starts playback on its own.
      do {
        try AVAudioSession.sharedInstance().setActive(true)
        return mediaSessionSnapshot(
          configured: true,
          extra: ["reactivated": true]
        )
      } catch {
        return mediaSessionSnapshot(
          configured: false,
          error: error.localizedDescription,
          extra: ["reactivated": false]
        )
      }
    }

    let incomingVideoOwnershipId = videoOwnershipId(
      kind: kind,
      arguments: map
    )
    if let incomingVideoOwnershipId,
       incomingVideoOwnershipId == mediaSessionVideoOwnershipId,
       isContinuousVideoActivity(kind),
       mediaSessionActivityKind.map({ isContinuousVideoActivity($0) }) == true {
      // Inline/fullscreen, browser and PiP are surfaces of one AVPlayer. Only
      // transfer the logical owner; changing/deactivating AVAudioSession here
      // can drop an active AirPlay route or briefly duplicate audio.
      do {
        try AVAudioSession.sharedInstance().setActive(true)
        mediaSessionActivityKey = activityKey
        mediaSessionActivityKind = kind
        return mediaSessionSnapshot(
          configured: true,
          extra: ["continuous_video_transfer": true]
        )
      } catch {
        return mediaSessionSnapshot(
          configured: false,
          error: error.localizedDescription,
          extra: ["continuous_video_transfer": false]
        )
      }
    }

    let session = AVAudioSession.sharedInstance()
    do {
      switch kind {
      case "voiceRecording":
        try session.setCategory(
          .playAndRecord,
          mode: .default,
          options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
        )
        try? session.setPreferredSampleRate(48_000)
        try? session.setPreferredIOBufferDuration(0.01)
      case "videoNoteRecording":
        try session.setCategory(
          .playAndRecord,
          mode: .videoRecording,
          options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
        )
        try? session.setPreferredSampleRate(48_000)
        try? session.setPreferredIOBufferDuration(0.01)
      case "mediaCapture":
        try session.setCategory(
          .playAndRecord,
          mode: .videoRecording,
          options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
        )
        try? session.setPreferredSampleRate(48_000)
        try? session.setPreferredIOBufferDuration(0.01)
      case "voicePlayback", "voiceDraftPreview":
        try session.setCategory(
          .playback,
          mode: .spokenAudio,
          options: [.allowAirPlay]
        )
      case "oneTimeVoicePlayback":
        // One-time playback never advertises an external route or lock-screen
        // transport controls. The security viewer owns its terminal lifecycle.
        try session.setCategory(
          .playback,
          mode: .spokenAudio,
          options: []
        )
      case "oneTimeVideoNotePlayback":
        try session.setCategory(
          .playback,
          mode: .moviePlayback,
          options: []
        )
      case "normalVideoPlayback", "pictureInPicture", "browserPlayback",
           "profileVideo", "storyVideo", "mediaEditorPreview", "videoNotePreview":
        try session.setCategory(
          .playback,
          mode: .moviePlayback,
          options: [.allowAirPlay]
        )
      case "videoCall":
        try session.setCategory(
          .playAndRecord,
          mode: .videoChat,
          options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
        )
      default:
        return mediaSessionSnapshot(
          configured: false,
          error: "Unsupported media activity: \(kind)"
        )
      }

      try session.setActive(true)
      mediaSessionActivityKey = activityKey
      mediaSessionActivityKind = kind
      mediaSessionVideoOwnershipId = incomingVideoOwnershipId
      return mediaSessionSnapshot(configured: true)
    } catch {
      debugPrint("Media session request \(kind) failed: \(error)")
      return mediaSessionSnapshot(
        configured: false,
        error: error.localizedDescription
      )
    }
  }

  private func releaseMediaSession(_ arguments: Any?) -> [String: Any] {
    guard let map = arguments as? [String: Any],
          let kind = map["kind"] as? String,
          let requestedKey = mediaSessionKey(kind: kind, arguments: map) else {
      return mediaSessionSnapshot(
        configured: false,
        error: "Invalid media release"
      )
    }

    // A delayed release from an old Flutter client must never tear down a
    // newer player or recorder that has already acquired the session.
    guard requestedKey == mediaSessionActivityKey else {
      return mediaSessionSnapshot(
        configured: true,
        extra: ["released": false, "stale_release": true]
      )
    }
    return deactivateMediaSessionIfAllowed(clearOwner: true)
  }

  private func deactivateMediaSessionIfAllowed(clearOwner: Bool) -> [String: Any] {
    if isCallKitAudioSessionActive {
      if clearOwner {
        mediaSessionActivityKey = nil
        mediaSessionActivityKind = nil
        mediaSessionVideoOwnershipId = nil
      }
      return mediaSessionSnapshot(
        configured: true,
        extra: [
          "released": true,
          "deactivated": false,
          "call_active": true
        ]
      )
    }

    do {
      try AVAudioSession.sharedInstance().setActive(
        false,
        options: [.notifyOthersOnDeactivation]
      )
      if clearOwner {
        mediaSessionActivityKey = nil
        mediaSessionActivityKind = nil
        mediaSessionVideoOwnershipId = nil
      }
      return mediaSessionSnapshot(
        configured: true,
        extra: ["released": true, "deactivated": true]
      )
    } catch {
      // Interruption and CallKit races are expected on a real device. Report
      // diagnostics but never crash the Flutter engine.
      debugPrint("Media session release failed: \(error)")
      if clearOwner {
        mediaSessionActivityKey = nil
        mediaSessionActivityKind = nil
        mediaSessionVideoOwnershipId = nil
      }
      return mediaSessionSnapshot(
        configured: false,
        error: error.localizedDescription,
        extra: ["released": true, "deactivated": false]
      )
    }
  }

  private func mediaSessionKey(
    kind: String,
    arguments: [String: Any]
  ) -> String? {
    let identifierKey: String
    switch kind {
    case "idle":
      return "idle"
    case "profileVideo", "storyVideo":
      identifierKey = "media_id"
    case "voicePlayback", "oneTimeVoicePlayback", "oneTimeVideoNotePlayback":
      identifierKey = "message_id"
    case "videoCall":
      identifierKey = "call_id"
    case "normalVideoPlayback", "pictureInPicture":
      identifierKey = "session_id"
    case "browserPlayback":
      guard let tabId = arguments["browser_tab_id"] as? String,
            let sessionId = arguments["session_id"] as? String,
            !tabId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !sessionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return nil
      }
      return "\(kind):\(tabId):\(sessionId)"
    case "voiceDraftPreview", "voiceRecording", "videoNoteRecording", "videoNotePreview", "mediaEditorPreview", "mediaCapture":
      identifierKey = "draft_id"
    default:
      return nil
    }
    guard let identifier = arguments[identifierKey] as? String,
          !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    return "\(kind):\(identifier)"
  }

  private func isContinuousVideoActivity(_ kind: String) -> Bool {
    switch kind {
    case "normalVideoPlayback", "pictureInPicture", "browserPlayback":
      return true
    default:
      return false
    }
  }

  private func videoOwnershipId(
    kind: String,
    arguments: [String: Any]
  ) -> String? {
    guard isContinuousVideoActivity(kind),
          let sessionId = arguments["session_id"] as? String else {
      return nil
    }
    let normalized = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
    return normalized.isEmpty ? nil : normalized
  }

  private var isCallKitAudioSessionActive: Bool {
    // CXCallObserver is the source of truth. WebRTC may leave AVAudioSession's
    // mode set to voiceChat/videoChat briefly after CallKit has ended; treating
    // that stale mode as an active call would permanently block subsequent
    // voice notes, video notes, and playback until the next app launch.
    mediaSessionCallObserver.calls.contains(where: { !$0.hasEnded })
  }

  private func mediaSessionSnapshot(
    configured: Bool,
    error: String? = nil,
    extra: [String: Any] = [:]
  ) -> [String: Any] {
    let session = AVAudioSession.sharedInstance()
    var value: [String: Any] = [
      "configured": configured,
      "activity": mediaSessionActivityKind ?? "idle",
      "audio_category": session.category.rawValue,
      "audio_mode": session.mode.rawValue,
      "route": mediaSessionRouteDescription(session.currentRoute),
      "backgrounded": mediaSessionIsBackgrounded
    ]
    if let error {
      value["error"] = error
    }
    for (key, item) in extra {
      value[key] = item
    }
    return value
  }

  private func mediaSessionRouteDescription(
    _ route: AVAudioSessionRouteDescription
  ) -> String {
    let outputs = route.outputs.map { $0.portType.rawValue }
    return outputs.isEmpty ? "none" : outputs.joined(separator: ",")
  }

  private func installMediaSessionObserversIfNeeded() {
    guard mediaSessionObservers.isEmpty else {
      return
    }
    let center = NotificationCenter.default
    mediaSessionObservers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] notification in
        self?.handleMediaSessionInterruption(notification)
      }
    )
    mediaSessionObservers.append(
      center.addObserver(
        forName: AVAudioSession.routeChangeNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] notification in
        self?.handleMediaSessionRouteChange(notification)
      }
    )
  }

  private func handleMediaSessionInterruption(_ notification: Notification) {
    guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
      return
    }
    var arguments: [String: Any] = ["type": type == .began ? "began" : "ended"]
    if type == .ended,
       let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt {
      let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
      arguments["should_resume"] = options.contains(.shouldResume)
    }
    mediaSessionChannel?.invokeMethod(
      type == .began ? "interruptionBegan" : "interruptionEnded",
      arguments: arguments
    )
  }

  private func handleMediaSessionRouteChange(_ notification: Notification) {
    guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
          let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
      return
    }
    let dartReason: String
    switch reason {
    case .oldDeviceUnavailable:
      dartReason = "oldDeviceUnavailable"
    case .newDeviceAvailable:
      dartReason = "newDeviceAvailable"
    case .categoryChange:
      dartReason = "categoryChange"
    default:
      dartReason = "unknown"
    }
    let previousRoute = notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey]
      as? AVAudioSessionRouteDescription
    mediaSessionChannel?.invokeMethod(
      "routeChange",
      arguments: [
        "reason": dartReason,
        "headphoneDisconnect": reason == .oldDeviceUnavailable,
        "previous_route": previousRoute.map(mediaSessionRouteDescription) ?? "none",
        "route": mediaSessionRouteDescription(AVAudioSession.sharedInstance().currentRoute)
      ]
    )
  }

  // MARK: - Voice message Now Playing / remote commands

  private func configureVoiceNowPlayingChannel(
    with registry: FlutterPluginRegistry
  ) {
    // The launch engine is exposed through both AppDelegate callbacks. Keep a
    // single retained channel and a single set of MPRemoteCommand targets so
    // an AirPods/Lock Screen action can never be delivered twice.
    guard voiceNowPlayingChannel == nil else {
      return
    }
    guard let registrar = registry.registrar(
      forPlugin: "NexusVoiceNowPlayingChannel"
    ) else {
      return
    }

    let channel = FlutterMethodChannel(
      name: "com.nexus/voice_now_playing",
      binaryMessenger: registrar.messenger()
    )
    voiceNowPlayingChannel = channel
    installVoiceNowPlayingCommandTargetsIfNeeded()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "update":
        self.updateVoiceNowPlaying(call.arguments, result: result)
      case "clear":
        self.clearVoiceNowPlaying()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func updateVoiceNowPlaying(
    _ arguments: Any?,
    result: FlutterResult
  ) {
    guard let map = arguments as? [String: Any],
          let rawTitle = map["title"] as? String else {
      result(FlutterError(
        code: "invalid_now_playing",
        message: "Voice Now Playing metadata is invalid",
        details: nil
      ))
      return
    }

    let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let artist = (map["artist"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let duration = max(0, finiteDouble(map["duration"]) ?? 0)
    let position = min(
      duration > 0 ? duration : Double.greatestFiniteMagnitude,
      max(0, finiteDouble(map["position"]) ?? 0)
    )
    let rate = min(4, max(0.5, finiteDouble(map["rate"]) ?? 1))
    let playing = boolArgument(arguments, key: "playing")

    var info: [String: Any] = [
      MPMediaItemPropertyTitle: title.isEmpty ? "Nexus" : title,
      MPMediaItemPropertyArtist: artist.isEmpty
        ? "Voice message · Nexus"
        : artist,
      MPMediaItemPropertyPlaybackDuration: duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? rate : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
      MPNowPlayingInfoPropertyMediaType:
        MPNowPlayingInfoMediaType.audio.rawValue,
      MPNowPlayingInfoPropertyIsLiveStream: false
    ]
    // Keeping the duration key out for a not-yet-loaded stream prevents the
    // system scrubber from displaying an invalid 0:00 timeline.
    if duration <= 0 {
      info.removeValue(forKey: MPMediaItemPropertyPlaybackDuration)
    }

    voiceNowPlayingHasContent = true
    voiceNowPlayingIsPlaying = playing
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = info
    center.playbackState = playing ? .playing : .paused
    updateVoiceNowPlayingCommandAvailability(
      playing: playing,
      canSeek: duration > 0
    )
    result(true)
  }

  private func clearVoiceNowPlaying() {
    voiceNowPlayingHasContent = false
    voiceNowPlayingIsPlaying = false
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    center.playbackState = .stopped
    updateVoiceNowPlayingCommandAvailability(
      playing: false,
      canSeek: false,
      hasContent: false
    )
  }

  private func installVoiceNowPlayingCommandTargetsIfNeeded() {
    guard voiceNowPlayingCommandTargets.isEmpty else {
      return
    }
    let commands = MPRemoteCommandCenter.shared()

    let playTarget = commands.playCommand.addTarget { [weak self] _ in
      guard let self, self.voiceNowPlayingHasContent else {
        return .noSuchContent
      }
      self.sendVoiceNowPlayingEvent("remotePlay")
      return .success
    }
    voiceNowPlayingCommandTargets.append((commands.playCommand, playTarget))

    let pauseTarget = commands.pauseCommand.addTarget { [weak self] _ in
      guard let self, self.voiceNowPlayingHasContent else {
        return .noSuchContent
      }
      self.sendVoiceNowPlayingEvent("remotePause")
      return .success
    }
    voiceNowPlayingCommandTargets.append((commands.pauseCommand, pauseTarget))

    let toggleTarget = commands.togglePlayPauseCommand.addTarget {
      [weak self] _ in
      guard let self, self.voiceNowPlayingHasContent else {
        return .noSuchContent
      }
      self.sendVoiceNowPlayingEvent(
        self.voiceNowPlayingIsPlaying ? "remotePause" : "remotePlay"
      )
      return .success
    }
    voiceNowPlayingCommandTargets.append((
      commands.togglePlayPauseCommand,
      toggleTarget
    ))

    let seekTarget = commands.changePlaybackPositionCommand.addTarget {
      [weak self] event in
      guard let self, self.voiceNowPlayingHasContent,
            let seekEvent = event as? MPChangePlaybackPositionCommandEvent else {
        return .noSuchContent
      }
      self.sendVoiceNowPlayingEvent(
        "remoteSeek",
        arguments: ["position": max(0, seekEvent.positionTime)]
      )
      return .success
    }
    voiceNowPlayingCommandTargets.append((
      commands.changePlaybackPositionCommand,
      seekTarget
    ))

    // Nexus does not expose playlist semantics for voice messages. Explicitly
    // disable unrelated global commands so another plugin cannot leave stale
    // controls on the Lock Screen.
    commands.nextTrackCommand.isEnabled = false
    commands.previousTrackCommand.isEnabled = false
    commands.skipForwardCommand.isEnabled = false
    commands.skipBackwardCommand.isEnabled = false
    updateVoiceNowPlayingCommandAvailability(
      playing: false,
      canSeek: false,
      hasContent: false
    )
  }

  private func updateVoiceNowPlayingCommandAvailability(
    playing: Bool,
    canSeek: Bool,
    hasContent: Bool? = nil
  ) {
    let contentAvailable = hasContent ?? voiceNowPlayingHasContent
    let commands = MPRemoteCommandCenter.shared()
    commands.playCommand.isEnabled = contentAvailable && !playing
    commands.pauseCommand.isEnabled = contentAvailable && playing
    commands.togglePlayPauseCommand.isEnabled = contentAvailable
    commands.changePlaybackPositionCommand.isEnabled =
      contentAvailable && canSeek
  }

  private func sendVoiceNowPlayingEvent(
    _ method: String,
    arguments: [String: Any]? = nil
  ) {
    guard voiceNowPlayingHasContent else {
      return
    }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.voiceNowPlayingHasContent else {
        return
      }
      self.voiceNowPlayingChannel?.invokeMethod(method, arguments: arguments)
    }
  }

  private func finiteDouble(_ value: Any?) -> Double? {
    let number: Double?
    if let value = value as? NSNumber {
      number = value.doubleValue
    } else if let value = value as? String {
      number = Double(value)
    } else {
      number = nil
    }
    guard let number, number.isFinite else {
      return nil
    }
    return number
  }

  /// Keeps recorder manifests and media segments out of backups and encrypted
  /// while the device is locked. The path is accepted only inside this app's
  /// Application Support container; symbolic links are never followed.
  private func protectRecordingDraftDirectory(
    _ arguments: Any?,
    result: @escaping FlutterResult
  ) {
    guard let map = arguments as? [String: Any],
          let rawPath = map["path"] as? String,
          !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
          ).first else {
      result(FlutterError(
        code: "invalid_recording_directory",
        message: "Recording draft directory is invalid",
        details: nil
      ))
      return
    }

    let supportURL = applicationSupport.standardizedFileURL
      .resolvingSymlinksInPath()
    let directoryURL = URL(fileURLWithPath: rawPath, isDirectory: true)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let supportPrefix = supportURL.path.hasSuffix("/")
      ? supportURL.path
      : supportURL.path + "/"
    guard directoryURL.path.hasPrefix(supportPrefix) else {
      result(FlutterError(
        code: "recording_directory_outside_container",
        message: "Recording draft directory is outside Application Support",
        details: nil
      ))
      return
    }

    DispatchQueue.global(qos: .utility).async {
      do {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
          at: directoryURL,
          withIntermediateDirectories: true
        )
        var protectedURLs = [directoryURL]
        if let enumerator = fileManager.enumerator(
          at: directoryURL,
          includingPropertiesForKeys: [.isSymbolicLinkKey],
          options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
          for case let childURL as URL in enumerator {
            let values = try childURL.resourceValues(
              forKeys: [.isSymbolicLinkKey]
            )
            if values.isSymbolicLink == true {
              enumerator.skipDescendants()
              continue
            }
            protectedURLs.append(childURL)
          }
        }

        for var url in protectedURLs {
          try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
          )
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try url.setResourceValues(values)
        }
        DispatchQueue.main.async { result(true) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(
            code: "recording_directory_protection_failed",
            message: error.localizedDescription,
            details: nil
          ))
        }
      }
    }
  }

  /// Joins pause/resume recorder segments without inserting the wall-clock
  /// pause time. Video notes are normalized to a square 720p canvas, while
  /// voice messages remain AAC in an M4A container.
  private func composeRecordingSegments(
    _ arguments: Any?,
    result: @escaping FlutterResult
  ) {
    guard let map = arguments as? [String: Any],
          let kind = map["kind"] as? String,
          kind == "voice" || kind == "videoNote",
          let paths = map["paths"] as? [String],
          !paths.isEmpty,
          let outputPath = map["outputPath"] as? String,
          !outputPath.isEmpty else {
      result(FlutterError(code: "invalid_recording_segments", message: "Recording segments are invalid", details: nil))
      return
    }

    let width = max(320, (map["width"] as? NSNumber)?.intValue ?? 720)
    let height = max(320, (map["height"] as? NSNumber)?.intValue ?? 720)
    let fps = max(24, min(60, (map["fps"] as? NSNumber)?.int32Value ?? 30))
    let segmentDurationsMs = (map["durationsMs"] as? [NSNumber])?.map(\.doubleValue)
    let totalDurationMs = finiteDouble(map["totalDurationMs"])

    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let urls = try paths.map { path -> URL in
          let url = URL(fileURLWithPath: path)
          guard FileManager.default.fileExists(atPath: url.path) else {
            throw NSError(
              domain: "NexusRecordingExport",
              code: 2,
              userInfo: [NSLocalizedDescriptionKey: "A recording segment is missing"]
            )
          }
          return url
        }
        let outputURL = URL(fileURLWithPath: outputPath)
        try? FileManager.default.removeItem(at: outputURL)
        try FileManager.default.createDirectory(
          at: outputURL.deletingLastPathComponent(),
          withIntermediateDirectories: true
        )

        if kind == "voice" {
          try self.exportVoiceSegments(
            urls,
            durationsMs: segmentDurationsMs,
            maximumDurationMs: totalDurationMs,
            to: outputURL
          ) { exportResult in
            DispatchQueue.main.async {
              switch exportResult {
              case .success(let url): result(url.path)
              case .failure(let error):
                result(FlutterError(code: "voice_export_failed", message: error.localizedDescription, details: nil))
              }
            }
          }
        } else {
          try self.exportVideoNoteSegments(
            urls,
            durationsMs: segmentDurationsMs,
            maximumDurationMs: totalDurationMs,
            to: outputURL,
            renderSize: CGSize(width: width, height: height),
            fps: fps
          ) { exportResult in
            DispatchQueue.main.async {
              switch exportResult {
              case .success(let url): result(url.path)
              case .failure(let error):
                result(FlutterError(code: "video_export_failed", message: error.localizedDescription, details: nil))
              }
            }
          }
        }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "recording_export_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func exportVoiceSegments(
    _ urls: [URL],
    durationsMs: [Double]?,
    maximumDurationMs: Double?,
    to outputURL: URL,
    completion: @escaping (Result<URL, Error>) -> Void
  ) throws {
    let composition = AVMutableComposition()
    guard let outputTrack = composition.addMutableTrack(
      withMediaType: .audio,
      preferredTrackID: kCMPersistentTrackID_Invalid
    ) else {
      throw NSError(domain: "NexusRecordingExport", code: 3, userInfo: [NSLocalizedDescriptionKey: "Audio track unavailable"])
    }
    var cursor = CMTime.zero
    var insertedRanges: [CMTimeRange] = []
    let maximumDuration = maximumDurationMs.flatMap { milliseconds -> CMTime? in
      guard milliseconds.isFinite, milliseconds > 0 else { return nil }
      return CMTime(seconds: milliseconds / 1_000, preferredTimescale: 48_000)
    }
    for (index, url) in urls.enumerated() {
      let asset = AVURLAsset(url: url)
      guard let sourceTrack = asset.tracks(withMediaType: .audio).first else {
        throw NSError(
          domain: "NexusRecordingExport",
          code: 9,
          userInfo: [NSLocalizedDescriptionKey: "A voice recording segment has no audio track"]
        )
      }
      var sourceRange = sourceTrack.timeRange
      if let durationsMs,
         index < durationsMs.count,
         durationsMs[index].isFinite,
         durationsMs[index] > 0 {
        let requested = CMTime(
          seconds: durationsMs[index] / 1_000,
          preferredTimescale: 48_000
        )
        sourceRange = CMTimeRange(
          start: sourceRange.start,
          duration: CMTimeMinimum(sourceRange.duration, requested)
        )
      }
      if let maximumDuration {
        let remaining = CMTimeSubtract(maximumDuration, cursor)
        if remaining <= .zero { break }
        sourceRange = CMTimeRange(
          start: sourceRange.start,
          duration: CMTimeMinimum(sourceRange.duration, remaining)
        )
      }
      guard sourceRange.duration.isNumeric, sourceRange.duration > .zero else {
        throw NSError(
          domain: "NexusRecordingExport",
          code: 10,
          userInfo: [NSLocalizedDescriptionKey: "A voice recording segment is empty"]
        )
      }
      let destinationRange = CMTimeRange(
        start: cursor,
        duration: sourceRange.duration
      )
      try outputTrack.insertTimeRange(
        sourceRange,
        of: sourceTrack,
        at: cursor
      )
      insertedRanges.append(destinationRange)
      cursor = cursor + sourceRange.duration
    }
    guard cursor > .zero,
          let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
      throw NSError(domain: "NexusRecordingExport", code: 4, userInfo: [NSLocalizedDescriptionKey: "No recorded audio to export"])
    }
    exporter.outputURL = outputURL
    exporter.outputFileType = .m4a
    exporter.shouldOptimizeForNetworkUse = true

    // Closing AAC segments can leave a discontinuity at a pause boundary.
    // A tiny five-millisecond ramp removes audible clicks without inserting
    // any of the wall-clock pause into the final message.
    if insertedRanges.count > 1 {
      let parameters = AVMutableAudioMixInputParameters(track: outputTrack)
      let maximumFade = CMTime(seconds: 0.005, preferredTimescale: 48_000)
      for (index, range) in insertedRanges.enumerated() {
        let fade = CMTimeMinimum(
          maximumFade,
          CMTimeMultiplyByFloat64(range.duration, multiplier: 0.25)
        )
        guard fade > .zero else { continue }
        if index > 0 {
          parameters.setVolumeRamp(
            fromStartVolume: 0,
            toEndVolume: 1,
            timeRange: CMTimeRange(start: range.start, duration: fade)
          )
        }
        if index < insertedRanges.count - 1 {
          parameters.setVolumeRamp(
            fromStartVolume: 1,
            toEndVolume: 0,
            timeRange: CMTimeRange(
              start: CMTimeSubtract(range.end, fade),
              duration: fade
            )
          )
        }
      }
      let audioMix = AVMutableAudioMix()
      audioMix.inputParameters = [parameters]
      exporter.audioMix = audioMix
    }

    exporter.exportAsynchronously {
      if exporter.status == .completed {
        completion(.success(outputURL))
      } else {
        completion(.failure(exporter.error ?? NSError(
          domain: "NexusRecordingExport",
          code: 5,
          userInfo: [NSLocalizedDescriptionKey: "Audio export did not complete"]
        )))
      }
    }
  }

  private func exportVideoNoteSegments(
    _ urls: [URL],
    durationsMs: [Double]?,
    maximumDurationMs: Double?,
    to outputURL: URL,
    renderSize: CGSize,
    fps: Int32,
    completion: @escaping (Result<URL, Error>) -> Void
  ) throws {
    let composition = AVMutableComposition()
    guard let outputVideo = composition.addMutableTrack(
      withMediaType: .video,
      preferredTrackID: kCMPersistentTrackID_Invalid
    ) else {
      throw NSError(domain: "NexusRecordingExport", code: 6, userInfo: [NSLocalizedDescriptionKey: "Video track unavailable"])
    }
    let outputAudio = composition.addMutableTrack(
      withMediaType: .audio,
      preferredTrackID: kCMPersistentTrackID_Invalid
    )
    var cursor = CMTime.zero
    var instructions: [AVMutableVideoCompositionInstruction] = []

    let maximumDuration = maximumDurationMs.flatMap { milliseconds -> CMTime? in
      guard milliseconds.isFinite, milliseconds > 0 else { return nil }
      return CMTime(seconds: milliseconds / 1_000, preferredTimescale: 600)
    }
    for (index, url) in urls.enumerated() {
      let asset = AVURLAsset(url: url)
      guard let sourceVideo = asset.tracks(withMediaType: .video).first else {
        throw NSError(
          domain: "NexusRecordingExport",
          code: 11,
          userInfo: [NSLocalizedDescriptionKey: "A video-note segment has no video track"]
        )
      }
      var sourceRange = sourceVideo.timeRange
      if let durationsMs,
         index < durationsMs.count,
         durationsMs[index].isFinite,
         durationsMs[index] > 0 {
        let requested = CMTime(
          seconds: durationsMs[index] / 1_000,
          preferredTimescale: 600
        )
        sourceRange = CMTimeRange(
          start: sourceRange.start,
          duration: CMTimeMinimum(sourceRange.duration, requested)
        )
      }
      if let maximumDuration {
        let remaining = CMTimeSubtract(maximumDuration, cursor)
        if remaining <= .zero { break }
        sourceRange = CMTimeRange(
          start: sourceRange.start,
          duration: CMTimeMinimum(sourceRange.duration, remaining)
        )
      }
      guard sourceRange.duration.isNumeric, sourceRange.duration > .zero else {
        throw NSError(
          domain: "NexusRecordingExport",
          code: 12,
          userInfo: [NSLocalizedDescriptionKey: "A video-note segment is empty"]
        )
      }

      // Compute the aspect-fill transform before mutating the composition.
      // This avoids leaving an inserted-but-unaddressable range behind when a
      // camera produces malformed dimensions or orientation metadata.
      var transform = sourceVideo.preferredTransform
      let naturalRect = CGRect(origin: .zero, size: sourceVideo.naturalSize)
      var transformed = naturalRect.applying(transform).standardized
      guard transformed.width.isFinite,
            transformed.height.isFinite,
            transformed.width > 0,
            transformed.height > 0 else {
        throw NSError(
          domain: "NexusRecordingExport",
          code: 13,
          userInfo: [NSLocalizedDescriptionKey: "A video-note segment has invalid dimensions"]
        )
      }
      let scale = max(renderSize.width / transformed.width, renderSize.height / transformed.height)
      transform = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
      transformed = naturalRect.applying(transform).standardized
      let centerOffset = CGAffineTransform(
        translationX: (renderSize.width - transformed.width) / 2 - transformed.minX,
        y: (renderSize.height - transformed.height) / 2 - transformed.minY
      )
      transform = transform.concatenating(centerOffset)

      try outputVideo.insertTimeRange(sourceRange, of: sourceVideo, at: cursor)
      if let sourceAudio = asset.tracks(withMediaType: .audio).first,
         let outputAudio {
        // Camera audio may start a few frames after video or finish slightly
        // earlier. Insert only the real overlap so a short audio track cannot
        // make the whole segment export fail or silently lose its sound.
        let audioRange = CMTimeRangeGetIntersection(
          sourceAudio.timeRange,
          otherRange: sourceRange
        )
        if audioRange.duration.isNumeric, audioRange.duration > .zero {
          let destination = CMTimeAdd(
            cursor,
            CMTimeSubtract(audioRange.start, sourceRange.start)
          )
          try outputAudio.insertTimeRange(
            audioRange,
            of: sourceAudio,
            at: destination
          )
        }
      }

      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = CMTimeRange(
        start: cursor,
        duration: sourceRange.duration
      )
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: outputVideo)
      layer.setTransform(transform, at: cursor)
      instruction.layerInstructions = [layer]
      instructions.append(instruction)
      cursor = cursor + sourceRange.duration
    }

    guard cursor > .zero,
          let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
      throw NSError(domain: "NexusRecordingExport", code: 7, userInfo: [NSLocalizedDescriptionKey: "No recorded video to export"])
    }
    let videoComposition = AVMutableVideoComposition()
    videoComposition.renderSize = renderSize
    videoComposition.frameDuration = CMTime(value: 1, timescale: fps)
    videoComposition.instructions = instructions
    exporter.videoComposition = videoComposition
    exporter.outputURL = outputURL
    exporter.outputFileType = .mp4
    exporter.shouldOptimizeForNetworkUse = true
    exporter.exportAsynchronously {
      if exporter.status == .completed {
        completion(.success(outputURL))
      } else {
        completion(.failure(exporter.error ?? NSError(
          domain: "NexusRecordingExport",
          code: 8,
          userInfo: [NSLocalizedDescriptionKey: "Video export did not complete"]
        )))
      }
    }
  }

  /// Generates the profile QR locally so its payload never depends on a
  /// cached/server-rendered image. Core Image's QR generator uses square
  /// modules and finder patterns; an explicit 4-module white quiet zone is
  /// added before exporting the PNG.
  private func renderProfileQr(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let map = arguments as? [String: Any],
          let payload = map["payload"] as? String,
          !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let hex = map["color"] as? String,
          let foreground = color(fromHex: hex) else {
      result(FlutterError(code: "invalid_qr_arguments", message: "QR payload or color is invalid", details: nil))
      return
    }

    DispatchQueue.global(qos: .userInitiated).async {
      let data = Data(payload.utf8)
      guard let generator = CIFilter(name: "CIQRCodeGenerator") else {
        DispatchQueue.main.async {
          result(FlutterError(code: "qr_unavailable", message: "QR generator is unavailable", details: nil))
        }
        return
      }
      generator.setValue(data, forKey: "inputMessage")
      generator.setValue("M", forKey: "inputCorrectionLevel")
      guard let monochrome = generator.outputImage,
            let falseColor = CIFilter(name: "CIFalseColor") else {
        DispatchQueue.main.async {
          result(FlutterError(code: "qr_render_failed", message: "Could not create QR image", details: nil))
        }
        return
      }

      falseColor.setValue(monochrome, forKey: kCIInputImageKey)
      falseColor.setValue(CIColor(color: foreground), forKey: "inputColor0")
      falseColor.setValue(CIColor.white, forKey: "inputColor1")
      guard let colored = falseColor.outputImage else {
        DispatchQueue.main.async {
          result(FlutterError(code: "qr_render_failed", message: "Could not color QR image", details: nil))
        }
        return
      }

      let modules = Int(monochrome.extent.width.rounded())
      let quietModules = 4
      let moduleScale = 12
      let pixelSize = (modules + quietModules * 2) * moduleScale
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let ciContext = CIContext(options: [.useSoftwareRenderer: false])
      let scaleTransform = CGAffineTransform(
        scaleX: CGFloat(moduleScale),
        y: CGFloat(moduleScale)
      )
      let scaledCode = colored.transformed(by: scaleTransform)
      guard let codeCGImage = ciContext.createCGImage(
        scaledCode,
        from: scaledCode.extent.integral
      ) else {
        DispatchQueue.main.async {
          result(FlutterError(code: "qr_render_failed", message: "Could not rasterize QR image", details: nil))
        }
        return
      }
      let codeImage = UIImage(cgImage: codeCGImage, scale: 1, orientation: .up)
      let renderer = UIGraphicsImageRenderer(
        size: CGSize(width: pixelSize, height: pixelSize),
        format: format
      )
      let image = renderer.image { rendererContext in
        rendererContext.cgContext.interpolationQuality = .none
        rendererContext.cgContext.setShouldAntialias(false)
        UIColor.white.setFill()
        rendererContext.cgContext.fill(
          CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        )
        let inset = CGFloat(quietModules * moduleScale)
        let codeSize = CGFloat(modules * moduleScale)
        codeImage.draw(
          in: CGRect(x: inset, y: inset, width: codeSize, height: codeSize),
          blendMode: .copy,
          alpha: 1
        )
      }
      guard let png = image.pngData() else {
        DispatchQueue.main.async {
          result(FlutterError(code: "qr_export_failed", message: "Could not export QR image", details: nil))
        }
        return
      }
      DispatchQueue.main.async {
        result(FlutterStandardTypedData(bytes: png))
      }
    }
  }

  private func shareProfileLinks(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let map = arguments as? [String: Any],
          let items = map["items"] as? [String],
          items.count == 2,
          items.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
      result(FlutterError(code: "invalid_share_items", message: "Two profile links are required", details: nil))
      return
    }
    DispatchQueue.main.async {
      guard let root = self.topViewController() else {
        result(FlutterError(code: "share_unavailable", message: "No active view controller", details: nil))
        return
      }
      let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
      if let popover = activity.popoverPresentationController {
        popover.sourceView = root.view
        popover.sourceRect = CGRect(
          x: root.view.bounds.midX,
          y: root.view.bounds.maxY - 1,
          width: 1,
          height: 1
        )
        popover.permittedArrowDirections = []
      }
      root.present(activity, animated: true) {
        result(true)
      }
    }
  }

  private func topViewController() -> UIViewController? {
    guard let window = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .flatMap({ $0.windows })
      .first(where: { $0.isKeyWindow }) ?? UIApplication.shared.windows.first,
      var controller = window.rootViewController else {
      return nil
    }
    while let presented = controller.presentedViewController {
      controller = presented
    }
    if let navigation = controller as? UINavigationController {
      return navigation.visibleViewController ?? navigation
    }
    if let tabs = controller as? UITabBarController {
      return tabs.selectedViewController ?? tabs
    }
    return controller
  }

  private func color(fromHex value: String) -> UIColor? {
    let clean = value.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard clean.count == 6, let rgb = UInt64(clean, radix: 16) else {
      return nil
    }
    return UIColor(
      red: CGFloat((rgb >> 16) & 0xFF) / 255,
      green: CGFloat((rgb >> 8) & 0xFF) / 255,
      blue: CGFloat(rgb & 0xFF) / 255,
      alpha: 1
    )
  }

  private func ensureFlutterRuntimeForCallBridge() {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self] in
        self?.ensureFlutterRuntimeForCallBridge()
      }
      return
    }
    // GeneratedPluginRegistrant.register(with: self) has already lazily
    // created and run FlutterAppDelegate's headless-capable launch engine.
    // After the storyboard takes that engine, asking AppDelegate for another
    // registrar is intentionally avoided: the retained channel remains valid.
    guard systemChannel != nil else {
      debugPrint("Call bridge wake requested before the system channel was installed")
      return
    }
    if nativeCallService.isDartHandlerReady {
      nativeCallService.requestPendingDelivery()
    }
  }

  private func boolArgument(_ arguments: Any?, key: String) -> Bool {
    guard let map = arguments as? [String: Any] else {
      return false
    }
    if let boolValue = map[key] as? Bool {
      return boolValue
    }
    if let number = map[key] as? NSNumber {
      return number.boolValue
    }
    let text = String(describing: map[key] ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    return text == "true" || text == "1" || text == "yes"
  }

  private func setScreenSecurityEnabled(_ enabled: Bool) {
    if screenSecurityEnabled == enabled {
      updateScreenCaptureShield()
      return
    }
    screenSecurityEnabled = enabled
    if enabled {
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleUserDidTakeScreenshot),
        name: UIApplication.userDidTakeScreenshotNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleScreenCaptureChanged),
        name: UIScreen.capturedDidChangeNotification,
        object: nil
      )
      updateScreenCaptureShield()
    } else {
      NotificationCenter.default.removeObserver(
        self,
        name: UIApplication.userDidTakeScreenshotNotification,
        object: nil
      )
      NotificationCenter.default.removeObserver(
        self,
        name: UIScreen.capturedDidChangeNotification,
        object: nil
      )
      setScreenCaptureShieldVisible(false)
    }
  }

  private func setScreenSecurityOwner(_ owner: String, enabled: Bool) {
    if enabled {
      screenSecurityOwners.insert(owner)
    } else {
      screenSecurityOwners.remove(owner)
    }
    setScreenSecurityEnabled(!screenSecurityOwners.isEmpty)
  }

  @objc private func handleUserDidTakeScreenshot() {
    guard screenSecurityEnabled else {
      return
    }
    systemChannel?.invokeMethod(
      "screenSecurityEvent",
      arguments: ["type": "screenshot"]
    )
  }

  @objc private func handleScreenCaptureChanged() {
    guard screenSecurityEnabled else {
      return
    }
    updateScreenCaptureShield()
    systemChannel?.invokeMethod(
      "screenSecurityEvent",
      arguments: [
        "type": "capture_changed",
        "captured": UIScreen.main.isCaptured
      ]
    )
  }

  private func updateScreenCaptureShield() {
    setScreenCaptureShieldVisible(screenSecurityEnabled && UIScreen.main.isCaptured)
  }

  private func setScreenCaptureShieldVisible(_ visible: Bool) {
    guard let window = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .flatMap({ $0.windows })
      .first(where: { $0.isKeyWindow }) ?? UIApplication.shared.windows.first else {
      return
    }

    if visible {
      if let shield = screenCaptureShieldView {
        if shield.superview == nil {
          window.addSubview(shield)
        }
        shield.frame = window.bounds
        window.bringSubviewToFront(shield)
        return
      }

      let shield = UIView(frame: window.bounds)
      shield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      shield.backgroundColor = UIColor.black
      shield.isUserInteractionEnabled = true

      let label = UILabel()
      label.translatesAutoresizingMaskIntoConstraints = false
      label.text = "Protected content"
      label.textColor = UIColor.white.withAlphaComponent(0.72)
      label.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
      shield.addSubview(label)
      NSLayoutConstraint.activate([
        label.centerXAnchor.constraint(equalTo: shield.centerXAnchor),
        label.centerYAnchor.constraint(equalTo: shield.centerYAnchor)
      ])

      window.addSubview(shield)
      window.bringSubviewToFront(shield)
      screenCaptureShieldView = shield
    } else {
      screenCaptureShieldView?.removeFromSuperview()
      screenCaptureShieldView = nil
    }
  }

  private func consume(_ value: inout [String: String]?) -> [String: String]? {
    let current = value
    value = nil
    return current
  }

  @discardableResult
  func handleDeepLink(_ url: URL) -> Bool {
    if let inviteCode = inviteCode(from: url), !inviteCode.isEmpty {
      let payload = ["url": url.absoluteString, "code": inviteCode]
      pendingInviteLink = payload
      systemChannel?.invokeMethod("inviteLink", arguments: payload)
      return true
    }
    return false
  }

  private func inviteCode(from url: URL) -> String? {
    let scheme = url.scheme?.lowercased() ?? ""
    let host = url.host?.lowercased() ?? ""
    let parts = url.pathComponents.filter { $0 != "/" }

    if scheme == "nexus", host == "join" || host == "invite" {
      return parts.first
    }

    let universalLinkHosts: Set<String> = [
      "app.nexus-corp.ru",
      "nexus-corp.ru",
      "www.nexus-corp.ru"
    ]
    if scheme == "https",
       universalLinkHosts.contains(host),
       parts.count >= 2,
       parts[0] == "join" || parts[0] == "invite" {
      return parts[1]
    }

    return nil
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    Messaging.messaging().apnsToken = deviceToken
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    debugPrint("APNs token received for Firebase Messaging: \(token.prefix(12))…")
    systemChannel?.invokeMethod("apnsTokenUpdated", arguments: ["token": token])
    super.application(
      application,
      didRegisterForRemoteNotificationsWithDeviceToken: deviceToken
    )
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    debugPrint("APNs registration failed: \(error)")
    super.application(
      application,
      didFailToRegisterForRemoteNotificationsWithError: error
    )
  }

  deinit {
    for observer in mediaSessionObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    for (command, target) in voiceNowPlayingCommandTargets {
      command.removeTarget(target)
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    MPNowPlayingInfoCenter.default().playbackState = .stopped
  }

}
