import Darwin
import Foundation
import NexusDomain
import NexusFeed
import NexusMessaging
import NexusNetworking
import UniformTypeIdentifiers

/// Authenticated previews are temporary files issued after a fresh visibility check.
actor ServerFeedMediaResources {
    private static let rangeBytes = 1_024 * 1_024
    private static let maximumLifetime: Duration = .seconds(15 * 60)
    private let lifetime: Duration
    private let client: any NexusHTTPClient
    private let accountID: AccountID
    private var directory: SessionDirectory?
    private var revoked = false

    private struct Download {
        let count: Int
        let task: Task<Void, any Error>
    }
    private struct Lease {
        let path: String
        let url: URL
        let count: Int
        let expiry: Task<Void, Never>
    }
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }
    private var activeSlots = 0
    private var waiters: [Waiter] = []
    private var pending: [UUID: Download] = [:]
    private var leases: [Lease] = []

    init(client: any NexusHTTPClient, accountID: AccountID) {
        self.init(client: client, accountID: accountID, lifetime: Self.maximumLifetime)
    }

    init(client: any NexusHTTPClient, accountID: AccountID, lifetime: Duration) {
        self.client = client
        self.accountID = accountID
        self.lifetime = min(Self.maximumLifetime, max(.zero, lifetime))
    }

    deinit {
        for download in pending.values { download.task.cancel() }
        for lease in leases { lease.expiry.cancel() }
        if let directory { try? FileManager.default.removeItem(at: directory.url) }
    }

    func revoke() async {
        revoked = true
        for waiter in waiters { waiter.continuation.resume(throwing: FeedError.permissionDenied) }
        waiters.removeAll()
        for download in pending.values { download.task.cancel() }
        for lease in leases { lease.expiry.cancel() }
        leases.removeAll()
        if let directory { try? FileManager.default.removeItem(at: directory.url) }
    }

    func resolve(_ media: FeedMedia) async throws -> URL {
        try requireActive()
        let resource = try Resource(media)
        let id = UUID()
        try await acquireSlot(id)
        defer { releaseSlot() }
        try requireActive()
        let reserved = pending.values.reduce(resource.count) { $0 + $1.count }
        let maximumBytes = Int(OrdinaryMediaResourceLimits.maximumPreparedDocumentAggregateBytes)
        guard reserved <= maximumBytes else { throw FeedError.unavailable }
        var total = leases.reduce(reserved) { $0 + $1.count }
        while let oldest = leases.first,
              pending.count + leases.count >= OrdinaryMediaResourceLimits.maximumPreparedDocumentCount || total > maximumBytes {
            total -= oldest.count
            discard(oldest.url)
        }
        let url = try sessionDirectory().appendingPathComponent(id.uuidString).appendingPathExtension(resource.fileExtension)
        let task = Task { try await self.download(resource, to: url) }
        pending[id] = Download(count: resource.count, task: task)
        defer { pending[id] = nil }
        do {
            try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            try requireActive()
            let expiry = Task { [weak self, lifetime] in
                do { try await Task.sleep(for: lifetime) } catch { return }
                await self?.discard(url)
            }
            leases.append(Lease(path: resource.path, url: url, count: resource.count, expiry: expiry))
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    // Bound the HTTP buffers while allowing all visible tiles to obtain their own ACL check.
    private func acquireSlot(_ id: UUID) async throws {
        try requireActive()
        if activeSlots < 2 {
            activeSlots += 1
            return
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append(Waiter(id: id, continuation: continuation))
            }
        } onCancel: { Task { await self.cancelWaiter(id) } }
    }

    private func cancelWaiter(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(throwing: CancellationError())
        }
    }

    private func releaseSlot() {
        if waiters.isEmpty { activeSlots -= 1 }
        else { waiters.removeFirst().continuation.resume() }
    }

    private func discard(_ url: URL) {
        guard let index = leases.firstIndex(where: { $0.url == url }) else { return }
        leases.remove(at: index).expiry.cancel()
        try? FileManager.default.removeItem(at: url)
    }

    private func requireActive() throws {
        try Task.checkCancellation()
        guard !revoked, accountID.rawValue.utf8.count == 36, UUID(uuidString: accountID.rawValue) != nil else { throw FeedError.permissionDenied }
    }

    private struct Resource {
        let path: String
        let count: Int
        let mime: String
        let fileExtension: String

        init(_ media: FeedMedia) throws {
            guard let uuid = UUID(uuidString: media.id), media.id.utf8.count == 36,
                  let revision = media.serverRevision, (1...19).contains(revision.utf8.count),
                  revision.first != "0", revision.utf8.allSatisfy({ (48...57).contains($0) }),
                  media.byteCount > 0, Int64(media.byteCount) <= OrdinaryMediaResourceLimits.maximumDocumentBytes,
                  let rawMIME = media.mimeType, rawMIME.utf8.count <= 255 else { throw FeedError.unavailable }
            let route = "/feed/media/", suffix = "/content"
            let wire = media.relativePath
            guard wire.utf8.count <= "/api/".utf8.count + route.utf8.count + 36 + suffix.utf8.count else { throw FeedError.unavailable }
            let relative = wire.hasPrefix("/api/") ? String(wire.dropFirst(4)) : wire
            guard relative.hasPrefix(route), relative.hasSuffix(suffix), relative.utf8.count == route.utf8.count + 36 + suffix.utf8.count,
                  UUID(uuidString: String(relative.dropFirst(route.count).dropLast(suffix.count))) == uuid else { throw FeedError.unavailable }
            path = route + uuid.uuidString.lowercased() + suffix
            count = media.byteCount
            mime = rawMIME.lowercased()
            let parts = mime.split(separator: "/", omittingEmptySubsequences: false)
            let tokenCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789!#$%&'*+-.^_`|~")
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(tokenCharacters.contains) }) else { throw FeedError.unavailable }
            switch (media.kind.rawValue, parts[0]) {
            case ("photo", "image"), ("video", "video"), ("audio", "audio"), ("sticker", "image"): break
            case ("sticker", _) where mime == "video/webm" || mime == "application/x-tgsticker": break
            default: throw FeedError.unavailable
            }
            // File names and their extensions never come from the HTTP path or Content-Disposition.
            let ext = UTType(mimeType: mime)?.preferredFilenameExtension ?? "bin"
            fileExtension = ext.utf8.count <= 12 && !ext.isEmpty && ext.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) } ? ext : "bin"
        }
    }

    private func download(_ resource: Resource, to url: URL) async throws {
        try requireActive()
        let multi = resource.count > LiveAPIClient.defaultMaximumResponseBytes
        var offset = 0
        var validator: String?
        var handle: FileHandle?
        defer { try? handle?.close() }
        while offset < resource.count {
            let length = multi ? min(Self.rangeBytes, resource.count - offset) : resource.count
            let end = offset + length - 1
            var headers = ["Accept": resource.mime, "Accept-Encoding": "identity", "Cache-Control": "no-cache, no-store"]
            if multi { headers["Range"] = "bytes=\(offset)-\(end)" }
            if let validator { headers["If-Match"] = validator }
            let response = try await client.send(APIRequest(method: .get, path: resource.path, headers: headers,
                expectedAccountID: accountID, requiresCurrentCredentialOnResponse: true))
            try requireActive()
            if [401, 403, 404].contains(response.statusCode) {
                for lease in leases where lease.path == resource.path { discard(lease.url) }
                if response.statusCode == 401 { throw FeedError.sessionChanged }
                throw response.statusCode == 404 ? FeedError.notFound : FeedError.permissionDenied
            }
            guard response.statusCode == (multi ? 206 : 200), response.body.count == length else { throw FeedError.unavailable }
            let type = try Self.header("Content-Type", in: response)?.components(separatedBy: ";").first?
                .trimmingCharacters(in: .whitespaces).lowercased()
            guard type == resource.mime else { throw FeedError.unavailable }
            if let n = try Self.header("Content-Length", in: response) {
                guard !n.isEmpty, n.utf8.allSatisfy({ (48...57).contains($0) }), Int(n) == length else { throw FeedError.unavailable }
            }
            if let encoding = try Self.header("Content-Encoding", in: response), encoding.lowercased() != "identity" { throw FeedError.unavailable }
            let returnedRange = try Self.header("Content-Range", in: response)
            if multi {
                guard returnedRange == "bytes \(offset)-\(end)/\(resource.count)", let tag = try Self.header("ETag", in: response),
                      Self.isStrongETag(tag), validator == nil || validator == tag else { throw FeedError.unavailable }
                validator = tag
            } else if returnedRange != nil { throw FeedError.unavailable }
            if handle == nil {
                let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard fd >= 0 else { throw FeedError.storage }
                handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try FileManager.default.setAttributes(Self.attributes(directory: false), ofItemAtPath: url.path)
            }
            try handle?.write(contentsOf: response.body)
            offset += length
        }
        try handle?.close()
        handle = nil
    }

    private static func header(_ name: String, in response: HTTPResponse) throws -> String? {
        let matches = response.headers.filter { $0.key.caseInsensitiveCompare(name) == .orderedSame }
        guard matches.count <= 1 else { throw FeedError.unavailable }
        return matches.first?.value.trimmingCharacters(in: .whitespaces)
    }

    private static func isStrongETag(_ tag: String) -> Bool {
        let bytes = tag.utf8
        return (2...512).contains(bytes.count) && bytes.first == 34 && bytes.last == 34 &&
            bytes.dropFirst().dropLast().allSatisfy { $0 == 33 || (35...126).contains($0) }
    }

    private static func attributes(directory: Bool) -> [FileAttributeKey: Any] {
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: directory ? 0o700 : 0o600]
        #if os(iOS)
        attributes[.protectionKey] = FileProtectionType.complete
        #endif
        return attributes
    }

    // Holding a lock on the directory lets a later app process reclaim files after a crash.
    // Each live session holds its directory lock independently.
    private final class SessionDirectory: Sendable {
        let url: URL
        let descriptor: Int32

        init() throws {
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("NexusServerFeedMedia", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: attributes(directory: true))
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            let parent = open(root.path, flags)
            guard parent >= 0 else { throw FeedError.storage }
            defer { close(parent) }
            guard flock(parent, LOCK_EX) == 0 else { throw FeedError.storage }
            for child in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where UUID(uuidString: child.lastPathComponent) != nil {
                let fd = open(child.path, flags)
                guard fd >= 0 else { continue }
                if flock(fd, LOCK_EX | LOCK_NB) == 0 { try? fm.removeItem(at: child) }
                close(fd)
            }
            url = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: attributes(directory: true))
            let fd = open(url.path, flags)
            guard fd >= 0 else { throw FeedError.storage }
            do {
                guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw FeedError.storage }
                var protectedURL = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try protectedURL.setResourceValues(values)
            } catch {
                close(fd)
                try? fm.removeItem(at: url)
                throw error
            }
            descriptor = fd
        }

        deinit { close(descriptor) }
    }

    private func sessionDirectory() throws -> URL {
        if let directory { return directory.url }
        let session = try SessionDirectory()
        directory = session
        return session.url
    }
}
