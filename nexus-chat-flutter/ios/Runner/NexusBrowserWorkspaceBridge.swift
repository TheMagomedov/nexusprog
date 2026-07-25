import Flutter
import Network
import PDFKit
import QuickLook
import UIKit
import WebKit

/// Resolves an opaque, account-scoped cache id produced by NexusDownloadManager.
/// The resolver is the security boundary: it must reject expired, revoked,
/// view-once and cross-account identifiers and must never return an arbitrary
/// provider URL.
protocol NexusWorkspaceFileResolving: AnyObject {
  func resolveWorkspaceFile(identifier: String) -> URL?
}

/// Resolves only files copied into Nexus-owned preview/cache directories.
///
/// The central download owner may return either an absolute file path, a
/// `file://` URL or a relative opaque identifier. In every case the final,
/// symlink-resolved URL must remain below an allowlisted root. Provider URLs,
/// arbitrary Documents paths and path traversal are deliberately rejected.
final class NexusWorkspaceFileResolver: NexusWorkspaceFileResolving {
  private let fileManager: FileManager
  private let allowedRoots: [URL]
  private let maximumFileBytes: UInt64

  init(
    fileManager: FileManager = .default,
    allowedRoots: [URL]? = nil,
    maximumFileBytes: UInt64 = 2 * 1_024 * 1_024 * 1_024
  ) {
    self.fileManager = fileManager
    self.maximumFileBytes = maximumFileBytes
    self.allowedRoots = (allowedRoots ?? Self.productionRoots(fileManager: fileManager))
      .map { $0.standardizedFileURL.resolvingSymlinksInPath() }
  }

  func resolveWorkspaceFile(identifier: String) -> URL? {
    let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      trimmed.utf8.count <= 4_096,
      !trimmed.contains("\0")
    else { return nil }

    let candidates: [URL]
    if let url = URL(string: trimmed), url.isFileURL {
      candidates = [url]
    } else if trimmed.hasPrefix("/") {
      candidates = [URL(fileURLWithPath: trimmed, isDirectory: false)]
    } else {
      guard Self.isSafeRelativeIdentifier(trimmed) else { return nil }
      candidates = allowedRoots.map {
        $0.appendingPathComponent(trimmed, isDirectory: false)
      }
    }

    for rawCandidate in candidates {
      let candidate = rawCandidate.standardizedFileURL.resolvingSymlinksInPath()
      guard isInsideAllowedRoot(candidate) else { continue }
      guard fileManager.isReadableFile(atPath: candidate.path) else { continue }
      guard let attributes = try? fileManager.attributesOfItem(atPath: candidate.path),
        attributes[.type] as? FileAttributeType == .typeRegular,
        let byteCount = (attributes[.size] as? NSNumber)?.uint64Value,
        byteCount <= maximumFileBytes
      else { continue }
      return candidate
    }
    return nil
  }

  private func isInsideAllowedRoot(_ candidate: URL) -> Bool {
    let candidatePath = candidate.path
    return allowedRoots.contains { root in
      let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
      return candidatePath.hasPrefix(rootPath)
    }
  }

  private static func isSafeRelativeIdentifier(_ identifier: String) -> Bool {
    guard !identifier.hasPrefix("."),
      !identifier.contains("\\"),
      !identifier.contains(":")
    else { return false }
    let components = identifier.split(separator: "/", omittingEmptySubsequences: false)
    return !components.isEmpty && components.allSatisfy {
      !$0.isEmpty && $0 != "." && $0 != ".."
    }
  }

  private static func productionRoots(fileManager: FileManager) -> [URL] {
    var roots: [URL] = []
    func append(
      _ directory: FileManager.SearchPathDirectory,
      components: [String]
    ) {
      guard var root = fileManager.urls(for: directory, in: .userDomainMask).first
      else { return }
      for component in components {
        root.appendPathComponent(component, isDirectory: true)
      }
      roots.append(root)
    }

    append(.cachesDirectory, components: ["Nexus", "BrowserWorkspace"])
    append(
      .applicationSupportDirectory,
      components: ["Nexus", "BrowserWorkspace"]
    )
    // Existing attachment downloads are copied here by MediaDownloadService.
    append(.documentDirectory, components: ["nexus_media_cache"])
    roots.append(
      fileManager.temporaryDirectory
        .appendingPathComponent("Nexus", isDirectory: true)
        .appendingPathComponent("BrowserWorkspace", isDirectory: true)
    )
    return roots
  }
}

