// Appended to the exact production directory helper by run.py, in one Swift
// compilation unit so the private function stays private in production.
private struct Account { let basePath: String }
private struct NexusLiveDraftTransportError: Error { let code: String }
private struct DirectoryCheckFailure: Error { let description: String }

@main
private enum NativeDraftDirectoryChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-draft-directory-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let accountDirectory = root.appendingPathComponent("account")
        try FileManager.default.createDirectory(at: accountDirectory, withIntermediateDirectories: false)
        let account = Account(basePath: accountDirectory.path)
        let first = try nexusLiveDraftDirectory(account)
        let sentinel = first.appendingPathComponent("existing-draft-bytes")
        let bytes = Data([0, 1, 255, 254])
        try bytes.write(to: sentinel)
        for _ in 0..<8 {
            let reopened = try nexusLiveDraftDirectory(account)
            guard reopened == first, try Data(contentsOf: sentinel) == bytes else {
                throw DirectoryCheckFailure(description: "reopen must preserve existing bytes")
            }
        }
        var metadata = stat()
        guard lstat(first.path, &metadata) == 0, metadata.st_mode & 0o777 == 0o700 else {
            throw DirectoryCheckFailure(description: "private directory mode")
        }

        let alias = root.appendingPathComponent("account-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: accountDirectory)
        guard try nexusLiveDraftDirectory(Account(basePath: alias.path)) == first else {
            throw DirectoryCheckFailure(description: "canonical parent alias")
        }

        let linkedAccount = root.appendingPathComponent("linked-account")
        try FileManager.default.createDirectory(at: linkedAccount, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: linkedAccount.appendingPathComponent("nexus-rust"), withDestinationURL: first)
        try expectUnsafe(Account(basePath: linkedAccount.path))
        guard try Data(contentsOf: sentinel) == bytes else {
            throw DirectoryCheckFailure(description: "symlink target untouched")
        }

        let fileAccount = root.appendingPathComponent("file-account")
        try FileManager.default.createDirectory(at: fileAccount, withIntermediateDirectories: false)
        let blocked = fileAccount.appendingPathComponent("nexus-rust")
        try bytes.write(to: blocked)
        try expectUnsafe(Account(basePath: fileAccount.path))
        guard try Data(contentsOf: blocked) == bytes else {
            throw DirectoryCheckFailure(description: "blocking file untouched")
        }
        print("PASS: 4 native draft directory groups; exact production helper create/reopen, private mode, parent alias, file/symlink rejection")
    }

    static func expectUnsafe(_ account: Account) throws {
        do { _ = try nexusLiveDraftDirectory(account) }
        catch let error as NexusLiveDraftTransportError where error.code == "unsafe_path" { return }
        throw DirectoryCheckFailure(description: "unsafe path was accepted")
    }
}
