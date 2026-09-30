import Foundation
import NexusDomain

struct ProfileUserDTO: Decodable, Sendable {
    let id: String
    let email: String
    let username: String
    let displayName: String
    let localName: String?
    let avatarURL: String?
    let isOnline: Bool
    let lastSeenAt: Date?
    let bio: String?
    let status: String?
    let isBlocked: Bool
    let blockedMe: Bool

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        id = values.firstString(["id"]) ?? ""
        email = values.firstString(["email"]) ?? ""
        username = values.firstString(["username"]) ?? ""
        displayName = values.firstString(["display_name", "displayName"])
            ?? username
        localName = values.firstNonemptyString(["local_name", "localName"])
        avatarURL = values.firstNonemptyString(["avatar_url", "avatarUrl"])
        isOnline = values.firstBool(["is_online", "isOnline", "online"])
        lastSeenAt = values.firstDate([
            "last_seen", "lastSeen", "peer_last_seen",
        ])
        bio = values.firstString(["bio"])
        status = Self.cleanedStatus(values.firstString(["status"]))
        isBlocked = values.firstBool(["is_blocked", "isBlocked"])
        blockedMe = values.firstBool(["blocked_me", "blockedMe"])
    }

    func domain(mediaBaseURL: URL?) throws -> UserProfile {
        // Account identifiers are opaque security principals. Never normalize
        // an untrusted wire value into another account's local namespace.
        guard NexusAccountIdentifierPolicy.isValid(id) else {
            throw ProfileRemoteError.invalidIdentifier
        }
        return UserProfile(
            userID: UserID(id),
            email: email,
            username: username,
            displayName: displayName.isEmpty ? username : displayName,
            localName: localName,
            avatarURL: WireURLResolver.resolve(avatarURL, baseURL: mediaBaseURL),
            isOnline: isOnline,
            lastSeenAt: lastSeenAt,
            bio: bio,
            status: status,
            isBlocked: isBlocked,
            blockedMe: blockedMe
        )
    }

    private static func cleanedStatus(_ input: String?) -> String? {
        var value = input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty else { return nil }
        let prefixes = [
            "🟢", "💬", "💼", "📚", "🎓", "🎮", "🎬", "🎵", "🏃",
            "🍽️", "😴", "🏖️", "✈️", "🚗", "🤫", "🤒", "📵", "🎉", "😊",
        ]
        for prefix in prefixes where value == prefix || value.hasPrefix(prefix + " ") {
            value = String(value.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return value.isEmpty ? nil : value
    }
}

struct ProfilePhotoDTO: Decodable, Sendable {
    let id: String
    let avatarURL: String
    let isCurrent: Bool
    let createdAt: Date?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        id = values.firstString(["id", "photo_id"]) ?? ""
        avatarURL = values.firstNonemptyString([
            "avatarUrl", "url", "photo_url", "avatar_url", "image_url",
            "file_url",
        ]) ?? ""
        isCurrent = values.firstBool(["is_current", "current", "isCurrent"])
        createdAt = values.firstDate(["created_at", "createdAt"])
    }

    func domain(mediaBaseURL: URL?) -> ProfilePhoto? {
        guard !id.isEmpty,
              let url = WireURLResolver.resolve(avatarURL, baseURL: mediaBaseURL)
        else { return nil }
        return ProfilePhoto(
            id: id,
            avatarURL: url,
            isCurrent: isCurrent,
            createdAt: createdAt
        )
    }
}

struct ProfilePhotoListDTO: Decodable, Sendable {
    let photos: [ProfilePhotoDTO]

    init(from decoder: Decoder) throws {
        if let direct = try? decoder.singleValueContainer()
            .decode([ProfilePhotoDTO].self)
        {
            photos = direct
            return
        }
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        for key in ["photos", "items", "results", "data"] {
            guard let codingKey = ProfileCodingKey(stringValue: key) else { continue }
            if let list = try? values.decode([ProfilePhotoDTO].self, forKey: codingKey) {
                photos = list
                return
            }
        }
        throw DecodingError.dataCorrupted(
            .init(
                codingPath: decoder.codingPath,
                debugDescription: "Unsupported profile-photo list envelope"
            )
        )
    }
}

