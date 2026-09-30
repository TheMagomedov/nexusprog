import Foundation
import NexusCore
import NexusNetworking

public struct E2EEPublicCapabilities: Codable, Equatable, Sendable {
    public struct SecretChats: Codable, Equatable, Sendable {
        public let enabled: Bool
        public let mode: String
        public let scope: String
        public let serverPlaintextAccess: Bool
        public let moderation: String
    }

    public let secretChats: SecretChats
}

public protocol E2EEBackendAPI: Sendable {
    func capabilities() async throws -> E2EEPublicCapabilities
    func publishCurrentBundle(_ bundle: E2EEDeviceBundleUpload) async throws
        -> E2EEDeviceDirectoryEntry
    func currentDevice() async throws -> E2EEDeviceDirectoryEntry
    func resetCurrentDevice() async throws
    func devices(chatID: String) async throws -> [E2EEDeviceDirectoryEntry]
    func historicalDevice(chatID: String, deviceID: String) async throws
        -> E2EEDeviceDirectoryEntry
    func claimBundles(chatID: String) async throws -> [E2EEDeviceDirectoryEntry]
    func sendFanout(
        _ request: E2EEFanoutRequest,
        expectedDeviceIDs: Set<String>,
        localUserID: String,
        currentDeviceID: String
    ) async throws -> E2EEServerEnvelope
    func fetchEnvelopes(
        chatID: String,
        limit: Int,
        before: String?
    ) async throws -> [E2EEServerEnvelope]
    func fetchEnvelope(id: String) async throws -> E2EEServerEnvelope
}

public struct LiveE2EEBackendAPI: E2EEBackendAPI, Sendable {
    private let client: any NexusHTTPClient

    public init(client: any NexusHTTPClient) { self.client = client }

