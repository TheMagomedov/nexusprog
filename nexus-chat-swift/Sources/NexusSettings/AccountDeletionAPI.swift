import Foundation
import NexusCore
import NexusNetworking

public protocol AccountDeletionAPI: Sendable {
    func requestDeletionCode(
        confirmationPhrase: String
    ) async throws -> AccountDeletionChallenge

    func confirmDeletion(
        challengeID: String,
        confirmationPhrase: String,
        code: String
    ) async throws -> AccountDeletionReceipt
}

public struct AccountDeletionContractUnavailableError: LocalizedError,
    Equatable, Sendable
{
    public init() {}

    public var errorDescription: String? {
        "Безопасное удаление не подключено в конфигурации приложения. Запрос заблокирован."
    }
}

/// Fail-closed adapter for builds that deliberately omit deletion endpoints.
/// It never falls back to the blocked legacy delete endpoint.
public struct UnavailableAccountDeletionAPI: AccountDeletionAPI, Sendable {
    public init() {}

    public func requestDeletionCode(
        confirmationPhrase: String
    ) async throws -> AccountDeletionChallenge {
        try AccountDeletionPolicy.validatePhrase(confirmationPhrase)
        throw AccountDeletionContractUnavailableError()
    }

    public func confirmDeletion(
        challengeID: String,
        confirmationPhrase: String,
        code: String
    ) async throws -> AccountDeletionReceipt {
        try AccountDeletionPolicy.validateChallengeID(challengeID)
        try AccountDeletionPolicy.validatePhrase(confirmationPhrase)
        try AccountDeletionPolicy.validateCode(code)
        throw AccountDeletionContractUnavailableError()
    }
}

public enum AccountDeletionConfigurationError: Error, Equatable, Sendable {
    case invalidEndpoint
    case invalidWireField
    case invalidAlreadyCompletedStatus
}

/// Configurable for staging while production uses the signed backend handoff.
public struct AccountDeletionEndpointConfiguration: Equatable, Sendable {
    public let requestCodePath: String
    public let confirmDeletionPath: String
    public let requestConfirmationField: String
    public let confirmConfirmationField: String
    public let challengeIDField: String
    public let confirmationCodeField: String
    /// Only these explicitly documented HTTP statuses may turn an idempotent
    /// "already deleted" body into local teardown. A matching string in an
    /// arbitrary 5xx response is never authoritative.
    public let alreadyCompletedStatusCodes: Set<Int>

    public init(
        requestCodePath: String,
        confirmDeletionPath: String,
        requestConfirmationField: String,
        confirmConfirmationField: String,
        challengeIDField: String = "challenge_id",
        confirmationCodeField: String,
        alreadyCompletedStatusCodes: Set<Int>
    ) throws {
        guard Self.isSafePath(requestCodePath),
              Self.isSafePath(confirmDeletionPath),
              requestCodePath != confirmDeletionPath
        else {
            throw AccountDeletionConfigurationError.invalidEndpoint
        }
        let fields = [
            requestConfirmationField,
            confirmConfirmationField,
            challengeIDField,
            confirmationCodeField,
        ]
        guard fields.allSatisfy(Self.isSafeField) else {
            throw AccountDeletionConfigurationError.invalidWireField
        }
        guard alreadyCompletedStatusCodes.allSatisfy({ (400..<500).contains($0) })
        else {
            throw AccountDeletionConfigurationError.invalidAlreadyCompletedStatus
        }
        self.requestCodePath = requestCodePath
        self.confirmDeletionPath = confirmDeletionPath
        self.requestConfirmationField = requestConfirmationField
        self.confirmConfirmationField = confirmConfirmationField
        self.challengeIDField = challengeIDField
        self.confirmationCodeField = confirmationCodeField
        self.alreadyCompletedStatusCodes = alreadyCompletedStatusCodes
    }

