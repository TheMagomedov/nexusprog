import AVFoundation
import CryptoKit
import Flutter
import UIKit

// MARK: - Protected resource registry

/// Process-local bridge between the protected file store and native consumers.
/// Flutter sees only a random opaque id. File URLs never enter platform-view
/// arguments, upload progress events, analytics or error details.
enum NexusProtectedMediaResourceKind {
  case encryptedAsset
  case decryptedOneTimeMedia
}

final class NexusProtectedMediaResourceRegistry {
  static let shared = NexusProtectedMediaResourceRegistry()

  private struct Entry {
    let url: URL
    let kind: NexusProtectedMediaResourceKind
    var rendererOwner: Int64?
  }

  private enum RegistryError: Error {
    case invalidIdentifier
    case duplicateIdentifier
    case resourceUnavailable
    case wrongResourceKind
    case alreadyClaimed
  }

  private let lock = NSLock()
  private var entries: [String: Entry] = [:]

  private init() {}

  func register(
    resourceID: String,
    url: URL,
    kind: NexusProtectedMediaResourceKind
  ) throws {
    guard Self.isValidIdentifier(resourceID), url.isFileURL else {
      throw RegistryError.invalidIdentifier
    }
    let normalizedURL = url.standardizedFileURL
    lock.lock()
    defer { lock.unlock() }
    if let existing = entries[resourceID], existing.url != normalizedURL {
      throw RegistryError.duplicateIdentifier
    }
    entries[resourceID] = Entry(
      url: normalizedURL,
      kind: kind,
      rendererOwner: nil
    )
  }

  func encryptedURL(resourceID: String) throws -> URL {
    lock.lock()
    defer { lock.unlock() }
    guard let entry = entries[resourceID] else {
      throw RegistryError.resourceUnavailable
    }
    guard entry.kind == .encryptedAsset else {
      throw RegistryError.wrongResourceKind
    }
    return entry.url
  }

  func claimDecryptedURL(resourceID: String, owner: Int64) throws -> URL {
    lock.lock()
    defer { lock.unlock() }
    guard var entry = entries[resourceID] else {
      throw RegistryError.resourceUnavailable
    }
    guard entry.kind == .decryptedOneTimeMedia else {
      throw RegistryError.wrongResourceKind
    }
    guard entry.rendererOwner == nil || entry.rendererOwner == owner else {
      throw RegistryError.alreadyClaimed
    }
    entry.rendererOwner = owner
    entries[resourceID] = entry
    return entry.url
  }

  /// Releases the only renderer claim and unlinks clear media. The protected
  /// store may subsequently request deletion again; that operation is
  /// intentionally idempotent.
  func destroyDecryptedResource(resourceID: String, owner: Int64) {
    var deletionURL: URL?
    lock.lock()
    if let entry = entries[resourceID],
       entry.kind == .decryptedOneTimeMedia,
       entry.rendererOwner == owner || entry.rendererOwner == nil {
      deletionURL = entry.url
      entries.removeValue(forKey: resourceID)
    }
    lock.unlock()
    if let deletionURL {
      try? FileManager.default.removeItem(at: deletionURL)
    }
  }

  func unregister(resourceID: String, expectedURL: URL) {
    let normalizedURL = expectedURL.standardizedFileURL
    lock.lock()
    defer { lock.unlock() }
    guard entries[resourceID]?.url == normalizedURL else { return }
    entries.removeValue(forKey: resourceID)
  }

  func unregister(url: URL) {
    let normalizedURL = url.standardizedFileURL
    lock.lock()
    entries = entries.filter { $0.value.url != normalizedURL }
    lock.unlock()
  }

  private static func isValidIdentifier(_ value: String) -> Bool {
    guard value.count >= 8, value.count <= 200 else { return false }
    return value.unicodeScalars.allSatisfy { scalar in
      CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
    }
  }
}

// MARK: - Flutter plugin

