import Foundation
import NexusCore
import NexusDomain

public enum MandatoryUpdateSource: String, Equatable, Sendable {
    case http426
    case webSocketClose4006
}

/// Build-lifetime evidence that this binary is no longer accepted by the
/// authoritative backend.
///
/// The response body and credentials are deliberately not retained. The trace
/// is already validated and redacted by `HTTPResponse`, making this value safe
/// to pass to application diagnostics without exposing a server-controlled
/// header verbatim.
public struct MandatoryUpdateRequirement: Equatable, Sendable {
    public let minimumBuild: String?
    public let diagnosticTraceID: String?
    public let appStoreURL: URL?
    public let source: MandatoryUpdateSource

    fileprivate init(
        minimumBuild: String?,
        diagnosticTraceID: String?,
        appStoreURL: URL?,
        source: MandatoryUpdateSource
    ) {
        self.minimumBuild = minimumBuild
        self.diagnosticTraceID = diagnosticTraceID
        self.appStoreURL = appStoreURL
        self.source = source
    }
}

/// A one-way, concurrency-safe mandatory-update gate.
///
/// The first authoritative signal wins and there is intentionally no reset
/// API. Production persists the rejected CFBundleVersion atomically, so a
/// force-quit cannot briefly restart networking/outboxes with the same build.
/// Launching a different build discards the old marker and lets the backend
/// authoritatively evaluate that binary. Production composition shares one
/// relay with REST, refresh, realtime, and the application coordinator.
public final class MandatoryUpdateRelay: @unchecked Sendable {
    public typealias Handler = @Sendable (
        MandatoryUpdateRequirement
    ) async -> Void

    /// Safe default for clients that are not created by the application
    /// composition root. Tests should inject a fresh relay.
    public static let processWide = MandatoryUpdateRelay()

    private let lock = NSLock()
    private let authoritativeAppStoreURL: URL?
    private let applicationBuild: String?
    private let markerStore: MandatoryUpdateMarkerStore?
    private var storage: MandatoryUpdateRequirement?
    private var handler: Handler?

    /// `authoritativeAppStoreURL` must come from trusted release
    /// configuration, never from an unversioned error payload. Only an exact
    /// HTTPS App Store host is accepted.
    public convenience init(authoritativeAppStoreURL: URL? = nil) {
        self.init(
            authoritativeAppStoreURL: authoritativeAppStoreURL,
            persistentMarkerURL: nil,
            applicationBuild: nil
        )
    }

    /// Creates the build-scoped durable gate used by production composition.
    /// The marker contains only bounded, non-secret update metadata and is
    /// written atomically beside the native database.
    public convenience init(
        authoritativeAppStoreURL: URL? = nil,
        persistentMarkerURL: URL,
        applicationBuild: String
    ) {
        self.init(
            authoritativeAppStoreURL: authoritativeAppStoreURL,
            persistentMarkerURL: Optional(persistentMarkerURL),
            applicationBuild: Optional(applicationBuild)
        )
    }

    private init(
        authoritativeAppStoreURL: URL?,
        persistentMarkerURL: URL?,
        applicationBuild: String?
    ) {
        let trustedAppStoreURL = Self.validatedAppStoreURL(
            authoritativeAppStoreURL
        )
        let build = Self.validatedMinimumBuild(applicationBuild)
        let store = persistentMarkerURL.flatMap {
            MandatoryUpdateMarkerStore(url: $0)
        }
        self.authoritativeAppStoreURL = trustedAppStoreURL
        self.applicationBuild = build
        markerStore = store

        guard let build, let store, let marker = store.load() else {
            return
        }
        guard marker.rejectedBuild == build,
              let source = MandatoryUpdateSource(rawValue: marker.source),
              marker.minimumBuild == nil
                || Self.validatedMinimumBuild(marker.minimumBuild) != nil,
              marker.diagnosticTraceID == nil
                || Self.validatedDiagnosticTrace(
                    marker.diagnosticTraceID
                ) != nil
        else {
            store.remove()
            return
        }
        storage = MandatoryUpdateRequirement(
            minimumBuild: Self.validatedMinimumBuild(marker.minimumBuild),
            diagnosticTraceID: Self.validatedDiagnosticTrace(
                marker.diagnosticTraceID
            ),
            appStoreURL: trustedAppStoreURL,
            source: source
        )
    }

