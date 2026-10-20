import Foundation
import NexusCore
import NexusDomain

public enum ProfileFeatureAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var unavailableReason: String? {
        guard case let .unavailable(reason) = self else { return nil }
        return reason
    }
}

public struct ProfileRemoteCapabilities: Equatable, Sendable {
    public let displayNameEditing: ProfileFeatureAvailability
    public let webCheckout: ProfileFeatureAvailability

    public init(
        displayNameEditing: ProfileFeatureAvailability,
        webCheckout: ProfileFeatureAvailability = .unavailable(
            reason: "Внешнее оформление подписки не подтверждено для этой сборки"
        )
    ) {
        self.displayNameEditing = displayNameEditing
        self.webCheckout = webCheckout
    }

    public static let legacyObserved = ProfileRemoteCapabilities(
        displayNameEditing: .unavailable(
            reason: "Серверный контракт изменения имени пока не подтверждён. "
                + "Предыдущий клиент менял его только локально."
        ),
        webCheckout: .unavailable(
            reason: "Внешнее оформление подписки не подтверждено для этой сборки"
        )
    )
}

public enum ProfileRemoteError: Error, Equatable, Sendable {
    case usernameTaken
    case displayNameContractUnverified
    case animatedAvatarRequiresSubscription
    case malformedResponse
    case invalidIdentifier
    case currentSessionCannotBeRevoked
    case dataOwnershipNotConfigured
}

extension ProfileRemoteError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .usernameTaken:
            "Этот username уже занят"
        case .displayNameContractUnverified:
            "Изменение имени отключено до подтверждения серверного контракта"
        case .animatedAvatarRequiresSubscription:
            "Анимированный аватар доступен с подпиской Nexus Plus"
        case .malformedResponse:
            "Сервер вернул неподдерживаемый формат профиля"
        case .invalidIdentifier:
            "Серверный идентификатор имеет небезопасный формат"
        case .currentSessionCannotBeRevoked:
            "Нельзя отозвать текущую сессию с этого экрана"
        case .dataOwnershipNotConfigured:
            "Очистка отключена: владелец хранилища не подключён"
        }
    }
}

public enum ProfileInputPolicy {
    public static let usernameLength = 4...20
    public static let maximumDisplayNameLength = 100
    public static let maximumBioLength = 500
    public static let maximumStatusLength = 50

    public static func username(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard usernameLength.contains(value.count) else {
            throw NexusError.invalidInput(
                field: "username",
                message: "Username должен содержать от 4 до 20 символов"
            )
        }
        let isAllowed = value.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 48...57, 65...90, 95, 97...122: true
            default: false
            }
        }
        guard isAllowed else {
            throw NexusError.invalidInput(
                field: "username",
                message: "Допустимы только латинские буквы, цифры и _"
            )
        }
        return value
    }

    public static func displayName(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw NexusError.invalidInput(
                field: "display_name",
                message: "Введите имя"
            )
        }
        guard value.count <= maximumDisplayNameLength else {
            throw NexusError.invalidInput(
                field: "display_name",
                message: "Имя не может быть длиннее 100 символов"
            )
        }
        return value
    }

    public static func bio(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= maximumBioLength else {
            throw NexusError.invalidInput(
                field: "bio",
                message: "Описание не может быть длиннее 500 символов"
            )
        }
        return value
    }

    public static func status(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= maximumStatusLength else {
            throw NexusError.invalidInput(
                field: "status",
                message: "Статус не может быть длиннее 50 символов"
            )
        }
        return value
    }
}

public struct ProfileTwoFactorSetup: Equatable, Sendable {
    public let secret: String
    public let provisioningURL: URL

