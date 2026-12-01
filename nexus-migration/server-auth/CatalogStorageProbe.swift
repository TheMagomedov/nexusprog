import Foundation
import Security
import Darwin

private final class SyntheticSecurity: NexusImmutableSecurityAPI, @unchecked Sendable {
    enum Behavior { case normal, commitThenError, delayed, otherWinner, wrongReadback }
    private let lock = NSLock()
    private var items: [String: [String: Any]] = [:]
    private var delayed: [String: Any]?
    private var behavior: Behavior = .normal
    private var additions = 0
    func set(_ behavior: Behavior) { lock.withLock { self.behavior = behavior } }
    var addCount: Int { lock.withLock { additions } }
    private var nextReadFailure: OSStatus?
    func failNextRead(_ code: OSStatus) { lock.withLock { nextReadFailure = code } }
    func editBinding(_ key: CFString, _ value: Any) {
        lock.withLock { items["account-catalog"]?[key as String] = value }
    }
    func completeDelayed() {
        lock.withLock { if let item = delayed, let key = item[kSecAttrAccount as String] as? String { items[key] = item; delayed = nil } }
    }
    func add(_ attributes: [String: Any]) -> OSStatus {
        lock.withLock {
            additions += 1
            let key = attributes[kSecAttrAccount as String] as! String
            if items[key] != nil { return errSecDuplicateItem }
            switch behavior {
            case .normal: items[key] = attributes; return errSecSuccess
            case .commitThenError: items[key] = attributes; return errSecNotAvailable
            case .delayed: delayed = attributes; return errSecNotAvailable
            case .otherWinner, .wrongReadback:
                var other = attributes
                other[kSecValueData as String] = Data(repeating: 27, count: 32)
                items[key] = other
                return behavior == .otherWinner ? errSecDuplicateItem : errSecSuccess
            }
        }
    }
    func copyMatching(_ query: [String: Any]) -> NexusImmutableSecurityRead {
        lock.withLock {
            if let failure = nextReadFailure {
                nextReadFailure = nil
                return .failure(failure)
            }
            guard let key = query[kSecAttrAccount as String] as? String, let item = items[key] else { return .missing }
            return .decode(status:errSecSuccess, result:item as CFDictionary)
        }
    }
}
private final class FaultTransport: NexusCatalogTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var drop: String?
    private var malformed = false
    let base = NexusCatalogCABI()
    init(drop: String? = nil) { self.drop = drop }
    func lose(_ name: String) { lock.withLock { drop = name } }
    func corrupt() { lock.withLock { malformed = true } }
    func invoke(_ request: Data) throws -> Data {
        let raw = try JSONSerialization.jsonObject(with:request) as! [String:Any]
        let command = raw["command"] as! [String:Any]
        let name = (command["action"] as? [String:Any])?["action"] as? String ?? command["op"] as! String
        let bytes = try base.invoke(request)
        return try lock.withLock {
            if drop == name { drop = nil; throw NexusCatalogStorageError.transportOutcomeUnknown }
            if malformed { malformed = false; return Data(String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:"\"version\":1",with:"\"version\":1,\"ver\\u0073ion\":1").utf8) }
            return bytes
        }
    }
}
/// Records every Close before forwarding to the real C ABI. The only injected
/// response is the next lookup; normal opens/calls/close use real Rust storage.
private final class CloseGuardTransport: NexusCatalogTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let base = NexusCatalogCABI()
    private var loseOpen: Bool
    private var lookupReply: Data?
    private var openingReply: Data?
    private var closes: [UInt64] = []
    init(loseOpen: Bool = true) { self.loseOpen = loseOpen }
    var closeRequests: [UInt64] { lock.withLock { closes } }
    func successfulOpenReply() throws -> Data {
        try lock.withLock {
            guard let openingReply else { throw NSError(domain:"missing actual open result",code:1) }
            return openingReply
        }
    }
    func replaceNextLookup(with bytes: Data) { lock.withLock { lookupReply = bytes } }
    func invoke(_ request: Data) throws -> Data {
        let frame = try JSONSerialization.jsonObject(with:request) as! [String:Any]
        let command = frame["command"] as! [String:Any]
        let op = command["op"] as! String
        if op == "server_auth_storage_close" {
            let session = (command["session"] as! NSNumber).uint64Value
            lock.withLock { closes.append(session) }
        }
        if op == "server_auth_storage_lookup", let reply = lock.withLock({ () -> Data? in
            defer { lookupReply = nil }; return lookupReply
        }) { return reply }
        let bytes = try base.invoke(request)
        if op == "server_auth_storage_create" || op == "server_auth_storage_open" {
            return try lock.withLock {
                openingReply = bytes
                if loseOpen { loseOpen = false; throw NexusCatalogStorageError.transportOutcomeUnknown }
                return bytes
            }
        }
        return bytes
    }
}
private struct Fixture {
    let root: URL
    let security = SyntheticSecurity()
    init() throws {
        let parent = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        root = parent.appendingPathComponent("nexus-catalog-probe-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    }
    var path: String {
        // Foundation normalizes /private/var back to /var; the Rust contract
        // deliberately requires the kernel-canonical, symlink-free spelling.
        let pointer = realpath(root.path, nil)!
        defer { free(pointer) }
        return String(cString:pointer) + "/auth.sqlite"
    }
    func client(owner: UInt8, mode: NexusAuthCatalogStorage.Mode = .create, transport: (any NexusCatalogTransport)? = nil, instance: UInt8 = 71) throws -> NexusAuthCatalogStorage {
        let backing = try NexusImmutableKeychainObjects(accessGroup:"synthetic.nexus.fixture", security:security)
        return try NexusAuthCatalogStorage(path:path, instance:Array(repeating:instance,count:32), owner:Array(repeating:owner,count:16),mode:mode,objects:NexusImmutableAuthObjects(backing:backing),transport:transport ?? NexusCatalogCABI())
    }
    func cleanup() throws { try FileManager.default.removeItem(at:root) }
}
private func require(_ value: Bool, _ message: String) throws { if !value { throw NSError(domain:message,code:1) } }
private func fails(_ expected: NexusCatalogStorageError, _ body: () async throws -> Void) async throws {
    do { try await body(); throw NSError(domain:"expected failure",code:1) }
    catch let error as NexusCatalogStorageError { try require(error == expected,"wrong failure: \(error)") }
}
@main private struct CatalogProbe {
    static func main() async {
        do { try await run() }
        catch { print("FAIL catalog probe: \(error)"); exit(1) }
    }
    private static func run() async throws {
        try await basic()
        try await lostOpeningAndBinding()
        try await lostPrepareAndPublish()
        try await delayedImmutableCompletion()
        try await missingImmutableRetry()
        try await malformedReplyAndCloseLoss()
        print("PASS prior 6 Swift→C ABI→Rust SQLite catalog groups")
        try await closeRejectsMalformedOwnerWithoutClosingAnotherSession()
        try await closeAcceptsActualClosedAndFailedOwnerTombstones()
        try await currentCatalogRead()
        try await inspectExistingInstallation()
        try launchRoutingPreservesAccountChoices()
        try await installationBinding()
        try await installationAdmissionAndUnknowns()
        try await installationConcurrentIssuers()
        try await independentAppRouting()
        try installationDiscovery()
        print("PASS 16 catalog groups including independent app routing and installation discovery; injected Security only")
    }
    static func installationBinding() async throws {
        let f = try Fixture()
        defer { try? f.cleanup() }
        let items = try NexusDeviceKeychainItems(accessGroup: "fixture.installation", security: f.security)
        do {
            _ = try NexusAccountInstallation.existing(path: f.path, items: items)
            throw NSError(domain: "missing binding accepted", code: 1)
        } catch NexusAccountInstallationError.missingBinding {}
        try require(f.security.addCount == 0 && !FileManager.default.fileExists(atPath: f.path), "plain lookup is read-only")
        let first = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
        let reopened = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
        try require(first.instance == reopened.instance && first.instance.count == 32 && f.security.addCount == 1,
                    "repeated issuance changes no identity")
        try require(!FileManager.default.fileExists(atPath: f.path), "issuance creates no database")
        let objects = NexusImmutableAuthObjects(backing: NexusImmutableKeychainObjects(items: items))
        let database = try NexusAuthCatalogStorage(path: f.path, instance: first.instance, owner: [UInt8](repeating: 118, count: 16),
                                                   mode: .create, objects: objects)
        try await database.open()
        try await database.prepareCatalog(operationID: [UInt8](repeating: 91, count: 16))
        _ = try await database.executeCurrentEffect()
        try await database.close()
        let bytes = try Data(contentsOf: URL(fileURLWithPath: f.path))
        let existing = try NexusAccountInstallation.existing(path: f.path, items: items)
        let launch = try await NexusAccountCatalogRuntime.inspectExistingStore(path: existing.databasePath,
                                                   expectedInstance: existing.instance, objects: objects)
        try require(launch.nextStep == .inspectOtherAccountSources, "bound startup reads its catalog")
        try await fails(.rejected("auth_storage_unsafe_or_unavailable_path")) {
            _ = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
        }
        f.security.editBinding(kSecValueData, Data(repeating: 31, count: 32))
        let mismatched = try NexusAccountInstallation.existing(path: f.path, items: items)
        try await fails(.rejected("auth_storage_binding_mismatch")) {
            _ = try await NexusAccountCatalogRuntime.inspectExistingStore(path: f.path, expectedInstance: mismatched.instance, objects: objects)
        }
        try require(try Data(contentsOf: URL(fileURLWithPath: f.path)) == bytes && f.security.addCount == 2,
                    "mismatch must preserve the old database and both items")
    }

    static func installationAdmissionAndUnknowns() async throws {
        let f = try Fixture()
        defer { try? f.cleanup() }
        let items = try NexusDeviceKeychainItems(accessGroup: "fixture.installation", security: f.security)
        let target = try Fixture()
        defer { try? target.cleanup() }
        let alias = f.root.appendingPathComponent("Application Support")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target.root)
        do {
            _ = try NexusAccountInstallation.databasePath(applicationSupport: alias, createDirectory: true)
            throw NSError(domain: "linked application support accepted", code: 1)
        } catch let error as POSIXError where error.code == .ELOOP {}
        try require(try FileManager.default.contentsOfDirectory(atPath: target.root.path).isEmpty,
                    "linked support must not materialize a catalog outside the installation")
        try FileManager.default.removeItem(at: alias)
        let unknownFile = f.root.appendingPathComponent("prior-catalog.sqlite")
        try Data("retained".utf8).write(to: unknownFile)
        try await fails(.rejected("auth_storage_unsafe_or_unavailable_path")) {
            _ = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
        }
        let unknownDirectory = try FileManager.default.contentsOfDirectory(atPath: f.root.path)
        try require(try Data(contentsOf: unknownFile) == Data("retained".utf8) && f.security.addCount == 0 &&
                    unknownDirectory == [unknownFile.lastPathComponent], "unknown installation files are retained")
        try FileManager.default.removeItem(at: unknownFile)
        f.security.failNextRead(errSecInteractionNotAllowed)
        do {
            _ = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
            throw NSError(domain: "locked keychain accepted", code: 1)
        } catch NexusImmutableObjectError.unavailable(errSecInteractionNotAllowed) {}
        try require(f.security.addCount == 0, "unavailable keychain is not an empty binding")
        f.security.set(.commitThenError)
        do {
            _ = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
            throw NSError(domain: "lost reply accepted", code: 1)
        } catch NexusImmutableObjectError.writeOutcomeUnknown {}
        let known = try NexusAccountInstallation.existing(path: f.path, items: items)
        let fault = FaultTransport(drop: "server_auth_storage_close")
        try await fails(.transportOutcomeUnknown) {
            _ = try await NexusAccountInstallation.provisionNew(path: f.path, items: items, transport: fault)
        }
        let retry = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
        try require(known.instance == retry.instance && f.security.addCount == 1, "unknown Add and Close recover exact identity")
        f.security.editBinding(kSecValueData, Data(repeating: 0, count: 32))
        do {
            _ = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
            throw NSError(domain: "zero binding accepted", code: 1)
        } catch NexusAccountInstallationError.invalidBinding {}
        f.security.editBinding(kSecAttrAccessible, kSecAttrAccessibleWhenUnlocked)
        do {
            _ = try await NexusAccountInstallation.provisionNew(path: f.path, items: items)
            throw NSError(domain: "wrong protection accepted", code: 1)
        } catch NexusImmutableObjectError.objectMismatch {}
        try require(f.security.addCount == 1, "malformed bindings must never be replaced")
    }

    static func installationConcurrentIssuers() async throws {
        let f = try Fixture()
        defer { try? f.cleanup() }
        let items = try NexusDeviceKeychainItems(accessGroup: "fixture.installation", security: f.security)
        let path = f.path
        f.security.set(.otherWinner)
        let results = try await withThrowingTaskGroup(of: [UInt8]?.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    do { return try await NexusAccountInstallation.provisionNew(path: path, items: items).instance }
                    catch NexusCatalogStorageError.rejected("auth_storage_busy") { return nil }
                }
            }
            var successes: [[UInt8]] = []
            for try await result in group { if let result { successes.append(result) } }
            return successes
        }
        let first = try NexusAccountInstallation.existing(path: path, items: items)
        try require(first.instance == [UInt8](repeating: 27, count: 32) && !results.isEmpty &&
                    results.allSatisfy { $0 == first.instance } && f.security.addCount == 1, "concurrent winner must be read back")
        let separate = try Fixture()
        defer { try? separate.cleanup() }
        separate.security.set(.wrongReadback)
        let invalid = try NexusDeviceKeychainItems(accessGroup: "fixture.installation", security: separate.security)
        do {
            _ = try await NexusAccountInstallation.provisionNew(path: separate.path, items: invalid)
            throw NSError(domain: "wrong acknowledgement accepted", code: 1)
        } catch NexusAccountInstallationError.readbackMismatch {}
    }
    static func inspectExistingInstallation() async throws {
        let fixture = try Fixture()
        defer { try? fixture.cleanup() }
        let backing = try NexusImmutableKeychainObjects(accessGroup: "fixture.nexus", security: fixture.security)
        let objects = NexusImmutableAuthObjects(backing: backing)
        let instance = [UInt8](repeating: 71, count: 32)
        let transport = FaultTransport()
        func inspect(_ expected: [UInt8]) async throws -> NexusAccountCatalogLaunch {
            try await NexusAccountCatalogRuntime.inspectExistingStore(path: fixture.path, expectedInstance: expected,
                                                                       objects: objects, transport: transport)
        }
        try await fails(.rejected("auth_storage_unsafe_or_unavailable_path")) { _ = try await inspect(instance) }
        try require(!FileManager.default.fileExists(atPath: fixture.path), "startup must not create a missing DB")
        let writer = try NexusAuthCatalogStorage(path: fixture.path, instance: instance, owner: [UInt8](repeating: 117, count: 16),
                                                 mode: .create, objects: objects)
        try await writer.open()
        try await writer.prepareCatalog(operationID: [UInt8](repeating: 89, count: 16))
        _ = try await writer.executeCurrentEffect()
        try await fails(.rejected("auth_storage_busy")) { _ = try await inspect(instance) }
        try await writer.close()

        let original = try Data(contentsOf: URL(fileURLWithPath: fixture.path))
        try await fails(.rejected("auth_storage_binding_mismatch")) { _ = try await inspect([UInt8](repeating: 72, count: 32)) }
        let unavailable = try NexusImmutableKeychainObjects(accessGroup: "fixture.nexus", security: SyntheticSecurity())
        try await fails(.objectMissing) {
            _ = try await NexusAccountCatalogRuntime.inspectExistingStore(path: fixture.path, expectedInstance: instance,
                                                                           objects: NexusImmutableAuthObjects(backing: unavailable))
        }
        transport.lose("current_catalog_readback")
        try await fails(.transportOutcomeUnknown) { _ = try await inspect(instance) }
        transport.lose("server_auth_storage_close")
        try await fails(.transportOutcomeUnknown) { _ = try await inspect(instance) }
        let launch = try await inspect(instance)
        try require(launch.nextStep == .inspectOtherAccountSources && launch.accounts.isEmpty && launch.activeAccount == nil,
                    "verified empty Rust catalog preserves other possible accounts")
        try require(try Data(contentsOf: URL(fileURLWithPath: fixture.path)) == original && fixture.security.addCount == 1,
                    "failed and successful inspections preserve SQLite and immutable objects")
    }

    static func launchRoutingPreservesAccountChoices() throws {
        let first = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", second = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        for (active, reservation, expected): (String?, Bool, NexusAccountCatalogLaunch.NextStep) in [
            (nil, false, .chooseAccount), (second, false, .verifyActiveCredential),
            (second, true, .recoverPendingAdoption), (nil, true, .recoverPendingAdoption)
        ] {
            let payload: [String: Any] = ["revision": 7, "accounts": [first, second], "switch_generation": 3,
                                          "active_account": active as Any? ?? NSNull(), "has_reservation": reservation]
            let snapshot = try JSONDecoder().decode(NexusStoredAccounts.self, from: JSONSerialization.data(withJSONObject: payload))
            let launch = NexusAccountCatalogLaunch(snapshot)
            try require(launch.nextStep == expected && launch.accounts == [first, second] &&
                        launch.activeAccount == active && launch.catalogRevision == 7 && launch.switchGeneration == 3,
                        "selection and recovery preserve every stored account and its generation")
        }
    }
    static func independentAppRouting() async throws {
        let first = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", second = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        func entry(_ values: [String], active: String?, revision: Int = 4, pending: Bool = false,
                   installation: UInt8 = 71) throws -> NexusInstalledAccountCatalog {
            let data: [String: Any] = ["revision": revision, "switch_generation": 8, "accounts": values,
                                       "has_reservation": pending, "active_account": active as Any? ?? NSNull()]
            let stored = try JSONDecoder().decode(NexusStoredAccounts.self, from: JSONSerialization.data(withJSONObject: data))
            return NexusInstalledAccountCatalog(installation: Array(repeating: installation, count: 32),
                                               catalog: NexusAccountCatalogLaunch(stored))
        }
        let empty = try entry([], active: nil), ready = try entry([first, second], active: second)
        let switched = try entry([first, second], active: first, revision: 5)
        let other = try entry([first, second], active: second, installation: 87)
        let pending = try entry([first, second], active: second, pending: true)
        typealias Route = NexusAppAccountStartup
        try require(try await Route.inspect { nil } == .otherAccountSources, "existing ordinary startup")
        try require(try await Route.inspect { empty } == .otherAccountSources, "verified empty")
        try require(try await Route.inspect { ready } == .accounts(ready, selected: nil), "accounts available before auth")
        try require(try await Route.inspect(previous: ready, selecting: first, verify: { id, observed in
            try require(id == first && observed == ready, "selection lost binding")
        }) { ready } == .accounts(ready, selected: first),
                    "locally inspecting inactive account preserves active account")
        try require(try await Route.inspect(previous: ready, selecting: first, verify: { _, _ in
            throw NexusCatalogStorageError.objectMissing
        }) { ready } == .unavailable, "an unreadable credential cannot reveal account detail")
        try require(try await Route.inspect(previous: ready, selecting: second) { switched } == .accounts(switched, selected: nil),
                    "changed head clears selection")
        try require(try await Route.inspect(previous: ready, selecting: first) { other } == .accounts(other, selected: nil),
                    "selection cannot cross installations")
        try require(try await Route.inspect(previous: ready, selecting: "unknown") { ready } == .accounts(ready, selected: nil),
                    "unknown selection")
        try require(try await Route.inspect(previous: ready, selecting: second) { pending } == .recovery, "pending has priority")
        try require(try await Route.inspect(previous: ready, selecting: first) { nil } == .unavailable, "disappearance")
        try require(try await Route.inspect(previouslyObserved: true) { empty } == .unavailable, "explicit recovery")
        try require(try await Route.inspect { throw NexusAccountInstallationError.invalidBinding } == .unavailable, "unverified store")
        do {
            _ = try await Route.inspect { throw CancellationError() }
            throw NSError(domain: "cancelled startup resumed", code: 1)
        } catch is CancellationError {}
    }

    static func installationDiscovery() throws {
        let f = try Fixture()
        defer { try? f.cleanup() }
        let items = try NexusDeviceKeychainItems(accessGroup: "fixture.discovery", security: f.security)
        let support = f.root.appendingPathComponent("Application Support")
        try require(try NexusAccountInstallation.discover(applicationSupport: support, items: items) == nil, "fresh install")
        try require(!FileManager.default.fileExists(atPath: support.path), "normal launch created storage")
        try FileManager.default.createSymbolicLink(atPath: support.path, withDestinationPath: f.root.appendingPathComponent("missing").path)
        do {
            _ = try NexusAccountInstallation.discover(applicationSupport: support, items: items)
            throw NSError(domain: "dangling support link accepted", code: 1)
        } catch let error as POSIXError where error.code == .ELOOP {}
        try FileManager.default.removeItem(at: support)
        let path = try NexusAccountInstallation.databasePath(applicationSupport: support, createDirectory: true)
        do {
            _ = try NexusAccountInstallation.discover(applicationSupport: support, items: items)
            throw NSError(domain: "unbound catalog directory accepted", code: 1)
        } catch NexusAccountInstallationError.missingBinding {}
        f.security.failNextRead(errSecInteractionNotAllowed)
        do {
            _ = try NexusAccountInstallation.discover(applicationSupport: support, items: items)
            throw NSError(domain: "locked Keychain accepted", code: 1)
        } catch NexusImmutableObjectError.unavailable(errSecInteractionNotAllowed) {}
        try require(!FileManager.default.fileExists(atPath: path) && f.security.addCount == 0, "discovery performed a write")
    }

    static func currentCatalogRead() async throws {
        let fixture = try Fixture()
        let transport = FaultTransport()
        let owner = try fixture.client(owner: 115, transport: transport)
        try await owner.open()
        try await fails(.rejected("auth_storage_unavailable")) { _ = try await owner.readCurrentCatalog() }
        try await owner.prepareCatalog(operationID: Array(repeating: 88, count: 16))
        try await fails(.rejected("auth_storage_unavailable")) { _ = try await owner.readCurrentCatalog() }
        _ = try await owner.executeCurrentEffect()
        transport.lose("current_catalog_readback")
        try await fails(.transportOutcomeUnknown) { _ = try await owner.readCurrentCatalog() }
        let current = try await owner.readCurrentCatalog()
        try require(current.accounts.isEmpty && current.activeAccount == nil && !current.hasReservation && current.revision == 0 && current.switchGeneration == 0, "verified empty catalog")
        try await owner.close()
        let restarted = try fixture.client(owner: 116, mode: .existing)
        try await restarted.open()
        let view = try await restarted.currentCatalogWithHead()
        let absent = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        try await fails(.rejected("auth_storage_binding_mismatch")) {
            try await restarted.verifySelection(account: absent, head: view.head, revision: 0, switchGeneration: 0)
        }
        try await fails(.reconciliationRequired) {
            try await restarted.verifySelection(account: absent, head: "old head", revision: 0, switchGeneration: 0)
        }
        let next = view.snapshot
        try require(next == current && fixture.security.addCount == 1, "catalog read across reopen")
        try await restarted.close()
        try fixture.cleanup()
    }
    static func basic() async throws {
        let f = try Fixture(); let client = try f.client(owner:101)
        try await client.open(); try await client.prepareCatalog(operationID:Array(repeating:81,count:16))
        let receipt = try await client.executeCurrentEffect()
        try require(!receipt.accountReady && receipt.operationID == Array(repeating:81,count:16),"catalog is not login")
        let read = try await client.readReceipt(handle:receipt.handle)
        try require(read == receipt,"owned receipt")
        try await client.close()
        try await fails(.closed) { try await client.open() }
        let reopened = try f.client(owner:102,mode:.existing)
        try await reopened.open(); try require(try await reopened.reconcile(),"restart operation")
        let again = try await reopened.executeCurrentEffect()
        try require(again.sequence == receipt.sequence && again.operationID == receipt.operationID,"exact recovered operation")
        try require(f.security.addCount == 1,"restart read has no Add")
        try await reopened.close(); try f.cleanup()
    }
    static func lostOpeningAndBinding() async throws {
        let f = try Fixture(); let transport = FaultTransport(drop:"server_auth_storage_create")
        let client = try f.client(owner:103,transport:transport)
        try await fails(.transportOutcomeUnknown) { try await client.open() }
        try await client.open()
        let wrong = try f.client(owner:103,instance:72)
        for _ in 0..<2 { try await fails(.rejected("auth_storage_owner_binding_mismatch")) { try await wrong.open() } }
        let competitor = try f.client(owner:104,mode:.existing)
        try await fails(.rejected("auth_storage_busy")) { try await competitor.open() }
        try await client.close()
        let late = try f.client(owner:103)
        try await fails(.rejected("auth_storage_owner_closed")) { try await late.open() }
        try await fails(.closed) { try await late.open() }
        try f.cleanup()
    }
    static func lostPrepareAndPublish() async throws {
        let f = try Fixture(); let transport = FaultTransport()
        let client = try f.client(owner:105,transport:transport)
        try await client.open(); transport.lose("prepare_catalog")
        try await fails(.transportOutcomeUnknown) { try await client.prepareCatalog(operationID:Array(repeating:82,count:16)) }
        try await fails(.reconciliationRequired) { try await client.prepareCatalog(operationID:Array(repeating:83,count:16)) }
        try require(try await client.reconcile(),"retained prepare")
        transport.lose("object_readback")
        try await fails(.transportOutcomeUnknown) { _ = try await client.executeCurrentEffect() }
        try require(try await client.reconcile(),"retained commit")
        let result = try await client.executeCurrentEffect()
        try require(result.operationID == Array(repeating:82,count:16),"no replacement operation")
        try require(f.security.addCount == 1,"no replay Add after SQL committed")
        try await client.close(); try f.cleanup()
    }
    static func delayedImmutableCompletion() async throws {
        let f = try Fixture(); f.security.set(.delayed)
        let client = try f.client(owner:106)
        try await client.open(); try await client.prepareCatalog(operationID:Array(repeating:84,count:16))
        try await fails(.objectOutcomeUnknown) { _ = try await client.executeCurrentEffect() }
        try await client.requestRead()
        try await fails(.objectMissing) { _ = try await client.executeCurrentEffect() }
        f.security.completeDelayed()
        let result = try await client.executeCurrentEffect()
        try require(!result.accountReady && f.security.addCount == 1,"late exact object only")
        try await client.close(); try f.cleanup()
    }
    static func missingImmutableRetry() async throws {
        let f = try Fixture(); f.security.set(.delayed)
        let client = try f.client(owner:107)
        try await client.open(); try await client.prepareCatalog(operationID:Array(repeating:85,count:16))
        try await fails(.objectOutcomeUnknown) { _ = try await client.executeCurrentEffect() }
        try await client.requestRead(); try await client.retryImmutablePut(); f.security.set(.commitThenError)
        let result = try await client.executeCurrentEffect()
        try require(result.operationID == Array(repeating:85,count:16) && f.security.addCount == 2,"immutable retry exact bytes")
        f.security.completeDelayed()
        try await client.close()
        let next = try f.client(owner:108,mode:.existing)
        try await next.open(); try require(try await next.reconcile(),"recovery after late duplicate")
        let recovered = try await next.executeCurrentEffect(); try require(recovered.sequence == result.sequence,"same SQL head")
        try await next.close(); try f.cleanup()
    }
    static func closeRejectsMalformedOwnerWithoutClosingAnotherSession() async throws {
        let targetFixture = try Fixture(), victimFixture = try Fixture()
        let targetTransport = CloseGuardTransport(), victimTransport = CloseGuardTransport(loseOpen:false)
        let target = try targetFixture.client(owner:110,transport:targetTransport)
        let victim = try victimFixture.client(owner:111,transport:victimTransport)
        try await fails(.transportOutcomeUnknown) { try await target.open() }
        try await victim.open()
        let actualReply = try JSONSerialization.jsonObject(with:targetTransport.successfulOpenReply()) as! [String:Any]
        let victimReply = try JSONSerialization.jsonObject(with:victimTransport.successfulOpenReply()) as! [String:Any]
        let actualOwner = actualReply["result"] as! [String:Any]
        let victimID = (victimReply["result"] as! [String:Any])["session"]!
        let malformedOwners: [[String:Any]] = [
            ["capability":"account_ready","session":victimID],
            ["owner_state":"closed","session":victimID],
            ["owner_state":"failed","session":victimID,"failure_code":"auth_storage_busy"],
            ["owner_state":"unknown","session":victimID],
            ["owner_state":NSNull(),"session":victimID],
            ["failure_code":"auth_storage_busy","session":victimID],
            ["session":0],
            ["session":NSNull()],
            ["owner_state":"failed","session":NSNull(),"failure_code":NSNull()],
            ["owner_state":"failed","session":NSNull(),"failure_code":""],
            ["owner_state":"closed","session":NSNull(),"failure_code":"auth_storage_busy"],
            ["session":victimID,"publication":["kind":"historical_commit","account_ready":false]]
        ]
        for fields in malformedOwners {
            var owner = actualOwner
            for (key,value) in fields { owner[key] = value }
            let bytes = try JSONSerialization.data(withJSONObject:["version":1,"ok":true,"result":owner])
            targetTransport.replaceNextLookup(with:bytes)
            var failure: NexusCatalogStorageError?
            do { try await target.close() }
            catch let error as NexusCatalogStorageError { failure = error }
            try require(targetTransport.closeRequests.isEmpty,"malformed owner emitted an unintended Close")
            try require(failure == .invalidResponse,"malformed owner must be rejected")
        }
        // A genuine lookup after all malformed replies still closes only target.
        try await target.close()
        let targetID = (actualOwner["session"] as! NSNumber).uint64Value
        try require(targetTransport.closeRequests == [targetID],"normal lookup closes its exact session once")
        try await target.close()
        try require(targetTransport.closeRequests == [targetID],"local close remains idempotent")
        // The unrelated live session is usable, not merely present in test memory.
        try await victim.prepareCatalog(operationID:Array(repeating:87,count:16))
        let receipt = try await victim.executeCurrentEffect()
        try require(!receipt.accountReady && receipt.operationID == Array(repeating:87,count:16),"unrelated Rust session survived")
        try await victim.close()
        try targetFixture.cleanup(); try victimFixture.cleanup()
    }
    static func closeAcceptsActualClosedAndFailedOwnerTombstones() async throws {
        let f = try Fixture(), transport = CloseGuardTransport()
        let original = try f.client(owner:112,transport:transport)
        try await fails(.transportOutcomeUnknown) { try await original.open() }
        let sameOwner = try f.client(owner:112)
        try await sameOwner.open(); try await sameOwner.close()
        // Actual Rust closed tombstone carries no handle, so no Close is emitted.
        try await original.close()
        try require(transport.closeRequests.isEmpty,"closed tombstone must not emit Close")
        try await fails(.closed) { try await original.open() }
        let live = try f.client(owner:113,mode:.existing)
        try await live.open()
        let failedTransport = CloseGuardTransport(loseOpen:false)
        let busy = try f.client(owner:114,mode:.existing,transport:failedTransport)
        try await fails(.rejected("auth_storage_busy")) { try await busy.open() }
        // Actual Rust failed owner has no live authority either.
        try await busy.close()
        try require(failedTransport.closeRequests.isEmpty,"failed tombstone must not emit Close")
        try await live.close(); try f.cleanup()
    }
    static func malformedReplyAndCloseLoss() async throws {
        let f = try Fixture(); let transport = FaultTransport()
        let client = try f.client(owner:109,transport:transport)
        transport.corrupt()
        try await fails(.invalidResponse) { try await client.open() }
        try await client.open()
        try await client.prepareCatalog(operationID:Array(repeating:86,count:16))
        _ = try await client.executeCurrentEffect()
        transport.lose("server_auth_storage_close")
        try await fails(.transportOutcomeUnknown) { try await client.close() }
        try await client.close()
        try await fails(.closed) { try await client.open() }
        try f.cleanup()
    }
}
