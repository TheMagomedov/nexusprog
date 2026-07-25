import Flutter
import Foundation

/// File-backed background upload bridge. It receives only a server-issued
/// HTTPS upload URL; message submission/finalization remains in Dart/backend.
/// No request body is ever materialized in memory.
final class NexusMessageTransferPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  static let backgroundSessionIdentifier = "com.nexus.message-transfers.upload"

  private let methodChannel: FlutterMethodChannel
  private let eventChannel: FlutterEventChannel
  private var eventSink: FlutterEventSink?
  private var pendingEvents: [[String: Any]] = []
  private var backgroundCompletionHandler: (() -> Void)?

  private lazy var session: URLSession = {
    let configuration = URLSessionConfiguration.background(
      withIdentifier: Self.backgroundSessionIdentifier
    )
    configuration.sessionSendsLaunchEvents = true
    configuration.isDiscretionary = false
    configuration.waitsForConnectivity = true
    configuration.allowsCellularAccess = true
    configuration.httpMaximumConnectionsPerHost = 3
    return URLSession(
      configuration: configuration,
      delegate: self,
      delegateQueue: nil
    )
  }()

  static func register(with registrar: FlutterPluginRegistrar) {
    _ = install(with: registrar)
  }

  static func install(
    with registrar: FlutterPluginRegistrar
  ) -> NexusMessageTransferPlugin {
    let plugin = NexusMessageTransferPlugin(messenger: registrar.messenger())
    registrar.addMethodCallDelegate(plugin, channel: plugin.methodChannel)
    plugin.eventChannel.setStreamHandler(plugin)
    plugin.restoreTaskEvents()
    return plugin
  }

  private init(messenger: FlutterBinaryMessenger) {
    methodChannel = FlutterMethodChannel(
      name: "com.nexus/message_transfers",
      binaryMessenger: messenger
    )
    eventChannel = FlutterEventChannel(
      name: "com.nexus/message_transfers/events",
      binaryMessenger: messenger
    )
    super.init()
  }

  func handleBackgroundEvents(
    identifier: String,
    completionHandler: @escaping () -> Void
  ) -> Bool {
    guard identifier == Self.backgroundSessionIdentifier else { return false }
    backgroundCompletionHandler = completionHandler
    _ = session
    return true
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "startUpload":
      startUpload(call.arguments, result: result)
    case "pause":
      withTask(call.arguments, result: result) { task in
        task.suspend()
      }
    case "resume":
      withTask(call.arguments, result: result) { task in
        task.resume()
      }
    case "cancel":
      withTask(call.arguments, result: result) { task in
        task.cancel()
      }
    case "restore":
      restoreTaskEvents()
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startUpload(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any],
          let transferID = nonEmpty(values["transfer_id"]),
          let localPath = nonEmpty(values["local_file_path"]),
          let uploadValue = nonEmpty(values["upload_url"]),
          let uploadURL = URL(string: uploadValue),
          uploadURL.scheme?.lowercased() == "https",
          uploadURL.host?.isEmpty == false,
          uploadURL.user == nil,
          uploadURL.password == nil else {
      result(
        FlutterError(
          code: "invalid_upload_request",
          message: "A file and server-issued HTTPS upload URL are required",
          details: nil
        )
      )
      return
    }

    let fileURL = URL(fileURLWithPath: localPath)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    var isDirectory: ObjCBool = false
    guard isSafeLocalUploadFile(fileURL),
          FileManager.default.fileExists(
            atPath: fileURL.path,
            isDirectory: &isDirectory
          ),
          !isDirectory.boolValue else {
      result(
        FlutterError(
          code: "file_missing",
          message: "The local upload file is unavailable or outside the app container",
          details: nil
        )
      )
      return
    }

    var request = URLRequest(url: uploadURL)
    request.httpMethod = "PUT"
    request.timeoutInterval = 60 * 60
    if let headers = values["headers"] as? [String: String] {
      for (name, value) in headers where isSafeHeader(name, value: value) {
        request.setValue(value, forHTTPHeaderField: name)
      }
    }
    if request.value(forHTTPHeaderField: "Content-Type") == nil {
      request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    }

    // Query the persistent background session before creating a task. Dart may
    // call start again after process restoration or resume; transferID is the
    // stable idempotency key for the native layer.
    session.getAllTasks { tasks in
      let matching = tasks.filter {
        self.metadata(for: $0)?.transferID == transferID
      }.sorted { lhs, rhs in
        lhs.countOfBytesSent > rhs.countOfBytesSent
      }
      if let existing = matching.first {
        // Clean up tasks created by an older buggy client without emitting a
        // cancellation for the surviving transfer.
        for duplicate in matching.dropFirst() {
          duplicate.taskDescription = nil
          duplicate.cancel()
        }
        existing.resume()
        DispatchQueue.main.async { result(true) }
        return
      }

      let task = self.session.uploadTask(with: request, fromFile: fileURL)
      // Never persist a signed upload URL in taskDescription. URLSession already
      // owns the request; restoration only needs the opaque transfer id.
      task.taskDescription = self.encodeMetadata(
        TaskMetadata(transferID: transferID)
      )
      switch self.nonEmpty(values["priority"]) {
      case "immediate": task.priority = URLSessionTask.highPriority
      case "high": task.priority = 0.8
      case "background", "low": task.priority = URLSessionTask.lowPriority
      default: task.priority = URLSessionTask.defaultPriority
      }
      task.resume()
      DispatchQueue.main.async { result(true) }
    }
  }

  private func withTask(
    _ arguments: Any?,
    result: @escaping FlutterResult,
    operation: @escaping (URLSessionTask) -> Void
  ) {
    guard let values = arguments as? [String: Any],
          let transferID = nonEmpty(values["transfer_id"]) else {
      result(
        FlutterError(
          code: "transfer_id_missing",
          message: "transfer_id is required",
          details: nil
        )
      )
      return
    }
    session.getAllTasks { tasks in
      let matching = tasks.filter {
        self.metadata(for: $0)?.transferID == transferID
      }.sorted { lhs, rhs in
        lhs.countOfBytesSent > rhs.countOfBytesSent
      }
      guard let task = matching.first else {
        DispatchQueue.main.async { result(false) }
        return
      }
      for duplicate in matching.dropFirst() {
        duplicate.taskDescription = nil
        duplicate.cancel()
      }
      operation(task)
      DispatchQueue.main.async { result(true) }
    }
  }

  private func restoreTaskEvents() {
    session.getAllTasks { [weak self] tasks in
      guard let self else { return }
      for task in tasks {
        guard let metadata = self.metadata(for: task) else { continue }
        self.emit([
          "type": "progress",
          "transfer_id": metadata.transferID,
          "completed_bytes": task.countOfBytesSent,
          "total_bytes": task.countOfBytesExpectedToSend > 0
            ? task.countOfBytesExpectedToSend
            : NSNull(),
        ])
      }
    }
  }

  private func isSafeHeader(_ name: String, value: String) -> Bool {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty,
          !normalized.contains("\r"),
          !normalized.contains("\n"),
          !value.contains("\r"),
          !value.contains("\n") else { return false }
    let forbidden = [
      "host", "content-length", "connection", "cookie", "proxy-authorization",
    ]
    return !forbidden.contains(normalized.lowercased())
  }

  private func isSafeLocalUploadFile(_ fileURL: URL) -> Bool {
    let containerURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let containerPath = containerURL.path.hasSuffix("/")
      ? containerURL.path
      : containerURL.path + "/"
    return fileURL.isFileURL && fileURL.path.hasPrefix(containerPath)
  }

  private func nonEmpty(_ value: Any?) -> String? {
    guard let string = value as? String else { return nil }
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private func emit(_ event: [String: Any]) {
    DispatchQueue.main.async {
      if let sink = self.eventSink {
        sink(event)
      } else {
        self.pendingEvents.append(event)
        if self.pendingEvents.count > 256 {
          self.pendingEvents.removeFirst(self.pendingEvents.count - 256)
        }
      }
    }
  }

  private struct TaskMetadata: Codable {
    let transferID: String
  }

  private func encodeMetadata(_ metadata: TaskMetadata) -> String? {
    guard let data = try? JSONEncoder().encode(metadata) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private func metadata(for task: URLSessionTask) -> TaskMetadata? {
    guard let value = task.taskDescription,
          let data = value.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(TaskMetadata.self, from: data)
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    let queued = pendingEvents
    pendingEvents.removeAll(keepingCapacity: true)
    queued.forEach(events)
    restoreTaskEvents()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

extension NexusMessageTransferPlugin: URLSessionTaskDelegate, URLSessionDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didSendBodyData bytesSent: Int64,
    totalBytesSent: Int64,
    totalBytesExpectedToSend: Int64
  ) {
    guard let metadata = metadata(for: task) else { return }
    emit([
      "type": "progress",
      "transfer_id": metadata.transferID,
      "completed_bytes": totalBytesSent,
      "total_bytes": totalBytesExpectedToSend > 0
        ? totalBytesExpectedToSend
        : NSNull(),
    ])
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    guard let metadata = metadata(for: task) else { return }
    if let nsError = error as NSError? {
      if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
        emit(["type": "cancelled", "transfer_id": metadata.transferID])
        return
      }
      emit([
        "type": "failed",
        "transfer_id": metadata.transferID,
        "code": "background_upload_failed",
        "message": nsError.localizedDescription,
        "retryable": true,
      ])
      return
    }
    let response = task.response as? HTTPURLResponse
    guard let status = response?.statusCode, (200..<300).contains(status) else {
      let statusCode = response?.statusCode ?? 0
      let retryable = statusCode == 0 || statusCode == 401 || statusCode == 403 ||
        statusCode == 408 || statusCode == 409 || statusCode == 429 || statusCode >= 500
      emit([
        "type": "failed",
        "transfer_id": metadata.transferID,
        "code": "upload_http_\(statusCode)",
        "message": "Upload server rejected the file",
        "retryable": retryable,
      ])
      return
    }
    guard let assetReference = response?.value(
      forHTTPHeaderField: "X-Nexus-Asset-Reference"
    )?.trimmingCharacters(in: .whitespacesAndNewlines),
          !assetReference.isEmpty,
          assetReference.utf8.count <= 4096,
          !assetReference.contains("\r"),
          !assetReference.contains("\n") else {
      emit([
        "type": "failed",
        "transfer_id": metadata.transferID,
        "code": "asset_reference_missing",
        "message": "Upload completed without a safe asset reference",
        "retryable": false,
      ])
      return
    }
    emit([
      "type": "completed",
      "transfer_id": metadata.transferID,
      "remote_asset_reference": assetReference,
    ])
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    DispatchQueue.main.async {
      let completion = self.backgroundCompletionHandler
      self.backgroundCompletionHandler = nil
      completion?()
    }
  }
}