/// Native one-time playback and ciphertext upload boundary.
///
/// Playback exposes no pause/seek/replay/rate/PiP/Now Playing operation. The
/// only start command autoplays once; every terminal path destroys the clear
/// resource. Upload reads an encrypted protected file via URLSession's file
/// streaming API and emits only token/progress pairs.
final class NexusOneTimeMediaPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  static let methodChannelName = "com.nexus/one_time_media"
  static let eventChannelName = "com.nexus/one_time_media/events"
  static let platformViewType = "com.nexus/one_time_media/renderer"

  private let methodChannel: FlutterMethodChannel
  private let eventChannel: FlutterEventChannel
  private var eventSink: FlutterEventSink?
  private var renderers: [Int64: NexusOneTimeMediaPlatformView] = [:]
  private var uploads: [String: NexusOneTimeUploadOperation] = [:]
  private var observers: [NSObjectProtocol] = []

  static func register(with registrar: FlutterPluginRegistrar) {
    _ = install(with: registrar)
  }

  static func install(with registrar: FlutterPluginRegistrar) -> NexusOneTimeMediaPlugin {
    let plugin = NexusOneTimeMediaPlugin(messenger: registrar.messenger())
    registrar.addMethodCallDelegate(plugin, channel: plugin.methodChannel)
    registrar.register(
      NexusOneTimeMediaPlatformViewFactory(plugin: plugin),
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
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.terminateRenderers(reason: "backgrounded")
      }
    )
    observers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: nil,
        queue: .main
      ) { [weak self] notification in
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
              AVAudioSession.InterruptionType(rawValue: raw.uintValue) == .began else {
          return
        }
        self?.terminateRenderers(reason: "interrupted")
      }
    )
  }

  deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
    Array(renderers.values).forEach {
      $0.terminate(reason: "plugin_disposed", notify: false)
    }
    uploads.values.forEach { $0.cancel() }
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in self?.handle(call, result: result) }
      return
    }
    do {
      let arguments = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "startRenderer":
        let viewID = try requiredInt64(arguments, key: "viewId")
        guard let renderer = renderers[viewID] else {
          throw NexusOneTimeNativeError.resourceUnavailable
        }
        try renderer.start()
        result(nil)
      case "stopRenderer":
        let viewID = try requiredInt64(arguments, key: "viewId")
        let reason = normalized(arguments["reason"] as? String) ?? "dart_disposed"
        renderers[viewID]?.terminate(reason: reason, notify: false)
        renderers.removeValue(forKey: viewID)
        result(nil)
      case "uploadEncryptedAsset":
        try startUpload(arguments: arguments, result: result)
      case "cancelEncryptedUpload":
        let token = try requiredIdentifier(arguments, key: "uploadToken")
        uploads[token]?.cancel()
        uploads.removeValue(forKey: token)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch let error as NexusOneTimeNativeError {
      result(error.flutterError)
    } catch {
      result(NexusOneTimeNativeError.operationFailed.flutterError)
    }
  }

  fileprivate func makeRenderer(
    frame: CGRect,
    viewID: Int64,
    arguments: Any?
  ) -> NexusOneTimeMediaPlatformView {
    let map = arguments as? [String: Any] ?? [:]
    let resourceID = normalized(map["resourceId"] as? String)
    let kind = NexusOneTimeRendererKind(rawValue: map["kind"] as? String ?? "")
    let renderer = NexusOneTimeMediaPlatformView(
      frame: frame,
      viewID: viewID,
      resourceID: resourceID,
      kind: kind,
      emit: { [weak self] payload in self?.emit(payload) },
      onDisposed: { [weak self] disposedID in
        self?.renderers.removeValue(forKey: disposedID)
      }
    )
    renderers[viewID] = renderer
    return renderer
  }

  private func startUpload(
    arguments: [String: Any],
    result: @escaping FlutterResult
  ) throws {
    let token = try requiredIdentifier(arguments, key: "uploadToken")
    guard uploads[token] == nil else {
      throw NexusOneTimeNativeError.duplicateOperation
    }
    let resourceID = try requiredIdentifier(arguments, key: "resourceId")
    let rawURL = try requiredIdentifier(arguments, key: "uploadUrl")
    guard let url = URL(string: rawURL),
          url.scheme?.lowercased() == "https",
          url.host != nil,
          url.user == nil,
          url.password == nil,
          url.fragment == nil else {
      throw NexusOneTimeNativeError.invalidArguments
    }
    let expiresAtMilliseconds = try requiredNumber(
      arguments,
      key: "expiresAtEpochMs"
    ).doubleValue
    guard expiresAtMilliseconds > Date().timeIntervalSince1970 * 1000 else {
      throw NexusOneTimeNativeError.uploadExpired
    }
    let maxBytes = try requiredNumber(arguments, key: "maxBytes").int64Value
    guard maxBytes > 0 else { throw NexusOneTimeNativeError.invalidArguments }
    let headers = try sanitizedHeaders(arguments["requiredHeaders"])
    let operation = NexusOneTimeUploadOperation(
      token: token,
      resourceID: resourceID,
      uploadURL: url,
      headers: headers,
      maxBytes: maxBytes,
      expiresAt: Date(timeIntervalSince1970: expiresAtMilliseconds / 1000),
      progress: { [weak self] token, progress in
        self?.emit([
          "scope": "upload",
          "type": "progress",
          "uploadToken": token,
          "progress": progress,
        ])
      },
      completion: { [weak self] token, completion in
        guard let self else { return }
        self.uploads.removeValue(forKey: token)
        switch completion {
        case .success(let receipt):
          result(receipt)
        case .failure(let error):
          result(error.flutterError)
        }
      }
    )
    uploads[token] = operation
    operation.start()
  }

  private func terminateRenderers(reason: String) {
    let active = Array(renderers.values)
    renderers.removeAll()
    active.forEach { $0.terminate(reason: reason, notify: true) }
  }

  private func emit(_ payload: [String: Any]) {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in self?.eventSink?(payload) }
      return
    }
    eventSink?(payload)
  }

  private func requiredInt64(
    _ arguments: [String: Any],
    key: String
  ) throws -> Int64 {
    guard let number = arguments[key] as? NSNumber else {
      throw NexusOneTimeNativeError.invalidArguments
    }
    return number.int64Value
  }

  private func requiredNumber(
    _ arguments: [String: Any],
    key: String
  ) throws -> NSNumber {
    guard let number = arguments[key] as? NSNumber else {
      throw NexusOneTimeNativeError.invalidArguments
    }
    return number
  }

  private func requiredIdentifier(
    _ arguments: [String: Any],
    key: String
  ) throws -> String {
    guard let value = normalized(arguments[key] as? String), value.count <= 4096 else {
      throw NexusOneTimeNativeError.invalidArguments
    }
    return value
  }

  private func sanitizedHeaders(_ value: Any?) throws -> [String: String] {
    guard let raw = value as? [String: Any], raw.count <= 64 else {
      throw NexusOneTimeNativeError.invalidArguments
    }
    var result: [String: String] = [:]
    let blocked = Set(["host", "content-length", "connection", "transfer-encoding", "cookie"])
    let tokenCharacters = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&'*+-.^_`|~"
    )
    for (key, rawValue) in raw {
      guard !key.isEmpty,
            key.count <= 128,
            key.unicodeScalars.allSatisfy(tokenCharacters.contains),
            !blocked.contains(key.lowercased()),
            let header = rawValue as? String,
            header.count <= 4096,
            !header.contains("\r"),
            !header.contains("\n") else {
        throw NexusOneTimeNativeError.invalidArguments
      }
      result[key] = header
    }
    return result
  }
}

