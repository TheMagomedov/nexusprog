import Foundation

@_silgen_name("nexus_auth_test_fault") private func setFault(_ value: UInt32)
@_silgen_name("nexus_auth_test_calls") private func callCount() -> UInt64
@_silgen_name("nexus_auth_test_mutations") private func mutationCount() -> UInt64
@_silgen_name("nexus_auth_test_releases") private func releaseCount() -> UInt64
@_silgen_name("nexus_auth_test_closes") private func closeCount() -> UInt64
@_silgen_name("nexus_auth_test_live") private func liveCount() -> UInt64

private enum Failure: Error { case invariant }
private func check(_ condition: @autoclosure () -> Bool) throws {
    if !condition() { throw Failure.invariant }
}

@main private struct AuthTransportFaultProbe {
    static func main() async {
        do {
            for fault: UInt32 in 1...6 {
                try await verify(fault, durable: false)
                try await verify(fault, durable: true)
            }
            let closes = closeCount()
            try await discardOpenedActor()
            for _ in 0..<5_000 where closeCount() == closes {
                try await Task.sleep(for: .milliseconds(1))
            }
            try check(closeCount() == closes + 1 && liveCount() == 0)
            print("PASS: synthetic ABI faults release every response; uncertainty blocks mutations; deinit closes handle")
        } catch {
            print("FAIL: auth transport fault invariant")
            Foundation.exit(1)
        }
    }

    static func verify(_ fault: UInt32, durable: Bool) async throws {
        let opening = try await (durable ? NexusServerAuth.openDurableFlow(flowID: Data(repeating: 1, count: 16), generation: 1,
                                                                          bootID: Data(repeating: 2, count: 16), nowMS: 0) :
                                           NexusServerAuth.openFlow(generation: 1))
        guard let bridge = opening.bridge else { throw Failure.invariant }
        let calls = callCount()
        do {
            _ = try await bridge.call(action: Data(repeating: 0x20, count: 2 * 1024 * 1024 + 1))
            throw Failure.invariant
        } catch NexusAuthBridgeError.payloadTooLarge { }
        try check(callCount() == calls)
        let mutations = mutationCount(), releases = releaseCount()
        setFault(fault)
        do {
            _ = try await bridge.call(action: Data("{\"action\":\"send_code\"}".utf8))
            throw Failure.invariant
        } catch NexusAuthBridgeError.transportOutcomeUnknown {
            try check(fault == 1 || fault == 2)
        } catch NexusAuthBridgeError.invalidResponse {
            try check(fault >= 3)
        }
        try check(mutationCount() == mutations + 1 && liveCount() == 0)
        try check(releaseCount() == releases + (fault == 1 ? 0 : 1))
        let state = try await bridge.call(action: Data("{\"action\":\"read\"}".utf8))
        try check(state.state?.stage == "idle")
        for action in durable ? ["send_code", "request_cancel", "pending_readback_committed", "retry_pending_write"] : ["send_code", "invalidate"] {
            do {
                _ = try await bridge.call(action: Data("{\"action\":\"\(action)\"}".utf8))
                throw Failure.invariant
            } catch NexusAuthBridgeError.reconciliationRequired { }
        }
        try check(mutationCount() == mutations + 1)
        try await bridge.close()
        try check(liveCount() == 0)
    }

    static func discardOpenedActor() async throws {
        let opening = try await NexusServerAuth.openFlow(generation: 2)
        guard let bridge = opening.bridge else { throw Failure.invariant }
        _ = try await bridge.call(action: Data("{\"action\":\"read\"}".utf8))
    }
}