struct ProfilePhotoMutationDTO: Decodable, Sendable {
    let avatarURL: String?
    let photo: ProfilePhotoDTO?
    let currentPhoto: ProfilePhotoDTO?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        avatarURL = values.firstNonemptyString([
            "avatar_url", "avatarUrl", "url", "current_avatar_url",
        ])
        photo = values.decodeIfPresent(ProfilePhotoDTO.self, key: "photo")
        currentPhoto = values.decodeIfPresent(
            ProfilePhotoDTO.self,
            keys: ["current_photo", "currentPhoto"]
        )
    }

    func domain(mediaBaseURL: URL?) -> ProfilePhotoMutationResult {
        ProfilePhotoMutationResult(
            avatarURL: WireURLResolver.resolve(avatarURL, baseURL: mediaBaseURL),
            photo: photo?.domain(mediaBaseURL: mediaBaseURL),
            currentPhoto: currentPhoto?.domain(mediaBaseURL: mediaBaseURL)
        )
    }
}

struct AvatarResponseDTO: Decodable, Sendable {
    let avatarURL: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        let direct = values.firstNonemptyString(["avatar_url", "avatarUrl", "url"])
        let photo = values.decodeIfPresent(AvatarPhotoDTO.self, key: "photo")
        avatarURL = direct ?? photo?.avatarURL
    }
}

private struct AvatarPhotoDTO: Decodable, Sendable {
    let avatarURL: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        avatarURL = values.firstNonemptyString(["avatar_url", "avatarUrl", "url"])
    }
}

struct ProfileQRCodeDTO: Decodable, Sendable {
    let value: String
    let pngData: Data?
    let imageURL: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        value = values.firstNonemptyString([
            "link", "url", "deep_link", "qr_value", "value",
        ]) ?? ""
        imageURL = values.firstNonemptyString([
            "qr_url", "qrImageUrl", "image_url",
        ])
        if let encoded = values.firstNonemptyString([
            "qr_png", "qrPng", "qr_base64",
        ]) {
            let payload = encoded.split(separator: ",", maxSplits: 1)
                .last.map(String.init) ?? encoded
            let decoded = Data(
                base64Encoded: payload,
                options: .ignoreUnknownCharacters
            )
            if let decoded, decoded.count <= 2 * 1_024 * 1_024 {
                pngData = decoded
            } else {
                pngData = nil
            }
        } else {
            pngData = nil
        }
    }

    func domain(mediaBaseURL: URL?, userID: UserID) throws -> ProfileQRCode {
        guard NexusAccountIdentifierPolicy.isValid(userID.rawValue),
              Self.profileIdentifier(from: value) == userID.rawValue
        else {
            throw ProfileRemoteError.malformedResponse
        }
        return ProfileQRCode(
            value: value,
            pngData: pngData,
            imageURL: WireURLResolver.resolve(imageURL, baseURL: mediaBaseURL)
        )
    }

    static func canonicalValue(for userID: UserID) throws -> String {
        guard NexusAccountIdentifierPolicy.isValid(userID.rawValue),
              let encoded = userID.rawValue.addingPercentEncoding(
                  withAllowedCharacters: Self.profilePathCharacters
              ),
              !encoded.isEmpty
        else { throw ProfileRemoteError.invalidIdentifier }
        return "nexus://user/\(encoded)"
    }

    /// Keep this grammar aligned with the confirmed app deep-link allowlist.
    /// Signature/nonce rules are intentionally not guessed here: when the
    /// backend publishes such a contract it must be added as a separate,
    /// versioned validation step.
    private static func profileIdentifier(from rawValue: String) -> String? {
        let clean = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 2_048,
              clean.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
              }),
              let components = URLComponents(string: clean),
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.query == nil,
              components.fragment == nil
        else { return nil }

        let scheme = components.scheme?.lowercased()
        let host = components.host?.lowercased()
        let segments = components.percentEncodedPath.split(
            separator: "/",
            omittingEmptySubsequences: true
        ).map(String.init)

        if scheme == "nexus" {
            guard segments.count == 1,
                  host == "user" || host == "profile"
            else {
                return nil
            }
            return decodedIdentifier(segments[0])
        }
        guard scheme == "https", host == "app.nexus-corp.ru" else {
            return nil
        }
        // HTTPS profile links have the route kind in the first path segment.
        guard segments.count == 2,
              ["user", "profile"].contains(segments[0].lowercased())
        else { return nil }
        return decodedIdentifier(segments[1])
    }

    private static func decodedIdentifier(_ encoded: String) -> String? {
        guard let decoded = encoded.removingPercentEncoding,
              NexusAccountIdentifierPolicy.isValid(decoded)
        else { return nil }
        return decoded
    }

    private static let profilePathCharacters = CharacterSet(
        charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"
    )
}

