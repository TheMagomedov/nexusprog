import Foundation

public enum NexusRemoteResourceError: Error, Equatable, Sendable {
    case unsafeURL
    case invalidResponse
    case emptyResource
    case resourceTooLarge
}

/// Shared allowlist for non-API resources that are rendered by the app.
/// Authentication credentials are never attached to these URLs.
public enum NexusRemoteResourcePolicy {
    public static let maximumURLCharacters = 4_096

    public static func isAllowed(_ url: URL) -> Bool {
        guard let host = validatedHTTPSHost(url) else { return false }
        return host == "nexus-corp.ru" || host.hasSuffix(".nexus-corp.ru")
    }

    /// The sole external image/CDN exception in backend handoff 0035. Keep it
    /// separate from the Nexus allowlist so callers must opt in explicitly and
    /// lookalike suffixes such as `static.klipy.com.attacker.test` stay denied.
    public static func isAllowedKlipyMedia(_ url: URL) -> Bool {
        validatedHTTPSHost(url) == "static.klipy.com"
    }

    private static func validatedHTTPSHost(_ url: URL) -> String? {
        let value = url.absoluteString
        guard !value.isEmpty,
              value.count <= maximumURLCharacters,
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }),
              let components = URLComponents(
                  url: url,
                  resolvingAgainstBaseURL: false
              ),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              components.fragment == nil,
              let rawHost = components.host
        else { return nil }
        return rawHost.lowercased()
    }
}

/// Resolves AVFoundation playback sources. On a real iPhone the original HTTPS
/// URL is returned so playback can stream normally. Simulator downloads through
/// the Happ-aware URLSession first because AVPlayer does not accept a per-session
/// HTTP proxy configuration.
public actor NexusPlaybackResourceResolver {
    public static let shared = NexusPlaybackResourceResolver()

    public static let defaultMaximumBytes: Int64 = 256 * 1_024 * 1_024

    private let session: URLSession
    private let maximumBytes: Int64
    private var prepared: [URL: URL] = [:]
    private var inFlight: [URL: Task<URL, Error>] = [:]
    private var directory: URL?

    public init(
        session: URLSession = NexusURLSessionFactory.liveSession(),
        maximumBytes: Int64 = defaultMaximumBytes
    ) {
        self.session = session
        self.maximumBytes = max(1, maximumBytes)
    }

    public func playbackURL(for url: URL) async throws -> URL {
        if url.isFileURL { return url }
        // KLIPY is streamed directly and never copied into the simulator or
        // app playback cache. No Nexus header/cookie is attached by this
        // resolver; the exact-host policy prevents lookalike CDN URLs.
        if NexusRemoteResourcePolicy.isAllowedKlipyMedia(url) { return url }
        guard NexusRemoteResourcePolicy.isAllowed(url) else {
            throw NexusRemoteResourceError.unsafeURL
        }

        #if targetEnvironment(simulator)
        if let local = prepared[url],
           FileManager.default.fileExists(atPath: local.path)
        { return local }
        if let current = inFlight[url] { return try await current.value }

        let session = session
        let maximumBytes = maximumBytes
        let targetDirectory = try playbackDirectory()
        let task = Task<URL, Error> {
            var request = URLRequest(
                url: url,
                cachePolicy: .reloadRevalidatingCacheData,
                timeoutInterval: 120
            )
            request.httpMethod = "GET"
            request.setValue("video/*, audio/*;q=0.9, */*;q=0.1", forHTTPHeaderField: "Accept")
            let limiter = NexusBoundedDownloadDelegate(
                maximumBytes: maximumBytes
            )
            let (temporaryURL, response) = try await session.download(
                for: request,
                delegate: limiter
            )
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            if limiter.limitExceeded {
                throw NexusRemoteResourceError.resourceTooLarge
            }
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let finalURL = http.url,
                  NexusRemoteResourcePolicy.isAllowed(finalURL)
            else { throw NexusRemoteResourceError.invalidResponse }
            if response.expectedContentLength > maximumBytes {
                throw NexusRemoteResourceError.resourceTooLarge
            }
            let attributes = try FileManager.default.attributesOfItem(
                atPath: temporaryURL.path
            )
            let byteCount = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard byteCount > 0 else {
                throw NexusRemoteResourceError.emptyResource
            }
            guard byteCount <= maximumBytes else {
                throw NexusRemoteResourceError.resourceTooLarge
            }

            let pathExtension = Self.safeExtension(finalURL.pathExtension)
            let fileName = pathExtension.isEmpty
                ? UUID().uuidString
                : "\(UUID().uuidString).\(pathExtension)"
            let destination = targetDirectory.appendingPathComponent(
                fileName,
                isDirectory: false
            )
            try FileManager.default.copyItem(
                at: temporaryURL,
                to: destination
            )
            return destination
        }
        inFlight[url] = task
        defer { inFlight[url] = nil }
        let local = try await task.value
        prepared[url] = local
        return local
        #else
        return url
        #endif
    }

    public func purgePreparedResources() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        prepared.removeAll()
        if let directory {
            try? FileManager.default.removeItem(at: directory)
            self.directory = nil
        }
    }

    private func playbackDirectory() throws -> URL {
        if let directory { return directory }
        let value = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusPlayback", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: value,
            withIntermediateDirectories: true
        )
        directory = value
        return value
    }

    private static func safeExtension(_ value: String) -> String {
        let lowered = value.lowercased()
        guard (1...8).contains(lowered.count),
              lowered.allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber)
              })
        else { return "" }
        return lowered
    }
}

#if targetEnvironment(simulator)
private final class NexusBoundedDownloadDelegate:
    NSObject, URLSessionDownloadDelegate, @unchecked Sendable
{
    private let lock = NSLock()
    private let maximumBytes: Int64
    private var exceeded = false

    init(maximumBytes: Int64) {
        self.maximumBytes = maximumBytes
    }

    var limitExceeded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exceeded
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        _ = session
        _ = bytesWritten
        _ = totalBytesExpectedToWrite
        lock.lock()
        if totalBytesWritten > maximumBytes { exceeded = true }
        let shouldCancel = exceeded
        lock.unlock()
        if shouldCancel { downloadTask.cancel() }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        _ = session
        _ = downloadTask
        _ = location
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        _ = session
        _ = task
        _ = response
        guard let url = request.url,
              NexusRemoteResourcePolicy.isAllowed(url)
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
#endif
