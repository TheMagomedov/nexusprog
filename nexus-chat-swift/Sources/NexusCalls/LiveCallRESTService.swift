import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

/// Production adapter for the authoritative `/api/calls` contract.
///
/// `LiveAPIClient` is rooted at `/api`, while `CallRESTContract` intentionally
/// describes absolute server paths beginning with `/api`. The adapter removes
/// exactly that one prefix before handing a request to the shared client.
public actor LiveCallRESTService: CallRESTServing {
    private enum AuthorizationScope: Sendable {
        case account(AccountID)
        case nativeDeliveryOnly
    }

    private let client: any NexusHTTPClient
    private let build: String
    private let authorizationScope: AuthorizationScope

    public init(
        client: any NexusHTTPClient,
        accountID: AccountID,
        build: String = ClientMetadata.current().build
    ) {
        self.client = client
        self.build = build
        authorizationScope = .account(accountID)
    }

    fileprivate init(
        nativeDeliveryClient client: any NexusHTTPClient,
        build: String
    ) {
        self.client = client
        self.build = build
        authorizationScope = .nativeDeliveryOnly
    }

    public func start(body: CallStartBody) async throws -> CallStartResponse {
        let request = try CallRESTContract.start(build: build, body: body)
        let response: HTTPResponse
        do {
            response = try await send(request)
        } catch let original as CallServerError where original == .transport {
            do {
                if let recovered = try await recoverStart(
                    clientOperationID: body.clientOperationID
                ) {
                    return try Self.validate(
                        recovered,
                        for: body,
                        requiresTypedReceipt: true
                    )
                }
            } catch {
                throw original
            }
            // A caller-scoped 404 proves no committed result was visible on
            // the primary lookup. Reuse the exact operation ID and payload;
            // the backend journal makes this retry converge if the first POST
            // committed immediately after the lookup.
            response = try await send(request)
        }
        guard response.isSuccess else { throw map(response.mappedError()) }
        do {
            let decoded = try response.decoded(
                as: CallStartResponse.self,
                decoder: Self.callWireDecoder()
            )
            return try Self.validate(
                decoded,
                for: body,
                requiresTypedReceipt: response.usesCurrentBackendContract
            )
        } catch {
            throw CallServerError.invalidResponse
        }
    }

    public func recoverStart(
        clientOperationID: CallOperationID
    ) async throws -> CallStartResponse? {
        let response = try await send(CallRESTContract.startOperation(
            build: build,
            clientOperationID: clientOperationID
        ))
        if response.statusCode == 404 { return nil }
        guard response.isSuccess else { throw map(response.mappedError()) }
        do {
            return try response.decoded(
                as: CallStartResponse.self,
                decoder: Self.callWireDecoder()
            )
        } catch {
            throw CallServerError.invalidResponse
        }
    }

    public func iceServers() async throws -> [RTCICEServerConfiguration] {
        let response = try await send(CallRESTContract.iceServers(build: build))
        guard response.isSuccess else { throw map(response.mappedError()) }
        do {
            let decoded = try response.decoded(
                as: CallICEServerResponse.self,
                decoder: Self.callWireDecoder()
            )
            guard Self.hasAuthenticatedTURN(decoded.iceServers) else {
                throw CallServerError.invalidResponse
            }
            return decoded.iceServers
        } catch let error as CallServerError {
            throw error
        } catch {
            throw CallServerError.invalidResponse
        }
    }

    public func delivered(callID: CallID, body: CallDeliveredBody) async throws {
        let request = try CallRESTContract.delivered(callID: callID, build: build)
        try await requireSuccess(request)
    }

    public func nativeDelivered(
        callID: CallID,
        body: CallNativeDeliveredBody
    ) async throws {
        let request = try CallRESTContract.nativeDelivered(
            callID: callID,
            build: build,
            deliverySecret: body.deliverySecret
        )
        try await requireSuccess(request)
    }

    public func answer(
        callID: CallID,
        body: CallAnswerBody
    ) async throws -> CallAnswerResponse {
        let request = try CallRESTContract.answer(
            callID: callID,
            build: build,
            body: body
        )
        let response = try await send(request)
        guard response.isSuccess else { throw map(response.mappedError()) }
        do {
            return try response.decoded(
                as: CallAnswerResponse.self,
                decoder: Self.callWireDecoder()
            )
        } catch let error as NexusError {
            throw map(error)
        } catch {
            throw CallServerError.invalidResponse
        }
    }

    public func sendICE(callID: CallID, body: CallICEBody) async throws {
        let request = try CallRESTContract.ice(
            callID: callID,
            build: build,
            candidate: body.candidate
        )
        try await requireSuccess(request)
    }

    public func hangup(callID: CallID) async throws {
        try await requireSuccess(CallRESTContract.hangup(callID: callID, build: build))
    }

    public func reject(callID: CallID) async throws {
        try await requireSuccess(CallRESTContract.reject(callID: callID, build: build))
    }

    public func nativeReject(
        callID: CallID,
        body: CallNativeRejectBody
    ) async throws {
        let request = try CallRESTContract.nativeReject(
            callID: callID,
            build: build,
            deliverySecret: body.deliverySecret
        )
        try await requireSuccess(request)
    }

    public func setup(callID: CallID) async throws -> CallSetupSnapshot {
        let response = try await send(
            CallRESTContract.setup(callID: callID, build: build)
        )
        guard response.isSuccess else { throw map(response.mappedError()) }
        do {
            let snapshot = try response.decoded(
                as: CallSetupSnapshot.self,
                decoder: Self.callWireDecoder()
            )
            guard snapshot.iceServers.isEmpty
                    || Self.hasAuthenticatedTURN(snapshot.iceServers)
            else { throw CallServerError.invalidResponse }
            return snapshot
        } catch let error as NexusError {
            throw map(error)
        } catch {
            throw CallServerError.invalidResponse
        }
    }

    private func requireSuccess(_ request: CallHTTPRequest) async throws {
        let response = try await send(request)
        guard response.isSuccess else { throw map(response.mappedError()) }
    }

    private func send(_ request: CallHTTPRequest) async throws -> HTTPResponse {
        let expectedAccountID: AccountID?
        switch (request.requiresAccessToken, authorizationScope) {
        case let (true, .account(accountID)):
            expectedAccountID = accountID
        case (true, .nativeDeliveryOnly):
            // The cold-launch delivery-secret boundary can never borrow the
            // currently selected account for an authenticated call operation.
            throw CallServerError.unauthenticated
        case (false, _):
            expectedAccountID = nil
        }

        do {
            return try await client.send(
                APIRequest(
                    method: request.method == .get ? .get : .post,
                    path: Self.clientPath(from: request.path),
                    headers: request.headers,
                    body: request.body,
                    requiresAuthentication: request.requiresAccessToken,
                    // A 401 is produced by authentication middleware before a
                    // call mutation is applied; retry once with the refreshed
                    // token so Answer/ICE cannot fail at token rollover.
                    allowsAuthenticationRetry: request.requiresAccessToken,
                    expectedAccountID: expectedAccountID,
                    timeout: .seconds(30)
                )
            )
        } catch let error as NexusError {
            throw map(error)
        } catch is CancellationError {
            throw CallServerError.transport
        } catch {
            throw CallServerError.transport
        }
    }

    private static func clientPath(from absoluteAPIPath: String) -> String {
        if absoluteAPIPath == "/api" { return "/" }
        if absoluteAPIPath.hasPrefix("/api/") {
            return String(absoluteAPIPath.dropFirst(4))
        }
        return absoluteAPIPath
    }

    /// Call response models define the backend's wire keys explicitly. Applying
    /// `convertFromSnakeCase` on top of those coding keys changes their lookup
    /// names a second time and silently drops optional SDP/ICE fields.
    private static func callWireDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .useDefaultKeys
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()

            if let timestamp = try? container.decode(Double.self) {
                return date(fromEpochValue: timestamp)
            }

            let value = try container.decode(String.self)
            if let timestamp = Double(value) {
                return date(fromEpochValue: timestamp)
            }

            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [
                .withInternetDateTime, .withFractionalSeconds,
            ]
            let standard = ISO8601DateFormatter()
            guard let date = fractional.date(from: value)
                ?? standard.date(from: value)
            else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unsupported call response date"
                )
            }
            return date
        }
        return decoder
    }

    private static func date(fromEpochValue value: Double) -> Date {
        let seconds = abs(value) >= 10_000_000_000 ? value / 1_000 : value
        return Date(timeIntervalSince1970: seconds)
    }

    private static func validate(
        _ response: CallStartResponse,
        for body: CallStartBody,
        requiresTypedReceipt: Bool
    ) throws -> CallStartResponse {
        guard response.peerID.map({ $0 == body.peerID }) ?? true,
              response.mediaType.map({ $0 == body.mediaType }) ?? true,
              response.revision.map({ $0 >= 1 }) ?? true,
              response.traceID.map({ value in
                  (1...256).contains(value.utf8.count)
                      && !value.unicodeScalars.contains(where: {
                          CharacterSet.controlCharacters.contains($0)
                      })
              }) ?? true,
              response.expiresAt.map({ expiresAt in
                  response.startedAt.map({ expiresAt >= $0 }) ?? true
              }) ?? true
        else { throw CallServerError.invalidResponse }
        if requiresTypedReceipt {
            guard response.peerID == body.peerID,
                  response.mediaType == body.mediaType,
                  response.startedAt != nil,
                  response.expiresAt != nil,
                  response.revision != nil,
                  response.idempotent != nil,
                  response.traceID != nil
            else { throw CallServerError.invalidResponse }
        }
        return response
    }

    /// A STUN-only response is useful for local development but cannot satisfy
    /// the production call readiness contract: symmetric NATs require a
    /// credentialed TURN relay. Do not create a peer connection until at least
    /// one bounded TURN/TURNS entry is present.
    private static func hasAuthenticatedTURN(
        _ servers: [RTCICEServerConfiguration]
    ) -> Bool {
        servers.contains { server in
            guard server.username?.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty == false, server.credential != nil else { return false }
            return server.urls.contains { rawURL in
                let clean = rawURL.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).lowercased()
                return clean.hasPrefix("turn:")
                    || clean.hasPrefix("turns:")
            }
        }
    }

    private func map(_ error: NexusError) -> CallServerError {
        switch error {
        case .unauthenticated: .unauthenticated
        case .forbidden: .forbidden
        case let .conflict(code): .conflict(code: code)
        case .rateLimited: .rateLimited
        case .decoding: .invalidResponse
        default: .transport
        }
    }
}