/// Registration hook intentionally kept separate from AppDelegate so the
/// browser workspace can be integrated without owning application lifecycle.
///
/// `NexusBrowserWorkspaceBridge.register(with:fileResolver:)`
final class NexusBrowserWorkspaceBridge {
  private static var retainedRuntimeBridges: [NexusBrowserRuntimeBridge] = []

  static func register(
    with registrar: FlutterPluginRegistrar,
    fileResolver: NexusWorkspaceFileResolving
  ) {
    let factory = NexusDocumentPlatformViewFactory(
      messenger: registrar.messenger(),
      fileResolver: fileResolver,
      parentViewController: registrar.viewController
    )
    registrar.register(factory, withId: "nexus/document_view")

    let sessionPool = NexusBrowserSessionPool()
    let webFactory = NexusBrowserPlatformViewFactory(
      messenger: registrar.messenger(),
      sessionPool: sessionPool
    )
    registrar.register(webFactory, withId: "nexus/browser_web_view")
    retainedRuntimeBridges.append(
      NexusBrowserRuntimeBridge(
        messenger: registrar.messenger(),
        sessionPool: sessionPool
      )
    )
  }
}

private final class NexusDocumentPlatformViewFactory: NSObject,
  FlutterPlatformViewFactory
{
  private let messenger: FlutterBinaryMessenger
  private weak var fileResolver: NexusWorkspaceFileResolving?
  private weak var parentViewController: UIViewController?

  init(
    messenger: FlutterBinaryMessenger,
    fileResolver: NexusWorkspaceFileResolving,
    parentViewController: UIViewController?
  ) {
    self.messenger = messenger
    self.fileResolver = fileResolver
    self.parentViewController = parentViewController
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
    NexusDocumentPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args as? [String: Any] ?? [:],
      messenger: messenger,
      fileResolver: fileResolver,
      parentViewController: parentViewController
    )
  }
}