private enum NexusOneTimeNativeError: Error {
  case invalidArguments
  case resourceUnavailable
  case duplicateOperation
  case uploadExpired
  case fileTooLarge
  case integrityFailure
  case networkFailure
  case rejectedUpload
  case invalidUploadReceipt
  case playbackFailure
  case operationFailed

  var flutterError: FlutterError {
    let code: String
    switch self {
    case .invalidArguments: code = "invalid_arguments"
    case .resourceUnavailable: code = "protected_resource_unavailable"
    case .duplicateOperation: code = "duplicate_operation"
    case .uploadExpired: code = "upload_session_expired"
    case .fileTooLarge: code = "encrypted_asset_too_large"
    case .integrityFailure: code = "encrypted_asset_integrity_failed"
    case .networkFailure: code = "encrypted_upload_network_failed"
    case .rejectedUpload: code = "encrypted_upload_rejected"
    case .invalidUploadReceipt: code = "invalid_encrypted_upload_receipt"
    case .playbackFailure: code = "one_time_playback_failed"
    case .operationFailed: code = "one_time_native_operation_failed"
    }
    return FlutterError(code: code, message: "Protected media operation failed", details: nil)
  }
}

private func normalized(_ value: String?) -> String? {
  guard let value else { return nil }
  let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
  return result.isEmpty ? nil : result
}

