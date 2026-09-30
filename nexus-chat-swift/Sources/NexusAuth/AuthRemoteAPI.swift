import CoreFoundation
import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

public enum AuthRemoteError: Error, Equatable, Sendable {
    case accountNotFound
    case emailAlreadyRegistered
    case accountBlocked
    case invalidOrExpiredCode
    case usernameTaken
    case malformedResponse
}

public struct VerificationResult: Equatable, Sendable {
    public let isNewUser: Bool
    public let userID: UserID?
    public let temporaryToken: String?
    public let tokenPair: TokenPair?

    public init(
        isNewUser: Bool,
        userID: UserID?,
        temporaryToken: String?,
        tokenPair: TokenPair?
    ) {
        self.isNewUser = isNewUser
        self.userID = userID
        self.temporaryToken = temporaryToken
        self.tokenPair = tokenPair
    }
}

public struct ProfileCompletionResult: Equatable, Sendable {
    public let tokenPair: TokenPair
    public let userID: UserID?

    public init(tokenPair: TokenPair, userID: UserID? = nil) {
        self.tokenPair = tokenPair
        self.userID = userID
    }
}

public protocol AuthRemoteAPIProtocol: Sendable {
    func sendCode(email: String, mode: AuthMode) async throws -> Duration
    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult
    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult
    func loadCurrentUser() async throws -> UserProfile
    /// Loads the profile for a token pair issued by the immediately preceding
    /// verify/set-profile response. This request must expose the documented
    /// first-401 consistency race to `AuthRepository` instead of attempting a
    /// refresh that can revoke the brand-new credential prematurely.
    func loadCurrentUserAfterVerification() async throws -> UserProfile
    func logout() async throws
}

public extension AuthRemoteAPIProtocol {
    func loadCurrentUserAfterVerification() async throws -> UserProfile {
        try await loadCurrentUser()
    }
}

public struct LiveAuthRemoteAPI: AuthRemoteAPIProtocol, Sendable {
    static let currentUserTimeout: Duration = .seconds(5)
    static let postVerificationCurrentUserTimeout: Duration = .seconds(3)

    private let client: any NexusHTTPClient

    public init(client: any NexusHTTPClient) {
        self.client = client
    }