private final class NexusDocumentPlatformView: NSObject, FlutterPlatformView,
  PDFViewDelegate
{
  private let container: UIView
  private let channel: FlutterMethodChannel
  private var pdfView: PDFView?
  private var quickLookController: QLPreviewController?
  private var quickLookDataSource: NexusQuickLookDataSource?
  private weak var parentViewController: UIViewController?
  private var fileURL: URL?
  private var pdfSearchResults: [PDFSelection] = []
  private var pdfSearchIndex = 0
  private var pdfSearchQuery = ""
  private var released = false

  init(
    frame: CGRect,
    viewId: Int64,
    arguments: [String: Any],
    messenger: FlutterBinaryMessenger,
    fileResolver: NexusWorkspaceFileResolving?,
    parentViewController: UIViewController?
  ) {
    container = UIView(frame: frame)
    container.backgroundColor = .black
    channel = FlutterMethodChannel(
      name: "nexus/document_view/\(viewId)",
      binaryMessenger: messenger
    )
    self.parentViewController = parentViewController
    super.init()

    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }

    guard
      let identifier = arguments["localIdentifier"] as? String,
      !identifier.isEmpty,
      let resolved = fileResolver?.resolveWorkspaceFile(identifier: identifier),
      resolved.isFileURL,
      FileManager.default.fileExists(atPath: resolved.path)
    else {
      presentError("document_source_unavailable")
      return
    }
    fileURL = resolved.standardizedFileURL
    let renderer = arguments["renderer"] as? String ?? "unsupported"
    let state = arguments["viewingState"] as? [String: Any] ?? [:]
    switch renderer {
    case "pdfKit":
      presentPDF(url: resolved, restoredState: state)
    case "quickLook":
      presentQuickLook(url: resolved)
    default:
      presentError("document_renderer_unsupported")
    }
  }

  func view() -> UIView { container }

  private func presentPDF(url: URL, restoredState: [String: Any]) {
    let view = PDFView(frame: container.bounds)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .black
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.displaysPageBreaks = true
    view.autoScales = true
    view.delegate = self
    view.document = PDFDocument(url: url)
    container.addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      view.topAnchor.constraint(equalTo: container.topAnchor),
      view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    pdfView = view

    if let document = view.document,
      !document.isLocked,
      let pageIndex = restoredState["pageIndex"] as? Int,
      pageIndex >= 0,
      pageIndex < document.pageCount,
      let page = document.page(at: pageIndex)
    {
      view.go(to: page)
    }
    if let scale = restoredState["zoomScale"] as? Double, scale > 0 {
      view.scaleFactor = min(max(scale, view.minScaleFactor), view.maxScaleFactor)
    }
    if let query = restoredState["searchQuery"] as? String,
      !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      _ = searchPDF(query: query)
    }
  }

  private func presentQuickLook(url: URL) {
    let dataSource = NexusQuickLookDataSource(url: url)
    let controller = QLPreviewController()
    controller.dataSource = dataSource
    controller.view.translatesAutoresizingMaskIntoConstraints = false
    controller.view.backgroundColor = .black
    if let parentViewController {
      parentViewController.addChild(controller)
      container.addSubview(controller.view)
      controller.didMove(toParent: parentViewController)
    } else {
      container.addSubview(controller.view)
    }
    NSLayoutConstraint.activate([
      controller.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      controller.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      controller.view.topAnchor.constraint(equalTo: container.topAnchor),
      controller.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    quickLookDataSource = dataSource
    quickLookController = controller
  }

  private func presentError(_ code: String) {
    let label = UILabel(frame: container.bounds.insetBy(dx: 24, dy: 24))
    label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    label.textAlignment = .center
    label.numberOfLines = 0
    label.textColor = .secondaryLabel
    label.accessibilityLabel = code
    label.text = "Document preview unavailable"
    container.addSubview(label)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard !released else {
      result(FlutterError(code: "released", message: nil, details: nil))
      return
    }
    switch call.method {
    case "captureState":
      result(captureState())
    case "suspend":
      pdfView?.isHidden = true
      quickLookController?.view.isHidden = true
      result(nil)
    case "resume":
      pdfView?.isHidden = false
      quickLookController?.view.isHidden = false
      result(nil)
    case "unlock":
      guard
        let arguments = call.arguments as? [String: Any],
        let password = arguments["password"] as? String,
        let document = pdfView?.document
      else {
        result(false)
        return
      }
      let unlocked = document.unlock(withPassword: password)
      result(unlocked)
    case "search":
      let arguments = call.arguments as? [String: Any]
      let query = (arguments?["query"] as? String ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      result(searchPDF(query: query))
    case "moveSearch":
      let arguments = call.arguments as? [String: Any]
      let delta = arguments?["delta"] as? Int ?? 1
      result(movePDFSearch(delta: delta))
    case "outline":
      result(pdfOutline())
    case "openOutline":
      let arguments = call.arguments as? [String: Any]
      let pageIndex = arguments?["pageIndex"] as? Int ?? -1
      openPDFPage(pageIndex)
      result(nil)
    case "release":
      releaseResources()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func captureState() -> [String: Any] {
    guard let view = pdfView, let document = view.document else {
      return [
        "pageIndex": 0,
        "normalizedOffset": 0.0,
        "zoomScale": 1.0,
        "displayMode": "quickLook",
      ]
    }
    let pageIndex = view.currentPage.map { document.index(for: $0) } ?? 0
    return [
      "pageIndex": pageIndex,
      "normalizedOffset": 0.0,
      "zoomScale": Double(view.scaleFactor),
      "displayMode": "continuousVertical",
      "searchQuery": pdfSearchQuery,
    ]
  }

  private func searchPDF(query: String) -> [String: Any] {
    pdfSearchQuery = query
    pdfSearchIndex = 0
    guard let document = pdfView?.document, !document.isLocked, !query.isEmpty else {
      pdfSearchResults = []
      pdfView?.setCurrentSelection(nil, animate: false)
      return pdfSearchPayload()
    }
    // PDFKit performs the text walk off the rendering path and returns
    // immutable selections. Limit retained matches to bound memory on hostile
    // PDFs with millions of repeated tokens.
    pdfSearchResults = Array(
      document.findString(query, withOptions: [.caseInsensitive]).prefix(2_000)
    )
    revealPDFSearchResult()
    return pdfSearchPayload()
  }

  private func movePDFSearch(delta: Int) -> [String: Any] {
    guard !pdfSearchResults.isEmpty else { return pdfSearchPayload() }
    let count = pdfSearchResults.count
    pdfSearchIndex = (pdfSearchIndex + delta % count + count) % count
    revealPDFSearchResult()
    return pdfSearchPayload()
  }

  private func revealPDFSearchResult() {
    guard let view = pdfView, !pdfSearchResults.isEmpty else { return }
    let selection = pdfSearchResults[pdfSearchIndex]
    view.setCurrentSelection(selection, animate: true)
    view.go(to: selection)
  }

  private func pdfSearchPayload() -> [String: Any] {
    let pageIndex: Int
    if let document = pdfView?.document,
      !pdfSearchResults.isEmpty,
      let page = pdfSearchResults[pdfSearchIndex].pages.first
    {
      pageIndex = document.index(for: page)
    } else {
      pageIndex = pdfView?.currentPage.flatMap { pdfView?.document?.index(for: $0) } ?? 0
    }
    return [
      "query": pdfSearchQuery,
      "matchCount": pdfSearchResults.count,
      "currentIndex": pdfSearchResults.isEmpty ? 0 : pdfSearchIndex,
      "pageIndex": pageIndex,
    ]
  }

  private func pdfOutline() -> [[String: Any]] {
    guard let document = pdfView?.document,
      !document.isLocked,
      let root = document.outlineRoot
    else { return [] }
    var values: [[String: Any]] = []
    func appendChildren(_ parent: PDFOutline, level: Int) {
      guard level <= 20, values.count < 2_000 else { return }
      for index in 0..<parent.numberOfChildren {
        guard let item = parent.child(at: index) else { continue }
        if let page = item.destination?.page {
          values.append([
            "title": item.label ?? "Страница \(document.index(for: page) + 1)",
            "pageIndex": document.index(for: page),
            "level": level,
          ])
        }
        appendChildren(item, level: level + 1)
        if values.count >= 2_000 { return }
      }
    }
    appendChildren(root, level: 0)
    return values
  }

  private func openPDFPage(_ pageIndex: Int) {
    guard let view = pdfView,
      let document = view.document,
      pageIndex >= 0,
      pageIndex < document.pageCount,
      let page = document.page(at: pageIndex)
    else { return }
    view.go(to: page)
  }

  private func releaseResources() {
    guard !released else { return }
    released = true
    channel.setMethodCallHandler(nil)
    pdfView?.document = nil
    pdfView?.removeFromSuperview()
    pdfView = nil
    pdfSearchResults.removeAll(keepingCapacity: false)
    pdfSearchQuery = ""
    if let controller = quickLookController {
      controller.willMove(toParent: nil)
      controller.view.removeFromSuperview()
      controller.removeFromParent()
    }
    quickLookController = nil
    quickLookDataSource = nil
    fileURL = nil
  }

  deinit { releaseResources() }
}

private final class NexusQuickLookDataSource: NSObject,
  QLPreviewControllerDataSource
{
  private let url: URL
  init(url: URL) { self.url = url }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

  func previewController(
    _ controller: QLPreviewController,
    previewItemAt index: Int
  ) -> any QLPreviewItem {
    url as NSURL
  }
}

private protocol NexusBrowserSessionEventSink: AnyObject {
  func emit(method: String, arguments: [String: Any])
}

private final class NexusBrowserSessionPool {
  private var sessions: [String: NexusBrowserSession] = [:]

  private func key(scope: String, tabId: String) -> String {
    "\(scope)\u{0}\(tabId)"
  }

  func session(
    scope: String,
    tabId: String,
    privateBrowsing: Bool
  ) -> NexusBrowserSession {
    let sessionKey = key(scope: scope, tabId: tabId)
    if let existing = sessions[sessionKey],
      existing.privateBrowsing == privateBrowsing
    {
      return existing
    }
    sessions[sessionKey]?.releaseResources()
    let created = NexusBrowserSession(
      scope: scope,
      tabId: tabId,
      privateBrowsing: privateBrowsing
    )
    sessions[sessionKey] = created
    return created
  }

  func existing(scope: String, tabId: String) -> NexusBrowserSession? {
    sessions[key(scope: scope, tabId: tabId)]
  }

  func release(scope: String, tabId: String) {
    let sessionKey = key(scope: scope, tabId: tabId)
    sessions.removeValue(forKey: sessionKey)?.releaseResources()
  }
}

private final class NexusBrowserPlatformViewFactory: NSObject,
  FlutterPlatformViewFactory
{
  private let messenger: FlutterBinaryMessenger
  private let sessionPool: NexusBrowserSessionPool

  init(
    messenger: FlutterBinaryMessenger,
    sessionPool: NexusBrowserSessionPool
  ) {
    self.messenger = messenger
    self.sessionPool = sessionPool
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
    NexusBrowserPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args as? [String: Any] ?? [:],
      messenger: messenger,
      sessionPool: sessionPool
    )
  }
}

private final class NexusBrowserPlatformView: NSObject, FlutterPlatformView,
  NexusBrowserSessionEventSink
{
  private let container: UIView
  private let channel: FlutterMethodChannel
  private var session: NexusBrowserSession?

  init(
    frame: CGRect,
    viewId: Int64,
    arguments: [String: Any],
    messenger: FlutterBinaryMessenger,
    sessionPool: NexusBrowserSessionPool
  ) {
    container = UIView(frame: frame)
    container.backgroundColor = .black
    channel = FlutterMethodChannel(
      name: "nexus/browser_web_view/\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    guard
      let scope = arguments["scope"] as? String,
      !scope.isEmpty,
      scope.count <= 512,
      let tabId = arguments["tabId"] as? String,
      !tabId.isEmpty,
      tabId.count <= 512,
      let rawURL = arguments["url"] as? String,
      let url = URL(string: rawURL),
      NexusBrowserSession.isAllowedNavigation(url)
    else {
      presentError("browser_source_unavailable")
      return
    }
    let privateBrowsing = arguments["privateBrowsing"] as? Bool ?? false
    let restoredOffset = arguments["scrollOffset"] as? Double ?? 0
    let browserSession = sessionPool.session(
      scope: scope,
      tabId: tabId,
      privateBrowsing: privateBrowsing
    )
    session = browserSession
    browserSession.eventSink = self
    browserSession.attach(to: container)
    browserSession.resume()
    browserSession.loadIfNeeded(url: url, restoredOffset: restoredOffset)
  }

  func view() -> UIView { container }

  func emit(method: String, arguments: [String: Any]) {
    channel.invokeMethod(method, arguments: arguments)
  }

  private func presentError(_ code: String) {
    let label = UILabel(frame: container.bounds.insetBy(dx: 24, dy: 24))
    label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    label.numberOfLines = 0
    label.textAlignment = .center
    label.textColor = .secondaryLabel
    label.text = "Web page unavailable"
    label.accessibilityLabel = code
    container.addSubview(label)
  }

  deinit {
    if session?.eventSink === self { session?.eventSink = nil }
  }
}

private final class NexusBrowserRuntimeBridge {
  private let channel: FlutterMethodChannel
  private let sessionPool: NexusBrowserSessionPool

  init(
    messenger: FlutterBinaryMessenger,
    sessionPool: NexusBrowserSessionPool
  ) {
    self.sessionPool = sessionPool
    channel = FlutterMethodChannel(
      name: "nexus/browser_workspace/runtime",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard
      let arguments = call.arguments as? [String: Any],
      let scope = arguments["scope"] as? String,
      !scope.isEmpty,
      let tabId = arguments["tabId"] as? String,
      !tabId.isEmpty
    else {
      result(FlutterError(code: "invalid_runtime_arguments", message: nil, details: nil))
      return
    }
    let session = sessionPool.existing(scope: scope, tabId: tabId)
    switch call.method {
    case "suspendTab":
      session?.suspend()
      result(nil)
    case "resumeTab":
      session?.resume()
      result(nil)
    case "releaseTab":
      sessionPool.release(scope: scope, tabId: tabId)
      result(nil)
    case "releaseSnapshot":
      result(nil)
    case "captureSnapshot":
      guard let session else {
        result(FlutterError(code: "browser_session_unavailable", message: nil, details: nil))
        return
      }
      session.captureSnapshot { data in
        guard let data else {
          result(FlutterError(code: "browser_snapshot_failed", message: nil, details: nil))
          return
        }
        result(FlutterStandardTypedData(bytes: data))
      }
    case "command":
      guard let command = arguments["command"] as? String, let session else {
        result(FlutterError(code: "browser_session_unavailable", message: nil, details: nil))
        return
      }
      session.perform(command: command)
      result(nil)
    case "extractArticle":
      guard let session else {
        result(FlutterError(code: "browser_session_unavailable", message: nil, details: nil))
        return
      }
      session.extractArticle { value, error in
        if let error {
          result(FlutterError(code: "quick_view_extract_failed", message: error.localizedDescription, details: nil))
        } else {
          result(value)
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }
}

private final class NexusBrowserSession: NSObject, WKNavigationDelegate {
  let scope: String
  let tabId: String
  let privateBrowsing: Bool
  weak var eventSink: NexusBrowserSessionEventSink?

  private(set) var webView: WKWebView!
  private var estimatedProgressObservation: NSKeyValueObservation?
  private var restoredOffset: Double?
  private var contentType = "text/html"
  private var released = false

  init(scope: String, tabId: String, privateBrowsing: Bool) {
    self.scope = scope
    self.tabId = tabId
    self.privateBrowsing = privateBrowsing
    super.init()

    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = privateBrowsing ? .nonPersistent() : .default()
    if #available(iOS 14.0, *) {
      configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    } else {
      configuration.preferences.javaScriptEnabled = true
    }
    configuration.allowsInlineMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.translatesAutoresizingMaskIntoConstraints = false
    view.backgroundColor = .black
    view.isOpaque = false
    view.allowsBackForwardNavigationGestures = true
    view.allowsLinkPreview = true
    view.navigationDelegate = self
    webView = view
    estimatedProgressObservation = view.observe(
      \.estimatedProgress,
      options: [.new]
    ) { [weak self] _, _ in
      self?.emitNavigationState()
    }
  }

  func attach(to container: UIView) {
    guard !released else { return }
    webView.removeFromSuperview()
    container.addSubview(webView)
    NSLayoutConstraint.activate([
      webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      webView.topAnchor.constraint(equalTo: container.topAnchor),
      webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
  }

  func loadIfNeeded(url: URL, restoredOffset: Double) {
    guard !released else { return }
    if webView.url == nil {
      self.restoredOffset = restoredOffset > 0 ? restoredOffset : nil
      webView.load(
        URLRequest(
          url: url,
          cachePolicy: .useProtocolCachePolicy,
          timeoutInterval: 30
        )
      )
      return
    }
    if webView.url?.absoluteString != url.absoluteString {
      self.restoredOffset = restoredOffset > 0 ? restoredOffset : nil
      webView.load(
        URLRequest(
          url: url,
          cachePolicy: .useProtocolCachePolicy,
          timeoutInterval: 30
        )
      )
    }
  }

  func suspend() {
    guard !released else { return }
    webView.isHidden = true
  }

  func resume() {
    guard !released else { return }
    webView.isHidden = false
  }

  func perform(command: String) {
    guard !released else { return }
    switch command {
    case "goBack" where webView.canGoBack:
      webView.goBack()
    case "goForward" where webView.canGoForward:
      webView.goForward()
    case "reload":
      webView.reload()
    case "stop":
      webView.stopLoading()
    default:
      break
    }
  }

  func captureSnapshot(completion: @escaping (Data?) -> Void) {
    guard !released, webView.window != nil else {
      completion(nil)
      return
    }
    let configuration = WKSnapshotConfiguration()
    configuration.rect = webView.bounds
    configuration.afterScreenUpdates = false
    configuration.snapshotWidth = NSNumber(
      value: min(max(webView.bounds.width, 1), 720)
    )
    webView.takeSnapshot(with: configuration) { image, _ in
      completion(image?.pngData())
    }
  }

  func releaseResources() {
    guard !released else { return }
    released = true
    eventSink = nil
    estimatedProgressObservation?.invalidate()
    estimatedProgressObservation = nil
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.removeFromSuperview()
    webView = nil
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url,
      Self.isAllowedNavigation(url)
    else {
      decisionHandler(.cancel)
      return
    }
    if navigationAction.targetFrame == nil {
      webView.load(navigationAction.request)
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    contentType = navigationResponse.response.mimeType ?? "application/octet-stream"
    decisionHandler(contentType.lowercased().hasPrefix("text/html") ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    emitNavigationCommitted()
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if let offset = restoredOffset {
      restoredOffset = nil
      webView.scrollView.setContentOffset(
        CGPoint(x: 0, y: max(0, offset)),
        animated: false
      )
    }
    emitNavigationCommitted()
    analyzePage()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    eventSink?.emit(method: "processTerminated", arguments: [:])
  }

  private func emitNavigationCommitted() {
    guard let url = webView.url else { return }
    eventSink?.emit(
      method: "navigationCommitted",
      arguments: navigationArguments(url: url)
    )
  }

  private func emitNavigationState() {
    guard let url = webView.url else { return }
    eventSink?.emit(
      method: "navigationState",
      arguments: navigationArguments(url: url)
    )
  }

  private func navigationArguments(url: URL) -> [String: Any] {
    [
      "url": url.absoluteString,
      "title": webView.title ?? url.host ?? "",
      "canGoBack": webView.canGoBack,
      "canGoForward": webView.canGoForward,
      "estimatedProgress": webView.estimatedProgress,
      "scrollOffset": Double(webView.scrollView.contentOffset.y),
    ]
  }

  private func analyzePage() {
    runIsolatedJavaScript(Self.pageSignalsScript) { [weak self] value, _ in
      guard let self, var signals = value as? [String: Any],
        let url = webView.url
      else { return }
      signals["url"] = url.absoluteString
      signals["contentType"] = contentType
      eventSink?.emit(method: "pageSignals", arguments: signals)
    }
  }

  func extractArticle(
    completion: @escaping ([String: Any]?, Error?) -> Void
  ) {
    runIsolatedJavaScript(Self.articleExtractionScript) { value, error in
      completion(value as? [String: Any], error)
    }
  }

  private func runIsolatedJavaScript(
    _ source: String,
    completion: @escaping (Any?, Error?) -> Void
  ) {
    guard !released else {
      completion(nil, NSError(domain: "NexusBrowser", code: 1))
      return
    }
    if #available(iOS 14.0, *) {
      webView.callAsyncJavaScript(
        source,
        arguments: [:],
        in: nil,
        in: .defaultClient
      ) { result in
        switch result {
        case .success(let value): completion(value, nil)
        case .failure(let error): completion(nil, error)
        }
      }
    } else {
      // `callAsyncJavaScript` treats `source` as a function body. Preserve the
      // same return semantics for the legacy WebKit evaluator.
      let legacySource = "(function() {\n\(source)\n})()"
      webView.evaluateJavaScript(legacySource) { value, error in
        completion(value, error)
      }
    }
  }

  static func isAllowedNavigation(_ url: URL) -> Bool {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
      components.user == nil,
      components.password == nil,
      let scheme = components.scheme?.lowercased(),
      scheme == "https" || scheme == "http",
      let host = components.host?.lowercased(),
      !host.isEmpty,
      !isLocalHostname(host),
      !isForbiddenAddressLiteral(host)
    else { return false }
    return true
  }

  private static func isLocalHostname(_ rawHost: String) -> Bool {
    let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
    if host == "localhost" { return true }
    return [".localhost", ".local", ".internal", ".lan", ".home"]
      .contains { host.hasSuffix($0) }
  }

  private static func isForbiddenAddressLiteral(_ host: String) -> Bool {
    if let address = IPv4Address(host) {
      let bytes = [UInt8](address.rawValue)
      guard bytes.count == 4 else { return true }
      let first = bytes[0]
      let second = bytes[1]
      return first == 0 || first == 10 || first == 127 || first >= 224
        || (first == 100 && (64...127).contains(second))
        || (first == 169 && second == 254)
        || (first == 172 && (16...31).contains(second))
        || (first == 192 && second == 168)
    }
    if let address = IPv6Address(host) {
      let bytes = [UInt8](address.rawValue)
      guard bytes.count == 16 else { return true }
      if bytes.allSatisfy({ $0 == 0 }) { return true }
      if bytes.prefix(15).allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
        return true
      }
      if (bytes[0] & 0xFE) == 0xFC
        || (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80)
        || bytes[0] == 0xFF
      {
        return true
      }
      if bytes.prefix(10).allSatisfy({ $0 == 0 })
        && bytes[10] == 0xFF && bytes[11] == 0xFF
      {
        let first = bytes[12]
        let second = bytes[13]
        return first == 0 || first == 10 || first == 127 || first >= 224
          || (first == 100 && (64...127).contains(second))
          || (first == 169 && second == 254)
          || (first == 172 && (16...31).contains(second))
          || (first == 192 && second == 168)
      }
      return false
    }
    // Address-shaped values that Network cannot parse fail closed. This also
    // rejects legacy decimal/octal IPv4 spellings interpreted inconsistently
    // by URL loading stacks.
    let isAddressShaped = host.contains(":")
      || host.allSatisfy { $0.isNumber || $0 == "." }
    return isAddressShaped
  }

  private static let pageSignalsScript = #"""
    const root = document.querySelector('article') || document.querySelector('main') || document.body;
    const text = (root?.innerText || '').trim();
    const navText = Array.from(document.querySelectorAll('nav,header,footer,aside')).map((n) => n.innerText || '').join(' ');
    const schema = Array.from(document.querySelectorAll('script[type="application/ld+json"]')).map((n) => n.textContent || '').join(' ').slice(0, 200000);
    const bodyClass = `${document.body?.className || ''} ${document.body?.id || ''}`.toLowerCase();
    const paywallNode = document.querySelector('[class*="paywall" i],[id*="paywall" i],[data-paywall]');
    const authNode = document.querySelector('input[type="password"],form[action*="login" i],form[action*="signin" i]');
    return {
      hasArticleSchema: schema.includes('"Article"'),
      hasNewsArticleSchema: schema.includes('"NewsArticle"'),
      hasOpenGraphArticle: document.querySelector('meta[property="og:type"][content*="article" i]') !== null,
      hasArticleElement: document.querySelector('article') !== null,
      hasMainElement: document.querySelector('main') !== null,
      hasCanonicalUrl: document.querySelector('link[rel="canonical"]') !== null,
      hasHeadline: document.querySelector('h1,[itemprop="headline"]') !== null,
      hasAuthor: document.querySelector('[rel="author"],[itemprop="author"],meta[name="author"]') !== null,
      hasPublishedDate: document.querySelector('time,[itemprop="datePublished"],meta[property="article:published_time"]') !== null,
      paragraphCount: root ? root.querySelectorAll('p').length : 0,
      articleTextCharacters: text.length,
      navigationTextCharacters: navText.length,
      hiddenTextCharacters: 0,
      requiresAuthentication: authNode !== null && text.length < 1800,
      paywallDetected: paywallNode !== null || bodyClass.includes('paywall')
    };
  """#

  private static let articleExtractionScript = #"""
    const root = document.querySelector('article') || document.querySelector('main') || document.body;
    if (!root) return null;
    const clean = (value, max = 200000) => (value || '').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '').trim().slice(0, max);
    const absolute = (value) => { try { return new URL(value, document.baseURI).href; } catch (_) { return ''; } };
    const attributed = (node, max = 200000) => {
      const text = clean(node?.innerText, max);
      const links = [];
      let cursor = 0;
      for (const anchor of Array.from(node?.querySelectorAll?.('a[href]') || [])) {
        const label = clean(anchor.innerText, 4000);
        const url = absolute(anchor.href);
        if (!label || !url) continue;
        const start = text.indexOf(label, cursor);
        if (start < 0) continue;
        const end = start + label.length;
        links.push({start, end, url});
        cursor = end;
      }
      return {text, links};
    };
    const blocks = [];
    const nodes = root.querySelectorAll('h1,h2,h3,h4,h5,h6,p,blockquote,pre,img,ul,ol,hr');
    for (const node of nodes) {
      if (blocks.length >= 1200) break;
      const tag = node.tagName.toLowerCase();
      if (/^h[1-6]$/.test(tag)) {
        const value = attributed(node, 4000); if (value.text) blocks.push({kind:'heading', level:Number(tag[1]), ...value});
      } else if (tag === 'p') {
        const value = attributed(node); if (value.text) blocks.push({kind:'paragraph', ...value});
      } else if (tag === 'blockquote') {
        const value = attributed(node); if (value.text) blocks.push({kind:'quote', ...value});
      } else if (tag === 'pre') {
        const text = clean(node.innerText); if (text) blocks.push({kind:'code', text});
      } else if (tag === 'img') {
        const url = absolute(node.currentSrc || node.src); if (url) blocks.push({kind:'image', url, width:node.naturalWidth || node.width || null, height:node.naturalHeight || node.height || null, alt:clean(node.alt, 1000)});
      } else if (tag === 'ul' || tag === 'ol') {
        const items = Array.from(node.children).filter((item) => item.tagName.toLowerCase() === 'li').map((item) => clean(item.innerText, 20000)).filter(Boolean).slice(0, 500);
        if (items.length) blocks.push({kind:'list', ordered:tag === 'ol', items});
      } else if (tag === 'hr') {
        blocks.push({kind:'divider'});
      }
    }
    const meta = (selector, attribute = 'content') => clean(document.querySelector(selector)?.getAttribute(attribute), 2000);
    const canonical = absolute(document.querySelector('link[rel="canonical"]')?.href || location.href);
    const heroURL = absolute(meta('meta[property="og:image"]') || document.querySelector('article img,main img')?.currentSrc || document.querySelector('article img,main img')?.src);
    const hero = heroURL ? {
      url: heroURL,
      width: Number(meta('meta[property="og:image:width"]')) || null,
      height: Number(meta('meta[property="og:image:height"]')) || null,
      alt: clean(meta('meta[property="og:image:alt"]'), 1000)
    } : null;
    return {
      sourceURL: location.href,
      canonicalURL: canonical || location.href,
      siteName: meta('meta[property="og:site_name"]'),
      title: clean(document.querySelector('h1')?.innerText || meta('meta[property="og:title"]') || document.title, 4000),
      subtitle: clean(document.querySelector('[itemprop="description"],.subtitle,.subheadline')?.innerText || meta('meta[name="description"]'), 8000),
      author: clean(document.querySelector('[rel="author"],[itemprop="author"]')?.innerText || meta('meta[name="author"]'), 2000),
      publishedAt: meta('meta[property="article:published_time"]') || document.querySelector('time')?.dateTime || null,
      updatedAt: meta('meta[property="article:modified_time"]') || null,
      heroImage: hero,
      parserVersion: 'webkit-native-1',
      blocks
    };
  """#
}