// MARK: - Renderer platform view

private enum NexusOneTimeRendererKind: String {
  case voice
  case videoNote
}

private final class NexusOneTimeMediaPlatformViewFactory: NSObject,
  FlutterPlatformViewFactory
{
  private let plugin: NexusOneTimeMediaPlugin

  init(plugin: NexusOneTimeMediaPlugin) {
    self.plugin = plugin
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    plugin.makeRenderer(frame: frame, viewID: viewId, arguments: args)
  }
}

private class NexusOneTimeSurfaceView: UIView {
  var onAttached: (() -> Void)?
  var onDetached: (() -> Void)?
  private var wasAttached = false

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil {
      wasAttached = true
      onAttached?()
    } else if wasAttached {
      wasAttached = false
      onDetached?()
    }
  }
}

private final class NexusOneTimeVideoSurfaceView: NexusOneTimeSurfaceView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private protocol NexusOneTimePlaybackRuntime: AnyObject {
  func start() throws
  func stop()
  func surfaceBecameVisible()
}

private extension NexusOneTimePlaybackRuntime {
  func surfaceBecameVisible() {}
}

private final class NexusOneTimeMediaPlatformView: NSObject, FlutterPlatformView {
  private let rootView: NexusOneTimeSurfaceView
  private let viewID: Int64
  private let resourceID: String?
  private let kind: NexusOneTimeRendererKind?
  private let emit: ([String: Any]) -> Void
  private let onDisposed: (Int64) -> Void
  private var runtime: NexusOneTimePlaybackRuntime?
  private var didStartPlayback = false
  private var isTerminal = false

  init(
    frame: CGRect,
    viewID: Int64,
    resourceID: String?,
    kind: NexusOneTimeRendererKind?,
    emit: @escaping ([String: Any]) -> Void,
    onDisposed: @escaping (Int64) -> Void
  ) {
    self.viewID = viewID
    self.resourceID = resourceID
    self.kind = kind
    self.emit = emit
    self.onDisposed = onDisposed
    if kind == .videoNote {
      rootView = NexusOneTimeVideoSurfaceView(frame: frame)
    } else {
      rootView = NexusOneTimeSurfaceView(frame: frame)
    }
    super.init()
    rootView.backgroundColor = .clear
    rootView.isUserInteractionEnabled = false
    rootView.accessibilityElementsHidden = true
    rootView.onDetached = { [weak self] in
      self?.terminate(reason: "surface_detached", notify: true)
    }
    rootView.onAttached = { [weak self] in
      self?.runtime?.surfaceBecameVisible()
    }
  }

  deinit {
    terminate(reason: "renderer_deinitialized", notify: false)
  }

  func view() -> UIView { rootView }

  func start() throws {
    guard !isTerminal, runtime == nil,
          let resourceID,
          let kind else {
      throw NexusOneTimeNativeError.resourceUnavailable
    }
    let url: URL
    do {
      url = try NexusProtectedMediaResourceRegistry.shared.claimDecryptedURL(
        resourceID: resourceID,
        owner: viewID
      )
    } catch {
      throw NexusOneTimeNativeError.resourceUnavailable
    }
    guard Self.extensionMatches(url: url, kind: kind) else {
      NexusProtectedMediaResourceRegistry.shared.destroyDecryptedResource(
        resourceID: resourceID,
        owner: viewID
      )
      isTerminal = true
      throw NexusOneTimeNativeError.playbackFailure
    }
    do {
      let callbacks = NexusOneTimeRuntimeCallbacks(
        firstRender: { [weak self] in self?.didRenderFirstMediaUnit(kind: kind) },
        remaining: { [weak self] milliseconds in
          self?.send(type: "remaining", extra: ["remainingMs": milliseconds])
        },
        completed: { [weak self] in self?.complete() },
        failed: { [weak self] in self?.fail() }
      )
      if kind == .voice {
        runtime = try NexusOneTimeAudioRuntime(url: url, callbacks: callbacks)
      } else {
        guard let surface = rootView as? NexusOneTimeVideoSurfaceView else {
          throw NexusOneTimeNativeError.playbackFailure
        }
        runtime = NexusOneTimeVideoRuntime(
          url: url,
          playerLayer: surface.playerLayer,
          isSurfaceVisible: { [weak surface] in surface?.window != nil },
          callbacks: callbacks
        )
      }
      try runtime?.start()
    } catch {
      fail()
      throw NexusOneTimeNativeError.playbackFailure
    }
  }

