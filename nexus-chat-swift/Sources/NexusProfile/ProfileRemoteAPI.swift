import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

public enum DisplayNameMutationContract: Equatable, Sendable {
    /// Retained for explicit compatibility/rollout overrides.
    case unverifiedLegacy
    /// Confirmed by the 2026-07-15 OpenAPI `UserUpdate` schema.
    case backendConfirmed
}

/// External checkout is disabled unless both the backend contract and the
/// distribution/legal policy for the concrete build have been confirmed.
/// Merely receiving a billing catalog never enables this capability.
public enum WebCheckoutContract: Equatable, Sendable {
    case disabledUnverified
    case backendAndLegalConfirmed
}

public struct ProfileAPIConfiguration: Equatable, Sendable {
    public let mediaBaseURL: URL?
    public let displayNameMutation: DisplayNameMutationContract
    public let webCheckout: WebCheckoutContract

    public init(
        mediaBaseURL: URL? = nil,
        displayNameMutation: DisplayNameMutationContract = .backendConfirmed,
        webCheckout: WebCheckoutContract = .disabledUnverified
    ) {
        self.mediaBaseURL = mediaBaseURL
        self.displayNameMutation = displayNameMutation
        self.webCheckout = webCheckout
    }
}

public protocol ProfileRemoteAPI: Sendable {
    var capabilities: ProfileRemoteCapabilities { get }

    func loadMe() async throws -> UserProfile
    func updateUsername(_ username: String) async throws -> UserProfile
    func updateDisplayName(_ displayName: String) async throws -> UserProfile
    func updateBio(_ bio: String) async throws -> UserProfile
    func updateStatus(_ status: String) async throws -> UserProfile
    func uploadAvatar(_ upload: AvatarUpload) async throws -> URL

    func loadQRCode(for userID: UserID) async throws -> ProfileQRCode
    func loadEntitlements() async throws -> ProfileEntitlements
    func loadBillingProducts() async throws -> [ProfileBillingProduct]
    func createSubscriptionCheckout(productID: String) async throws -> URL

    func loadAppLockState() async throws -> ProfileAppLockState
    func setAppLockPIN(_ pin: String) async throws -> ProfileAppLockState
    func verifyAppLockPIN(_ pin: String) async throws
        -> ProfileAppLockVerification
    func disableAppLock(pin: String) async throws -> ProfileAppLockState

    func loadProfilePhotos() async throws -> [ProfilePhoto]
    func setCurrentProfilePhoto(_ photoID: String) async throws
        -> ProfilePhotoMutationResult
    func deleteProfilePhoto(_ photoID: String) async throws
        -> ProfilePhotoMutationResult

    func loadSessions(currentDeviceName: String) async throws -> [ActiveSession]
    func revokeSession(_ sessionID: String) async throws
    func revokeOtherSessions(currentDeviceName: String) async throws

    func loadPrivacy() async throws -> PrivacySettings
    func updatePrivacy(_ change: PrivacyChange) async throws
    func loadBlockedUsers() async throws -> [UserProfile]
    func blockUser(_ userID: String) async throws
    func unblockUser(_ userID: String) async throws
    func reportUser(_ userID: String, reason: String) async throws

    func generateTwoFactorSetup() async throws -> ProfileTwoFactorSetup
    func enableTwoFactor(
        accountID: UserID,
        setup: ProfileTwoFactorSetup,
        code: String
    ) async throws
}

public struct LiveProfileRemoteAPI: ProfileRemoteAPI {
    static let currentUserTimeout: Duration = .seconds(8)
    public static let appLockTimeout: Duration = .seconds(8)
    public static let startupAppLockPrefetchTimeout: Duration = .seconds(8)

    private let client: any NexusHTTPClient
    private let configuration: ProfileAPIConfiguration

    public init(
        client: any NexusHTTPClient,
        configuration: ProfileAPIConfiguration = .init()
    ) {
        self.client = client
        self.configuration = configuration
    }

