import Foundation
import NexusCore
import NexusDomain

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

/// A transport-safe correlation identifier.
///
/// The backend accepts 8...128 ASCII characters from this deliberately small
/// alphabet. Keeping validation in one value type prevents a caller-provided
/// header from injecting control characters and makes the identifier stable
/// when an authenticated request is replayed after token refresh.
public struct NexusTraceID: RawRepresentable, Hashable, Sendable {
    public static let headerName = "X-Nexus-Trace-Id"

    public let rawValue: String

    public init?(rawValue: String) {
        let bytes = rawValue.utf8
        guard (8...128).contains(bytes.count),
              bytes.allSatisfy(Self.isAllowed)
        else { return nil }
        self.rawValue = rawValue
    }

    public init?(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public static func generate() -> NexusTraceID {
        // UUID's canonical representation is always 36 allowed ASCII bytes.
        guard let value = NexusTraceID(
            rawValue: UUID().uuidString.lowercased()
        ) else {
            preconditionFailure("UUID must be a valid Nexus trace identifier")
        }
        return value
    }

    /// A correlation-safe representation for logs, analytics and crash data.
    /// The complete server-controlled value is intentionally not returned.
    public var redactedValue: String {
        let count = rawValue.count
        let prefixCount = count >= 16 ? 8 : max(2, count / 2)
        let suffixCount = count >= 16 ? 4 : max(1, (count - prefixCount) / 2)
        return "\(rawValue.prefix(prefixCount))\u{2026}"
            + "\(rawValue.suffix(suffixCount))"
    }

    private static func isAllowed(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte)
            || (0x41...0x5A).contains(byte)
            || (0x61...0x7A).contains(byte)
            || byte == 0x2D // -
            || byte == 0x2E // .
            || byte == 0x3A // :
            || byte == 0x5F // _
    }
}

extension NexusTraceID: CustomStringConvertible,
    CustomDebugStringConvertible
{
    public var description: String { redactedValue }
    public var debugDescription: String { redactedValue }
}

/// A replayable request body backed by a regular local file.
///
/// Large uploads must not be materialized as one `Data` value. The declared
/// byte count is checked against the file immediately before every transport
/// attempt, including an authenticated replay after token refresh.
public struct APIRequestFileBody: Equatable, Sendable {
    public let fileURL: URL
    public let byteCount: Int64

    public init?(fileURL: URL, byteCount: Int64) {
        guard fileURL.isFileURL, byteCount > 0 else { return nil }
        self.fileURL = fileURL.standardizedFileURL
        self.byteCount = byteCount
    }
}

public struct APIRequest: Sendable {
    public let method: HTTPMethod
    public let path: String
    public let query: [URLQueryItem]
    public let headers: [String: String]
    public let body: Data?
    public let fileBody: APIRequestFileBody?
    public let requiresAuthentication: Bool
    public let allowsAuthenticationRetry: Bool
    /// Optional ownership gate for account-local background work. The client
    /// refuses to send with a different active credential, even if an account
    /// switch races request construction.
    public let expectedAccountID: AccountID?
    /// A durable account-owned completion may only use the response while
    /// the credential that authorized the request still belongs to this session.
    public let requiresCurrentCredentialOnResponse: Bool
    public let timeout: Duration
    /// Stable across the original transport attempt and its auth replay.
    public let traceID: NexusTraceID