    public func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        struct Body: Encodable, Sendable {
            let email: String
            let isLogin: Bool
        }
        let request = try APIRequest.json(
            method: .post,
            path: "/send-code",
            body: Body(email: email, isLogin: mode == .signIn),
            requiresAuthentication: false,
            timeout: .seconds(20)
        )
        let response = try await client.send(request)
        switch response.statusCode {
        case 200:
            // HTTP 200 is the endpoint's authoritative acknowledgement. The
            // exported OpenAPI leaves the response schema unconstrained and
            // the production Flutter client deliberately tolerated missing
            // or non-JSON metadata. Preserve that wire compatibility: use a
            // numeric TTL when present, otherwise the documented five-minute
            // validity window. Never log this response or the email address.
            var ttl = 300
            if let object = try? JSONSerialization.jsonObject(
                with: response.body
            ), let dictionary = object as? [String: Any],
               let rawTTL = dictionary["ttl"] as? NSNumber,
               CFGetTypeID(rawTTL) != CFBooleanGetTypeID()
            {
                ttl = rawTTL.intValue
            }
            guard ttl > 0 else {
                throw AuthRemoteError.malformedResponse
            }
            return .seconds(min(3_600, max(30, ttl)))
        default: throw response.mappedError()
        }
    }

    public func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        struct Body: Encodable, Sendable {
            let email: String
            let code: String
            let deviceName: String
            let deviceType: String
        }
        let request = try APIRequest.json(
            method: .post,
            path: "/verify-code",
            body: Body(
                email: email,
                code: code,
                deviceName: deviceName,
                deviceType: deviceType
            ),
            requiresAuthentication: false,
            timeout: .seconds(20)
        )
        let response = try await client.send(request)
        switch response.statusCode {
        case 400: throw AuthRemoteError.invalidOrExpiredCode
        case 403: throw AuthRemoteError.accountBlocked
        case 404: throw AuthRemoteError.accountNotFound
        case 409: throw AuthRemoteError.emailAlreadyRegistered
        default: break
        }
        guard response.statusCode == 200 else { throw response.mappedError() }
        let payload: VerificationDTO
        do {
            payload = try NexusJSON.decoder().decode(
                VerificationDTO.self,
                from: response.body
            )
        } catch {
            throw AuthRemoteError.malformedResponse
        }
        let tempToken = Self.nonBlank(payload.tempToken)
        let accessToken = Self.nonBlank(payload.accessToken)
        let refreshToken = Self.nonBlank(payload.refreshToken)
        let userID = try Self.userID(payload.userId)
        // OpenAPI intentionally leaves the 200 response schema open. Preserve
        // compatibility with the shipped client: explicit `is_new` wins;
        // otherwise a refresh token distinguishes an existing session.
        let isNewUser = payload.isNew ?? (refreshToken == nil)
        if isNewUser {
            // Handoff 0035 returns the authoritative account ID from
            // `/set-profile`; `/verify-code` may return only the short-lived
            // registration token.
            guard let temporary = tempToken ?? accessToken else {
                throw AuthRemoteError.malformedResponse
            }
            return VerificationResult(
                isNewUser: true,
                userID: userID,
                temporaryToken: temporary,
                tokenPair: nil
            )
        }
        guard let access = accessToken ?? tempToken,
              let refresh = refreshToken
        else { throw AuthRemoteError.malformedResponse }
        return VerificationResult(
            isNewUser: false,
            userID: userID,
            temporaryToken: nil,
            tokenPair: TokenPair(accessToken: access, refreshToken: refresh)
        )
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let normalized = value?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ), !normalized.isEmpty else { return nil }
        return normalized
    }

    public func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        struct Body: Encodable, Sendable {
            let tempToken: String
            let username: String
            let displayName: String
            let deviceName: String
            let deviceType: String
        }
        let body = Body(
            tempToken: temporaryToken,
            username: username,
            displayName: displayName,
            deviceName: deviceName,
            deviceType: deviceType
        )
        let encoded = try NexusJSON.encoder().encode(body)
        let request = APIRequest(
            method: .post,
            path: "/set-profile",
            headers: [
                "Content-Type": "application/json",
                // The production client and native auth contract both send
                // the short-lived registration token in the authorization
                // context as well as the SetProfileRequest body.
                "Authorization": "Bearer \(temporaryToken)",
            ],
            body: encoded,
            requiresAuthentication: false,
            timeout: .seconds(20)
        )
        let response = try await client.send(request)
        if response.statusCode == 409 { throw AuthRemoteError.usernameTaken }
        guard response.statusCode == 200 else { throw response.mappedError() }
        let payload: TokenDTO
        do {
            payload = try NexusJSON.decoder().decode(
                TokenDTO.self,
                from: response.body
            )
        } catch {
            throw AuthRemoteError.malformedResponse
        }
        guard let access = Self.nonBlank(payload.accessToken)
                ?? Self.nonBlank(payload.tempToken),
              let refresh = Self.nonBlank(payload.refreshToken)
        else { throw AuthRemoteError.malformedResponse }
        return ProfileCompletionResult(
            tokenPair: TokenPair(accessToken: access, refreshToken: refresh),
            userID: try Self.userID(payload.userId)
        )
    }

    public func loadCurrentUser() async throws -> UserProfile {
        try await loadCurrentUser(
            allowsAuthenticationRetry: true,
            timeout: Self.currentUserTimeout
        )
    }

    public func loadCurrentUserAfterVerification() async throws -> UserProfile {
        try await loadCurrentUser(
            allowsAuthenticationRetry: false,
            timeout: Self.postVerificationCurrentUserTimeout
        )
    }

    private func loadCurrentUser(
        allowsAuthenticationRetry: Bool,
        timeout: Duration
    ) async throws -> UserProfile {
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/users/me",
                allowsAuthenticationRetry: allowsAuthenticationRetry,
                timeout: timeout
            )
        )
        guard response.statusCode == 200 else { throw response.mappedError() }
        let payload: UserDTO = try response.decoded(as: UserDTO.self)
        guard let profile = payload.domain else {
            throw AuthRemoteError.malformedResponse
        }
        return profile
    }

    public func logout() async throws {
        let request = APIRequest(
            method: .post,
            path: "/users/logout",
            body: nil,
            requiresAuthentication: true,
            allowsAuthenticationRetry: true,
            timeout: .seconds(20)
        )
        let response = try await client.send(request)
        // Local logout must still complete if the session was already revoked.
        guard response.isSuccess || response.statusCode == 401
            || response.statusCode == 404
        else { throw response.mappedError() }
    }

    private static func userID(_ rawValue: String?) throws -> UserID? {
        guard let rawValue else { return nil }
        guard NexusAccountIdentifierPolicy.isValid(rawValue) else {
            throw AuthRemoteError.malformedResponse
        }
        return UserID(rawValue)
    }
}

private struct VerificationDTO: Decodable, Sendable {
    let isNew: Bool?
    // `convertFromSnakeCase` maps `user_id` to `userId`, not `userID`.
    let userId: String?
    let tempToken: String?
    let accessToken: String?
    let refreshToken: String?
}

private struct TokenDTO: Decodable, Sendable {
    let tempToken: String?
    let accessToken: String?
    let refreshToken: String?
    // `convertFromSnakeCase` maps `user_id` to `userId`.
    let userId: String?
}

private struct UserDTO: Decodable, Sendable {
    let id: String
    let email: String?
    let username: String?
    let displayName: String?
    let localName: String?
    // `convertFromSnakeCase` maps `avatar_url` to `avatarUrl`.
    let avatarUrl: String?
    let isOnline: Bool?
    let lastSeen: String?
    let bio: String?
    let status: String?
    let isBlocked: Bool?
    let blockedMe: Bool?

    var domain: UserProfile? {
        guard NexusAccountIdentifierPolicy.isValid(id) else { return nil }
        return UserProfile(
            userID: UserID(id),
            email: email ?? "",
            username: username ?? "",
            displayName: displayName ?? username ?? "",
            localName: localName,
            avatarURL: avatarUrl.flatMap(URL.init(string:)),
            isOnline: isOnline ?? false,
            lastSeenAt: lastSeen.flatMap(Self.parseDate),
            bio: bio,
            status: status,
            isBlocked: isBlocked ?? false,
            blockedMe: blockedMe ?? false
        )
    }

    private static func parseDate(_ value: String) -> Date? {
        ISO8601DateFormatter().date(from: value)
    }
}