  func terminate(reason: String, notify: Bool) {
    guard !isTerminal else { return }
    isTerminal = true
    runtime?.stop()
    runtime = nil
    if notify {
      send(
        type: reason,
        extra: ["started": didStartPlayback]
      )
    }
    destroyResource()
    onDisposed(viewID)
  }

  private func didRenderFirstMediaUnit(kind: NexusOneTimeRendererKind) {
    guard !isTerminal, !didStartPlayback else { return }
    didStartPlayback = true
    send(type: kind == .voice ? "firstAudioSample" : "firstVideoFrame")
  }

  private func complete() {
    guard !isTerminal else { return }
    send(type: "completed", extra: ["started": didStartPlayback])
    terminate(reason: "completed", notify: false)
  }

  private func fail() {
    guard !isTerminal else { return }
    send(type: "failed", extra: ["started": didStartPlayback])
    terminate(reason: "failed", notify: false)
  }

  private func send(type: String, extra: [String: Any] = [:]) {
    var payload: [String: Any] = [
      "scope": "renderer",
      "type": type,
      "viewId": viewID,
    ]
    payload.merge(extra, uniquingKeysWith: { _, new in new })
    emit(payload)
  }

  private func destroyResource() {
    guard let resourceID else { return }
    NexusProtectedMediaResourceRegistry.shared.destroyDecryptedResource(
      resourceID: resourceID,
      owner: viewID
    )
  }

  private static func extensionMatches(
    url: URL,
    kind: NexusOneTimeRendererKind
  ) -> Bool {
    let fileExtension = url.pathExtension.lowercased()
    switch kind {
    case .voice:
      return ["m4a", "aac", "caf"].contains(fileExtension)
    case .videoNote:
      return ["mp4", "mov", "m4v"].contains(fileExtension)
    }
  }
}

private struct NexusOneTimeRuntimeCallbacks {
  let firstRender: () -> Void
  let remaining: (Int64) -> Void
  let completed: () -> Void
  let failed: () -> Void
}

// MARK: - Voice runtime

private final class NexusOneTimeAudioRuntime: NexusOneTimePlaybackRuntime {
  private let engine = AVAudioEngine()
  private let playerNode = AVAudioPlayerNode()
  private let audioFile: AVAudioFile
  private let durationSeconds: Double
  private let callbacks: NexusOneTimeRuntimeCallbacks
  private var timer: DispatchSourceTimer?
  private var tapInstalled = false
  private var terminal = false
  private var firstSampleReported = false

  init(url: URL, callbacks: NexusOneTimeRuntimeCallbacks) throws {
    audioFile = try AVAudioFile(forReading: url)
    guard audioFile.processingFormat.sampleRate > 0, audioFile.length > 0 else {
      throw NexusOneTimeNativeError.playbackFailure
    }
    durationSeconds = Double(audioFile.length) / audioFile.processingFormat.sampleRate
    self.callbacks = callbacks
  }