    public init(
        method: HTTPMethod,
        path: String,
        query: [URLQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil,
        fileBody: APIRequestFileBody? = nil,
        requiresAuthentication: Bool = true,
        allowsAuthenticationRetry: Bool? = nil,
        expectedAccountID: AccountID? = nil,
        requiresCurrentCredentialOnResponse: Bool = false,
        timeout: Duration = .seconds(60),
        traceID: NexusTraceID? = nil
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
        self.fileBody = fileBody
        self.requiresAuthentication = requiresAuthentication
        // The production backend rejects an expired bearer token before route
        // handlers run, and the legacy client retried every authenticated verb
        // once after its single-flight refresh. Preserve that contract so an
        // expiring access token cannot break sends, calls, or settings. Highly
        // sensitive one-shot flows may still opt out explicitly.
        self.allowsAuthenticationRetry = allowsAuthenticationRetry
            ?? requiresAuthentication
        self.expectedAccountID = expectedAccountID
        self.requiresCurrentCredentialOnResponse = requiresCurrentCredentialOnResponse
        self.timeout = timeout
        let headerTraceValues = headers.compactMap { key, value in
            key.caseInsensitiveCompare(
                NexusTraceID.headerName
            ) == .orderedSame ? value : nil
        }
        let headerTraceID = headerTraceValues.count == 1
            ? NexusTraceID(rawValue: headerTraceValues[0]) : nil
        self.traceID = traceID ?? headerTraceID ?? .generate()
    }

    public static func json<Body: Encodable & Sendable>(
        method: HTTPMethod,
        path: String,
        body: Body,
        headers: [String: String] = [:],
        requiresAuthentication: Bool = true,
        allowsAuthenticationRetry: Bool = true,
        expectedAccountID: AccountID? = nil,
        timeout: Duration = .seconds(60),
        traceID: NexusTraceID? = nil,
        encoder: JSONEncoder = NexusJSON.encoder()
    ) throws -> APIRequest {
        var requestHeaders = headers
        requestHeaders["Content-Type"] = "application/json"
        return APIRequest(
            method: method,
            path: path,
            headers: requestHeaders,
            body: try encoder.encode(body),
            requiresAuthentication: requiresAuthentication,
            allowsAuthenticationRetry: allowsAuthenticationRetry,
            expectedAccountID: expectedAccountID,
            timeout: timeout,
            traceID: traceID
        )
    }
}

public struct ServerValidationIssue: Equatable, Sendable {
    public let code: String?
    public let location: [String]
    public let message: String

    public init(code: String?, location: [String], message: String) {
        self.code = code
        self.location = location
        self.message = message
    }
}

/// Normalized metadata from FastAPI's heterogeneous error envelope.
///
/// `detail` may be a string, an object, or FastAPI's validation-error array.
/// Validation inputs and arbitrary unknown fields are never retained, which
/// keeps this value suitable for application recovery logic.
public struct ServerErrorDetails: Equatable, Sendable {
    public let code: String?
    public let message: String?
    public let minimumBuild: String?
    public let status: String?
    /// Advisory server metadata only. Retry decisions remain anchored to the
    /// HTTP allowlist in `HTTPFailureDisposition`.
    public let retryable: Bool?
    public let bodyTraceID: NexusTraceID?
    public let validationIssues: [ServerValidationIssue]

    public var minBuild: String? { minimumBuild }

    public init(
        code: String?,
        message: String?,
        minimumBuild: String?,
        status: String?,
        retryable: Bool? = nil,
        bodyTraceID: NexusTraceID? = nil,
        validationIssues: [ServerValidationIssue] = []
    ) {
        self.code = code
        self.message = message
        self.minimumBuild = minimumBuild
        self.status = status
        self.retryable = retryable
        self.bodyTraceID = bodyTraceID
        self.validationIssues = validationIssues
    }
}

/// Recovery semantics derived from the HTTP status without guessing from
/// localized server text.
public enum HTTPFailureDisposition: Equatable, Sendable {
    case invalidRequest
    case unauthenticated
    case forbidden
    case notFound
    case requestTimeout
    case conflict
    case gone
    case payloadTooLarge
    case unprocessableContent
    case upgradeRequired(minimumBuild: String?)
    case rateLimited(retryAfter: Duration?)
    case serverFailure(statusCode: Int)
    case other(statusCode: Int)

    public var isRetryable: Bool {
        switch self {
        case .requestTimeout, .rateLimited, .serverFailure:
            true
        default:
            false
        }
    }
}

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public var isSuccess: Bool { (200..<300).contains(statusCode) }

