import Foundation
@testable import NexusE2EE
import NexusNetworking
import Testing

@Suite("Nexus E2EE fail-closed integration")
struct NexusE2EETests {
    @Test("release qualification is source-owned and cannot be caller-enabled")
    func releaseQualificationIsFailClosed() throws {
        let version = try decodeVersion()
        let expectedBlockers = E2EEReleaseBlocker.allCases
        #expect(E2EEProtocolPolicy.clientBuildReady == false)
        #expect(E2EEProtocolPolicy.releaseQualification.blockers == expectedBlockers)
        #expect(!E2EEProtocolPolicy.releaseQualification.isApproved)
        #expect(!E2EEProtocolPolicy.activationAuthorized)
        #expect(!E2EEProtocolPolicy.marketingClaimAuthorized)

        let availability = E2EEAvailability(
            coreVersion: version,
            serverEnabled: true
        )
        #expect(availability.clientBuildReady == false)
        #expect(availability.releaseQualification.blockers == expectedBlockers)
        #expect(!availability.isAvailable)
        #expect(throws: blockedError()) {
            try availability.requireAvailable()
        }
    }

    @Test("public send and receive gates reject before invoking any closure")
    func publicMessageGatesHaveNoSideEffects() async {
        let sendLog = EventLog()
        await #expect(throws: blockedError()) {
            let _: String = try await E2EEGate.sendBeforeDisplay(
                prepareAndPersistRatchets: {
                    await sendLog.add("ratchet")
                    return "ciphertext"
                },
                persistCiphertextOutbox: { _ in
                    await sendLog.add("outbox")
                },
                transportCiphertextOnly: { _ in
                    await sendLog.add("network")
                    return "ack"
                },
                verifyServerAcknowledgement: { _ in
                    await sendLog.add("verify")
                },
                displayPlaintext: { value in
                    value
                }
            )
        }
        #expect(await sendLog.values().isEmpty)

        let receiveLog = EventLog()
        await #expect(throws: blockedError()) {
            let _: String = try await E2EEGate.receiveBeforeDisplay(
                readCommittedCache: {
                    await receiveLog.add("cache")
                    return nil
                },
                verifySignedDeviceKey: {
                    await receiveLog.add("signature")
                },
                pinIdentity: { await receiveLog.add("identity") },
                verifyOwnershipAndCiphertextHash: {
                    await receiveLog.add("ownership")
                },
                decryptAndBuildVerified: {
                    await receiveLog.add("decrypt")
                    return "verified"
                },
                stageEncryptedCache: { _ in
                    await receiveLog.add("stage")
                },
                persistAdvancedRatchet: {
                    await receiveLog.add("ratchet")
                },
                commitProcessedCursor: {
                    await receiveLog.add("cursor")
                },
                display: { $0 }
            )
        }
        #expect(await receiveLog.values().isEmpty)
    }

    @Test("core unpadded commitment becomes canonical padded wire Base64")
    func commitmentNormalization() throws {
        let bytes = Data(0..<32)
        let core = E2EEBase64.coreUnpadded(bytes)
        let wire = try E2EEBase64.canonicalCommitment(fromCore: core)
        #expect(wire == bytes.base64EncodedString())
        #expect(try E2EEBase64.coreCommitment(fromWire: wire) == core)
        #expect(throws: E2EEWireError.invalidCommitment) {
            try E2EEBase64.coreCommitment(fromWire: core)
        }
    }

    @Test("numeric backend key IDs round-trip through the core adapter")
    func keyIDRoundTrip() throws {
        for value in [1, 2, 42, 65_535, Int(Int32.max)] {
            let core = try E2EEBackendAdapter.coreKeyID(fromWire: value)
            #expect(try E2EEBackendAdapter.wireKeyID(fromCore: core) == value)
        }
    }

    @Test("wire ciphertext hash is lowercase SHA-256 hex of decoded bytes")
    func ciphertextHashIsIndependentFromCoreHashSpelling() throws {
        let ciphertext = Data("ciphertext".utf8)
        let correct = E2EEBase64.lowercaseSHA256Hex(of: ciphertext)
        let envelope = try decodeServerEnvelope(
            payload: ciphertext.base64EncodedString(),
            hash: correct
        )
        try E2EEBackendAdapter.verifyCiphertextHash(of: envelope)

        let invalid = try decodeServerEnvelope(
            payload: ciphertext.base64EncodedString(),
            hash: correct.uppercased()
        )
        #expect(throws: E2EEWireError.ciphertextHashMismatch) {
            try E2EEBackendAdapter.verifyCiphertextHash(of: invalid)
        }
    }

    @Test("raw core failures map to typed errors without exposing response text")
    func coreFailureMapping() async throws {
        let raw = RawCoreStub(
            response: Data(#"{"ok":false,"error":{"code":"commitment_mismatch"}}"#.utf8)
        )
        let client = E2EECoreClient(core: raw)
        await #expect(throws: E2EECoreError.commitmentMismatch) {
            try await client.execute(
                E2EEVersionOperation(),
                storageKey: Data(repeating: 7, count: 32)
            )
        }
        #expect(await raw.callCount() == 1)
    }

    @Test("read-only core version health remains available while blocked")
    func versionHealthRemainsAvailable() async throws {
        let raw = RawCoreStub(response: Data(
            #"{"ok":true,"result":{"api_version":2,"algorithm":"vodozemac_olm_v1","vodozemac":"0.9"}}"#.utf8
        ))
        let client = E2EECoreClient(core: raw)
        let version = try await client.execute(
            E2EEVersionOperation(),
            storageKey: Data(repeating: 7, count: 32)
        )
        #expect(version.apiVersion == E2EEProtocolPolicy.apiVersion)
        #expect(version.algorithm == E2EEProtocolPolicy.algorithm)
        #expect(await raw.callCount() == 1)
    }

    @Test("operational core calls fail before raw ABI dispatch")
    func operationalCoreCallIsBlockedBeforeDispatch() async throws {
        let raw = RawCoreStub(
            response: Data(#"{"ok":true,"result":{"value":"ok"}}"#.utf8)
        )
        let client = E2EECoreClient(core: raw)
        await #expect(throws: blockedError()) {
            try await client.execute(
                ProbeOperation(),
                storageKey: Data(repeating: 7, count: 32)
            )
        }
        #expect(await raw.callCount() == 0)

        let result = try await client.executeAfterReleaseAuthorization(
            ProbeOperation(),
            storageKey: Data(repeating: 7, count: 32)
        )
        #expect(result.value == "ok")
        #expect(await raw.callCount() == 1)
    }

    @Test("direct native ABI rejects non-health requests while release-blocked")
    func nativeRawCallCannotBypassReleaseGate() async {
        let native = NativeE2EECore()
        await #expect(throws: blockedError()) {
            try await native.call(
                request: Data(#"{"op":"create_account"}"#.utf8),
                storageKey: Data(repeating: 7, count: 32)
            )
        }
    }

    @Test("receive gate preserves verify-to-cursor order before display")
    func receiveGateOrder() async throws {
        let log = EventLog()
        let displayed = try await E2EEGate.receiveAfterReleaseAuthorization(
            readCommittedCache: { nil as String? },
            verifySignedDeviceKey: { await log.add("signature") },
            pinIdentity: { await log.add("tofu") },
            verifyOwnershipAndCiphertextHash: { await log.add("ownership-hash") },
            decryptAndBuildVerified: {
                await log.add("decrypt")
                return "verified"
            },
            stageEncryptedCache: { _ in await log.add("cache") },
            persistAdvancedRatchet: { await log.add("ratchet") },
            commitProcessedCursor: { await log.add("cursor") },
            display: { $0 }
        )
        #expect(displayed == "verified")
        #expect(await log.values() == [
            "signature", "tofu", "ownership-hash", "decrypt", "cache",
            "ratchet", "cursor",
        ])
    }

    @Test("backend operations are denied before network; capability is diagnostic")
    func backendGatePrecedesNetwork() async throws {
        let capabilityJSON = Data(
            #"{"secret_chats":{"enabled":false,"mode":"disabled","scope":"none","server_plaintext_access":false,"moderation":"unverified"}}"#.utf8
        )
        let network = HTTPRecorder(response: HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: capabilityJSON
        ))
        let api = LiveE2EEBackendAPI(client: network)
        let bundle = E2EEDeviceBundleUpload(
            protocol: "nexus-e2ee-v1",
            registrationID: 1,
            curve25519IdentityKey: "curve",
            ed25519IdentityKey: "ed",
            signedPrekeyID: 1,
            signedPrekey: "prekey",
            signedPrekeySignature: "signature",
            oneTimePrekeys: []
        )
        let fanout = E2EEFanoutRequest(
            chatID: "chat-a",
            clientTempID: "client-a",
            envelopes: [],
            ttlSeconds: nil
        )

        await #expect(throws: blockedError()) {
            try await api.publishCurrentBundle(bundle)
        }
        await #expect(throws: blockedError()) {
            try await api.currentDevice()
        }
        await #expect(throws: blockedError()) {
            try await api.resetCurrentDevice()
        }
        await #expect(throws: blockedError()) {
            try await api.devices(chatID: "chat-a")
        }
        await #expect(throws: blockedError()) {
            try await api.historicalDevice(
                chatID: "chat-a",
                deviceID: "device-a"
            )
        }
        await #expect(throws: blockedError()) {
            try await api.claimBundles(chatID: "chat-a")
        }
        await #expect(throws: blockedError()) {
            try await api.sendFanout(
                fanout,
                expectedDeviceIDs: [],
                localUserID: "user-a",
                currentDeviceID: "device-a"
            )
        }
        await #expect(throws: blockedError()) {
            try await api.fetchEnvelopes(
                chatID: "chat-a",
                limit: 100,
                before: nil
            )
        }
        await #expect(throws: blockedError()) {
            try await api.fetchEnvelope(id: "envelope-a")
        }
        #expect(await network.requestCount() == 0)

        let capabilities = try await api.capabilities()
        #expect(capabilities.secretChats.enabled == false)
        #expect(await network.requestCount() == 1)
        #expect(await network.requestPaths() == ["/public/capabilities"])
    }

    @Test("state access is denied before vault work; crypto-erasure remains available")
    func stateGatePreservesCleanup() async throws {
        let systemVault = KeychainE2EEStorageKeyVault(
            service: "com.nexus.tests.e2ee.release-gate"
        )
        await #expect(throws: blockedError()) {
            try await systemVault.existingKey(userID: "user-a")
        }
        await #expect(throws: blockedError()) {
            try await systemVault.loadOrCreateKey(userID: "user-a")
        }

        let vault = KeyVaultRecorder()
        let unusedRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(
                "nexus-e2ee-release-gate-uncreated-\(UUID().uuidString)",
                isDirectory: true
            )
        let store = E2EELocalStateStore(root: unusedRoot, keyVault: vault)

        await #expect(throws: blockedError()) {
            try await store.storageKey(userID: "user-a")
        }
        await #expect(throws: blockedError()) {
            try await store.writeOpaqueRecord(
                Data("opaque".utf8),
                userID: "user-a",
                name: "record"
            )
        }
        await #expect(throws: blockedError()) {
            try await store.opaqueRecord(userID: "user-a", name: "record")
        }
        #expect(await vault.accessCount() == 0)

        try await store.wipeLocalUser(userID: "user-a")
        try await store.wipeAllLocalUsers()
        #expect(await vault.deleteCounts() == [1, 1])
    }

    @Test("rollback marker accepts only committed or pending next generation")
    func rollbackGuard() throws {
        let first = try E2EEStateRecord(generation: 1, pickle: "state-1")
        let pending = try E2EERollbackGuard.beginWrite(current: nil, next: first)
        let recovered = try E2EERollbackGuard.reconcile(
            record: first,
            marker: pending
        )
        #expect(recovered.finalizePending)
        #expect(recovered.marker?.currentGeneration == 1)

        let stale = try E2EEStateRecord(generation: 1, pickle: "different")
        #expect(throws: E2EERollbackError.staleStateRejected) {
            try E2EERollbackGuard.reconcile(
                record: stale,
                marker: E2EERollbackGuard.commit(first)
            )
        }
    }

    private func decodeVersion() throws -> E2EECoreVersion {
        try JSONDecoder().decode(
            E2EECoreVersion.self,
            from: Data(
                #"{"apiVersion":2,"algorithm":"vodozemac_olm_v1","vodozemac":"0.9"}"#.utf8
            )
        )
    }

    private func decodeServerEnvelope(
        payload: String,
        hash: String
    ) throws -> E2EEServerEnvelope {
        let value: [String: Any] = [
            "id": "1", "envelopeID": "envelope-1", "chatID": "chat-1",
            "clientTempID": "client-1", "senderID": "user-a",
            "senderDeviceID": "device-a", "recipientDeviceID": "device-b",
            "envelopeType": "message", "sealedPayload": payload,
            "ciphertextHash": hash,
            "contentCommitment": Data(repeating: 1, count: 32).base64EncodedString(),
        ]
        let data = try JSONSerialization.data(withJSONObject: value)
        return try JSONDecoder().decode(E2EEServerEnvelope.self, from: data)
    }

    private func blockedError() -> E2EEActivationError {
        .releaseQualificationBlocked(
            blockers: E2EEReleaseBlocker.allCases
        )
    }
}