  func start() throws {
    guard !terminal else { throw NexusOneTimeNativeError.playbackFailure }
    engine.attach(playerNode)
    engine.connect(
      playerNode,
      to: engine.mainMixerNode,
      format: audioFile.processingFormat
    )
    // Observe the player node itself rather than the main mixer. This excludes
    // engine pre-roll and any unrelated mixer input from the irreversible
    // playback-start boundary while still treating intentional leading silence
    // in the scheduled file as rendered media.
    playerNode.installTap(
      onBus: 0,
      bufferSize: 256,
      format: audioFile.processingFormat
    ) { [weak self] buffer, _ in
      guard let self,
            self.playerNode.isPlaying,
            buffer.frameLength > 0,
            let renderTime = self.playerNode.lastRenderTime,
            let playerTime = self.playerNode.playerTime(forNodeTime: renderTime),
            playerTime.sampleTime >= 0 else {
        return
      }
      // Tap callbacks run on the realtime render thread. Keep coordinator
      // state on main and let its guard collapse any adjacent render blocks.
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.terminal, !self.firstSampleReported else { return }
        self.firstSampleReported = true
        self.callbacks.firstRender()
      }
    }
    tapInstalled = true
    playerNode.scheduleFile(
      audioFile,
      at: nil,
      completionCallbackType: .dataPlayedBack
    ) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self, !self.terminal else { return }
        self.callbacks.remaining(0)
        self.callbacks.completed()
      }
    }
    try engine.start()
    playerNode.play()
    startTimer()
  }

  func stop() {
    guard !terminal else { return }
    terminal = true
    timer?.cancel()
    timer = nil
    playerNode.stop()
    if tapInstalled {
      playerNode.removeTap(onBus: 0)
      tapInstalled = false
    }
    engine.stop()
    engine.reset()
  }

  private func startTimer() {
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now(), repeating: .milliseconds(250))
    timer.setEventHandler { [weak self] in
      guard let self, !self.terminal,
            let renderTime = self.playerNode.lastRenderTime,
            let playerTime = self.playerNode.playerTime(forNodeTime: renderTime) else {
        return
      }
      let elapsed = max(0, Double(playerTime.sampleTime) / playerTime.sampleRate)
      let remaining = max(0, self.durationSeconds - elapsed)
      self.callbacks.remaining(Int64((remaining * 1000).rounded()))
    }
    self.timer = timer
    timer.resume()
  }
}

// MARK: - Video runtime

private final class NexusOneTimeVideoRuntime: NexusOneTimePlaybackRuntime {
  private let player: AVPlayer
  private let item: AVPlayerItem
  private weak var playerLayer: AVPlayerLayer?
  private let isSurfaceVisible: () -> Bool
  private let callbacks: NexusOneTimeRuntimeCallbacks
  private var itemStatusObservation: NSKeyValueObservation?
  private var layerReadyObservation: NSKeyValueObservation?
  private var timeObserver: Any?
  private var endObserver: NSObjectProtocol?
  private var failedObserver: NSObjectProtocol?
  private var terminal = false
  private var firstFrameReported = false
  private var isPrepared = false
  private var hasStartedPlayer = false

  init(
    url: URL,
    playerLayer: AVPlayerLayer,
    isSurfaceVisible: @escaping () -> Bool,
    callbacks: NexusOneTimeRuntimeCallbacks
  ) {
    item = AVPlayerItem(url: url)
    player = AVPlayer(playerItem: item)
    self.playerLayer = playerLayer
    self.isSurfaceVisible = isSurfaceVisible
    self.callbacks = callbacks
    player.actionAtItemEnd = .pause
    player.allowsExternalPlayback = false
    player.usesExternalPlaybackWhileExternalScreenIsActive = false
    playerLayer.player = player
    playerLayer.videoGravity = .resizeAspectFill
  }