    /// A validated response trace identifier. Its textual descriptions are
    /// redacted; use `diagnosticTraceID` directly for privacy-safe telemetry.
    public var traceID: NexusTraceID? {
        headerValue(named: NexusTraceID.headerName)
            .flatMap(NexusTraceID.init(rawValue:))
    }

    public var diagnosticTraceID: String? { traceID?.redactedValue }

    /// Bounded contract identity returned by handoff-0061 servers. Absence is
    /// observable for rollout diagnostics but does not reinterpret a valid
    /// HTTP response as a transport failure while the backend is still marked
    /// `implemented_not_deployed`.
    public var backendContractID: String? {
        headerValue(named: NexusBackendContract.headerName)
            .flatMap(NexusBackendContract.validatedIdentifier)
    }

    public var usesCurrentBackendContract: Bool {
        backendContractID == NexusBackendContract.identifier
    }

    public var serverErrorDetails: ServerErrorDetails? {
        ServerErrorDecoder.decode(body)
    }

    /// Short source-compatible alias for recovery call sites.
    public var errorDetails: ServerErrorDetails? { serverErrorDetails }

    public func decoded<Value: Decodable & Sendable>(
        as type: Value.Type,
        decoder: JSONDecoder = NexusJSON.decoder()
    ) throws -> Value {
        guard isSuccess else { throw mappedError() }
        do {
            return try decoder.decode(type, from: body)
        } catch {
            throw NexusError.decoding
        }
    }

    public func requireSuccess() throws {
        guard isSuccess else { throw mappedError() }
    }

    public func mappedError() -> NexusError {
        mappedError(referenceDate: Date())
    }

    public func mappedError(referenceDate: Date) -> NexusError {
        let payload = serverErrorDetails
        let code = payload?.code
        let message = payload?.message
        switch statusCode {
        case 400:
            return .server(status: statusCode, code: code, message: message)
        case 401: return .unauthenticated
        case 403: return .forbidden
        case 404: return .notFound
        // Preserve the public `server(status:code:message:)` shape so callers
        // can retain backend context; `failureDisposition` marks it retryable.
        case 408:
            return .server(status: statusCode, code: code, message: message)
        case 409: return .conflict(code: code)
        case 410, 413, 422, 426:
            return .server(status: statusCode, code: code, message: message)
        case 429:
            return .rateLimited(
                retryAfter: retryAfter(referenceDate: referenceDate)
            )
        case 500...599:
            return .server(status: statusCode, code: code, message: message)
        default:
            return .server(status: statusCode, code: code, message: message)
        }
    }

    public func failureDisposition(
        referenceDate: Date = Date()
    ) -> HTTPFailureDisposition? {
        guard !isSuccess else { return nil }
        return switch statusCode {
        case 400: .invalidRequest
        case 401: .unauthenticated
        case 403: .forbidden
        case 404: .notFound
        case 408: .requestTimeout
        case 409: .conflict
        case 410: .gone
        case 413: .payloadTooLarge
        case 422: .unprocessableContent
        case 426:
            .upgradeRequired(minimumBuild: serverErrorDetails?.minimumBuild)
        case 429:
            .rateLimited(retryAfter: retryAfter(referenceDate: referenceDate))
        case 500...599: .serverFailure(statusCode: statusCode)
        default: .other(statusCode: statusCode)
        }
    }

    public func retryAfter(referenceDate: Date = Date()) -> Duration? {
        guard let rawValue = headerValue(named: "Retry-After") else {
            return nil
        }
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty,
           value.utf8.allSatisfy({ (0x30...0x39).contains($0) }),
           let seconds = Int64(value)
        {
            return .seconds(seconds)
        }

        guard let date = Self.httpDate(from: value) else { return nil }
        let interval = date.timeIntervalSince(referenceDate)
        guard interval.isFinite else { return nil }
        if interval <= 0 { return .zero }
        let rounded = ceil(interval)
        guard rounded <= Double(Int64.max) else { return nil }
        return .seconds(Int64(rounded))
    }