    public var capabilities: ProfileRemoteCapabilities {
        let displayNameEditing: ProfileFeatureAvailability = switch configuration
            .displayNameMutation
        {
        case .unverifiedLegacy:
            .unavailable(
                reason: "Серверный контракт изменения имени пока не подтверждён"
            )
        case .backendConfirmed:
            .available
        }
        let webCheckout: ProfileFeatureAvailability = switch configuration
            .webCheckout
        {
        case .disabledUnverified:
            .unavailable(
                reason: "Внешнее оформление подписки не подтверждено для этой сборки"
            )
        case .backendAndLegalConfirmed:
            .available
        }
        return ProfileRemoteCapabilities(
            displayNameEditing: displayNameEditing,
            webCheckout: webCheckout
        )
    }

    public func loadMe() async throws -> UserProfile {
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/users/me",
                timeout: Self.currentUserTimeout
            )
        )
        try require(response, statusCodes: [200])
        let dto = try decode(ProfileUserDTO.self, response: response)
        return try dto.domain(mediaBaseURL: configuration.mediaBaseURL)
    }

    public func updateUsername(_ username: String) async throws -> UserProfile {
        let clean = try ProfileInputPolicy.username(username)
        let request = try APIRequest.json(
            method: .patch,
            path: "/users/me",
            body: UsernameBody(username: clean)
        )
        let response = try await client.send(request)
        if response.statusCode == 400 || response.statusCode == 409 {
            throw ProfileRemoteError.usernameTaken
        }
        try require(response, statusCodes: [200])
        return try decode(ProfileUserDTO.self, response: response)
            .domain(mediaBaseURL: configuration.mediaBaseURL)
    }

    public func updateDisplayName(_ displayName: String) async throws -> UserProfile {
        guard configuration.displayNameMutation == .backendConfirmed else {
            throw ProfileRemoteError.displayNameContractUnverified
        }
        let clean = try ProfileInputPolicy.displayName(displayName)
        let request = try APIRequest.json(
            method: .patch,
            path: "/users/me",
            body: DisplayNameBody(displayName: clean)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
        return try decode(ProfileUserDTO.self, response: response)
            .domain(mediaBaseURL: configuration.mediaBaseURL)
    }

    public func updateBio(_ bio: String) async throws -> UserProfile {
        let clean = try ProfileInputPolicy.bio(bio)
        let request = try APIRequest.json(
            method: .patch,
            path: "/users/me",
            body: BioBody(bio: clean)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
        return try decode(ProfileUserDTO.self, response: response)
            .domain(mediaBaseURL: configuration.mediaBaseURL)
    }

    public func updateStatus(_ status: String) async throws -> UserProfile {
        let clean = try ProfileInputPolicy.status(status)
        let request = try APIRequest.json(
            method: .patch,
            path: "/users/me",
            body: StatusBody(status: clean)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
        return try decode(ProfileUserDTO.self, response: response)
            .domain(mediaBaseURL: configuration.mediaBaseURL)
    }

    public func loadQRCode(for userID: UserID) async throws -> ProfileQRCode {
        guard NexusAccountIdentifierPolicy.isValid(userID.rawValue) else {
            throw ProfileRemoteError.invalidIdentifier
        }
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/users/me/qr",
                expectedAccountID: AccountID(userID.rawValue)
            )
        )
        try require(response, statusCodes: [200])
        try requireBody(response, maximumBytes: 3 * 1_024 * 1_024)

        if Self.contentType(response) == "image/png" {
            guard response.body.starts(with: Self.pngSignature) else {
                throw ProfileRemoteError.malformedResponse
            }
            return ProfileQRCode(
                value: try ProfileQRCodeDTO.canonicalValue(for: userID),
                pngData: response.body
            )
        }

        // Older deployments returned a JSON wrapper. It remains acceptable
        // only when its link names the immutable account that owns this
        // request; a server response can never retarget the share surface.
        let contentType = Self.contentType(response)
        guard contentType == nil || contentType == "application/json"
            || contentType?.hasSuffix("+json") == true
        else { throw ProfileRemoteError.malformedResponse }
        return try decode(ProfileQRCodeDTO.self, response: response)
            .domain(mediaBaseURL: configuration.mediaBaseURL, userID: userID)
    }

    public func loadEntitlements() async throws -> ProfileEntitlements {
        let response = try await client.send(
            APIRequest(method: .get, path: "/users/me/entitlements")
        )
        try require(response, statusCodes: [200])
        try requireBody(response, maximumBytes: 64 * 1_024)
        return try decode(ProfileEntitlementsDTO.self, response: response).value
    }

    public func loadBillingProducts() async throws -> [ProfileBillingProduct] {
        let response = try await client.send(
            APIRequest(method: .get, path: "/billing/products")
        )
        try require(response, statusCodes: [200])
        try requireBody(response, maximumBytes: 512 * 1_024)
        return try decode(ProfileBillingProductListDTO.self, response: response)
            .products.compactMap(\.domain)
    }

    public func createSubscriptionCheckout(productID: String) async throws -> URL {
        guard configuration.webCheckout == .backendAndLegalConfirmed else {
            throw NexusError.forbidden
        }
        let clean = productID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 120 else {
            throw NexusError.invalidInput(
                field: "product_id",
                message: "Некорректный продукт подписки"
            )
        }
        let request = try APIRequest.json(
            method: .post,
            path: "/billing/web/checkout",
            body: SubscriptionCheckoutBody(productID: clean)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
        try requireBody(response, maximumBytes: 64 * 1_024)
        let rawURL = try decode(ProfileCheckoutDTO.self, response: response).url
        guard let url = URL(string: rawURL), url.scheme?.lowercased() == "https",
              url.host != nil
        else { throw ProfileRemoteError.malformedResponse }
        return url
    }

    public func loadAppLockState() async throws -> ProfileAppLockState {
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/users/me/app-lock",
                timeout: Self.appLockTimeout
            )
        )
        return try decodeAppLockState(response)
    }

    /// Starts an auxiliary app-lock lookup while authentication is still
    /// restoring `/users/me`. A failure from this speculative request must not
    /// refresh or invalidate the session which owns bootstrap; the normal
    /// `loadAppLockState()` path retains the standard authenticated retry.
    public func loadAppLockStateForStartupPrefetch() async throws
        -> ProfileAppLockState
    {
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/users/me/app-lock",
                allowsAuthenticationRetry: false,
                timeout: Self.startupAppLockPrefetchTimeout
            )
        )
        return try decodeAppLockState(response)
    }

    private func decodeAppLockState(
        _ response: HTTPResponse
    ) throws -> ProfileAppLockState {
        try require(response, statusCodes: [200])
        try requireBody(response, maximumBytes: 16 * 1_024)
        return try decode(ProfileAppLockDTO.self, response: response).state
    }

    public func setAppLockPIN(_ pin: String) async throws -> ProfileAppLockState {
        let clean = try ProfilePINPolicy.validate(pin)
        let request = try APIRequest.json(
            method: .put,
            path: "/users/me/app-lock",
            body: AppLockSetBody(pin: clean, pinLength: clean.count)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
        guard !response.body.isEmpty else {
            return ProfileAppLockState(isEnabled: true, pinLength: clean.count)
        }
        try requireBody(response, maximumBytes: 16 * 1_024)
        return try decode(ProfileAppLockDTO.self, response: response).state
    }

    public func disableAppLock(pin: String) async throws -> ProfileAppLockState {
        let clean = try ProfilePINPolicy.validate(pin)
        let request = try APIRequest.json(
            method: .post,
            path: "/users/me/app-lock/disable",
            body: AppLockPINBody(pin: clean)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
        guard !response.body.isEmpty else {
            return ProfileAppLockState(isEnabled: false, pinLength: clean.count)
        }
        try requireBody(response, maximumBytes: 16 * 1_024)
        return try decode(ProfileAppLockDTO.self, response: response).state
    }

    public func verifyAppLockPIN(
        _ pin: String
    ) async throws -> ProfileAppLockVerification {
        let clean = try ProfilePINPolicy.validate(pin)
        let request = try APIRequest.json(
            method: .post,
            path: "/users/me/app-lock/verify",
            body: AppLockPINBody(pin: clean)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
        try requireBody(response, maximumBytes: 16 * 1_024)
        return try decode(ProfileAppLockVerificationDTO.self, response: response)
            .value
    }

    public func uploadAvatar(_ upload: AvatarUpload) async throws -> URL {
        let boundary = "NexusBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let body = Self.multipartBody(upload: upload, boundary: boundary)
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/files/avatar",
                headers: [
                    "Content-Type": "multipart/form-data; boundary=\(boundary)",
                ],
                body: body,
                allowsAuthenticationRetry: true,
                timeout: .seconds(45)
            )
        )
        if response.statusCode == 403,
           let payload = try? JSONDecoder().decode(
               AvatarEntitlementErrorDTO.self,
               from: response.body
           ),
           payload.code == "subscription_required",
           payload.feature == "animated_avatar"
        {
            throw ProfileRemoteError.animatedAvatarRequiresSubscription
        }
        try require(response, statusCodes: [200])
        let dto = try decode(AvatarResponseDTO.self, response: response)
        guard let url = WireURLResolver.resolve(
            dto.avatarURL,
            baseURL: configuration.mediaBaseURL
        ) else {
            throw ProfileRemoteError.malformedResponse
        }
        return url
    }

    public func loadProfilePhotos() async throws -> [ProfilePhoto] {
        let response = try await client.send(
            APIRequest(method: .get, path: "/users/me/profile-photos")
        )
        try require(response, statusCodes: [200])
        let dto = try decode(ProfilePhotoListDTO.self, response: response)
        return dto.photos.compactMap {
            $0.domain(mediaBaseURL: configuration.mediaBaseURL)
        }
    }

    public func setCurrentProfilePhoto(
        _ photoID: String
    ) async throws -> ProfilePhotoMutationResult {
        let segment = try safePathSegment(photoID)
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/users/me/profile-photos/\(segment)/current"
            )
        )
        try require(response, statusCodes: [200])
        return try mutationResult(response)
    }

    public func deleteProfilePhoto(
        _ photoID: String
    ) async throws -> ProfilePhotoMutationResult {
        let segment = try safePathSegment(photoID)
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/users/me/profile-photos/\(segment)"
            )
        )
        try require(response, statusCodes: [200])
        return try mutationResult(response)
    }

    public func loadSessions(
        currentDeviceName: String
    ) async throws -> [ActiveSession] {
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/users/me/sessions",
                query: [
                    URLQueryItem(
                        name: "current_device_name",
                        value: currentDeviceName
                    ),
                ]
            )
        )
        try require(response, statusCodes: [200])
        let dto = try decode(SessionListDTO.self, response: response)
        return dto.sessions.filter { !$0.id.isEmpty }.map(\.domain)
    }

    public func revokeSession(_ sessionID: String) async throws {
        let segment = try safePathSegment(sessionID)
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/users/me/sessions/\(segment)"
            )
        )
        try require(response, statusCodes: [200])
    }

    public func revokeOtherSessions(currentDeviceName: String) async throws {
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/users/me/sessions/revoke-others",
                query: [
                    URLQueryItem(
                        name: "current_device_name",
                        value: currentDeviceName
                    ),
                ],
                headers: ["Content-Type": "application/json"]
            )
        )
        try require(response, statusCodes: [200])
    }

    public func loadPrivacy() async throws -> PrivacySettings {
        let response = try await client.send(
            APIRequest(method: .get, path: "/users/me/privacy")
        )
        try require(response, statusCodes: [200])
        return try decode(PrivacySettingsDTO.self, response: response).value
    }

    public func updatePrivacy(_ change: PrivacyChange) async throws {
        if case let .visibility(category, value) = change,
           !category.allowedValues.contains(value)
        {
            throw NexusError.invalidInput(
                field: category.rawValue,
                message: "Недопустимое значение настройки приватности"
            )
        }
        let request = try APIRequest.json(
            method: .put,
            path: "/users/me/privacy",
            body: PrivacyPatchBody(change: change)
        )
        let response = try await client.send(request)
        try response.requireSuccess()
    }

    public func loadBlockedUsers() async throws -> [UserProfile] {
        let response = try await client.send(
            APIRequest(method: .get, path: "/users/me/blocked")
        )
        try require(response, statusCodes: [200])
        let values = try decode([ProfileUserDTO].self, response: response)
        return try values.map {
            try $0.domain(mediaBaseURL: configuration.mediaBaseURL)
        }
    }

    public func blockUser(_ userID: String) async throws {
        let segment = try safePathSegment(userID)
        let response = try await client.send(
            APIRequest(method: .post, path: "/users/\(segment)/block")
        )
        try response.requireSuccess()
    }

    public func unblockUser(_ userID: String) async throws {
        let segment = try safePathSegment(userID)
        let response = try await client.send(
            APIRequest(method: .delete, path: "/users/\(segment)/block")
        )
        try response.requireSuccess()
    }

    public func reportUser(_ userID: String, reason: String) async throws {
        let segment = try safePathSegment(userID)
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanReason.isEmpty, cleanReason.count <= 1_000 else {
            throw NexusError.invalidInput(
                field: "reason",
                message: cleanReason.isEmpty
                    ? "Укажите причину жалобы"
                    : "Причина жалобы не может превышать 1000 символов"
            )
        }
        let request = try APIRequest.json(
            method: .post,
            path: "/users/\(segment)/report",
            body: ReportBody(reason: cleanReason)
        )
        let response = try await client.send(request)
        try response.requireSuccess()
    }

    public func generateTwoFactorSetup() async throws -> ProfileTwoFactorSetup {
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/users/2fa/generate",
                allowsAuthenticationRetry: false,
                timeout: .seconds(15)
            )
        )
        try require(response, statusCodes: [200])
        try requireBody(response, maximumBytes: 16 * 1_024)
        let value = try decode(
            ProfileTwoFactorSetupDTO.self,
            response: response
        )
        guard let provisioningURL = URL(string: value.provisioningURI) else {
            throw ProfileRemoteError.malformedResponse
        }
        return try ProfileTwoFactorSetup(
            secret: value.secret,
            provisioningURL: provisioningURL
        )
    }

    public func enableTwoFactor(
        accountID: UserID,
        setup: ProfileTwoFactorSetup,
        code: String
    ) async throws {
        let userID = accountID.rawValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard NexusAccountIdentifierPolicy.isValid(userID),
              UUID(uuidString: userID) != nil
        else { throw ProfileRemoteError.invalidIdentifier }
        let cleanCode = try ProfileTwoFactorPolicy.code(code)
        let request = try APIRequest.json(
            method: .post,
            path: "/users/2fa/enable",
            body: TwoFactorEnableBody(
                userID: userID,
                secret: setup.secret,
                code: cleanCode
            ),
            allowsAuthenticationRetry: false,
            expectedAccountID: AccountID(userID),
            timeout: .seconds(15)
        )
        let response = try await client.send(request)
        try require(response, statusCodes: [200])
    }

    private func mutationResult(
        _ response: HTTPResponse
    ) throws -> ProfilePhotoMutationResult {
        guard response.statusCode != 204, !response.body.isEmpty else {
            return ProfilePhotoMutationResult()
        }
        return try decode(ProfilePhotoMutationDTO.self, response: response)
            .domain(mediaBaseURL: configuration.mediaBaseURL)
    }

    private func decode<Value: Decodable & Sendable>(
        _ type: Value.Type,
        response: HTTPResponse
    ) throws -> Value {
        do {
            // DTOs intentionally enumerate the permissive snake/camel aliases
            // observed in Flutter. A global key strategy would rewrite dynamic
            // privacy keys before those adapters can validate them.
            return try JSONDecoder().decode(type, from: response.body)
        } catch let error as ProfileRemoteError {
            throw error
        } catch {
            throw NexusError.decoding
        }
    }

    private func require(
        _ response: HTTPResponse,
        statusCodes: Set<Int>
    ) throws {
        guard statusCodes.contains(response.statusCode) else {
            throw response.mappedError()
        }
    }

    private func requireBody(
        _ response: HTTPResponse,
        maximumBytes: Int
    ) throws {
        guard !response.body.isEmpty, response.body.count <= maximumBytes else {
            throw ProfileRemoteError.malformedResponse
        }
    }

    private static let pngSignature = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    ])

    private static func contentType(_ response: HTTPResponse) -> String? {
        let matches = response.headers.compactMap { key, value in
            key.caseInsensitiveCompare("Content-Type") == .orderedSame
                ? value : nil
        }
        guard matches.count == 1 else { return nil }
        let mediaType = matches[0].split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return mediaType?.isEmpty == false ? mediaType : nil
    }

    private func safePathSegment(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ProfileRemoteError.invalidIdentifier }
        let isSafe = value.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 45, 46, 48...57, 65...90, 95, 97...122, 126: true
            default: false
            }
        }
        guard isSafe else { throw ProfileRemoteError.invalidIdentifier }
        return value
    }

    private static func multipartBody(
        upload: AvatarUpload,
        boundary: String
    ) -> Data {
        let safeFileName = upload.fileName
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "\"", with: "'")
        var body = Data()
        body.appendUTF8("--\(boundary)\r\n")
        body.appendUTF8(
            "Content-Disposition: form-data; name=\"file\"; "
                + "filename=\"\(safeFileName)\"\r\n"
        )
        body.appendUTF8("Content-Type: \(upload.mediaType.rawValue)\r\n\r\n")
        body.append(upload.data)
        body.appendUTF8("\r\n--\(boundary)--\r\n")
        return body
    }
}