    public init(secret: String, provisioningURL: URL) throws {
        let cleanSecret = secret.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard (8...256).contains(cleanSecret.utf8.count),
              cleanSecret.unicodeScalars.allSatisfy({ scalar in
                  switch scalar.value {
                  case 50...55, 65...90, 97...122, 61: true
                  default: false
                  }
              })
        else { throw ProfileRemoteError.malformedResponse }

        let rawURL = provisioningURL.absoluteString
        guard !rawURL.isEmpty, rawURL.utf8.count <= 2_048,
              let components = URLComponents(
                  url: provisioningURL,
                  resolvingAgainstBaseURL: false
              ),
              components.scheme?.lowercased() == "otpauth",
              components.host?.lowercased() == "totp",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.fragment == nil
        else { throw ProfileRemoteError.malformedResponse }

        let secrets = (components.queryItems ?? []).compactMap { item in
            item.name.caseInsensitiveCompare("secret") == .orderedSame
                ? item.value : nil
        }
        guard secrets.count == 1,
              secrets[0].caseInsensitiveCompare(cleanSecret) == .orderedSame
        else { throw ProfileRemoteError.malformedResponse }

        self.secret = cleanSecret
        self.provisioningURL = provisioningURL
    }
}

public enum ProfileTwoFactorPolicy {
    public static func code(_ input: String) throws -> String {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.utf8.count == 6,
              clean.unicodeScalars.allSatisfy({ (48...57).contains($0.value) })
        else {
            throw NexusError.invalidInput(
                field: "code",
                message: "Введите шестизначный код из приложения-аутентификатора"
            )
        }
        return clean
    }
}

public enum AvatarMediaType: String, CaseIterable, Sendable {
    case jpeg = "image/jpeg"
    case png = "image/png"
    case webp = "image/webp"
    case gif = "image/gif"

    public var preferredFileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .webp: "webp"
        case .gif: "gif"
        }
    }

    public static func inferred(fromFileName fileName: String) -> Self {
        switch URL(fileURLWithPath: fileName).pathExtension.lowercased() {
        case "png": .png
        case "webp": .webp
        case "gif": .gif
        default: .jpeg
        }
    }
}

public struct AvatarUpload: Equatable, Sendable {
    public static let maximumByteCount = 25 * 1_024 * 1_024

    public let data: Data
    public let fileName: String
    public let mediaType: AvatarMediaType

    public init(
        data: Data,
        fileName: String,
        mediaType: AvatarMediaType? = nil
    ) throws {
        guard !data.isEmpty, data.count <= Self.maximumByteCount else {
            throw NexusError.invalidInput(
                field: "avatar",
                message: data.isEmpty
                    ? "Выбранное изображение пустое"
                    : "Аватар не может превышать 25 МБ"
            )
        }
        let lastComponent = URL(fileURLWithPath: fileName).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lastComponent.isEmpty,
              !lastComponent.contains("\r"),
              !lastComponent.contains("\n")
        else {
            throw NexusError.invalidInput(
                field: "avatar",
                message: "Некорректное имя файла"
            )
        }
        self.data = data
        self.fileName = lastComponent
        self.mediaType = mediaType ?? .inferred(fromFileName: lastComponent)
    }
}

public struct ProfilePhoto: Equatable, Sendable, Identifiable {
    public let id: String
    public let avatarURL: URL
    public let isCurrent: Bool
    public let createdAt: Date?

    public init(
        id: String,
        avatarURL: URL,
        isCurrent: Bool,
        createdAt: Date?
    ) {
        self.id = id
        self.avatarURL = avatarURL
        self.isCurrent = isCurrent
        self.createdAt = createdAt
    }
}

public struct ProfilePhotoMutationResult: Equatable, Sendable {
    public let avatarURL: URL?
    public let photo: ProfilePhoto?
    public let currentPhoto: ProfilePhoto?

    public init(
        avatarURL: URL? = nil,
        photo: ProfilePhoto? = nil,
        currentPhoto: ProfilePhoto? = nil
    ) {
        self.avatarURL = avatarURL
        self.photo = photo
        self.currentPhoto = currentPhoto
    }
}

public struct ProfileQRCode: Equatable, Sendable {
    public let value: String
    public let pngData: Data?
    public let imageURL: URL?

