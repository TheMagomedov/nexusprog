import Foundation
import NexusDomain

public protocol BotExperienceService: Sendable {
    func fetchPresentation(chatID: ChatID) async throws -> BotPresentation
    func startBot(chatID: ChatID) async throws -> BotActionReceipt
    func perform(
        action: BotAction,
        chatID: ChatID
    ) async throws -> BotActionReceipt
    func fetchApplication(
        applicationID: String,
        chatID: ChatID,
        style: BotWebPresentationStyle
    ) async throws -> BotWebApplicationDescriptor
}

/// Production boundary for the Figma bot surfaces.
///
/// No bot/start/command/Mini App endpoint is present in the verified Nexus
/// backend contract. This adapter therefore performs no request and always
/// fails explicitly. Wiring guessed legacy paths here would create both a
/// security issue and a false-success production experience.
public struct ProductionBotExperienceService: BotExperienceService, Sendable {
    public init() {}

    public func fetchPresentation(
        chatID: ChatID
    ) async throws -> BotPresentation {
        _ = chatID
        throw BotExperienceError.unavailable(.descriptor)
    }

    public func startBot(chatID: ChatID) async throws -> BotActionReceipt {
        _ = chatID
        throw BotExperienceError.unavailable(.start)
    }

    public func perform(
        action: BotAction,
        chatID: ChatID
    ) async throws -> BotActionReceipt {
        _ = action
        _ = chatID
        throw BotExperienceError.unavailable(.command)
    }

    public func fetchApplication(
        applicationID: String,
        chatID: ChatID,
        style: BotWebPresentationStyle
    ) async throws -> BotWebApplicationDescriptor {
        _ = applicationID
        _ = chatID
        throw BotExperienceError.unavailable(
            style == .browser ? .webApplication : .miniApplication
        )
    }
}

#if DEBUG
/// Deterministic debug/test adapter. It is intentionally absent from Release
/// builds and cannot become a production fallback.
public actor DebugBotExperienceService: BotExperienceService {
    private let presentation: BotPresentation
    private let applications: [String: BotWebApplicationDescriptor]
    private var sequence = 0

    public init(
        presentation: BotPresentation,
        applications: [String: BotWebApplicationDescriptor] = [:]
    ) {
        self.presentation = presentation
        self.applications = applications
    }

    public func fetchPresentation(chatID: ChatID) async throws
        -> BotPresentation
    {
        guard chatID == presentation.chatID else {
            throw BotExperienceError.unavailable(.descriptor)
        }
        return presentation
    }

    public func startBot(chatID: ChatID) async throws -> BotActionReceipt {
        guard chatID == presentation.chatID else {
            throw BotExperienceError.unavailable(.start)
        }
        return nextReceipt(prefix: "debug-start")
    }

    public func perform(
        action: BotAction,
        chatID: ChatID
    ) async throws -> BotActionReceipt {
        guard chatID == presentation.chatID,
              presentation.actionLayout.actions.contains(where: {
                  $0.id == action.id
              }) || presentation.commands.contains(where: {
                  $0.id == action.id
              })
        else { throw BotExperienceError.unavailable(.command) }
        return nextReceipt(prefix: "debug-command")
    }

    public func fetchApplication(
        applicationID: String,
        chatID: ChatID,
        style: BotWebPresentationStyle
    ) async throws -> BotWebApplicationDescriptor {
        guard chatID == presentation.chatID,
              let application = applications[applicationID],
              application.style == style
        else {
            throw BotExperienceError.unavailable(
                style == .browser ? .webApplication : .miniApplication
            )
        }
        try BotWebSecurityPolicy.validate(application)
        return application
    }

    private func nextReceipt(prefix: String) -> BotActionReceipt {
        sequence += 1
        return BotActionReceipt(
            operationID: "\(prefix)-\(sequence)",
            acceptedAt: Date(timeIntervalSince1970: TimeInterval(sequence))
        )
    }
}

public enum BotExperienceFixtures {
    public static let catchNews: BotPresentation = {
        let write = BotAction(
            id: "write",
            title: "✍️ Write",
            intent: .command("/write")
        )
        let about = BotAction(
            id: "about",
            title: "ℹ️ About",
            intent: .command("/about")
        )
        let unsubscribe = BotAction(
            id: "unsubscribe",
            title: "⛔ Unsubscribe",
            role: .destructive,
            intent: .command("/unsubscribe")
        )
        return BotPresentation(
            id: BotID(rawValue: "fixture-catch-news"),
            chatID: ChatID("fixture-catch-news-chat"),
            displayName: "Nexus News",
            username: "nexus_news",
            about: "Главные новости и обновления Nexus — прямо в этом чате.",
            isVerified: true,
            actionLayout: BotActionLayout(rows: [
                [write],
                [about, unsubscribe],
            ]),
            commands: [write, about, unsubscribe]
        )
    }()
}
#endif