    /// Exact paths and field names from the 2026-07-15 backend handoff.
    public static let production: Self = try! Self(
        requestCodePath: "/users/me/account/deletion/request",
        confirmDeletionPath: "/users/me/account/deletion/confirm",
        requestConfirmationField: "confirmation",
        confirmConfirmationField: "confirmation",
        challengeIDField: "challenge_id",
        confirmationCodeField: "code",
        alreadyCompletedStatusCodes: []
    )

    private static func isSafePath(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= 512
            && value.hasPrefix("/")
            && !value.contains("?")
            && !value.contains("#")
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }

    private static func isSafeField(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            CharacterSet(
                charactersIn:
                    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
            ).contains(scalar)
        }
    }
}

public struct LiveAccountDeletionAPI: AccountDeletionAPI, Sendable {
    public static let maximumResponseBytes = 16_384

    private let client: any NexusHTTPClient
    private let endpoints: AccountDeletionEndpointConfiguration
    private let clock: any NexusClock

    public init(
        client: any NexusHTTPClient,
        endpoints: AccountDeletionEndpointConfiguration,
        clock: any NexusClock = SystemNexusClock()
    ) {
        self.client = client
        self.endpoints = endpoints
        self.clock = clock
    }

    public func requestDeletionCode(
        confirmationPhrase: String
    ) async throws -> AccountDeletionChallenge {
        try AccountDeletionPolicy.validatePhrase(confirmationPhrase)
        let body = try encodedBody([
            endpoints.requestConfirmationField: confirmationPhrase,
        ])
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: endpoints.requestCodePath,
                headers: ["Content-Type": "application/json"],
                body: body,
                requiresAuthentication: true,
                allowsAuthenticationRetry: true,
                timeout: .seconds(20)
            )
        )
        guard response.statusCode == 200 else { throw mappedError(response) }
        guard !response.body.isEmpty,
              response.body.count <= Self.maximumResponseBytes
        else { throw AccountDeletionRemoteError.malformedResponse }
        let payload: AccountDeletionChallengeDTO
        do {
            payload = try NexusJSON.decoder().decode(
                AccountDeletionChallengeDTO.self,
                from: response.body
            )
            try AccountDeletionPolicy.validateChallengeID(payload.challengeId)
        } catch {
            throw AccountDeletionRemoteError.malformedResponse
        }
        let now = clock.now
        let expiresIn = min(
            AccountDeletionPolicy.codeLifetime,
            TimeInterval(max(1, payload.expiresIn ?? 300))
        )
        let resendAfter = min(
            3_600,
            TimeInterval(max(0, payload.resendAfter ?? 60))
        )
        let maximumAttempts = min(
            AccountDeletionPolicy.maximumAttempts,
            max(1, payload.maxAttempts ?? 5)
        )
        return AccountDeletionChallenge(
            challengeID: payload.challengeId,
            expiresAt: now.addingTimeInterval(expiresIn),
            resendAvailableAt: now.addingTimeInterval(resendAfter),
            maximumAttempts: maximumAttempts
        )
    }

    public func confirmDeletion(
        challengeID: String,
        confirmationPhrase: String,
        code: String
    ) async throws -> AccountDeletionReceipt {
        try AccountDeletionPolicy.validateChallengeID(challengeID)
        try AccountDeletionPolicy.validatePhrase(confirmationPhrase)
        try AccountDeletionPolicy.validateCode(code)
        let body = try encodedBody([
            endpoints.confirmConfirmationField: confirmationPhrase,
            endpoints.challengeIDField: challengeID,
            endpoints.confirmationCodeField: code,
        ])
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: endpoints.confirmDeletionPath,
                headers: ["Content-Type": "application/json"],
                body: body,
                requiresAuthentication: true,
                allowsAuthenticationRetry: true,
                timeout: .seconds(30)
            )
        )
        guard response.statusCode == 200 else { throw mappedError(response) }
        guard !response.body.isEmpty,
              response.body.count <= Self.maximumResponseBytes,
              let object = try? JSONSerialization.jsonObject(
                  with: response.body
              ) as? [String: Any],
              object["status"] as? String == "deleted"
        else { throw AccountDeletionRemoteError.malformedResponse }
        return AccountDeletionReceipt(confirmedAt: clock.now)
    }

    private func encodedBody(_ values: [String: String]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(values) else {
            throw AccountDeletionConfigurationError.invalidWireField
        }
        return try JSONSerialization.data(withJSONObject: values)
    }

    private func mappedError(_ response: HTTPResponse) -> Error {
        let payload = Self.errorPayload(response.body)
        let code = payload.code
        switch code?.lowercased() {
        case "invalid_code", "deletion_code_invalid", "deletion_invalid_code",
             "invalid_deletion_code", "account_deletion_code_invalid":
            return AccountDeletionRemoteError.invalidCode(
                attemptsRemaining: payload.attemptsRemaining
            )
        case "code_expired", "deletion_code_expired", "challenge_expired",
             "deletion_challenge_expired", "account_deletion_code_expired",
             "account_deletion_challenge_invalid":
            return AccountDeletionRemoteError.codeExpired
        case "too_many_attempts", "attempts_exhausted",
             "deletion_attempts_exhausted",
             "account_deletion_attempts_exceeded":
            return AccountDeletionRemoteError.attemptsExhausted
        case "account_deleted", "deletion_already_completed":
            if endpoints.alreadyCompletedStatusCodes.contains(
                response.statusCode
            ) {
                return AccountDeletionRemoteError.alreadyCompleted
            }
            return response.mappedError()
        default:
            if response.statusCode == 410 {
                return AccountDeletionRemoteError.codeExpired
            }
            if let code, !code.isEmpty,
               ![401, 403, 404, 409, 429].contains(response.statusCode)
            {
                return NexusError.server(
                    status: response.statusCode,
                    code: code,
                    message: payload.message
                )
            }
            return response.mappedError()
        }
    }

    private static func errorPayload(
        _ data: Data
    ) -> (code: String?, attemptsRemaining: Int?, message: String?) {
        guard data.count <= maximumResponseBytes,
              let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else { return (nil, nil, nil) }
        let error = root["error"] as? [String: Any]
        let errorDetails = error?["details"] as? [String: Any]
        let detail = root["detail"] as? [String: Any]
        let values = [error, errorDetails, detail, root].compactMap { $0 }
        func string(_ names: [String]) -> String? {
            for values in values {
                for name in names {
                    if let value = values[name] as? String, !value.isEmpty {
                        return value
                    }
                }
            }
            return nil
        }
        func integer(_ names: [String]) -> Int? {
            for values in values {
                for name in names {
                    if let value = values[name] as? Int { return value }
                    if let value = values[name] as? NSNumber {
                        return value.intValue
                    }
                }
            }
            return nil
        }
        return (
            string(["code", "error"]),
            integer([
                "remaining_attempts", "attempts_remaining",
                "attemptsRemaining",
            ]),
            string(["message"])
        )
    }
}

private struct AccountDeletionChallengeDTO: Decodable, Sendable {
    let challengeId: String
    let expiresIn: Int?
    let resendAfter: Int?
    let maxAttempts: Int?

    private enum CodingKeys: String, CodingKey {
        case status
        case challengeId
        case expiresInSeconds
        case resendAfterSeconds
        case expiresIn
        case resendAfter
        case maxAttempts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let status = try container.decode(String.self, forKey: .status)
        if status != "code_sent" {
            throw DecodingError.dataCorruptedError(
                forKey: .status,
                in: container,
                debugDescription: "Unexpected deletion challenge status"
            )
        }
        challengeId = try container.decode(String.self, forKey: .challengeId)
        expiresIn = try container.decodeIfPresent(
            Int.self,
            forKey: .expiresInSeconds
        ) ?? container.decodeIfPresent(Int.self, forKey: .expiresIn)
        resendAfter = try container.decodeIfPresent(
            Int.self,
            forKey: .resendAfterSeconds
        ) ?? container.decodeIfPresent(Int.self, forKey: .resendAfter)
        maxAttempts = try container.decodeIfPresent(
            Int.self,
            forKey: .maxAttempts
        )
    }
}