    public init(value: String, pngData: Data? = nil, imageURL: URL? = nil) {
        self.value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pngData = pngData
        self.imageURL = imageURL
    }
}

public enum ProfileSubscriptionPlan: String, Equatable, Sendable {
    case free
    case plus
    case businessCreator = "business_creator"
    case unverified

    public var title: String {
        switch self {
        case .free: "Базовый аккаунт"
        case .plus: "Nexus Plus"
        case .businessCreator: "Business / Creator"
        case .unverified: "Тариф не подтверждён"
        }
    }
}

public struct ProfileEntitlements: Equatable, Sendable {
    public let plan: ProfileSubscriptionPlan
    public let provider: String?
    public let productID: String?
    public let expiresAt: Date?
    public let maximumFileSizeBytes: Int64
    public let maximumBioLength: Int
    public let enabledCapabilities: Set<String>

    public init(
        plan: ProfileSubscriptionPlan,
        provider: String? = nil,
        productID: String? = nil,
        expiresAt: Date? = nil,
        maximumFileSizeBytes: Int64,
        maximumBioLength: Int,
        enabledCapabilities: Set<String> = []
    ) {
        self.plan = plan
        self.provider = provider
        self.productID = productID
        self.expiresAt = expiresAt
        self.maximumFileSizeBytes = max(0, maximumFileSizeBytes)
        self.maximumBioLength = max(0, maximumBioLength)
        self.enabledCapabilities = enabledCapabilities
    }

    public var hasPlus: Bool {
        plan == .plus || plan == .businessCreator
    }
    public var hasBusinessCreator: Bool { plan == .businessCreator }

    public func allows(_ capability: String) -> Bool {
        enabledCapabilities.contains(capability)
    }
}

public enum ProfileBillingPlan: String, Equatable, Sendable {
    case plus
    case businessCreator = "business_creator"
    case unspecified

    public var title: String {
        switch self {
        case .plus: "Nexus Plus"
        case .businessCreator: "Business / Creator"
        case .unspecified: "Подписка Nexus"
        }
    }
}

public struct ProfileBillingProduct: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let plan: ProfileBillingPlan
    public let details: String?
    public let priceText: String?
    public let billingPeriod: String?

    public init(
        id: String,
        title: String,
        plan: ProfileBillingPlan,
        details: String? = nil,
        priceText: String? = nil,
        billingPeriod: String? = nil
    ) {
        self.id = id
        self.title = title
        self.plan = plan
        self.details = details
        self.priceText = priceText
        self.billingPeriod = billingPeriod
    }
}

public struct ProfileAppLockState: Equatable, Sendable {
    public let isEnabled: Bool
    public let pinLength: Int

    public init(isEnabled: Bool, pinLength: Int) {
        self.isEnabled = isEnabled
        self.pinLength = pinLength == 6 ? 6 : 4
    }
}

public struct ProfileAppLockVerification: Equatable, Sendable {
    public let isValid: Bool
    public let state: ProfileAppLockState

    public init(isValid: Bool, state: ProfileAppLockState) {
        self.isValid = isValid
        self.state = state
    }
}

public enum ProfilePINPolicy {
    public static func validate(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count == 4 || value.count == 6,
              value.unicodeScalars.allSatisfy({ (48...57).contains($0.value) })
        else {
            throw NexusError.invalidInput(
                field: "pin",
                message: "Код-пароль должен состоять из 4 или 6 цифр"
            )
        }
        return value
    }
}

/// Account-scoped, device-local consent for biometric app unlock. Only a
/// boolean preference is stored here; PINs, tokens and biometric results are
/// never persisted.
public enum ProfileAppLockLocalPolicy {
    public static func biometricsEnabled(for userID: String) -> Bool {
        guard let key = key(for: userID) else { return false }
        return UserDefaults.standard.bool(forKey: key)
    }