struct ProfileEntitlementsDTO: Decodable, Sendable {
    let value: ProfileEntitlements

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        guard values.containsAny([
            "plan", "plus_active", "plusActive",
            "business_creator_active", "businessCreatorActive",
            "max_file_size_bytes", "maxFileSizeBytes",
            "max_file_size_mb", "maxFileSizeMb",
            "max_bio_length", "maxBioLength",
        ]) else {
            throw ProfileRemoteError.malformedResponse
        }
        let rawPlan = values.firstNonemptyString(["plan"])?
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        let businessFlag = values.firstStrictBoolValue([
            "business_creator_active", "businessCreatorActive",
        ])
        let plusFlag = values.firstStrictBoolValue([
            "plus_active", "plusActive",
        ])
        let plan: ProfileSubscriptionPlan
        if businessFlag == true {
            plan = .businessCreator
        } else if plusFlag == true {
            plan = .plus
        } else {
            switch rawPlan {
            case "free", "basic", "standard":
                plan = .free
            case "plus" where plusFlag != false:
                plan = .plus
            case "business_creator" where businessFlag != false,
                 "business_creator_plus" where businessFlag != false:
                plan = .businessCreator
            case nil where plusFlag == false || businessFlag == false:
                plan = .free
            default:
                plan = .unverified
            }
        }
        let directBytes = values.firstInt64([
            "max_file_size_bytes", "maxFileSizeBytes",
        ])
        let megabytes = values.firstInt64([
            "max_file_size_mb", "maxFileSizeMb",
        ])
        let bytesFromMegabytes: Int64? = megabytes.flatMap { value in
            guard value > 0,
                  value <= Int64.max / (1_024 * 1_024)
            else { return nil }
            return value * 1_024 * 1_024
        }
        let bytes = directBytes.flatMap { $0 > 0 ? $0 : nil }
            ?? bytesFromMegabytes
            ?? 0
        let maximumBioLength = values.firstInt([
            "max_bio_length", "maxBioLength",
        ]).flatMap { $0 > 0 ? $0 : nil } ?? 0

        var capabilities: Set<String> = []
        let flags: [(String, [String])] = [
            ("animated_avatar", ["can_use_animated_avatar", "canUseAnimatedAvatar"]),
            ("hidden_chats", ["can_use_hidden_chats", "canUseHiddenChats"]),
            ("individual_chat_lock", ["can_lock_individual_chats", "canLockIndividualChats"]),
            ("public_page", ["public_page_enabled", "publicPageEnabled", "can_use_channel_public_page", "canUseChannelPublicPage"]),
            ("subscriber_stats", ["subscriber_stats_enabled", "subscriberStatsEnabled", "can_use_subscriber_stats", "canUseSubscriberStats"]),
            ("paid_private_channels", ["paid_private_channels_enabled", "paidPrivateChannelsEnabled", "can_use_paid_private_channels", "canUsePaidPrivateChannels"]),
            ("broadcasts", ["broadcasts_enabled", "broadcastsEnabled", "can_use_broadcasts", "canUseBroadcasts"]),
            ("team_roles", ["team_roles_enabled", "teamRolesEnabled", "can_use_team_roles", "canUseTeamRoles"]),
            ("branded_profile", ["branded_profile_enabled", "brandedProfileEnabled", "can_use_branded_profile", "canUseBrandedProfile"]),
            ("scheduled_posts", ["scheduled_posts_enabled", "scheduledPostsEnabled", "can_schedule_posts", "canSchedulePosts"]),
            ("autoposting", ["autoposting_enabled", "autopostingEnabled", "can_use_autoposting", "canUseAutoposting"]),
            ("custom_channel_link", ["custom_channel_link_enabled", "customChannelLinkEnabled", "can_use_custom_channel_link", "canUseCustomChannelLink"]),
            ("advanced_analytics", ["advanced_analytics_enabled", "advancedAnalyticsEnabled", "can_use_advanced_channel_analytics", "canUseAdvancedChannelAnalytics"]),
        ]
        for (name, aliases) in flags {
            if values.firstStrictBoolValue(aliases) == true {
                capabilities.insert(name)
            }
        }

