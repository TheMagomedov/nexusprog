import Foundation

/// Pins only files already admitted by AttachmentDraftStager. A view may close
/// while an off-main durable copy is queued; cleanup then runs after the final
/// reader releases its lease instead of racing that copy.
final class AttachmentDraftFileLease: Sendable {
    private let urls: [URL]

    init(_ candidates: [URL]) {
        urls = Array(Set(candidates.filter(AttachmentDraftStager.isOwnedDraftFile).map(\.standardizedFileURL)))
        AttachmentDraftLeaseRegistry.shared.acquire(urls)
    }

    deinit { AttachmentDraftLeaseRegistry.shared.release(urls) }
}

final class AttachmentDraftLeaseRegistry: @unchecked Sendable {
    static let shared = AttachmentDraftLeaseRegistry()
    private let lock = NSLock()
    private var readers: [URL: Int] = [:]
    private var pendingDeletion: Set<URL> = []

    func acquire(_ urls: [URL]) {
        lock.lock()
        defer { lock.unlock() }
        for url in urls { readers[url, default: 0] += 1 }
    }

    /// Returns true only when deletion has been deferred for a live reader.
    func deferDeletionIfLeased(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        lock.lock()
        defer { lock.unlock() }
        guard readers[url, default: 0] > 0 else { return false }
        pendingDeletion.insert(url)
        return true
    }

    func release(_ urls: [URL]) {
        var discarded: [URL] = []
        lock.lock()
        for url in urls {
            let remaining = max(0, readers[url, default: 0] - 1)
            if remaining == 0 {
                readers.removeValue(forKey: url)
                if pendingDeletion.remove(url) != nil { discarded.append(url) }
            } else {
                readers[url] = remaining
            }
        }
        lock.unlock()
        // Rechecks leases, ownership and symlinks if a new reader raced release.
        for url in discarded { AttachmentDraftStager.discardOwnedFile(at: url) }
    }
}