    public static func setBiometricsEnabled(
        _ enabled: Bool,
        for userID: String
    ) {
        guard let key = key(for: userID) else { return }
        UserDefaults.standard.set(enabled, forKey: key)
    }

    private static func key(for userID: String) -> String? {
        guard NexusAccountIdentifierPolicy.isValid(userID) else { return nil }
        return "nexus.app-lock.biometrics.\(userID)"
    }
}

public enum SessionNotificationStatus: String, Equatable, Sendable {
    case enabled
    case browserNotEnabled = "browser_not_enabled"
    case permissionDenied = "permission_denied"
    case tokenUnavailable = "token_unavailable"
    case notEnabled = "not_enabled"
}

public struct ActiveSession: Equatable, Sendable, Identifiable {
    public let id: String
    public let deviceName: String
    public let deviceType: String
    public let ipAddress: String
    public let userAgent: String
    public let createdAt: Date?
    public let lastActiveAt: Date?
    public let hasPushToken: Bool
    public let notificationStatus: SessionNotificationStatus
    public let isCurrent: Bool

    public init(
        id: String,
        deviceName: String,
        deviceType: String,
        ipAddress: String,
        userAgent: String,
        createdAt: Date?,
        lastActiveAt: Date?,
        hasPushToken: Bool,
        notificationStatus: SessionNotificationStatus,
        isCurrent: Bool
    ) {
        self.id = id
        self.deviceName = deviceName
        self.deviceType = deviceType
        self.ipAddress = ipAddress
        self.userAgent = userAgent
        self.createdAt = createdAt
        self.lastActiveAt = lastActiveAt
        self.hasPushToken = hasPushToken
        self.notificationStatus = notificationStatus
        self.isCurrent = isCurrent
    }
}

public enum PrivacyVisibility: String, CaseIterable, Codable, Sendable {
    case everyone
    case contacts
    case nobody

    public var title: String {
        switch self {
        case .everyone: "Все"
        case .contacts: "Мои контакты"
        case .nobody: "Никто"
        }
    }
}

public enum PrivacyCategory: String, CaseIterable, Identifiable, Sendable {
    case lastSeen = "last_seen"
    case profilePhoto = "profile_photo"
    case bio
    case status
    case calls
    case groups
    case readReceipts = "read_receipts"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lastSeen: "Время посещения"
        case .profilePhoto: "Фото профиля"
        case .bio: "О себе"
        case .status: "Статус"
        case .calls: "Звонки"
        case .groups: "Группы и чаты"
        case .readReceipts: "Отчёты о прочтении"
        }
    }

    public var systemImage: String {
        switch self {
        case .lastSeen: "clock.fill"
        case .profilePhoto: "person.crop.circle.fill"
        case .bio: "info.circle.fill"
        case .status: "face.smiling.fill"
        case .calls: "phone.fill"
        case .groups: "person.2.fill"
        case .readReceipts: "checkmark.circle.fill"
        }
    }

    public var allowedValues: [PrivacyVisibility] {
        self == .groups ? [.everyone, .contacts] : PrivacyVisibility.allCases
    }
}

public struct PrivacySettings: Equatable, Sendable {
    public var lastSeen: PrivacyVisibility
    public var profilePhoto: PrivacyVisibility
    public var bio: PrivacyVisibility
    public var status: PrivacyVisibility
    public var calls: PrivacyVisibility
    public var groups: PrivacyVisibility
    public var readReceipts: PrivacyVisibility
    public var blockUnknown: Bool
    public var hideMyOnline: Bool

    public init(
        lastSeen: PrivacyVisibility = .everyone,
        profilePhoto: PrivacyVisibility = .everyone,
        bio: PrivacyVisibility = .everyone,
        status: PrivacyVisibility = .everyone,
        calls: PrivacyVisibility = .everyone,
        groups: PrivacyVisibility = .everyone,
        readReceipts: PrivacyVisibility = .everyone,
        blockUnknown: Bool = false,
        hideMyOnline: Bool = false
    ) {
        self.lastSeen = lastSeen
        self.profilePhoto = profilePhoto
        self.bio = bio
        self.status = status
        self.calls = calls
        self.groups = groups
        self.readReceipts = readReceipts
        self.blockUnknown = blockUnknown
        self.hideMyOnline = hideMyOnline
    }

