import Foundation
import NexusCore
import NexusDomain
import NexusSecurity

public struct ClientMetadata: Equatable, Sendable {
    public let version: String
    public let build: String
    public let platform: String

    public init(version: String, build: String, platform: String = "ios") {
        self.version = version
        self.build = build
        self.platform = platform
    }

    public static func current(bundle: Bundle = .main) -> ClientMetadata {
        ClientMetadata(
            version: bundle.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String ?? "0",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion")
                as? String ?? "0"
        )
    }
}

public actor LiveAPIClient: NexusHTTPClient {
    /// API responses are JSON/control envelopes. Bulk media uses the dedicated
    /// bounded download pipeline and must never be buffered by this client.
    public static let defaultMaximumResponseBytes = 16 * 1_024 * 1_024

    private let environment: AppEnvironment
    private let session: URLSession
    private let vault: any CredentialVault
    private let metadata: ClientMetadata
    private let sessionInvalidationRelay: AuthSessionInvalidationRelay?
    private let mandatoryUpdateRelay: MandatoryUpdateRelay
    private let maximumResponseBytes: Int
    private var refreshOperation: RefreshOperation?
    private var locallyInvalidatedContexts: Set<RefreshContext> = []

    public init(
        environment: AppEnvironment,
        session: URLSession = NexusURLSessionFactory.liveSession(),
        vault: any CredentialVault,
        metadata: ClientMetadata = .current(),
        sessionInvalidationRelay: AuthSessionInvalidationRelay? = nil,
        mandatoryUpdateRelay: MandatoryUpdateRelay = .processWide,
        maximumResponseBytes: Int = LiveAPIClient.defaultMaximumResponseBytes
    ) {
        self.environment = environment
        self.session = session
        self.vault = vault
        self.metadata = metadata
        self.sessionInvalidationRelay = sessionInvalidationRelay
        self.mandatoryUpdateRelay = mandatoryUpdateRelay
        self.maximumResponseBytes = max(
            1,
            min(maximumResponseBytes, 64 * 1_024 * 1_024)
        )
    }

    public func send(_ request: APIRequest) async throws -> HTTPResponse {
        try Task.checkCancellation()
        try mandatoryUpdateRelay.requireCompatibleBuild()
        let credential: ActiveCredential?
        if request.requiresAuthentication {
            guard let current = try await vault.activeCredential() else {
                throw NexusError.unauthenticated
            }
            guard request.expectedAccountID == nil
                    || request.expectedAccountID == current.accountID
            else { throw NexusError.cancelled }
            credential = current
            let context = RefreshContext(
                accountID: current.accountID,
                refreshToken: current.tokenPair.refreshToken
            )
            if locallyInvalidatedContexts.contains(context) {
                throw NexusError.unauthenticated
            }
            // A newly authenticated refresh context supersedes an older local
            // fail-closed marker for the same account.
            locallyInvalidatedContexts = Set(
                locallyInvalidatedContexts.filter {
                    $0.accountID != context.accountID
                }
            )
        } else {
            credential = nil
        }
        let first = try await execute(
            request,
            authorizationToken: credential?.tokenPair.accessToken
        )
        guard first.statusCode == 401,
              request.requiresAuthentication,
              request.allowsAuthenticationRetry
        else {
            return first
        }
        guard let credential else { throw NexusError.unauthenticated }

        let refreshed: TokenPair
        do {
            refreshed = try await refreshCredentials(for: credential)
        } catch let error as NexusError {
            if error == .transport || error == .timeout {
                // A temporary network outage is not an implicit logout.
                throw error
            }
            if error == .unauthenticated || error == .forbidden {
                try await invalidateSessionIfCurrent(
                    context: RefreshContext(
                        accountID: credential.accountID,
                        refreshToken: credential.tokenPair.refreshToken
                    ),
                    reason: .refreshCredentialRejected
                )
            }
            return first
        } catch {
            return first
        }
        guard let latest = try await vault.activeCredential(),
              latest.accountID == credential.accountID,
              latest.tokenPair == refreshed
        else {
            // The account changed while refresh was in flight. Never replay a
            // request with credentials from the previous account.
            throw NexusError.cancelled
        }
        let retried = try await execute(
            request,
            authorizationToken: refreshed.accessToken
        )
        if retried.statusCode == 401 || retried.statusCode == 403 {
            try await invalidateSessionIfCurrent(
                context: RefreshContext(
                    accountID: credential.accountID,
                    refreshToken: refreshed.refreshToken
                ),
                reason: .refreshedRequestRejected
            )
        }
        return retried
    }

    private func invalidateSessionIfCurrent(
        context: RefreshContext,
        reason: AuthSessionInvalidationReason
    ) async throws {
        let invalidated: Bool
        do {
            invalidated = try await vault.invalidateActiveCredentialIfCurrent(
                accountID: context.accountID,
                expectedRefreshToken: context.refreshToken
            )
        } catch {
            // The vault contract only throws after proving that this exact
            // account/refresh context is current. Keep the client and UI
            // fail-closed even if durable Keychain deactivation failed.
            await emitSessionInvalidation(context: context, reason: reason)
            return
        }
        guard invalidated else {
            // A newer account or refresh context won the race. The old request
            // must not affect it or surface as a global authentication event.
            throw NexusError.cancelled
        }
        await emitSessionInvalidation(context: context, reason: reason)
    }

    private func emitSessionInvalidation(
        context: RefreshContext,
        reason: AuthSessionInvalidationReason
    ) async {
        guard locallyInvalidatedContexts.insert(context).inserted else {
            return
        }
        await sessionInvalidationRelay?.emit(
            AuthSessionInvalidation(
                accountID: context.accountID,
                reason: reason
            )
        )
    }

    private func execute(
        _ request: APIRequest,
        authorizationToken: String?
    ) async throws -> HTTPResponse {
        try mandatoryUpdateRelay.requireCompatibleBuild()
        let url = try makeURL(path: request.path, query: request.query)
        var value = URLRequest(url: url)
        value.httpMethod = request.method.rawValue
        value.httpBody = request.body
        value.timeoutInterval = request.timeout.timeInterval
        value.setValue(metadata.version, forHTTPHeaderField: "X-Nexus-App-Version")
        value.setValue(metadata.build, forHTTPHeaderField: "X-Nexus-App-Build")
        value.setValue(metadata.platform, forHTTPHeaderField: "X-Nexus-Platform")
        value.setValue(
            metadata.platform,
            forHTTPHeaderField: "X-Nexus-Client-Platform"
        )
        value.setValue("application/json", forHTTPHeaderField: "Accept")
        for (key, headerValue) in request.headers {
            value.setValue(headerValue, forHTTPHeaderField: key)
        }
        // Apply the validated identifier after arbitrary request headers so a
        // conflicting or malformed dictionary entry can never replace it.
        value.setValue(
            request.traceID.rawValue,
            forHTTPHeaderField: NexusTraceID.headerName
        )
        if request.requiresAuthentication {
            guard let authorizationToken, !authorizationToken.isEmpty else {
                throw NexusError.unauthenticated
            }
            value.setValue(
                "Bearer \(authorizationToken)",
                forHTTPHeaderField: "Authorization"
            )
        }

        do {
            let (data, response) = try await BoundedHTTPResponseLoader.load(
                request: value,
                session: session,
                maximumBytes: maximumResponseBytes
            )
            guard let http = response as? HTTPURLResponse else {
                throw NexusError.transport
            }
            let result = HTTPResponse(
                statusCode: http.statusCode,
                headers: Self.responseHeaders(from: http),
                body: data
            )
            if result.statusCode == 426 {
                await mandatoryUpdateRelay.latchHTTP426(result)
                refreshOperation?.task.cancel()
            }
            return result
        } catch is CancellationError {
            throw NexusError.cancelled
        } catch let BoundedHTTPResponseLoader.Error.responseTooLarge(
            statusCode,
            headers
        ) {
            if statusCode == 426 {
                await mandatoryUpdateRelay.latchHTTP426(
                    HTTPResponse(
                        statusCode: statusCode,
                        headers: headers,
                        body: Data()
                    )
                )
            }
            throw NexusError.decoding
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw NexusError.timeout
            case .cancelled: throw NexusError.cancelled
            default: throw NexusError.transport
            }
        }
    }

    private func refreshCredentials(
        for credential: ActiveCredential
    ) async throws -> TokenPair {
        try mandatoryUpdateRelay.requireCompatibleBuild()
        let context = RefreshContext(
            accountID: credential.accountID,
            refreshToken: credential.tokenPair.refreshToken
        )
        if let refreshOperation, refreshOperation.context == context {
            return try await refreshOperation.task.value
        }
        refreshOperation?.task.cancel()

        let environment = environment
        let session = session
        let metadata = metadata
        let vault = vault
        let mandatoryUpdateRelay = mandatoryUpdateRelay
        let maximumResponseBytes = min(maximumResponseBytes, 1 * 1_024 * 1_024)
        let operationID = UUID()
        let traceID = NexusTraceID.generate()
        let task = Task<TokenPair, Error> {
            try mandatoryUpdateRelay.requireCompatibleBuild()
            struct RefreshBody: Encodable, Sendable {
                let refreshToken: String
            }
            struct RefreshResponse: Decodable, Sendable {
                let accessToken: String
                let refreshToken: String
            }
            let body = try NexusJSON.encoder().encode(
                RefreshBody(refreshToken: context.refreshToken)
            )
            let url = try Self.makeURL(
                base: environment.restBaseURL,
                path: "/refresh-token",
                query: []
            )
            var request = URLRequest(url: url)
            request.httpMethod = HTTPMethod.post.rawValue
            request.httpBody = body
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(metadata.version, forHTTPHeaderField: "X-Nexus-App-Version")
            request.setValue(metadata.build, forHTTPHeaderField: "X-Nexus-App-Build")
            request.setValue(metadata.platform, forHTTPHeaderField: "X-Nexus-Platform")
            request.setValue(
                metadata.platform,
                forHTTPHeaderField: "X-Nexus-Client-Platform"
            )
            request.setValue(
                traceID.rawValue,
                forHTTPHeaderField: NexusTraceID.headerName
            )
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await BoundedHTTPResponseLoader.load(
                    request: request,
                    session: session,
                    maximumBytes: maximumResponseBytes
                )
            } catch is CancellationError {
                throw NexusError.cancelled
            } catch let BoundedHTTPResponseLoader.Error.responseTooLarge(
                statusCode,
                headers
            ) {
                if statusCode == 426 {
                    await mandatoryUpdateRelay.latchHTTP426(
                        HTTPResponse(
                            statusCode: statusCode,
                            headers: headers,
                            body: Data()
                        )
                    )
                }
                throw NexusError.decoding
            } catch let error as URLError {
                switch error.code {
                case .timedOut: throw NexusError.timeout
                case .cancelled: throw NexusError.cancelled
                default: throw NexusError.transport
                }
            }
            guard let http = response as? HTTPURLResponse else {
                throw NexusError.transport
            }
            let refreshResponse = HTTPResponse(
                statusCode: http.statusCode,
                headers: Self.responseHeaders(from: http),
                body: data
            )
            if refreshResponse.statusCode == 426 {
                await mandatoryUpdateRelay.latchHTTP426(refreshResponse)
            }
            guard http.statusCode == 200 else {
                throw refreshResponse.mappedError()
            }
            let payload: RefreshResponse
            do {
                payload = try NexusJSON.decoder().decode(
                    RefreshResponse.self,
                    from: data
                )
            } catch {
                throw NexusError.decoding
            }
            let pair = TokenPair(
                accessToken: payload.accessToken,
                refreshToken: payload.refreshToken
            )
            guard pair.isUsable else { throw NexusError.decoding }
            let replaced = try await vault.replaceTokenPairIfActive(
                pair,
                accountID: context.accountID,
                expectedRefreshToken: context.refreshToken
            )
            guard replaced else { throw NexusError.cancelled }
            return pair
        }
        refreshOperation = RefreshOperation(
            id: operationID,
            context: context,
            task: task
        )
        defer {
            if refreshOperation?.id == operationID {
                refreshOperation = nil
            }
        }
        return try await task.value
    }

    private func makeURL(path: String, query: [URLQueryItem]) throws -> URL {
        try Self.makeURL(
            base: environment.restBaseURL,
            path: path,
            query: query
        )
    }

    private static func makeURL(
        base: URL,
        path: String,
        query: [URLQueryItem]
    ) throws -> URL {
        guard var components = URLComponents(
            url: base,
            resolvingAgainstBaseURL: false
        ) else {
            throw NexusError.invalidInput(
                field: "path",
                message: "Некорректный адрес запроса"
            )
        }
        let encodedBasePath = components.percentEncodedPath
        let basePath = encodedBasePath.hasSuffix("/")
            ? String(encodedBasePath.dropLast()) : encodedBasePath
        let requestPath = path.hasPrefix("/") ? path : "/\(path)"
        components.percentEncodedPath = try validatedPercentEncodedPath(
            basePath + requestPath
        )
        components.queryItems = query.isEmpty ? nil : query
        guard let result = components.url else {
            throw NexusError.invalidInput(
                field: "path",
                message: "Некорректный адрес запроса"
            )
        }
        return result
    }

    private static func responseHeaders(
        from response: HTTPURLResponse
    ) -> [String: String] {
        response.allHeaderFields.reduce(into: [String: String]()) {
            partial, entry in
            guard let key = entry.key as? String else { return }
            partial[key] = String(describing: entry.value)
        }
    }

    /// Encodes raw UTF-8 path content while retaining only already-valid
    /// percent escapes. Slash remains a path separator; malformed percent
    /// sequences are rejected rather than silently changing resource IDs.
    private static func validatedPercentEncodedPath(
        _ path: String
    ) throws -> String {
        let input = Array(path.utf8)
        let hexadecimal = Array("0123456789ABCDEF".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(input.count)
        var index = 0

        while index < input.count {
            let byte = input[index]
            if byte == 0x25 {
                guard index + 2 < input.count,
                      isHexadecimal(input[index + 1]),
                      isHexadecimal(input[index + 2])
                else {
                    throw NexusError.invalidInput(
                        field: "path",
                        message: "Некорректное percent-кодирование пути"
                    )
                }
                output.append(contentsOf: input[index...(index + 2)])
                index += 3
                continue
            }
            if isAllowedPathByte(byte) {
                output.append(byte)
            } else {
                output.append(0x25)
                output.append(hexadecimal[Int(byte >> 4)])
                output.append(hexadecimal[Int(byte & 0x0F)])
            }
            index += 1
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func isHexadecimal(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte)
            || (0x41...0x46).contains(byte)
            || (0x61...0x66).contains(byte)
    }

    private static func isAllowedPathByte(_ byte: UInt8) -> Bool {
        if (0x30...0x39).contains(byte)
            || (0x41...0x5A).contains(byte)
            || (0x61...0x7A).contains(byte)
        {
            return true
        }
        // RFC 3986 pchar plus slash as the segment separator.
        switch byte {
        case 0x2D, 0x2E, 0x5F, 0x7E, // - . _ ~
             0x21, 0x24, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C,
             0x3B, 0x3D, 0x3A, 0x40, 0x2F:
            return true
        default:
            return false
        }
    }
}

private enum BoundedHTTPResponseLoader {
    enum Error: Swift.Error {
        case responseTooLarge(
            statusCode: Int,
            headers: [String: String]
        )
    }

    static func load(
        request: URLRequest,
        session: URLSession,
        maximumBytes: Int
    ) async throws -> (Data, URLResponse) {
        let delegate = RequestDelegate()
        let (bytes, response) = try await session.bytes(
            for: request,
            delegate: delegate
        )
        defer { bytes.task.cancel() }
        if response.expectedContentLength > Int64(maximumBytes) {
            throw oversizedError(response)
        }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(
                min(maximumBytes, Int(response.expectedContentLength))
            )
        }
        for try await byte in bytes {
            guard data.count < maximumBytes else {
                throw oversizedError(response)
            }
            data.append(byte)
        }
        return (data, response)
    }

    private static func oversizedError(_ response: URLResponse) -> Error {
        guard let http = response as? HTTPURLResponse else {
            return .responseTooLarge(statusCode: 0, headers: [:])
        }
        let headers = http.allHeaderFields.reduce(
            into: [String: String]()
        ) { partial, entry in
            guard let key = entry.key as? String else { return }
            partial[key] = String(describing: entry.value)
        }
        return .responseTooLarge(
            statusCode: http.statusCode,
            headers: headers
        )
    }

    private final class RequestDelegate:
        NSObject, URLSessionTaskDelegate, @unchecked Sendable
    {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            _ = session
            _ = task
            _ = response
            _ = request
            // API redirects are not part of the handoff contract. Refusing
            // them also guarantees bearer credentials never cross origins.
            completionHandler(nil)
        }
    }
}

private struct RefreshContext: Hashable, Sendable {
    let accountID: AccountID
    let refreshToken: String
}

private struct RefreshOperation: Sendable {
    let id: UUID
    let context: RefreshContext
    let task: Task<TokenPair, Error>
}

private extension Duration {
    var timeInterval: TimeInterval {
        let value = components
        return Double(value.seconds)
            + Double(value.attoseconds) / 1_000_000_000_000_000_000
    }
}