private struct UsernameBody: Encodable, Sendable {
    let username: String
}

private struct DisplayNameBody: Encodable, Sendable {
    let displayName: String
}

private struct BioBody: Encodable, Sendable {
    let bio: String
}

private struct StatusBody: Encodable, Sendable {
    let status: String
}

private struct SubscriptionCheckoutBody: Encodable, Sendable {
    let productID: String
}

private struct AppLockSetBody: Encodable, Sendable {
    let pin: String
    let pinLength: Int
}

private struct AppLockPINBody: Encodable, Sendable {
    let pin: String
}

private struct ReportBody: Encodable, Sendable {
    let reason: String
}

private struct ProfileTwoFactorSetupDTO: Decodable, Sendable {
    let secret: String
    let provisioningURI: String

    private enum CodingKeys: String, CodingKey {
        case secret
        case provisioningURI = "provisioning_uri"
    }
}

private struct TwoFactorEnableBody: Encodable, Sendable {
    let userID: String
    let secret: String
    let code: String

    private enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case secret
        case code
    }
}

private struct AvatarEntitlementErrorDTO: Decodable, Sendable {
    let code: String?
    let feature: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let detail = try values.decodeIfPresent(
            AvatarEntitlementErrorDTO.self,
            forKey: .detail
        ) {
            code = detail.code
            feature = detail.feature
            return
        }
        code = try values.decodeIfPresent(String.self, forKey: .code)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        feature = try values.decodeIfPresent(String.self, forKey: .feature)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case detail
        case code
        case feature
    }
}

private struct PrivacyPatchBody: Encodable, Sendable {
    let change: PrivacyChange

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: ProfileCodingKey.self)
        func key(_ name: String) -> ProfileCodingKey {
            // All names are compile-time constants from the observed contract.
            ProfileCodingKey(stringValue: name)!
        }
        switch change {
        case let .visibility(category, value):
            try values.encode(value.rawValue, forKey: key(category.rawValue))
        case let .blockUnknown(value):
            try values.encode(value, forKey: key("block_unknown"))
        case let .hideMyOnline(value):
            try values.encode(value, forKey: key("hide_my_online"))
        case .reset:
            for category in PrivacyCategory.allCases {
                try values.encode(
                    PrivacyVisibility.everyone.rawValue,
                    forKey: key(category.rawValue)
                )
            }
            try values.encode(false, forKey: key("block_unknown"))
            try values.encode(false, forKey: key("hide_my_online"))
        }
    }
}

private extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }
}
