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
            url: "https://APPS.NEXUS-CORP.RU/news?theme=dark",
            allowedHosts: ["  APPS.NEXUS-CORP.RU  "]
        )

        try BotWebSecurityPolicy.validate(valid)
        #expect(valid.allowedHosts == ["apps.nexus-corp.ru"])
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
        for rawURL in [
            "javascript:alert(1)",
            "data:text/html,unsafe",
            "file:///private/etc/passwd",
            "mailto:security@nexus-corp.ru",
        ] {
            #expect(!BotWebSecurityPolicy.allowsNavigation(
                to: try #require(URL(string: rawURL)),
                descriptor: valid
            ))
        }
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
            "https://169.254.1.2",
            "https://0.0.0.0",
            "https://100.64.0.1",
            "https://198.18.0.1",
            "https://224.0.0.1",
            "https://240.0.0.1",
            "https://8.8.8.8",
            "https://127.1",
            "https://2130706433",
            "https://0x7f000001",
            "https://0177.0.0.1",
            "https://[::]",
            "https://[::1]",
            "https://[fe80::1]",
            "https://[fc00::1]",
            "https://[::ffff:127.0.0.1]",
            "https://apps.nexus-corp.ru.",
            "https://éxample.com",
            "https://xn--xample-9ua.com",
            "https://*.nexus-corp.ru",
            "https://service.local",
            "https://service.test",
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

    @Test("Malformed or unbounded allowlists fail as server presentation data")
    func malformedAllowlistRejected() throws {
        let validURL = "https://apps.nexus-corp.ru"
        let invalidSets: [Set<String>] = [
            [],
            ["*.nexus-corp.ru"],
            ["apps.nexus-corp.ru", "127.0.0.1"],
            ["apps.nexus-corp.ru", "éxample.com"],
            ["apps.nexus-corp.ru", "xn--xample-9ua.com"],
            ["apps.nexus-corp.ru."],
            [String(repeating: "a", count: 64) + ".nexus-corp.ru"],
            Set((0 ... BotWebSecurityPolicy.maximumAllowedHostCount).map {
                "app-\($0).nexus-corp.ru"
            }),
        ]

        for allowedHosts in invalidSets {
            let descriptor = application(
                url: validURL,
                allowedHosts: allowedHosts
            )
            #expect(throws: BotExperienceError.malformedPresentation) {
                try BotWebSecurityPolicy.validate(descriptor)
            }
            #expect(!BotWebSecurityPolicy.allowsNavigation(
                to: try #require(URL(string: validURL)),
                descriptor: descriptor
            ))
        }
    }

    @Test("Launch descriptor and URL byte bounds fail before presentation")
    func descriptorBounds() {
        let oversizedID = BotWebApplicationDescriptor(
            id: String(
                repeating: "a",
                count: BotWebSecurityPolicy.maximumDescriptorIDUTF8Bytes + 1
            ),
            title: "Oversized",
            launchURL: URL(string: "https://apps.nexus-corp.ru")!,
            allowedHosts: ["apps.nexus-corp.ru"],
            style: .browser
        )
        #expect(throws: BotExperienceError.malformedPresentation) {
            try BotWebSecurityPolicy.validate(oversizedID)
        }

        let oversizedURL = application(
            url: "https://apps.nexus-corp.ru/?q=" + String(
                repeating: "a",
                count: BotWebSecurityPolicy.maximumLaunchURLUTF8Bytes
            ),
            allowedHosts: ["apps.nexus-corp.ru"]
        )
        #expect(throws: BotExperienceError.invalidApplicationURL) {
            try BotWebSecurityPolicy.validate(oversizedURL)
        }
    }

    @Test("Main-frame policy permits only allowlisted HTML without downloads")
    func topLevelResponsePolicy() throws {
        let descriptor = application(
            url: "https://apps.nexus-corp.ru",
            allowedHosts: ["apps.nexus-corp.ru"]
        )
        let allowedURL = try #require(URL(
            string: "https://apps.nexus-corp.ru/redirected"
        ))

        #expect(BotWebSecurityPolicy.allowsTopLevelResponse(
            url: allowedURL,
            statusCode: 200,
            mimeType: "text/html",
            canShowMIMEType: true,
            contentDisposition: nil,
            descriptor: descriptor
        ))
        #expect(BotWebSecurityPolicy.allowsTopLevelResponse(
            url: allowedURL,
            statusCode: 302,
            mimeType: "APPLICATION/XHTML+XML",
            canShowMIMEType: true,
            contentDisposition: "inline; filename=app.xhtml",
            descriptor: descriptor
        ))

        let rejected: [(URL, Int, String?, Bool, String?)] = [
            (URL(string: "https://redirect.example/app")!, 200, "text/html", true, nil),
            (allowedURL, 199, "text/html", true, nil),
            (allowedURL, 400, "text/html", true, nil),
            (allowedURL, 200, "application/pdf", true, nil),
            (allowedURL, 200, "text/html", false, nil),
            (allowedURL, 200, nil, true, nil),
            (allowedURL, 200, "text/html", true, "ATTACHMENT; filename=app.html"),
            (allowedURL, 200, "text/html", true, "inline, attachment"),
            (
                allowedURL,
                200,
                "text/html",
                true,
                String(
                    repeating: "a",
                    count: BotWebSecurityPolicy
                        .maximumContentDispositionUTF8Bytes + 1
                )
            ),
        ]
        for value in rejected {
            #expect(!BotWebSecurityPolicy.allowsTopLevelResponse(
                url: value.0,
                statusCode: value.1,
                mimeType: value.2,
                canShowMIMEType: value.3,
                contentDisposition: value.4,
                descriptor: descriptor
            ))
        }
    }

    @Test("Only platform server trust receives default auth handling")
    func credentialChallengesFailClosed() {
        #expect(BotWebSecurityPolicy.allowsDefaultAuthenticationHandling(
            method: NSURLAuthenticationMethodServerTrust
        ))
        for method in [
            NSURLAuthenticationMethodDefault,
            NSURLAuthenticationMethodHTTPBasic,
            NSURLAuthenticationMethodHTTPDigest,
            NSURLAuthenticationMethodNTLM,
            NSURLAuthenticationMethodClientCertificate,
        ] {
            #expect(!BotWebSecurityPolicy.allowsDefaultAuthenticationHandling(
                method: method
            ))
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

    @Test("Bot and Mini App errors use closed client-owned copy")
    func userFacingErrorBoundary() throws {
        #expect(BotExperienceStore.userFacingMessage(
            for: BotExperienceError.unavailable(.miniApplication)
        ) == "Сервис временно недоступен. Попробуйте позже.")
        #expect(BotExperienceStore.userFacingMessage(
            for: BotExperienceError.invalidApplicationURL
        ) == "Это действие сейчас недоступно.")
        #expect(BotExperienceStore.userFacingMessage(
            for: BotExperienceError.disallowedApplicationHost
        ) == "Это действие сейчас недоступно.")
        #expect(BotExperienceStore.userFacingMessage(
            for: BotExperienceError.blockedNavigation
        ) == "Это действие сейчас недоступно.")
        #expect(BotExperienceStore.userFacingMessage(
            for: BotExperienceError.malformedPresentation
        ) == "Не удалось обработать ответ сервера.")
        #expect(BotExperienceStore.userFacingMessage(
            for: URLError(.notConnectedToInternet)
        ) == "Нет подключения. Проверьте интернет и повторите.")

        let sensitive = try #require(BotExperienceStore.userFacingMessage(
            for: SensitiveBotLocalizedError()
        ))
        #expect(
            sensitive == "Не удалось выполнить действие. Попробуйте ещё раз."
        )
        #expect(!sensitive.contains("client_secret"))
        #expect(!sensitive.contains("internal.nexus.test"))
        #expect(BotExperienceStore.userFacingMessage(
            for: CancellationError()
        ) == nil)
    }

    @Test("Profile action unavailability uses the same safe boundary")
    func profileActionUsesSafeBoundary() {
        let presentation = BotPresentation(
            id: BotID(rawValue: "news"),
            chatID: ChatID("news-chat"),
            displayName: "Nexus News",
            about: "News"
        )
        let store = BotExperienceStore(presentation: presentation)

        store.presentProfileActionUnavailable(actionID: "edit")

        #expect(store.actionState == .unavailable(
            actionID: "edit",
            message: "Сервис временно недоступен. Попробуйте позже."
        ))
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

private struct SensitiveBotLocalizedError: LocalizedError {
    var errorDescription: String? {
        "client_secret=hidden at https://internal.nexus.test/launch"
    }
}