  func start() throws {
    guard !terminal else { throw NexusOneTimeNativeError.playbackFailure }
    itemStatusObservation = item.observe(\.status, options: [.initial, .new]) {
      [weak self] item, _ in
      guard let self, !self.terminal else { return }
      if item.status == .failed {
        DispatchQueue.main.async { [weak self] in self?.callbacks.failed() }
      }
    }
    if let playerLayer {
      layerReadyObservation = playerLayer.observe(
        \.isReadyForDisplay,
        options: [.initial, .new]
      ) { [weak self] layer, _ in
        guard let self, !self.terminal else { return }
        if layer.isReadyForDisplay {
          DispatchQueue.main.async { [weak self] in self?.reportFirstFrameIfVisible() }
        }
      }
    }
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 4),
      queue: .main
    ) { [weak self] time in
      guard let self, !self.terminal else { return }
      let duration = self.item.duration.seconds
      guard duration.isFinite, duration > 0, time.seconds.isFinite else { return }
      let remaining = max(0, duration - max(0, time.seconds))
      self.callbacks.remaining(Int64((remaining * 1000).rounded()))
    }
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] _ in
      guard let self, !self.terminal else { return }
      self.callbacks.remaining(0)
      self.callbacks.completed()
    }
    failedObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemFailedToPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] _ in
      guard let self, !self.terminal else { return }
      self.callbacks.failed()
    }
    // Preparing the item is harmless, but actual playback is gated on the
    // protected surface being attached to a visible UIWindow. This prevents an
    // off-screen platform view from consuming the asset before the recipient
    // can see its first frame (and before playbackStarted can be acknowledged).
    isPrepared = true
    startPlayerIfSurfaceVisible()
  }

  func surfaceBecameVisible() {
    startPlayerIfSurfaceVisible()
    reportFirstFrameIfVisible()
  }

  func stop() {
    guard !terminal else { return }
    terminal = true
    player.pause()
    if let timeObserver {
      player.removeTimeObserver(timeObserver)
      self.timeObserver = nil
    }
    itemStatusObservation?.invalidate()
    itemStatusObservation = nil
    layerReadyObservation?.invalidate()
    layerReadyObservation = nil
    if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    if let failedObserver { NotificationCenter.default.removeObserver(failedObserver) }
    endObserver = nil
    failedObserver = nil
    player.replaceCurrentItem(with: nil)
    playerLayer?.player = nil
  }

  private func reportFirstFrameIfVisible() {
    guard !terminal,
          hasStartedPlayer,
          !firstFrameReported,
          playerLayer?.isReadyForDisplay == true,
          isSurfaceVisible() else { return }
    firstFrameReported = true
    callbacks.firstRender()
  }

  private func startPlayerIfSurfaceVisible() {
    guard !terminal,
          isPrepared,
          !hasStartedPlayer,
          isSurfaceVisible() else { return }
    hasStartedPlayer = true
    player.playImmediately(atRate: 1)
  }
}

// MARK: - Streaming encrypted upload