    public var requirement: MandatoryUpdateRequirement? {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    public var isLatched: Bool { requirement != nil }

    public func setHandler(_ handler: Handler?) {
        let existing: MandatoryUpdateRequirement?
        lock.lock()
        self.handler = handler
        existing = storage
        lock.unlock()

        guard let handler, let existing else { return }
        Task {
            await handler(existing)
        }
    }

    /// Fails before credentials, request bodies, or transport are touched.
    public func requireCompatibleBuild() throws {
        guard requirement == nil else {
            throw NexusError.server(
                status: 426,
                code: "update_required",
                message: nil
            )
        }
    }

    public func latchHTTP426(_ response: HTTPResponse) async {
        guard response.statusCode == 426 else { return }
        await latch(
            MandatoryUpdateRequirement(
                minimumBuild: Self.validatedMinimumBuild(
                    response.serverErrorDetails?.minimumBuild
                ),
                diagnosticTraceID: response.diagnosticTraceID,
                appStoreURL: authoritativeAppStoreURL,
                source: .http426
            )
        )
    }

    public func latchWebSocketClose4006() async {
        await latch(webSocketClose4006Requirement)
    }

    /// Installs the transport gate before an actor can yield to an async UI
    /// callback. This prevents a reconnect/start request from slipping between
    /// receipt of close 4006 and the durable latch. Handler delivery remains
    /// asynchronous and never runs while the internal lock is held.
    public func latchWebSocketClose4006Immediately() {
        let requirement = webSocketClose4006Requirement
        guard let callback = install(requirement) else { return }
        Task { await callback(requirement) }
    }

    private var webSocketClose4006Requirement: MandatoryUpdateRequirement {
        MandatoryUpdateRequirement(
            minimumBuild: nil,
            diagnosticTraceID: nil,
            appStoreURL: authoritativeAppStoreURL,
            source: .webSocketClose4006
        )
    }

    private func latch(_ candidate: MandatoryUpdateRequirement) async {
        let callback = install(candidate)
        await callback?(candidate)
    }

    private func install(_ candidate: MandatoryUpdateRequirement) -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        if storage == nil {
            if let applicationBuild, let markerStore {
                markerStore.save(MandatoryUpdateMarker(
                    rejectedBuild: applicationBuild,
                    minimumBuild: candidate.minimumBuild,
                    diagnosticTraceID: candidate.diagnosticTraceID,
                    source: candidate.source.rawValue
                ))
            }
            storage = candidate
            return handler
        }
        return nil
    }

    private static func validatedMinimumBuild(_ value: String?) -> String? {
        guard let value else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 20,
              clean.utf8.allSatisfy({ (0x30...0x39).contains($0) })
        else { return nil }
        return clean
    }

    private static func validatedAppStoreURL(_ value: URL?) -> URL? {
        guard let value,
              let components = URLComponents(
                  url: value,
                  resolvingAgainstBaseURL: false
              ),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "apps.apple.com",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              !components.path.isEmpty
        else { return nil }
        return value
    }

    private static func validatedDiagnosticTrace(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 160,
              value.unicodeScalars.allSatisfy({ scalar in
                  scalar.value >= 0x20 && scalar.value != 0x7F
              })
        else { return nil }
        return value
    }
}

private struct MandatoryUpdateMarker: Codable {
    static let currentFormatVersion = 1

    let formatVersion: Int
    let rejectedBuild: String
    let minimumBuild: String?
    let diagnosticTraceID: String?
    let source: String

    init(
        rejectedBuild: String,
        minimumBuild: String?,
        diagnosticTraceID: String?,
        source: String
    ) {
        formatVersion = Self.currentFormatVersion
        self.rejectedBuild = rejectedBuild
        self.minimumBuild = minimumBuild
        self.diagnosticTraceID = diagnosticTraceID
        self.source = source
    }
}

/// Tiny file store kept below the relay lock. Reads are bounded before decode;
/// writes use Foundation's same-directory atomic replacement.
private final class MandatoryUpdateMarkerStore: @unchecked Sendable {
    private static let maximumBytes = 2_048
    private let url: URL

    init?(url: URL) {
        guard url.isFileURL, url.path.hasPrefix("/") else { return nil }
        self.url = url
    }

    func load() -> MandatoryUpdateMarker? {
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard let size = values.fileSize,
                  size > 0,
                  size <= Self.maximumBytes
            else {
                remove()
                return nil
            }
            let data = try Data(contentsOf: url)
            guard data.count <= Self.maximumBytes else {
                remove()
                return nil
            }
            let marker = try JSONDecoder().decode(
                MandatoryUpdateMarker.self,
                from: data
            )
            guard marker.formatVersion
                    == MandatoryUpdateMarker.currentFormatVersion
            else {
                remove()
                return nil
            }
            return marker
        } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile
        {
            return nil
        } catch {
            remove()
            return nil
        }
    }

    func save(_ marker: MandatoryUpdateMarker) {
        guard let data = try? JSONEncoder().encode(marker),
              data.count <= Self.maximumBytes
        else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            // The in-memory one-way latch remains authoritative for this
            // process even if the platform denies an optional durability IO.
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