        value = ProfileEntitlements(
            plan: plan,
            provider: values.firstNonemptyString(["provider"]),
            productID: values.firstNonemptyString(["product_id", "productId"]),
            expiresAt: values.firstDate(["expires_at", "expiresAt"]),
            maximumFileSizeBytes: bytes,
            maximumBioLength: maximumBioLength,
            enabledCapabilities: capabilities
        )
    }
}

struct ProfileBillingProductDTO: Decodable, Sendable {
    let id: String
    let title: String
    let plan: ProfileBillingPlan
    let details: String?
    let priceText: String?
    let billingPeriod: String?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        id = values.firstNonemptyString(["id", "product_id", "productId"])
            ?? ""
        title = values.firstNonemptyString([
            "title", "name", "display_name", "displayName",
        ]) ?? id
        let rawPlan = values.firstNonemptyString(["plan"])?
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        switch rawPlan {
        case "plus", "nexus_plus": plan = .plus
        case "business", "creator", "business_creator":
            plan = .businessCreator
        default: plan = .unspecified
        }
        details = values.firstNonemptyString([
            "description", "subtitle", "details",
        ])
        let explicitPrice = values.firstNonemptyString([
            "formatted_price", "formattedPrice", "price_text", "priceText",
            "price_label", "priceLabel",
        ])
        let amountPrice = values.decodeIfPresent(
            ProfileBillingAmountDTO.self,
            key: "amount"
        )?.priceText
        let rubPrice = values.firstInt64(["price_rub", "priceRub"])
            .flatMap(Self.rubPriceText)
        priceText = explicitPrice ?? amountPrice ?? rubPrice
        billingPeriod = values.firstNonemptyString([
            "billing_period", "billingPeriod", "period_label", "periodLabel",
            "interval",
        ])
    }

    var domain: ProfileBillingProduct? {
        guard !id.isEmpty, id.count <= 120,
              !title.isEmpty, title.count <= 200,
              details?.count ?? 0 <= 2_000,
              priceText?.count ?? 0 <= 120,
              billingPeriod?.count ?? 0 <= 120
        else { return nil }
        return ProfileBillingProduct(
            id: id,
            title: title,
            plan: plan,
            details: details,
            priceText: priceText,
            billingPeriod: billingPeriod
        )
    }

    private static func rubPriceText(_ value: Int64) -> String? {
        guard value > 0 else { return nil }
        return "\(value) ₽"
    }
}

private struct ProfileBillingAmountDTO: Decodable, Sendable {
    let value: String
    let currency: String

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        value = values.firstNonemptyString(["value"]) ?? ""
        currency = values.firstNonemptyString(["currency"])?.uppercased() ?? ""
    }

    var priceText: String? {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = raw.utf8
        guard !bytes.isEmpty, bytes.count <= 32,
              currency.utf8.count == 3,
              currency.utf8.allSatisfy({ (0x41...0x5A).contains($0) })
        else { return nil }

        var decimalSeparators = 0
        var digitCount = 0
        for byte in bytes {
            if (0x30...0x39).contains(byte) {
                digitCount += 1
            } else if byte == 0x2E {
                decimalSeparators += 1
            } else {
                return nil
            }
        }
        guard digitCount > 0, decimalSeparators <= 1,
              bytes.first != 0x2E, bytes.last != 0x2E,
              raw.contains(where: { $0 != "0" && $0 != "." })
        else { return nil }

        let displayed: String
        if let separator = raw.firstIndex(of: "."),
           raw[raw.index(after: separator)...].allSatisfy({ $0 == "0" })
        {
            displayed = String(raw[..<separator])
        } else {
            displayed = raw
        }
        return currency == "RUB"
            ? "\(displayed) ₽"
            : "\(displayed) \(currency)"
    }
}

