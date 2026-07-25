import Foundation
import NexusE2EE
import Testing

@Suite("Nexus E2EE fail-closed integration")
struct NexusE2EETests {
    @Test("release gate requires client, core and server simultaneously")
    func availabilityRequiresEveryGate() throws {
        let version = try decodeVersion()
        #expect(E2EEProtocolPolicy.clientBuildReady == false)
        #expect(E2EEAvailability(
            clientBuildReady: false,
            coreVersion: version,
            serverEnabled: true
        ).isAvailable == false)
        #expect(E2EEAvailability(
            clientBuildReady: true,
            coreVersion: version,
            serverEnabled: false
        ).isAvailable == false)
        #expect(E2EEAvailability(
            clientBuildReady: true,
            coreVersion: version,
            serverEnabled: true
        ).isAvailable)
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
                ProbeOperation(),
                storageKey: Data(repeating: 7, count: 32)
            )
        }
    }

    @Test("receive gate preserves verify-to-cursor order before display")
    func receiveGateOrder() async throws {
        let log = EventLog()
        let displayed = try await E2EEGate.receiveBeforeDisplay(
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
}

private struct ProbeResult: Codable, Sendable { let value: String }

private struct ProbeOperation: E2EECoreOperation {
    typealias Response = ProbeResult
    let op = "probe"
}

private actor RawCoreStub: E2EECoreRawCalling {
    let response: Data
    init(response: Data) { self.response = response }
    func call(request: Data, storageKey: Data) -> Data { response }
}

private actor EventLog {
    private var events: [String] = []
    func add(_ value: String) { events.append(value) }
    func values() -> [String] { events }
}
