import Foundation
import NexusDomain

/// Server-stable identifier for a bot. It must come from the Nexus contract;
/// the client never derives it from a display name or a row index.
public struct BotID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public enum BotExperienceCapability: String, CaseIterable, Sendable {
    case descriptor
    case start
    case command
    case webApplication
    case miniApplication
    case profileAction
}

public enum BotExperienceError: Error, Equatable, Sendable {
    case unavailable(BotExperienceCapability)
    case invalidApplicationURL
    case disallowedApplicationHost
    case blockedNavigation
    case malformedPresentation
}

extension BotExperienceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .unavailable(capability):
            "Серверная возможность \(capability.rawValue) пока недоступна"
        case .invalidApplicationURL:
            "Приложение передало небезопасный адрес"
        case .disallowedApplicationHost:
            "Домен приложения не разрешён сервером"
        case .blockedNavigation:
            "Переход заблокирован политикой безопасности Nexus"
        case .malformedPresentation:
            "Сервер вернул некорректное описание бота"
        }
    }
}

public enum BotActionRole: String, Codable, Equatable, Sendable {
    case standard
    case destructive
}

public enum BotActionIntent: Equatable, Hashable, Sendable {
    case start
    case command(String)
    case webApplication(applicationID: String)
    case miniApplication(applicationID: String)
}

public struct BotAction: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let icon: String?
    public let role: BotActionRole
    public let intent: BotActionIntent

    public init(
        id: String,
        title: String,
        icon: String? = nil,
        role: BotActionRole = .standard,
        intent: BotActionIntent
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.role = role
        self.intent = intent
    }
}

/// A row-major keyboard model. IDs are server-owned and remain stable while
/// the keyboard changes shape or moves between inline and detached surfaces.
public struct BotActionLayout: Equatable, Sendable {
    public let rows: [[BotAction]]

    public init(rows: [[BotAction]]) {
        self.rows = rows
    }

    public var actions: [BotAction] { rows.flatMap { $0 } }

    public var hasUniqueStableIDs: Bool {
        Set(actions.map(\.id)).count == actions.count
            && actions.allSatisfy { !$0.id.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty }
    }
}

public struct BotMediaPreview: Equatable, Identifiable, Sendable {
    public let id: String
    public let thumbnailURL: URL
    public let duration: TimeInterval?

    public init(
        id: String,
        thumbnailURL: URL,
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.thumbnailURL = thumbnailURL
        self.duration = duration
    }
}

public struct BotPresentation: Equatable, Identifiable, Sendable {
    public let id: BotID
    public let chatID: ChatID
    public let displayName: String
    public let username: String?
    public let about: String
    public let isVerified: Bool
    public let avatarURL: URL?
    public let introductionArtworkURL: URL?
    public let actionLayout: BotActionLayout
    public let commands: [BotAction]
    public let previews: [BotMediaPreview]
    public let applicationID: String?

    public init(
        id: BotID,
        chatID: ChatID,
        displayName: String,
        username: String? = nil,
        about: String,
        isVerified: Bool = false,
        avatarURL: URL? = nil,
        introductionArtworkURL: URL? = nil,
        actionLayout: BotActionLayout = BotActionLayout(rows: []),
        commands: [BotAction] = [],
        previews: [BotMediaPreview] = [],
        applicationID: String? = nil
    ) {
        self.id = id
        self.chatID = chatID
        self.displayName = displayName
        self.username = username
        self.about = about
        self.isVerified = isVerified
        self.avatarURL = avatarURL
        self.introductionArtworkURL = introductionArtworkURL
        self.actionLayout = actionLayout
        self.commands = commands
        self.previews = previews
        self.applicationID = applicationID
    }
}

public enum BotWebPresentationStyle: String, Codable, Sendable {
    case browser
    case miniApplication
}

/// A launch descriptor must be server-signed/verified by the future backend
/// adapter before it reaches the renderer. `allowedHosts` is intentionally
/// explicit; redirects are not granted trust merely because the first URL was
/// HTTPS.
public struct BotWebApplicationDescriptor: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let launchURL: URL
    public let allowedHosts: Set<String>
    public let style: BotWebPresentationStyle

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        launchURL: URL,
        allowedHosts: Set<String>,
        style: BotWebPresentationStyle
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.launchURL = launchURL
        self.allowedHosts = Set(allowedHosts.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        self.style = style
    }
}

public struct BotActionReceipt: Equatable, Sendable {
    public let operationID: String
    public let acceptedAt: Date

    public init(operationID: String, acceptedAt: Date) {
        self.operationID = operationID
        self.acceptedAt = acceptedAt
    }
}

public enum BotWebSecurityPolicy {
    /// Nexus never injects an access token, cookies, or a guessed endpoint into
    /// a bot URL. Only the exact HTTPS host authorized by the descriptor may
    /// become a top-level navigation.
    public static func validate(
        _ descriptor: BotWebApplicationDescriptor
    ) throws {
        guard !descriptor.id.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty,
              let components = URLComponents(
                  url: descriptor.launchURL,
                  resolvingAgainstBaseURL: false
              ),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              !isLocalHost(host)
        else {
            throw BotExperienceError.invalidApplicationURL
        }

        guard descriptor.allowedHosts.contains(host) else {
            throw BotExperienceError.disallowedApplicationHost
        }
    }

    public static func allowsNavigation(
        to url: URL,
        descriptor: BotWebApplicationDescriptor
    ) -> Bool {
        guard let components = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        ),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              !isLocalHost(host)
        else { return false }
        return descriptor.allowedHosts.contains(host)
    }

    private static func isLocalHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: CharacterSet(
            charactersIn: "[]"
        ))
        if normalized == "localhost" || normalized == "::1"
            || normalized.hasSuffix(".local")
        {
            return true
        }
        let octets = normalized.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        if octets[0] == 10 || octets[0] == 127 { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 172 && (16 ... 31).contains(octets[1]) { return true }
        return false
    }
}
