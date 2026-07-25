import Foundation

/// The four notification categories in the authoritative 2026-07-15 backend
/// contract. There is no separate master wire field: it is derived locally.
public struct NotificationSettings: Codable, Equatable, Sendable {
    public let messages: Bool
    public let calls: Bool
    public let channels: Bool
    public let mentions: Bool

    public init(
        messages: Bool = true,
        calls: Bool = true,
        channels: Bool = true,
        mentions: Bool = true
    ) {
        self.messages = messages
        self.calls = calls
        self.channels = channels
        self.mentions = mentions
    }

    public static let allEnabled = NotificationSettings()
    public static let allDisabled = NotificationSettings(
        messages: false,
        calls: false,
        channels: false,
        mentions: false
    )

    public var anyEnabled: Bool {
        messages || calls || channels || mentions
    }

    public func isEnabled(_ category: NotificationCategory) -> Bool {
        switch category {
        case .messages: messages
        case .calls: calls
        case .channels: channels
        case .mentions: mentions
        }
    }

    public func setting(
        _ category: NotificationCategory,
        enabled: Bool
    ) -> NotificationSettings {
        NotificationSettings(
            messages: category == .messages ? enabled : messages,
            calls: category == .calls ? enabled : calls,
            channels: category == .channels ? enabled : channels,
            mentions: category == .mentions ? enabled : mentions
        )
    }

    private enum CodingKeys: String, CodingKey {
        case messages
        case calls
        case channels
        case mentions
    }
}

public enum NotificationCategory: String, CaseIterable, Identifiable,
    Sendable
{
    case messages
    case calls
    case channels
    case mentions

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .messages: "Личные сообщения"
        case .calls: "Звонки"
        case .channels: "Каналы"
        case .mentions: "Упоминания"
        }
    }

    public var subtitle: String {
        switch self {
        case .messages: "Новые сообщения в личных чатах"
        case .calls: "Входящие аудио- и видеозвонки"
        case .channels: "Новые публикации каналов"
        case .mentions: "Когда вас упоминают в разговоре"
        }
    }

    public var systemImage: String {
        switch self {
        case .messages: "message.fill"
        case .calls: "phone.fill"
        case .channels: "megaphone.fill"
        case .mentions: "at"
        }
    }
}

public enum NotificationSettingsSource: Equatable, Sendable {
    case remote
    case cache
    case defaults
}

public struct NotificationSettingsLoadResult: Equatable, Sendable {
    public let settings: NotificationSettings
    public let source: NotificationSettingsSource
    public let warning: String?

    public init(
        settings: NotificationSettings,
        source: NotificationSettingsSource,
        warning: String? = nil
    ) {
        self.settings = settings
        self.source = source
        self.warning = warning
    }
}

public enum NotificationSettingsPhase: Equatable, Sendable {
    case idle
    case loading
    case loaded
}

public enum NotificationSettingsRemoteError: Error, Equatable, Sendable {
    case malformedResponse
    case responseTooLarge
}

extension NotificationSettingsRemoteError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .malformedResponse:
            "Сервер вернул неподдерживаемые настройки уведомлений"
        case .responseTooLarge:
            "Ответ настроек уведомлений превышает безопасный размер"
        }
    }
}