private final class NexusOneTimeUploadOperation: NSObject,
  URLSessionDataDelegate,
  URLSessionTaskDelegate
{
  typealias Completion = Result<[String: Any], NexusOneTimeNativeError>

  private let token: String
  private let resourceID: String
  private let uploadURL: URL
  private let headers: [String: String]
  private let maxBytes: Int64
  private let expiresAt: Date
  private let progress: (String, Double) -> Void
  private let completion: (String, Completion) -> Void
  private var session: URLSession?
  private var task: URLSessionUploadTask?
  private var responseData = Data()
  private var localByteCount: Int64 = 0
  private var localDigest = ""
  private var completed = false
  private var responseTooLarge = false

  init(
    token: String,
    resourceID: String,
    uploadURL: URL,
    headers: [String: String],
    maxBytes: Int64,
    expiresAt: Date,
    progress: @escaping (String, Double) -> Void,
    completion: @escaping (String, Completion) -> Void
  ) {
    self.token = token
    self.resourceID = resourceID
    self.uploadURL = uploadURL
    self.headers = headers
    self.maxBytes = maxBytes
    self.expiresAt = expiresAt
    self.progress = progress
    self.completion = completion
  }

  func start() {
    DispatchQueue.global(qos: .utility).async { [weak self] in
      guard let self else { return }
      do {
        let fileURL = try NexusProtectedMediaResourceRegistry.shared.encryptedURL(
          resourceID: self.resourceID
        )
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        guard let rawSize = attributes[.size] as? NSNumber else {
          throw NexusOneTimeNativeError.resourceUnavailable
        }
        let byteCount = rawSize.int64Value
        guard byteCount > 0 else { throw NexusOneTimeNativeError.resourceUnavailable }
        guard byteCount <= self.maxBytes else {
          throw NexusOneTimeNativeError.fileTooLarge
        }
        let digest = try Self.sha256(url: fileURL)
        DispatchQueue.main.async { [weak self] in
          self?.beginUpload(fileURL: fileURL, byteCount: byteCount, digest: digest)
        }
      } catch let error as NexusOneTimeNativeError {
        DispatchQueue.main.async { [weak self] in self?.finish(.failure(error)) }
      } catch {
        DispatchQueue.main.async { [weak self] in
          self?.finish(.failure(.resourceUnavailable))
        }
      }
    }
  }

  func cancel() {
    task?.cancel()
    session?.invalidateAndCancel()
    session = nil
    task = nil
    finish(.failure(.networkFailure))
  }

  private func beginUpload(fileURL: URL, byteCount: Int64, digest: String) {
    guard !completed else { return }
    guard expiresAt > Date() else {
      finish(.failure(.uploadExpired))
      return
    }
    localByteCount = byteCount
    localDigest = digest
    var request = URLRequest(url: uploadURL)
    request.httpMethod = "PUT"
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.timeoutInterval = max(15, min(300, expiresAt.timeIntervalSinceNow))
    headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
    if request.value(forHTTPHeaderField: "Content-Type") == nil {
      request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    }
    request.setValue(String(byteCount), forHTTPHeaderField: "Content-Length")

    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = request.timeoutInterval
    configuration.timeoutIntervalForResource = request.timeoutInterval
    let delegateQueue = OperationQueue()
    delegateQueue.maxConcurrentOperationCount = 1
    delegateQueue.qualityOfService = .utility
    let session = URLSession(
      configuration: configuration,
      delegate: self,
      delegateQueue: delegateQueue
    )
    self.session = session
    let task = session.uploadTask(with: request, fromFile: fileURL)
    self.task = task
    progress(token, 0)
    task.resume()
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didSendBodyData bytesSent: Int64,
    totalBytesSent: Int64,
    totalBytesExpectedToSend: Int64
  ) {
    let denominator = totalBytesExpectedToSend > 0
      ? totalBytesExpectedToSend
      : localByteCount
    guard denominator > 0 else { return }
    let value = min(1, max(0, Double(totalBytesSent) / Double(denominator)))
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.completed else { return }
      self.progress(self.token, value)
    }
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive data: Data
  ) {
    guard responseData.count + data.count <= 65_536 else {
      responseTooLarge = true
      dataTask.cancel()
      return
    }
    responseData.append(data)
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    // Signed headers must never be forwarded to a different endpoint.
    completionHandler(nil)
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.completed else { return }
      if self.responseTooLarge {
        self.finish(.failure(.invalidUploadReceipt))
        return
      }
      if error != nil {
        self.finish(.failure(.networkFailure))
        return
      }
      guard let response = task.response as? HTTPURLResponse,
            (200..<300).contains(response.statusCode) else {
        self.finish(.failure(.rejectedUpload))
        return
      }
      do {
        let receipt = try self.parseReceipt(response: response)
        self.progress(self.token, 1)
        self.finish(.success(receipt))
      } catch let nativeError as NexusOneTimeNativeError {
        self.finish(.failure(nativeError))
      } catch {
        self.finish(.failure(.invalidUploadReceipt))
      }
    }
  }

  private func parseReceipt(response: HTTPURLResponse) throws -> [String: Any] {
    var json: [String: Any] = [:]
    if !responseData.isEmpty {
      guard let parsed = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
        throw NexusOneTimeNativeError.invalidUploadReceipt
      }
      json = parsed
    }
    let assetID = normalized(
      response.value(forHTTPHeaderField: "X-Nexus-Asset-Id")
        ?? json["asset_id"] as? String
        ?? json["assetId"] as? String
    )
    guard let assetID, assetID.count <= 512 else {
      throw NexusOneTimeNativeError.invalidUploadReceipt
    }
    let responseBytes = (json["byte_count"] as? NSNumber)?.int64Value
      ?? (json["byteCount"] as? NSNumber)?.int64Value
    if let responseBytes, responseBytes != localByteCount {
      throw NexusOneTimeNativeError.integrityFailure
    }
    let responseDigest = normalized(
      response.value(forHTTPHeaderField: "X-Nexus-Ciphertext-SHA256")
        ?? json["ciphertext_sha256"] as? String
        ?? json["ciphertextSha256"] as? String
    )?.lowercased()
    if let responseDigest, responseDigest != localDigest {
      throw NexusOneTimeNativeError.integrityFailure
    }
    return [
      "assetId": assetID,
      "byteCount": localByteCount,
      "ciphertextSha256": localDigest,
    ]
  }

  private func finish(_ value: Completion) {
    guard !completed else { return }
    completed = true
    task = nil
    session?.finishTasksAndInvalidate()
    session = nil
    completion(token, value)
  }

  private static func sha256(url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { handle.closeFile() }
    var hasher = SHA256()
    while true {
      let data = handle.readData(ofLength: 1_048_576)
      if data.isEmpty { break }
      hasher.update(data: data)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
