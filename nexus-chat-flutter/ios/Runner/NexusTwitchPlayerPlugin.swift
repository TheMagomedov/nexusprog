import AVKit
import Flutter
import UIKit
import WebKit

/// Official Twitch Embed bridge. It never receives or exposes a media playlist
/// URL and never creates an AVPlayer. A single retained WKWebView is moved
/// between Flutter platform-view containers for fullscreen/mini transitions.
final class NexusTwitchPlayerPlugin: NSObject, FlutterStreamHandler {
  private let store = NexusTwitchWebViewStore()
  private let methodChannel: FlutterMethodChannel
  private let eventChannel: FlutterEventChannel
  private var eventSink: FlutterEventSink?

  static func install(with registrar: FlutterPluginRegistrar) -> NexusTwitchPlayerPlugin {
    let plugin = NexusTwitchPlayerPlugin(messenger: registrar.messenger())
    registrar.register(
      NexusTwitchPlatformViewFactory(store: plugin.store),
      withId: "nexus/twitch_player"
    )
    return plugin
  }

  private init(messenger: FlutterBinaryMessenger) {
    methodChannel = FlutterMethodChannel(
      name: "com.nexus/twitch_player",
      binaryMessenger: messenger
    )
    eventChannel = FlutterEventChannel(
      name: "com.nexus/twitch_player/events",
      binaryMessenger: messenger
    )
    super.init()
    store.onEvent = { [weak self] event in self?.eventSink?(event) }
    methodChannel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async {
        self?.handle(call, result: result)
      }
    }
    eventChannel.setStreamHandler(self)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    do {
      switch call.method {
      case "capabilities":
        // A Twitch iframe can expose its own system PiP control. Public WebKit
        // APIs do not let Nexus inspect/control the cross-origin media element,
        // therefore embed confirmation and programmatic PiP remain false.
        result([
          "inlinePlayback": true,
          "webKitPictureInPictureSupported":
            AVPictureInPictureController.isPictureInPictureSupported(),
          "embedPictureInPictureConfirmed": false,
          "programmaticPictureInPictureAllowed": false,
        ])
      case "prepare":
        let arguments = try requiredArguments(call.arguments)
        try store.prepare(arguments: arguments)
        result(nil)
      case "play":
        let session = try store.session(arguments: requiredArguments(call.arguments))
        session.sendCommand("play")
        result(nil)
      case "pause":
        let session = try store.session(arguments: requiredArguments(call.arguments))
        session.sendCommand("pause")
        result(nil)
      case "reload":
        let session = try store.session(arguments: requiredArguments(call.arguments))
        session.prepare()
        result(nil)
      case "requestSystemPictureInPicture":
        _ = try store.session(arguments: requiredArguments(call.arguments))
        // Never manufacture PiP with an extracted stream URL. The only valid
        // system PiP entry point is the official Twitch/WebKit player control.
        result([
          "accepted": false,
          "reason": "official_player_control_required",
        ])
      case "dispose":
        try store.dispose(arguments: requiredArguments(call.arguments))
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch let error as NexusTwitchPluginError {
      result(error.flutterError)
    } catch {
      result(
        FlutterError(
          code: "twitch_native_failure",
          message: String(describing: error),
          details: nil
        )
      )
    }
  }

  private func requiredArguments(_ value: Any?) throws -> [String: Any] {
    guard let arguments = value as? [String: Any] else {
      throw NexusTwitchPluginError.invalidArguments
    }
    return arguments
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    if let snapshot = store.currentSession?.restorableStateEvent {
      events(snapshot)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

private final class NexusTwitchPlatformViewFactory: NSObject,
  FlutterPlatformViewFactory
{
  private let store: NexusTwitchWebViewStore

  init(store: NexusTwitchWebViewStore) {
    self.store = store
    super.init()
  }

  func createArgsCodec() -> (any FlutterMessageCodec & NSObjectProtocol) {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    NexusTwitchPlatformView(
      frame: frame,
      arguments: args as? [String: Any] ?? [:],
      store: store
    )
  }
}

private final class NexusTwitchPlatformView: NSObject, FlutterPlatformView {
  private let container: UIView
  private weak var session: NexusTwitchWebViewSession?

  init(frame: CGRect, arguments: [String: Any], store: NexusTwitchWebViewStore) {
    container = UIView(frame: frame)
    container.backgroundColor = .black
    super.init()
    guard let sessionId = normalized(arguments["sessionId"] as? String),
          let active = store.currentSession,
          active.id == sessionId else {
      let label = UILabel(frame: container.bounds.insetBy(dx: 12, dy: 12))
      label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      label.textAlignment = .center
      label.textColor = .secondaryLabel
      label.text = "Twitch player unavailable"
      label.accessibilityLabel = "Twitch player unavailable"
      container.addSubview(label)
      return
    }
    session = active
    active.attach(to: container)
  }

  func view() -> UIView { container }

  deinit { session?.detach(from: container) }
}

private final class NexusTwitchWebViewStore {
  var onEvent: (([String: Any]) -> Void)?
  private(set) var currentSession: NexusTwitchWebViewSession?

  func prepare(arguments: [String: Any]) throws {
    let parsed = try NexusTwitchSessionConfiguration.parse(arguments)
    if let currentSession {
      currentSession.dispose(reason: "replaced")
    }
    let session = NexusTwitchWebViewSession(
      configuration: parsed,
      onEvent: { [weak self] event in self?.onEvent?(event) }
    )
    currentSession = session
    session.prepare()
  }

  func session(arguments: [String: Any]) throws -> NexusTwitchWebViewSession {
    guard let sessionId = normalized(arguments["sessionId"] as? String),
          let currentSession,
          currentSession.id == sessionId else {
      throw NexusTwitchPluginError.sessionNotFound
    }
    return currentSession
  }

  func dispose(arguments: [String: Any]) throws {
    let session = try session(arguments: arguments)
    currentSession = nil
    session.dispose(reason: "disposed")
  }
}

private struct NexusTwitchSessionConfiguration {
  enum Kind: String {
    case liveChannel
    case video
    case clip
  }

  let sessionId: String
  let kind: Kind
  let identifier: String
  let parentDomain: String
  let wrapperOrigin: URL
  let privateSession: Bool

  static func parse(_ arguments: [String: Any]) throws -> Self {
    guard let sessionId = normalized(arguments["sessionId"] as? String),
          let reference = arguments["reference"] as? [String: Any],
          let rawKind = reference["kind"] as? String,
          let kind = Kind(rawValue: rawKind),
          let identifier = normalized(reference["identifier"] as? String),
          let configuration = arguments["configuration"] as? [String: Any],
          let parentDomain = normalized(configuration["parentDomain"] as? String)?
            .lowercased(),
          let originString = normalized(configuration["wrapperOrigin"] as? String),
          let origin = URL(string: originString),
          origin.scheme?.lowercased() == "https",
          origin.host?.lowercased() == parentDomain,
          origin.user == nil,
          origin.password == nil else {
      throw NexusTwitchPluginError.invalidArguments
    }
    if let port = origin.port, port != 443 {
      throw NexusTwitchPluginError.policyDenied("invalid_wrapper_port")
    }
    guard isDNSName(parentDomain), !isLocalHost(parentDomain) else {
      throw NexusTwitchPluginError.policyDenied("invalid_parent_domain")
    }
    let validIdentifier: Bool
    switch kind {
    case .liveChannel:
      validIdentifier = identifier.range(
        of: "^[A-Za-z0-9_]{1,25}$",
        options: .regularExpression
      ) != nil
    case .video:
      validIdentifier = identifier.range(
        of: "^[0-9]{1,20}$",
        options: .regularExpression
      ) != nil
    case .clip:
      validIdentifier = identifier.range(
        of: "^[A-Za-z0-9_-]{1,100}$",
        options: .regularExpression
      ) != nil
    }
    guard validIdentifier else {
      throw NexusTwitchPluginError.policyDenied("invalid_content_identifier")
    }
    return Self(
      sessionId: sessionId,
      kind: kind,
      identifier: identifier,
      parentDomain: parentDomain,
      wrapperOrigin: origin,
      privateSession: configuration["privateSession"] as? Bool ?? false
    )
  }

  var wrapperURL: URL {
    var components = URLComponents(
      url: wrapperOrigin.appendingPathComponent("twitch/embed"),
      resolvingAgainstBaseURL: false
    )!
    components.queryItems = [
      URLQueryItem(name: "kind", value: kind.rawValue),
      URLQueryItem(name: "id", value: identifier),
      URLQueryItem(name: "parent", value: parentDomain),
      URLQueryItem(name: "autoplay", value: "false"),
      URLQueryItem(name: "platform", value: "ios"),
    ]
    return components.url!
  }
}

private final class NexusTwitchWebViewSession: NSObject,
  WKNavigationDelegate, WKScriptMessageHandler
{
  let id: String
  private let policy: NexusTwitchSessionConfiguration
  private let onEvent: ([String: Any]) -> Void
  private(set) var webView: WKWebView!
  private(set) var restorableStateEvent: [String: Any]?
  private weak var attachedContainer: UIView?
  private var disposed = false

  init(
    configuration: NexusTwitchSessionConfiguration,
    onEvent: @escaping ([String: Any]) -> Void
  ) {
    id = configuration.sessionId
    policy = configuration
    self.onEvent = onEvent
    super.init()

    let contentController = WKUserContentController()
    contentController.add(self, name: "nexusTwitch")
    // The wrapper supports the project's iOS 13 deployment target. Its script
    // is injected only into the controlled Nexus main frame, so the legacy
    // initializer keeps identical behavior without relying on WKContentWorld.
    let bridgeUserScript = WKUserScript(
      source: Self.bridgeScript,
      injectionTime: .atDocumentStart,
      forMainFrameOnly: true
    )
    contentController.addUserScript(bridgeUserScript)
    let configuration = WKWebViewConfiguration()
    configuration.userContentController = contentController
    configuration.websiteDataStore = policy.privateSession
      ? .nonPersistent()
      : .default()
    configuration.allowsInlineMediaPlayback = true
    configuration.allowsPictureInPictureMediaPlayback = true
    configuration.allowsAirPlayForMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    webView = WKWebView(frame: .zero, configuration: configuration)
    webView.backgroundColor = .black
    webView.isOpaque = true
    webView.accessibilityLabel = "Twitch player"
    webView.scrollView.isScrollEnabled = false
    webView.scrollView.contentInsetAdjustmentBehavior = .never
    webView.navigationDelegate = self
    if #available(iOS 16.4, *) {
      #if DEBUG
      webView.isInspectable = true
      #else
      webView.isInspectable = false
      #endif
    }
  }

  private static let bridgeScript = """
  (() => {
    'use strict';
    const send = (detail) => {
      if (!detail || typeof detail.event !== 'string') return;
      window.webkit.messageHandlers.nexusTwitch.postMessage(detail);
    };
    window.addEventListener('nexusTwitchEvent', (event) => send(event.detail));
    window.nexusTwitchNativeReady = true;
  })();
  """

  func prepare() {
    guard !disposed else { return }
    restorableStateEvent = nil
    webView.load(URLRequest(
      url: policy.wrapperURL,
      cachePolicy: .reloadRevalidatingCacheData,
      timeoutInterval: 30
    ))
  }

  func attach(to container: UIView) {
    guard !disposed else { return }
    if webView.superview !== container {
      webView.removeFromSuperview()
      webView.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(webView)
      NSLayoutConstraint.activate([
        webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        webView.topAnchor.constraint(equalTo: container.topAnchor),
        webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      ])
    }
    attachedContainer = container
  }

  func detach(from container: UIView) {
    guard webView.superview === container else { return }
    webView.removeFromSuperview()
    if attachedContainer === container { attachedContainer = nil }
  }

  func sendCommand(_ command: String) {
    guard !disposed, command == "play" || command == "pause" else { return }
    let script = "window.dispatchEvent(new CustomEvent('nexusTwitchCommand'," +
      "{detail:{command:'\(command)'}}));"
    webView.evaluateJavaScript(script) { [weak self] _, error in
      if error != nil { self?.emit("failed", extra: ["code": "command_failed"]) }
    }
  }

  func dispose(reason: String) {
    guard !disposed else { return }
    disposed = true
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.configuration.userContentController.removeScriptMessageHandler(
      forName: "nexusTwitch"
    )
    webView.removeFromSuperview()
    attachedContainer = nil
    emit("disposed", extra: ["reason": reason])
  }

  func safeStateEvent(_ event: String) -> [String: Any] {
    ["event": event, "sessionId": id]
  }

  private func emit(_ event: String, extra: [String: Any] = [:]) {
    var payload = safeStateEvent(event)
    for (key, value) in extra { payload[key] = value }
    if [
      "ready", "playbackBlocked", "playing", "paused", "buffering", "offline",
      "ended", "authenticationRequired", "failed",
    ].contains(event) {
      restorableStateEvent = payload
    }
    onEvent(payload)
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    guard !disposed, message.name == "nexusTwitch",
          message.frameInfo.isMainFrame,
          let body = message.body as? [String: Any],
          let rawEvent = body["event"] as? String else { return }
    let allowedEvents = Set([
      "ready", "userGesture", "playbackBlocked", "playing", "paused", "buffering",
      "offline", "ended", "authenticationRequired", "failed",
    ])
    guard allowedEvents.contains(rawEvent) else { return }
    var extra: [String: Any] = [:]
    if rawEvent == "failed", let code = normalized(body["code"] as? String) {
      extra["code"] = String(code.prefix(80))
    }
    emit(rawEvent, extra: extra)
  }

  func webView(
    _ webView: WKWebView,
    didFinish navigation: WKNavigation!
  ) {
    guard !disposed else { return }
    emit("ready")
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    emit("failed", extra: ["code": "web_content_process_terminated"])
  }

  func webView(
    _ webView: WKWebView,
    didFail navigation: WKNavigation!,
    withError error: Error
  ) {
    emit("failed", extra: ["code": "navigation_failed"])
  }

  func webView(
    _ webView: WKWebView,
    didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    emit("failed", extra: ["code": "provisional_navigation_failed"])
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard !disposed, let url = navigationAction.request.url else {
      decisionHandler(.cancel)
      return
    }
    if url.absoluteString == "about:blank" {
      decisionHandler(.allow)
      return
    }
    guard url.scheme?.lowercased() == "https",
          url.user == nil, url.password == nil,
          url.port == nil || url.port == 443,
          let host = url.host?.lowercased() else {
      decisionHandler(.cancel)
      return
    }
    let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
    let isWrapper = host == policy.parentDomain
    let isTwitch = isOfficialTwitchHost(host)
    let isOAuth = host == "id.twitch.tv" || host == "passport.twitch.tv"

    if isWrapper {
      decisionHandler(.allow)
      return
    }
    if !isMainFrame && isTwitch {
      decisionHandler(.allow)
      return
    }
    if isOAuth {
      emit("authenticationRequired")
      decisionHandler(.cancel)
      return
    }
    if isMainFrame {
      // Dart applies Safe Browsing and opens this in Nexus Browser/external
      // UI. The player itself never navigates away from the wrapper.
      emit("externalNavigation", extra: ["url": sanitizedExternalURL(url)])
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.cancel)
  }
}

private enum NexusTwitchPluginError: Error {
  case invalidArguments
  case sessionNotFound
  case policyDenied(String)

  var flutterError: FlutterError {
    switch self {
    case .invalidArguments:
      return FlutterError(
        code: "invalid_arguments",
        message: "Invalid Twitch player arguments",
        details: nil
      )
    case .sessionNotFound:
      return FlutterError(
        code: "session_not_found",
        message: "Twitch session not found",
        details: nil
      )
    case .policyDenied(let reason):
      return FlutterError(code: "policy_denied", message: reason, details: nil)
    }
  }
}

private func normalized(_ value: String?) -> String? {
  guard let value else { return nil }
  let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
  return trimmed.isEmpty ? nil : trimmed
}

private func isDNSName(_ value: String) -> Bool {
  value.range(
    of: "^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$",
    options: .regularExpression
  ) != nil
}

private func isLocalHost(_ value: String) -> Bool {
  let host = value.lowercased()
  return host == "localhost" || host.hasSuffix(".local")
}

private func isOfficialTwitchHost(_ host: String) -> Bool {
  host == "twitch.tv" || host.hasSuffix(".twitch.tv") ||
    host == "ttvnw.net" || host.hasSuffix(".ttvnw.net") ||
    host == "jtvnw.net" || host.hasSuffix(".jtvnw.net")
}

private func sanitizedExternalURL(_ url: URL) -> String {
  guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
  else { return "https://www.twitch.tv" }
  components.user = nil
  components.password = nil
  components.query = nil
  components.fragment = nil
  return components.url?.absoluteString ?? "https://www.twitch.tv"
}