    private func headerValue(named name: String) -> String? {
        let matches = headers.compactMap { key, value in
            key.caseInsensitiveCompare(name) == .orderedSame ? value : nil
        }
        // Ambiguous duplicates must not make retry or diagnostic behavior
        // depend on Dictionary iteration order.
        return matches.count == 1 ? matches[0] : nil
    }

    private static func httpDate(from value: String) -> Date? {
        // RFC 9110 retains all three historical HTTP-date forms for receiving.
        let formats = [
            "EEE',' dd MMM yyyy HH':'mm':'ss zzz",
            "EEEE',' dd-MMM-yy HH':'mm':'ss zzz",
            "EEE MMM d HH':'mm':'ss yyyy",
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            formatter.isLenient = false
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

public protocol NexusHTTPClient: Sendable {
    func send(_ request: APIRequest) async throws -> HTTPResponse
}

public enum NexusJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [
                .withInternetDateTime, .withFractionalSeconds,
            ]
            let standard = ISO8601DateFormatter()
            if let date = fractional.date(from: value)
                ?? standard.date(from: value)
            {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported ISO-8601 date"
            )
        }
        return decoder
    }
}

private enum ServerErrorDecoder {
    private static let maximumPayloadBytes = 256 * 1_024
    private static let maximumValidationIssues = 64

    static func decode(_ data: Data) -> ServerErrorDetails? {
        guard !data.isEmpty, data.count <= maximumPayloadBytes,
              let json = try? JSONSerialization.jsonObject(
                with: data,
                options: [.fragmentsAllowed]
              )
        else { return nil }

        if let message = sanitizedString(json, limit: 4_096) {
            return ServerErrorDetails(
                code: nil,
                message: message,
                minimumBuild: nil,
                status: nil,
                retryable: nil,
                bodyTraceID: nil
            )
        }
        guard let root = json as? [String: Any] else { return nil }

        let rootFields = fields(in: root)
        let errorFields = (root["error"] as? [String: Any])
            .map(fields(in:)) ?? Fields()
        var detailFields = Fields()
        var detailMessage: String?
        var detailCode: String?
        var issues: [ServerValidationIssue] = []
        if let detail = root["detail"] {
            if let object = detail as? [String: Any] {
                detailFields = fields(in: object)
            } else if let array = detail as? [Any] {
                issues = validationIssues(from: array)
            } else {
                detailMessage = sanitizedString(detail, limit: 4_096)
                detailCode = detailMessage.flatMap(catalogCode)
            }
        }

        // A number of FastAPI routes in handoff 0035 return the stable error
        // identifier directly as `{ "detail": "gif_selection_expired" }`.
        // Preserve it for recovery logic without treating arbitrary prose as
        // a machine code.
        let code = errorFields.code ?? detailFields.code
            ?? rootFields.code ?? detailCode
        let message = errorFields.message ?? detailFields.message
            ?? validationMessage(from: issues)
            ?? rootFields.message
            ?? detailMessage
        let minimumBuild = errorFields.minimumBuild
            ?? detailFields.minimumBuild
            ?? rootFields.minimumBuild
        let status = errorFields.status ?? detailFields.status
            ?? rootFields.status
        let retryable = errorFields.retryable ?? detailFields.retryable
            ?? rootFields.retryable
        let bodyTraceID = errorFields.traceID ?? detailFields.traceID
            ?? rootFields.traceID
        guard code != nil || message != nil || minimumBuild != nil
                || status != nil || retryable != nil || bodyTraceID != nil
                || !issues.isEmpty
        else { return nil }
        return ServerErrorDetails(
            code: code,
            message: message,
            minimumBuild: minimumBuild,
            status: status,
            retryable: retryable,
            bodyTraceID: bodyTraceID,
            validationIssues: issues
        )
    }