/// Process-wide CallKit/PushKit ownership survives account switches, while an
/// authenticated REST adapter must not. This router replaces that adapter with
/// a fresh immutable account binding for each authenticated session. A method
/// already holding the previous adapter still carries its old account into the
/// HTTP boundary and therefore fails closed after the credential changes.
actor AccountBoundCallRESTRouter: CallRESTServing {
    private let client: any NexusHTTPClient
    private let build: String
    private let nativeDeliveryService: LiveCallRESTService
    private var activeService: LiveCallRESTService?

    init(
        client: any NexusHTTPClient,
        build: String = ClientMetadata.current().build
    ) {
        self.client = client
        self.build = build
        nativeDeliveryService = LiveCallRESTService(
            nativeDeliveryClient: client,
            build: build
        )
    }

    func activate(accountID: AccountID) {
        activeService = LiveCallRESTService(
            client: client,
            accountID: accountID,
            build: build
        )
    }

    func deactivate() {
        activeService = nil
    }

    func start(body: CallStartBody) async throws -> CallStartResponse {
        try await requireActiveService().start(body: body)
    }

    func recoverStart(
        clientOperationID: CallOperationID
    ) async throws -> CallStartResponse? {
        try await requireActiveService().recoverStart(
            clientOperationID: clientOperationID
        )
    }

    func iceServers() async throws -> [RTCICEServerConfiguration] {
        try await requireActiveService().iceServers()
    }

    func delivered(
        callID: CallID,
        body: CallDeliveredBody
    ) async throws {
        try await requireActiveService().delivered(callID: callID, body: body)
    }

    func nativeDelivered(
        callID: CallID,
        body: CallNativeDeliveredBody
    ) async throws {
        try await nativeDeliveryService.nativeDelivered(
            callID: callID,
            body: body
        )
    }

    func answer(
        callID: CallID,
        body: CallAnswerBody
    ) async throws -> CallAnswerResponse {
        try await requireActiveService().answer(callID: callID, body: body)
    }

    func sendICE(callID: CallID, body: CallICEBody) async throws {
        try await requireActiveService().sendICE(callID: callID, body: body)
    }

    func hangup(callID: CallID) async throws {
        try await requireActiveService().hangup(callID: callID)
    }

    func reject(callID: CallID) async throws {
        try await requireActiveService().reject(callID: callID)
    }

    func nativeReject(
        callID: CallID,
        body: CallNativeRejectBody
    ) async throws {
        try await nativeDeliveryService.nativeReject(callID: callID, body: body)
    }

    func setup(callID: CallID) async throws -> CallSetupSnapshot {
        try await requireActiveService().setup(callID: callID)
    }

    private func requireActiveService() throws -> LiveCallRESTService {
        guard let activeService else {
            // No account binding means no authenticated transport attempt.
            throw CallServerError.unauthenticated
        }
        return activeService
    }
}
