import Foundation
import NexusCore
import NexusNetworking

/// Production adapter for the authoritative `/api/calls` contract.
///
/// `LiveAPIClient` is rooted at `/api`, while `CallRESTContract` intentionally
/// describes absolute server paths beginning with `/api`. The adapter removes
/// exactly that one prefix before handing a request to the shared client.
public actor LiveCallRESTService: CallRESTServing {
    private let client: any NexusHTTPClient
    private let build: String

    public init(
        client: any NexusHTTPClient,
        build: String = ClientMetadata.current().build
    ) {
        self.client = client
        self.build = build
    }

    public func start(body: CallStartBody) async throws -> CallStartResponse {
        let response = try await send(
            CallRESTContract.start(build: build, body: body)
        )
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
            guard !decoded.iceServers.isEmpty else {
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
            return try response.decoded(
                as: CallSetupSnapshot.self,
                decoder: Self.callWireDecoder()
            )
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