private struct ProbeResult: Codable, Sendable { let value: String }

private struct ProbeOperation: E2EECoreOperation {
    typealias Response = ProbeResult
    let op = "probe"
}

private actor RawCoreStub: E2EECoreRawCalling {
    let response: Data
    private var calls = 0
    init(response: Data) { self.response = response }
    func call(request: Data, storageKey: Data) -> Data {
        calls += 1
        return response
    }
    func callCount() -> Int { calls }
}

private actor EventLog {
    private var events: [String] = []
    func add(_ value: String) { events.append(value) }
    func values() -> [String] { events }
}

private actor HTTPRecorder: NexusHTTPClient {
    private let response: HTTPResponse
    private var requests: [APIRequest] = []

    init(response: HTTPResponse) {
        self.response = response
    }

    func send(_ request: APIRequest) -> HTTPResponse {
        requests.append(request)
        return response
    }

    func requestCount() -> Int { requests.count }
    func requestPaths() -> [String] { requests.map(\.path) }
}

private actor KeyVaultRecorder: E2EEStorageKeyVault {
    private var accesses = 0
    private var keyDeletes = 0
    private var allDeletes = 0

    func existingKey(userID: String) -> Data? {
        accesses += 1
        return nil
    }

    func loadOrCreateKey(userID: String) -> Data {
        accesses += 1
        return Data(repeating: 1, count: E2EECoreLimits.storageKeyBytes)
    }

    func deleteKey(userID: String) {
        keyDeletes += 1
    }

    func deleteAllKeys() {
        allDeletes += 1
    }

    func accessCount() -> Int { accesses }
    func deleteCounts() -> [Int] { [keyDeletes, allDeletes] }
}
