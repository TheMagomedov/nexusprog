import Foundation
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Bot and Mini App client contract")
struct BotExperienceContractTests {
    private let chatID = ChatID("bot-chat")

    @Test("Production adapter fails closed for every unverified capability")
    func productionNeverReturnsMockSuccess() async {
        let service = ProductionBotExperienceService()
        let command = BotAction(
            id: "about",
            title: "About",
            intent: .command("/about")
        )

        await #expect(throws: BotExperienceError.unavailable(.descriptor)) {
            try await service.fetchPresentation(chatID: chatID)
        }
        await #expect(throws: BotExperienceError.unavailable(.start)) {
            try await service.startBot(chatID: chatID)
        }
        await #expect(throws: BotExperienceError.unavailable(.command)) {
            try await service.perform(action: command, chatID: chatID)
        }
        await #expect(throws: BotExperienceError.unavailable(.webApplication)) {
            try await service.fetchApplication(
                applicationID: "web",
                chatID: chatID,
                style: .browser
            )
        }
        await #expect(throws: BotExperienceError.unavailable(.miniApplication)) {
            try await service.fetchApplication(
                applicationID: "mini",
                chatID: chatID,
                style: .miniApplication
            )
        }
    }

    @Test("Only exact allowlisted HTTPS hosts pass validation")
    func strictHTTPSPolicy() throws {
        let valid = application(
            url: "https://apps.nexus-corp.ru/news?theme=dark",
            allowedHosts: ["APPS.NEXUS-CORP.RU"]
        )

        try BotWebSecurityPolicy.validate(valid)
        #expect(BotWebSecurityPolicy.allowsNavigation(
            to: try #require(URL(string: "https://apps.nexus-corp.ru/next")),
            descriptor: valid
        ))
        #expect(!BotWebSecurityPolicy.allowsNavigation(
            to: try #require(URL(string: "https://redirect.example/next")),
            descriptor: valid
        ))
        #expect(!BotWebSecurityPolicy.allowsNavigation(
            to: try #require(URL(string: "http://apps.nexus-corp.ru/next")),
            descriptor: valid
        ))
    }

    @Test(
        "HTTP, credentials, nonstandard ports, localhost and private IPs are rejected",
        arguments: [
            "http://apps.nexus-corp.ru",
            "https://user:secret@apps.nexus-corp.ru",
            "https://apps.nexus-corp.ru:8443",
            "https://localhost",
            "https://127.0.0.1",
            "https://10.0.0.4",
            "https://172.16.4.2",
            "https://192.168.1.2",
        ]
    )
    func unsafeURLRejected(rawURL: String) throws {
        let descriptor = application(url: rawURL, allowedHosts: [
            URL(string: rawURL)?.host ?? "localhost",
        ])
        #expect(throws: BotExperienceError.invalidApplicationURL) {
            try BotWebSecurityPolicy.validate(descriptor)
        }
    }

    @Test("HTTPS launch host must be present in the server allowlist")
    func launchHostMustBeAllowlisted() {
        let descriptor = application(
            url: "https://apps.nexus-corp.ru",
            allowedHosts: ["cdn.nexus-corp.ru"]
        )
        #expect(throws: BotExperienceError.disallowedApplicationHost) {
            try BotWebSecurityPolicy.validate(descriptor)
        }
    }

    @Test("Bot keyboards require unique nonempty server IDs")
    func stableActionIDs() {
        let first = BotAction(
            id: "write",
            title: "Write",
            intent: .command("/write")
        )
        let second = BotAction(
            id: "about",
            title: "About",
            intent: .command("/about")
        )
        #expect(BotActionLayout(rows: [[first], [second]]).hasUniqueStableIDs)
        #expect(!BotActionLayout(rows: [[first, first]]).hasUniqueStableIDs)
        #expect(!BotActionLayout(rows: [[BotAction(
            id: "   ",
            title: "Invalid",
            intent: .command("/invalid")
        )]]).hasUniqueStableIDs)
    }

    private func application(
        url: String,
        allowedHosts: Set<String>
    ) -> BotWebApplicationDescriptor {
        BotWebApplicationDescriptor(
            id: "news",
            title: "Nexus News",
            launchURL: URL(string: url)!,
            allowedHosts: allowedHosts,
            style: .miniApplication
        )
    }
}

@Suite("Bot experience presentation store")
@MainActor
struct BotExperienceStoreTests {
    @Test("Production Start displays unavailable and never accepted")
    func productionStartIsExplicitlyUnavailable() async {
        let presentation = BotPresentation(
            id: BotID(rawValue: "news"),
            chatID: ChatID("news-chat"),
            displayName: "Nexus News",
            about: "News"
        )
        let store = BotExperienceStore(presentation: presentation)

        store.start()
        #expect(await eventually {
            if case .unavailable(actionID: "start", _) = store.actionState {
                return true
            }
            return false
        })
        if case .accepted = store.actionState {
            Issue.record("Production adapter returned a false Start success")
        }
    }

    #if DEBUG
    @Test("Debug application fixture is deterministic and validated before presentation")
    func debugApplicationPresentation() async throws {
        let open = BotAction(
            id: "open",
            title: "Open App",
            intent: .miniApplication(applicationID: "news-app")
        )
        let presentation = BotPresentation(
            id: BotID(rawValue: "news"),
            chatID: ChatID("news-chat"),
            displayName: "Nexus News",
            about: "News",
            actionLayout: BotActionLayout(rows: [[open]]),
            applicationID: "news-app"
        )
        let application = BotWebApplicationDescriptor(
            id: "news-app",
            title: "Nexus News",
            launchURL: try #require(URL(string: "https://apps.nexus-corp.ru")),
            allowedHosts: ["apps.nexus-corp.ru"],
            style: .miniApplication
        )
        let service = DebugBotExperienceService(
            presentation: presentation,
            applications: [application.id: application]
        )
        let store = BotExperienceStore(
            presentation: presentation,
            service: service
        )

        store.execute(open)
        #expect(await eventually { store.presentedApplication == application })
        #expect(store.actionState == .idle)
    }
    #endif

    private func eventually(
        attempts: Int = 100,
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        for _ in 0 ..< attempts {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }
}