struct ProfileBillingProductListDTO: Decodable, Sendable {
    let products: [ProfileBillingProductDTO]

    init(from decoder: Decoder) throws {
        if let direct = try? decoder.singleValueContainer()
            .decode([ProfileBillingProductDTO].self)
        {
            products = direct
            return
        }
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        for name in ["items", "products", "data"] {
            if let list = values.decodeIfPresent(
                [ProfileBillingProductDTO].self,
                key: name
            ) {
                products = list
                return
            }
        }
        throw ProfileRemoteError.malformedResponse
    }
}

struct ProfileCheckoutDTO: Decodable, Sendable {
    let url: String

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        url = values.firstNonemptyString([
            "url", "checkout_url", "checkoutUrl", "payment_url", "paymentUrl",
        ]) ?? ""
    }
}

struct ProfileAppLockDTO: Decodable, Sendable {
    let state: ProfileAppLockState

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        guard let isEnabled = values.firstBoolValue([
            "enabled", "is_enabled", "isEnabled",
        ])
        else { throw ProfileRemoteError.malformedResponse }
        state = ProfileAppLockState(
            isEnabled: isEnabled,
            pinLength: values.firstInt(["pin_length", "pinLength"]) ?? 4
        )
    }
}

struct ProfileAppLockVerificationDTO: Decodable, Sendable {
    let value: ProfileAppLockVerification

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        guard let isValid = values.firstBoolValue([
            "valid", "is_valid", "isValid",
        ]),
        let isEnabled = values.firstBoolValue([
            "enabled", "is_enabled", "isEnabled",
        ])
        else { throw ProfileRemoteError.malformedResponse }
        value = ProfileAppLockVerification(
            isValid: isValid,
            state: ProfileAppLockState(
                isEnabled: isEnabled,
                pinLength: values.firstInt(["pin_length", "pinLength"]) ?? 4
            )
        )
    }
}

struct ActiveSessionDTO: Decodable, Sendable {
    let id: String
    let deviceName: String
    let deviceType: String
    let ipAddress: String
    let userAgent: String
    let createdAt: Date?
    let lastActiveAt: Date?
    let hasPushToken: Bool
    let notificationStatus: SessionNotificationStatus
    let isCurrent: Bool

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        id = values.firstNonemptyString([
            "id", "session_id", "sessionId", "device_id", "deviceId",
        ]) ?? ""
        deviceName = values.firstNonemptyString([
            "device_name", "deviceName", "name",
        ]) ?? ""
        deviceType = values.firstNonemptyString([
            "device_type", "deviceType", "platform", "client_type", "clientType",
        ]) ?? "mobile"
        ipAddress = values.firstNonemptyString([
            "ip_address", "ipAddress", "ip",
        ]) ?? ""
        userAgent = values.firstNonemptyString([
            "user_agent", "userAgent", "ua",
        ]) ?? ""
        createdAt = values.firstDate([
            "created_at", "createdAt", "signed_in_at",
        ])
        lastActiveAt = values.firstDate([
            "last_active_at", "lastActiveAt", "last_seen_at", "lastSeenAt",
        ])
        hasPushToken = values.firstBool([
            "has_push_token", "hasPushToken", "push_token_bound",
            "pushTokenBound", "pushTokenLinked", "notifications_enabled",
            "notificationsEnabled",
        ])
        let rawStatus = values.firstNonemptyString([
            "notification_status", "notificationStatus", "push_status",
            "pushStatus", "fcm_status", "fcmStatus",
        ])
        notificationStatus = Self.normalizedNotificationStatus(
            rawStatus,
            hasPushToken: hasPushToken,
            deviceType: deviceType
        )
        isCurrent = values.firstBool([
            "current", "is_current", "isCurrent", "current_device", "currentDevice",
        ])
    }

    var domain: ActiveSession {
        ActiveSession(
            id: id,
            deviceName: deviceName,
            deviceType: deviceType,
            ipAddress: ipAddress,
            userAgent: userAgent,
            createdAt: createdAt,
            lastActiveAt: lastActiveAt,
            hasPushToken: hasPushToken,
            notificationStatus: notificationStatus,
            isCurrent: isCurrent
        )
    }

    private static func normalizedNotificationStatus(
        _ input: String?,
        hasPushToken: Bool,
        deviceType: String
    ) -> SessionNotificationStatus {
        if hasPushToken { return .enabled }
        let value = (input ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        switch value {
        case "enabled", "ok", "registered":
            return .enabled
        case "browser_not_enabled", "web_not_enabled":
            return .browserNotEnabled
        case "permission_denied", "denied", "blocked":
            return .permissionDenied
        case "token_unavailable", "unavailable", "firebase_unavailable",
             "fcm_unavailable":
            return .tokenUnavailable
        default:
            return deviceType.lowercased() == "web"
                ? .browserNotEnabled : .notEnabled
        }
    }
}

