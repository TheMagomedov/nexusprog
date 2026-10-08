import Foundation
import SwiftUI

/// Exact-file authority owned by one MessagingStore. Only a validated result
/// from its account-bound composer repository may populate this set. This is
/// intentionally not an allowlist for a whole persistence directory.
final class ComposerMediaPreviewAccess: @unchecked Sendable {
    private struct Grant {
        let resolvedURL: URL
        let byteCount: Int64
    }
    private let lock = NSLock()
    private var grants: [URL: Grant] = [:]
    private var isRevoked = false

    var allowsTemporaryPreviews: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !isRevoked
    }

    func replace(with draft: MessagingComposerMediaDraft?) {
        var next: [URL: Grant] = [:]
        for attachment in draft?.attachments ?? [] {
            let url = attachment.localFileURL.standardizedFileURL
            guard url.isFileURL,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0,
                  Int64(size) <= MessagingAttachmentLimits.maximumUploadBytes else { continue }
            next[url] = Grant(resolvedURL: url.resolvingSymlinksInPath(), byteCount: Int64(size))
        }
        lock.lock()
        defer { lock.unlock() }
        guard !isRevoked else { return }
        grants = next
    }

    func clear() {
        lock.lock()
        grants.removeAll()
        lock.unlock()
    }

    func revoke() {
        lock.lock()
        isRevoked = true
        grants.removeAll()
        lock.unlock()
    }

    func permits(_ url: URL, byteCount: Int64) -> Bool {
        let key = url.standardizedFileURL
        let resolved = key.resolvingSymlinksInPath()
        lock.lock()
        defer { lock.unlock() }
        guard !isRevoked, let grant = grants[key] else { return false }
        return grant.byteCount == byteCount && grant.resolvedURL == resolved
    }
}

private struct ComposerMediaPreviewAccessKey: EnvironmentKey {
    static let defaultValue: ComposerMediaPreviewAccess? = nil
}

extension EnvironmentValues {
    var composerMediaPreviewAccess: ComposerMediaPreviewAccess? {
        get { self[ComposerMediaPreviewAccessKey.self] }
        set { self[ComposerMediaPreviewAccessKey.self] = newValue }
    }
}