    private struct Fields {
        var code: String?
        var message: String?
        var minimumBuild: String?
        var status: String?
        var retryable: Bool?
        var traceID: NexusTraceID?
    }

    private static func fields(in object: [String: Any]) -> Fields {
        var result = Fields()
        result.code = sanitizedScalar(object["code"], limit: 256)
            ?? sanitizedScalar(object["error"], limit: 256)
        result.message = sanitizedString(object["message"], limit: 4_096)
        if result.message == nil,
           let nestedDetail = object["detail"],
           !(nestedDetail is [Any]), !(nestedDetail is [String: Any])
        {
            result.message = sanitizedString(nestedDetail, limit: 4_096)
        }
        result.minimumBuild = sanitizedScalar(
            object["min_build"] ?? object["minBuild"],
            limit: 128
        )
        result.status = sanitizedScalar(object["status"], limit: 128)
        result.retryable = object["retryable"] as? Bool
        result.traceID = sanitizedScalar(
            object["trace_id"] ?? object["traceId"],
            limit: 128
        ).flatMap(NexusTraceID.init(rawValue:))
        return result
    }

    private static func validationIssues(
        from values: [Any]
    ) -> [ServerValidationIssue] {
        values.prefix(maximumValidationIssues).compactMap { value in
            if let message = sanitizedString(value, limit: 1_024) {
                return ServerValidationIssue(
                    code: nil,
                    location: [],
                    message: message
                )
            }
            guard let object = value as? [String: Any] else { return nil }
            let code = sanitizedScalar(
                object["type"] ?? object["code"],
                limit: 256
            )
            let message = sanitizedString(
                object["msg"] ?? object["message"] ?? object["detail"],
                limit: 1_024
            ) ?? code
            guard let message else { return nil }
            let location = (object["loc"] as? [Any])?.compactMap {
                sanitizedScalar($0, limit: 128)
            } ?? []
            return ServerValidationIssue(
                code: code,
                location: location,
                message: message
            )
        }
    }

    private static func validationMessage(
        from issues: [ServerValidationIssue]
    ) -> String? {
        guard !issues.isEmpty else { return nil }
        let joined = issues.map { issue in
            let location = issue.location.joined(separator: ".")
            return location.isEmpty
                ? issue.message : "\(location): \(issue.message)"
        }.joined(separator: "; ")
        return sanitizedString(joined, limit: 4_096)
    }

    private static func sanitizedScalar(
        _ value: Any?,
        limit: Int
    ) -> String? {
        guard let value else { return nil }
        if let string = value as? String {
            return sanitizedString(string, limit: limit)
        }
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else {
                return nil
            }
            return sanitizedString(number.stringValue, limit: limit)
        }
        return nil
    }

    private static func catalogCode(_ value: String) -> String? {
        let bytes = value.utf8
        guard (3...256).contains(bytes.count),
              bytes.first.map({ (0x61...0x7A).contains($0) }) == true,
              bytes.contains(0x5F),
              bytes.allSatisfy({ byte in
                  (0x61...0x7A).contains(byte)
                      || (0x30...0x39).contains(byte)
                      || byte == 0x2D // -
                      || byte == 0x2E // .
                      || byte == 0x3A // :
                      || byte == 0x5F // _
              })
        else { return nil }
        return value
    }

    private static func sanitizedString(
        _ value: Any?,
        limit: Int
    ) -> String? {
        guard let value = value as? String else { return nil }
        var result = ""
        result.reserveCapacity(min(value.count, limit))
        var pendingSpace = false
        for scalar in value.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar)
            {
                pendingSpace = !result.isEmpty
                continue
            }
            if pendingSpace, result.count < limit {
                result.append(" ")
            }
            pendingSpace = false
            guard result.count < limit else { break }
            result.unicodeScalars.append(scalar)
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