struct SessionListDTO: Decodable, Sendable {
    let sessions: [ActiveSessionDTO]

    private enum CodingKeys: String, CodingKey { case sessions }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessions = try values.decode([ActiveSessionDTO].self, forKey: .sessions)
    }
}

struct PrivacySettingsDTO: Decodable, Sendable {
    let value: PrivacySettings

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: ProfileCodingKey.self)
        value = try PrivacySettings(
            lastSeen: values.privacyVisibility("last_seen"),
            profilePhoto: values.privacyVisibility("profile_photo"),
            bio: values.privacyVisibility("bio"),
            status: values.privacyVisibility("status"),
            calls: values.privacyVisibility("calls"),
            groups: values.privacyVisibility("groups", allowsNobody: false),
            readReceipts: values.privacyVisibility("read_receipts"),
            blockUnknown: values.requiredPrivacyBool("block_unknown"),
            hideMyOnline: values.requiredPrivacyBool("hide_my_online")
        )
    }
}

enum WireURLResolver {
    static func resolve(_ rawValue: String?, baseURL: URL?) -> URL? {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else { return nil }
        if let direct = URL(string: raw), let scheme = direct.scheme {
            guard scheme.lowercased() == "https" || scheme.lowercased() == "http"
            else { return nil }
            return direct
        }
        guard let baseURL else { return nil }
        if raw.hasPrefix("/") {
            guard var origin = URLComponents(
                url: baseURL,
                resolvingAgainstBaseURL: false
            ) else { return nil }
            origin.path = raw
            origin.query = nil
            origin.fragment = nil
            return origin.url
        }
        let relative = raw
        var components = URLComponents(
            url: baseURL,
            resolvingAgainstBaseURL: false
        )
        guard var basePath = components?.path else { return nil }
        if !basePath.hasSuffix("/") { basePath += "/" }
        components?.path = basePath
        guard let directoryBase = components?.url else { return nil }
        return URL(string: relative, relativeTo: directoryBase)?.absoluteURL
    }
}

struct ProfileCodingKey: CodingKey, Hashable {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

private extension KeyedDecodingContainer where Key == ProfileCodingKey {
    func containsAny(_ names: [String]) -> Bool {
        names.contains { name in
            guard let key = ProfileCodingKey(stringValue: name) else { return false }
            return contains(key)
        }
    }

    func firstString(_ names: [String]) -> String? {
        for name in names {
            guard let key = ProfileCodingKey(stringValue: name) else { continue }
            if let value = try? decode(String.self, forKey: key) {
                return value
            }
            if let value = try? decode(Int64.self, forKey: key) {
                return String(value)
            }
            if let value = try? decode(Double.self, forKey: key) {
                return String(value)
            }
            if let value = try? decode(Bool.self, forKey: key) {
                return String(value)
            }
        }
        return nil
    }

    func firstNonemptyString(_ names: [String]) -> String? {
        for name in names {
            guard let value = firstString([name])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !value.isEmpty,
                value.lowercased() != "null"
            else { continue }
            return value
        }
        return nil
    }

    func firstBool(_ names: [String]) -> Bool {
        firstBoolValue(names) ?? false
    }

