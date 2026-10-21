import Foundation
import NexusRustC

struct SmokeFailure: Error { let message: String }
func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw SmokeFailure(message: message) }
}

@main
struct BridgeSmoke {
    @MainActor
    static func result(_ data: Data) throws -> [String: Any] {
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = envelope["result"] as? [String: Any] else { throw SmokeFailure(message: "Invalid test envelope") }
        return result
    }

    @MainActor
    static func snapshot(_ bridge: NexusRustBridge) async throws -> [String: Any] {
        let value = try result(await bridge.execute(["op": "read"]))
        guard let snapshot = value["snapshot"] as? [String: Any] else { throw SmokeFailure(message: "Missing snapshot") }
        return snapshot
    }

    @MainActor
    static func expect(_ expected: NexusBridgeError, _ operation: () async throws -> Data) async throws {
        do { _ = try await operation(); throw SmokeFailure(message: "Expected failure \(expected)") }
        catch let error as NexusBridgeError { try require(error == expected, "Wrong error: \(error)") }
    }

    @MainActor
    static func main() async throws {
        guard (2...3).contains(CommandLine.arguments.count) else { throw SmokeFailure(message: "Pass a disposable synthetic directory") }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let database = directory.appendingPathComponent("swift.sqlite")
        if CommandLine.arguments.count == 3 {
            try require(CommandLine.arguments[2] == "--opaque-number", "Unknown fixture mode")
            try await opaqueNumberSmoke(database)
            return
        }
        let bridge = NexusRustBridge()
        _ = try await bridge.open(path: database.path, account: "qa", actor: "self")
        _ = try await bridge.execute(["op": "checkpoint"])
        let other = NexusRustBridge()
        try await expect(.operation("storage_busy", reloadRequired: false)) {
            try await other.open(path: database.path, account: "qa", actor: "self")
        }
        _ = try await bridge.execute(["op": "publish_text", "expected_revision": 0, "id": "post-one", "display_name": "Nexus QA", "text": "Привет, Nexus 🧭", "at_ms": 1000])
        _ = try await bridge.execute(["op": "set_reaction", "expected_revision": 1, "post": "post-one", "reaction": "heart"])
        let draft: [String: Any] = ["op": "save_text_draft", "expected_revision": 2, "expected_draft_revision": 0, "id": "post-two", "text": "Durable draft"]
        _ = try await bridge.execute(draft)
        try await expect(.operation("conflict", reloadRequired: false)) { try await bridge.execute(draft) }
        _ = try await bridge.execute(["op": "publish_draft", "expected_revision": 3, "expected_draft_revision": 1, "display_name": "Nexus QA", "at_ms": 2000])
        try await expect(.operation("stale_draft", reloadRequired: false)) {
            try await bridge.execute(["op": "save_text_draft", "expected_revision": 4, "expected_draft_revision": 1, "id": "post-two", "text": "Late autosave"])
        }
        let before = try JSONSerialization.data(withJSONObject: await snapshot(bridge), options: [.sortedKeys])
        try await bridge.close()
        _ = try await bridge.open(path: database.path, account: "qa", actor: "self")
        let reopened = try JSONSerialization.data(withJSONObject: await snapshot(bridge), options: [.sortedKeys])
        try require(before == reopened, "Reopening changed persisted snapshot")
        print("PASS Swift→C→Rust publish/reaction/draft, CAS, stale autosave, reopen, single owner")

        let cancelled = Task { @MainActor in
            try await bridge.execute(["op": "publish_text", "expected_revision": 4, "id": "cancelled", "display_name": "QA", "text": "Must not commit", "at_ms": 3000])
        }
        cancelled.cancel() // Same MainActor turn: work has not been scheduled yet.
        do { _ = try await cancelled.value; throw SmokeFailure(message: "Cancelled write ran") }
        catch is CancellationError { }
        let afterCancel = try JSONSerialization.data(withJSONObject: await snapshot(bridge), options: [.sortedKeys])
        try require(before == afterCancel, "Cancelled operation changed data")
        let cancelledOpenPath = directory.appendingPathComponent("cancelled-open.sqlite")
        let cancelledAdapter = NexusRustBridge()
        let cancelledOpen = Task { @MainActor in
            try await cancelledAdapter.open(path: cancelledOpenPath.path, account: "qa", actor: "self")
        }
        cancelledOpen.cancel()
        do { _ = try await cancelledOpen.value; throw SmokeFailure(message: "Cancelled open ran") }
        catch is CancellationError { }
        try require(!FileManager.default.fileExists(atPath: cancelledOpenPath.path), "Cancelled open created database")
        print("PASS cancellation before execution makes no write or database")

        let saved = directory.appendingPathComponent("saved.sqlite")
        try FileManager.default.moveItem(at: database, to: saved)
        try Data("foreign".utf8).write(to: database)
        do {
            _ = try await bridge.execute(["op": "publish_text", "expected_revision": 4, "id": "failed", "display_name": "QA", "text": "Must not publish", "at_ms": 3000])
            throw SmokeFailure(message: "Expected write identity failure")
        } catch let error as NexusBridgeError {
            guard case .operation(_, reloadRequired: true) = error else { throw error }
        }
        try await expect(.operation("reload_required", reloadRequired: true)) { try await bridge.execute(["op": "read"]) }
        try FileManager.default.removeItem(at: database)
        try FileManager.default.moveItem(at: saved, to: database)
        _ = try await bridge.execute(["op": "reload"])
        let afterFailure = try JSONSerialization.data(withJSONObject: await snapshot(bridge), options: [.sortedKeys])
        try require(before == afterFailure, "Failed storage write published state")
        print("PASS write failure fences state until explicit successful reload")

        try await bridge.close()
        _ = try await bridge.open(path: database.path, account: "second", actor: "second-self")
        let second = try await snapshot(bridge)
        try require((second["posts"] as? [String: Any])?.isEmpty == true, "Account isolation failed")
        try await bridge.close()
        _ = try await bridge.open(path: database.path, account: "qa", actor: "self")
        let original = try JSONSerialization.data(withJSONObject: await snapshot(bridge), options: [.sortedKeys])
        try require(before == original, "Account switch changed original")
        try await bridge.close()
        print("PASS account isolation and old session close")

        // A suspended target lets the serial worker queue work deterministically.
        // It is a test-only constructor, absent from the production adapter build.
        let target = DispatchQueue(label: "nexus.bridge.synthetic-gate")
        let gated = NexusRustBridge(testWorkerTarget: target)
        let gatedPath = directory.appendingPathComponent("generation.sqlite")
        _ = try await gated.open(path: gatedPath.path, account: "qa", actor: "self")
        target.suspend()
        var queued = false
        let pending = Task { @MainActor in
            queued = true
            return try await gated.execute(["op": "publish_text", "expected_revision": 0, "id": "old-account", "display_name": "QA", "text": "Must not commit", "at_ms": 1])
        }
        while !queued { await Task.yield() }
        var closing = false
        let close = Task { @MainActor in closing = true; try await gated.close() }
        while !closing { await Task.yield() }
        target.resume()
        do { _ = try await pending.value; throw SmokeFailure(message: "Stale generation succeeded") }
        catch let error as NexusBridgeError { try require(error == .sessionChanged, "Wrong generation error") }
        try await close.value
        _ = try await gated.open(path: gatedPath.path, account: "qa", actor: "self")
        let fresh = try await snapshot(gated)
        try require((fresh["posts"] as? [String: Any])?.isEmpty == true, "Stale generation committed")
        try await gated.close()
        print("PASS logout invalidates queued writes and former-session results")

        let reconciled = NexusRustBridge()
        let opened = try result(await reconciled.open(path: gatedPath.path, account: "qa", actor: "self"))
        guard let handle = opened["session"] as? NSNumber else { throw SmokeFailure(message: "Missing test handle") }
        let rawClose = try JSONSerialization.data(withJSONObject: ["version": 1, "command": ["op": "close", "session": handle.uint64Value]])
        try await Task.detached {
            let response = rawClose.withUnsafeBytes { nexus_bridge_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
            try require(response != 0, "Raw fixture close failed")
            _ = nexus_bridge_response_release(response) // Simulate lost close result.
        }.value
        try await reconciled.close()
        _ = try await reconciled.open(path: gatedPath.path, account: "qa", actor: "self")
        try await reconciled.close()
        print("PASS uncertain completed close can be reconciled and reopened")

        try await Task.detached { try abiSmoke() }.value
        print("PASS C ABI copied buffers, retryable buffer sizing, release and stale handles")
        print("SWIFT_BRIDGE_SMOKE_PASS (7 scenario groups; synthetic database only)")
    }

    @MainActor
    static func opaqueNumberSmoke(_ path: URL) async throws {
        let bridge = NexusRustBridge()
        _ = try await bridge.open(path: path.path, account: "qa", actor: "self")
        let before = try await bridge.execute(["op": "read"])
        let literal = "\"future_number\":" + String(repeating: "9", count: 400)
        try require(String(decoding: before, as: UTF8.self).contains(literal), "Opaque number did not cross Swift unchanged")
        _ = try await bridge.execute(["op": "set_reaction", "expected_revision": 4, "post": "post-one", "reaction": NSNull()])
        try await bridge.close()
        _ = try await bridge.open(path: path.path, account: "qa", actor: "self")
        let after = try await bridge.execute(["op": "read"])
        try require(String(decoding: after, as: UTF8.self).contains(literal), "Opaque number changed after Swift mutation/reopen")
        try await bridge.close()
        print("PASS opaque 400-digit extension survives Swift read/mutation/reopen unchanged")
    }

    static func abiSmoke() throws {
        try require(nexus_bridge_call(nil, 1) == 0, "Null input was accepted")
        let request = Data("{bad}".utf8)
        let handle = request.withUnsafeBytes { nexus_bridge_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        try require(handle != 0, "Malformed command lacked an error response")
        let count = nexus_bridge_response_size(handle)
        try require(count > 1, "Invalid response size")
        var bytes = [UInt8](repeating: 0xa5, count: count)
        let tooSmall = bytes.withUnsafeMutableBufferPointer { nexus_bridge_response_copy(handle, $0.baseAddress, count - 1) }
        try require(tooSmall == 3 && bytes.allSatisfy { $0 == 0xa5 }, "Small buffer modified or accepted")
        try require(nexus_bridge_response_copy(handle, nil, count) == 1, "Null output accepted")
        let copied = bytes.withUnsafeMutableBufferPointer { nexus_bridge_response_copy(handle, $0.baseAddress, count) }
        try require(copied == 0, "Response copy failed")
        let first = bytes
        let copiedAgain = bytes.withUnsafeMutableBufferPointer { nexus_bridge_response_copy(handle, $0.baseAddress, count) }
        try require(copiedAgain == 0 && first == bytes, "Copy re-executed or consumed response")
        try require(nexus_bridge_response_release(handle) == 0, "Release failed")
        try require(nexus_bridge_response_release(handle) == 2, "Double release accepted")
        try require(nexus_bridge_response_size(handle) == 0, "Released handle survived")
    }
}