    public func capabilities() async throws -> E2EEPublicCapabilities {
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/public/capabilities",
            requiresAuthentication: false,
            timeout: .seconds(15)
        ))
        return try decode(E2EEPublicCapabilities.self, response: response)
    }

    public func publishCurrentBundle(
        _ bundle: E2EEDeviceBundleUpload
    ) async throws -> E2EEDeviceDirectoryEntry {
        try E2EEReleaseGate.requireActivationAuthorized()
        struct Response: Decodable { let device: E2EEDeviceDirectoryEntry }
        let response = try await sendJSON(
            method: .put,
            path: "/prekeys/devices/current/bundle",
            body: bundle
        )
        return try decode(Response.self, response: response).device
    }

    public func currentDevice() async throws -> E2EEDeviceDirectoryEntry {
        try E2EEReleaseGate.requireActivationAuthorized()
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/prekeys/devices/current"
        ))
        return try decode(E2EEDeviceDirectoryEntry.self, response: response)
    }

    public func resetCurrentDevice() async throws {
        try E2EEReleaseGate.requireActivationAuthorized()
        let response = try await client.send(APIRequest(
            method: .delete,
            path: "/prekeys/devices/current",
            allowsAuthenticationRetry: false,
            timeout: .seconds(20)
        ))
        try response.requireSuccess()
    }

    public func devices(chatID: String) async throws
        -> [E2EEDeviceDirectoryEntry]
    {
        try E2EEReleaseGate.requireActivationAuthorized()
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/prekeys/chats/\(try segment(chatID))/devices"
        ))
        return try decode([E2EEDeviceDirectoryEntry].self, response: response)
    }

    public func historicalDevice(chatID: String, deviceID: String) async throws
        -> E2EEDeviceDirectoryEntry
    {
        try E2EEReleaseGate.requireActivationAuthorized()
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/prekeys/chats/\(try segment(chatID))/devices/"
                + "\(try segment(deviceID))"
        ))
        return try decode(E2EEDeviceDirectoryEntry.self, response: response)
    }

    public func claimBundles(chatID: String) async throws
        -> [E2EEDeviceDirectoryEntry]
    {
        try E2EEReleaseGate.requireActivationAuthorized()
        let response = try await client.send(APIRequest(
            method: .post,
            path: "/prekeys/chats/\(try segment(chatID))/bundles/claim",
            allowsAuthenticationRetry: false,
            timeout: .seconds(30)
        ))
        return try decode([E2EEDeviceDirectoryEntry].self, response: response)
    }

    public func sendFanout(
        _ request: E2EEFanoutRequest,
        expectedDeviceIDs: Set<String>,
        localUserID: String,
        currentDeviceID: String
    ) async throws -> E2EEServerEnvelope {
        try E2EEReleaseGate.requireActivationAuthorized()
        try E2EEBackendAdapter.validateExactFanout(
            request,
            expectedDeviceIDs: expectedDeviceIDs
        )
        let response = try await sendJSON(
            method: .post,
            path: "/e2ee/messages",
            body: request
        )
        let envelope = try decode(
            E2EEServerEnvelope.self,
            response: response
        )
        try verifyOwnAcknowledgement(
            envelope,
            request: request,
            localUserID: localUserID,
            currentDeviceID: currentDeviceID
        )
        return envelope
    }

    public func fetchEnvelopes(
        chatID: String,
        limit: Int = 100,
        before: String? = nil
    ) async throws -> [E2EEServerEnvelope] {
        try E2EEReleaseGate.requireActivationAuthorized()
        let bounded = max(1, min(limit, 100))
        var query = [URLQueryItem(name: "chat_id", value: chatID),
                     URLQueryItem(name: "limit", value: String(bounded))]
        if let before, !before.isEmpty {
            query.append(URLQueryItem(name: "before", value: before))
        }
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/e2ee/messages",
            query: query
        ))
        return try decode([E2EEServerEnvelope].self, response: response)
    }

    public func fetchEnvelope(id: String) async throws -> E2EEServerEnvelope {
        try E2EEReleaseGate.requireActivationAuthorized()
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/e2ee/messages/\(try segment(id))"
        ))
        return try decode(E2EEServerEnvelope.self, response: response)
    }

    private func sendJSON<Body: Encodable & Sendable>(
        method: HTTPMethod,
        path: String,
        body: Body
    ) async throws -> HTTPResponse {
        let encoder = NexusJSON.encoder()
        let data: Data
        do { data = try encoder.encode(body) }
        catch { throw E2EEWireError.invalidEnvelope }
        guard data.count <= E2EECoreLimits.requestBytes else {
            throw E2EEWireError.fanoutTooLarge
        }
        return try await client.send(APIRequest(
            method: method,
            path: path,
            headers: ["Content-Type": "application/json"],
            body: data,
            allowsAuthenticationRetry: false,
            timeout: .seconds(30)
        ))
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type,
        response: HTTPResponse
    ) throws -> Value {
        try response.requireSuccess()
        do { return try NexusJSON.decoder().decode(type, from: response.body) }
        catch { throw NexusError.decoding }
    }

    private func verifyOwnAcknowledgement(
        _ response: E2EEServerEnvelope,
        request: E2EEFanoutRequest,
        localUserID: String,
        currentDeviceID: String
    ) throws {
        let own = request.envelopes.filter {
            $0.recipientDeviceID == currentDeviceID
        }
        guard own.count == 1, let expected = own.first,
              response.chatID == request.chatID,
              response.clientTempID == request.clientTempID,
              response.senderID == localUserID,
              response.senderDeviceID == currentDeviceID,
              response.recipientDeviceID == currentDeviceID,
              response.envelopeType == expected.envelopeType,
              try sameBase64(response.sealedPayload, expected.sealedPayload),
              try sameBase64(
                  response.contentCommitment,
                  expected.contentCommitment
              )
        else { throw E2EEWireError.invalidEnvelope }
        try E2EEBackendAdapter.verifyCiphertextHash(of: response)
    }

    private func sameBase64(_ lhs: String, _ rhs: String) throws -> Bool {
        let left = try E2EEBase64.decodedStandard(
            lhs,
            maximumBytes: E2EECoreLimits.requestBytes
        )
        let right = try E2EEBase64.decodedStandard(
            rhs,
            maximumBytes: E2EECoreLimits.requestBytes
        )
        guard left.count == right.count else { return false }
        return left.withUnsafeBytes { (leftBytes: UnsafeRawBufferPointer) in
            right.withUnsafeBytes { (rightBytes: UnsafeRawBufferPointer) in
                var difference: UInt8 = 0
                for index in 0..<left.count {
                    difference |= leftBytes[index] ^ rightBytes[index]
                }
                return difference == 0
            }
        }
    }

    private func segment(_ value: String) throws -> String {
        guard !value.isEmpty, value.utf8.count <= 160 else {
            throw E2EEWireError.invalidEnvelope
        }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        guard let result = value.addingPercentEncoding(
            withAllowedCharacters: allowed
        ) else { throw E2EEWireError.invalidEnvelope }
        return result
    }
}