    func firstBoolValue(_ names: [String]) -> Bool? {
        for name in names {
            guard let key = ProfileCodingKey(stringValue: name), contains(key)
            else { continue }
            if let value = try? decode(Bool.self, forKey: key) { return value }
            if let value = try? decode(Int.self, forKey: key) { return value != 0 }
            if let value = try? decode(Double.self, forKey: key) { return value != 0 }
            if let value = try? decode(String.self, forKey: key) {
                switch value.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                {
                case "true", "1", "yes": return true
                case "false", "0", "no": return false
                default: continue
                }
            }
        }
        return nil
    }

    /// Entitlement gates are security-sensitive. Only canonical booleans and
    /// the exact numeric values 0/1 are accepted; every other representation
    /// is treated as absent so a malformed payload can never grant a feature.
    func firstStrictBoolValue(_ names: [String]) -> Bool? {
        for name in names {
            guard let key = ProfileCodingKey(stringValue: name), contains(key)
            else { continue }
            if let value = try? decode(Bool.self, forKey: key) { return value }
            if let value = try? decode(Int.self, forKey: key) {
                switch value {
                case 0: return false
                case 1: return true
                default: continue
                }
            }
            if let value = try? decode(Double.self, forKey: key) {
                switch value {
                case 0: return false
                case 1: return true
                default: continue
                }
            }
            if let value = try? decode(String.self, forKey: key) {
                switch value.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                {
                case "true", "1", "yes": return true
                case "false", "0", "no": return false
                default: continue
                }
            }
        }
        return nil
    }

    func firstInt64(_ names: [String]) -> Int64? {
        for name in names {
            guard let key = ProfileCodingKey(stringValue: name), contains(key)
            else { continue }
            if let value = try? decode(Int64.self, forKey: key) { return value }
            if let value = try? decode(Double.self, forKey: key) {
                return Int64(exactly: value)
            }
            if let value = try? decode(String.self, forKey: key),
               let parsed = Int64(value)
            {
                return parsed
            }
        }
        return nil
    }

    func firstInt(_ names: [String]) -> Int? {
        firstInt64(names).flatMap(Int.init(exactly:))
    }

    func firstDate(_ names: [String]) -> Date? {
        guard let raw = firstNonemptyString(names) else { return nil }
        if let timestamp = Double(raw) {
            if timestamp > 100_000_000_000 {
                return Date(timeIntervalSince1970: timestamp / 1_000)
            }
            if timestamp > 1_000_000_000 {
                return Date(timeIntervalSince1970: timestamp)
            }
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        return fractional.date(from: raw) ?? standard.date(from: raw)
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, key name: String) -> T? {
        guard let key = ProfileCodingKey(stringValue: name) else { return nil }
        return try? decode(T.self, forKey: key)
    }

    func decodeIfPresent<T: Decodable>(
        _ type: T.Type,
        keys names: [String]
    ) -> T? {
        for name in names {
            if let value = decodeIfPresent(type, key: name) { return value }
        }
        return nil
    }

    func privacyVisibility(
        _ name: String,
        allowsNobody: Bool = true
    ) throws -> PrivacyVisibility {
        guard let raw = firstNonemptyString([name]) else {
            throw DecodingError.keyNotFound(
                ProfileCodingKey(stringValue: name)!,
                .init(
                    codingPath: codingPath,
                    debugDescription: "Missing authoritative privacy value for \(name)"
                )
            )
        }
        guard let value = PrivacyVisibility(rawValue: raw),
              allowsNobody || value != .nobody
        else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: codingPath,
                    debugDescription: "Unsupported privacy value for \(name)"
                )
            )
        }
        return value
    }

    func requiredPrivacyBool(_ name: String) throws -> Bool {
        let key = ProfileCodingKey(stringValue: name)!
        guard contains(key) else {
            throw DecodingError.keyNotFound(
                key,
                .init(
                    codingPath: codingPath,
                    debugDescription: "Missing authoritative privacy flag for \(name)"
                )
            )
        }
        do {
            return try decode(Bool.self, forKey: key)
        } catch {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: codingPath + [key],
                    debugDescription: "Unsupported privacy flag for \(name)"
                )
            )
        }
    }
}
