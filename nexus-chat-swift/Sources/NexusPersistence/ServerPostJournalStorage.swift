import Foundation
import NexusCore
import NexusDomain
import NexusRustC

enum ServerFeedJournalStorage {
    enum Kind: String {
        case post = "feed_post_journal"
        case forward = "feed_forward_journal"

        var filename: String {
            switch self {
            case .post: "posts.sqlite"
            case .forward: "forwards.sqlite"
            }
        }
    }

    private static let directoryName = "ServerFeedPostJournals-v1"

    // A coordinator at the stable parent serializes app/extension access with
    // logout and full purge. It also covers the interval before the Rust file exists.
    private static func coordinated<T>(in parent: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var access: Result<T, Error>?
        NSFileCoordinator().coordinate(writingItemAt: parent, options: [], error: &coordinationError) { url in
            access = Result { try body(url.appendingPathComponent(directoryName, isDirectory: true)) }
        }
        if let coordinationError { throw coordinationError }
        guard let access else { throw NexusError.storage }
        return try access.get()
    }

    private static func directory(_ url: URL, create: Bool) throws -> Bool {
        let manager = FileManager.default
        do {
            let attributes = try manager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw DatabaseError.decode }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            guard create else { return false }
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
            #if os(iOS)
            attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
            #endif
            try manager.createDirectory(at: url, withIntermediateDirectories: false, attributes: attributes)
            var directory = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
        }
        return true
    }

    static func purge(in parent: URL, accountID: AccountID?) throws {
        try coordinated(in: parent) { root in
            guard try directory(root, create: false) else { return }
            if let accountID {
                guard let id = UUID(uuidString: accountID.rawValue) else { throw DatabaseError.decode }
                let folder = root.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
                if try directory(folder, create: false) { try FileManager.default.removeItem(at: folder) }
            } else {
                try FileManager.default.removeItem(at: root)
            }
        }
    }

    static func perform(_ kind: Kind, in parent: URL, accountID: AccountID, command: Data) throws -> Data {
        guard command.count <= 8 * 1024 * 1024,
              let action = try JSONSerialization.jsonObject(with: command) as? [String: Any]
        else { throw DatabaseError.decode }
        return try coordinated(in: parent) { root in
            _ = try directory(root, create: true)
            let folder = root.appendingPathComponent(accountID.rawValue, isDirectory: true)
            _ = try directory(folder, create: true)
            let input = try JSONSerialization.data(withJSONObject: [
                "version": 1, "command": [
                    "op": kind.rawValue, "path": folder.appendingPathComponent(kind.filename).path,
                    "account": accountID.rawValue, "action": action
                ] as [String: Any]
            ] as [String: Any])
            let handle = input.withUnsafeBytes { nexus_bridge_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
            guard handle != 0 else { throw NexusError.storage }
            defer { _ = nexus_bridge_response_release(handle) }
            let count = nexus_bridge_response_size(handle)
            guard count > 0 && count <= 64 * 1024 * 1024 else { throw NexusError.storage }
            var data = Data(count: count)
            let status = data.withUnsafeMutableBytes {
                nexus_bridge_response_copy(handle, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
            }
            guard status == 0, let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (reply["version"] as? Int) == 1 else { throw NexusError.storage }
            if (reply["ok"] as? Bool) == true, let value = reply["result"] as? [String: Any] {
                return try JSONSerialization.data(withJSONObject: value)
            }
            let code = (reply["error"] as? [String: Any])?["code"] as? String
            if code == "stale_post_draft" || code == "stale_feed_forward" { throw NexusError.conflict(code: code) }
            if code == "permission_denied" { throw NexusError.cancelled }
            throw NexusError.storage
        }
    }
}