    public subscript(category: PrivacyCategory) -> PrivacyVisibility {
        get {
            switch category {
            case .lastSeen: lastSeen
            case .profilePhoto: profilePhoto
            case .bio: bio
            case .status: status
            case .calls: calls
            case .groups: groups
            case .readReceipts: readReceipts
            }
        }
        set {
            switch category {
            case .lastSeen: lastSeen = newValue
            case .profilePhoto: profilePhoto = newValue
            case .bio: bio = newValue
            case .status: status = newValue
            case .calls: calls = newValue
            case .groups: groups = newValue
            case .readReceipts: readReceipts = newValue
            }
        }
    }

    public static let legacyDefaults = PrivacySettings()
}

public enum PrivacyChange: Equatable, Sendable {
    case visibility(category: PrivacyCategory, value: PrivacyVisibility)
    case blockUnknown(Bool)
    case hideMyOnline(Bool)
    case reset
}

public enum ProfileAppearance: String, CaseIterable, Identifiable, Sendable {
    case dark
    case light

    public var id: String { rawValue }
    public var title: String { self == .dark ? "Тёмная" : "Светлая" }
    public var systemImage: String { self == .dark ? "moon.fill" : "sun.max.fill" }
}

public enum ProfileLanguage: String, CaseIterable, Identifiable, Sendable {
    case russian = "ru"
    case english = "en"

    public var id: String { rawValue }
    public var title: String { self == .russian ? "Русский" : "English" }
}

public struct ProfileLocalPreferences: Equatable, Sendable {
    public var appearance: ProfileAppearance
    public var language: ProfileLanguage

    public init(
        appearance: ProfileAppearance = .dark,
        language: ProfileLanguage = .russian
    ) {
        self.appearance = appearance
        self.language = language
    }
}

public enum ProfileDataCategory: String, CaseIterable, Identifiable, Sendable {
    case messageCache
    case chatCache
    case temporaryFiles
    case documentsAndMedia

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .messageCache: "Кэш сообщений"
        case .chatCache: "Кэш чатов"
        case .temporaryFiles: "Временные файлы"
        case .documentsAndMedia: "Документы и медиа"
        }
    }

    public var systemImage: String {
        switch self {
        case .messageCache: "message.fill"
        case .chatCache: "bubble.left.and.bubble.right.fill"
        case .temporaryFiles: "folder.fill"
        case .documentsAndMedia: "doc.fill"
        }
    }
}

public struct ProfileDataItem: Equatable, Sendable, Identifiable {
    public var id: ProfileDataCategory { category }
    public let category: ProfileDataCategory
    public let byteCount: Int64
    public let canClear: Bool

    public init(
        category: ProfileDataCategory,
        byteCount: Int64,
        canClear: Bool
    ) {
        self.category = category
        self.byteCount = max(0, byteCount)
        self.canClear = canClear
    }
}

public struct ProfileDataSnapshot: Equatable, Sendable {
    public let items: [ProfileDataItem]

    public init(items: [ProfileDataItem]) {
        self.items = items
    }

    public var totalByteCount: Int64 {
        items.reduce(0) { partial, item in
            let (sum, overflow) = partial.addingReportingOverflow(item.byteCount)
            return overflow ? Int64.max : sum
        }
    }
}

public struct ProfileDataClearResult: Equatable, Sendable {
    public let clearedCategories: Set<ProfileDataCategory>
    public let failedCategories: Set<ProfileDataCategory>
    /// Delta of measured account-owned categories, not a claim about free
    /// device storage or SQLite's physical file size. Nil means remeasurement failed.
    public let measuredReduction: Int64?
}

public enum ProfileLoadPhase: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(message: String)
}
