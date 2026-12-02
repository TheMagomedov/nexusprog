import Foundation
import SwiftUI
import NexusCore
import NexusDomain
import NexusNetworking
import NexusSecurity
import NexusFeed
import NexusPersistence
import NexusServerFeed

private struct Fixture: Decodable { let port: UInt16; let token: String; let run: UUID }
private enum SetupFailure: Error { case invalidFixture }

@main struct PersonalPostHost: App {
    @State private var reader: NexusFeedStore?
    private let setupError: Bool

    init() {
        do {
            let fm = FileManager.default
            let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let config = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: caches.appendingPathComponent("qa-current.json")))
            guard config.port > 0, config.token.utf8.count >= 32 else { throw SetupFailure.invalidFixture }
            let origin = URL(string: "http://127.0.0.1:\(config.port)/api")!
            let environment = try AppEnvironment(restBaseURL: origin, realtimeURL: origin, callSignalingURL: origin, isProduction: false)
            let sessionConfig = URLSessionConfiguration.ephemeral
            sessionConfig.httpCookieStorage = nil
            sessionConfig.urlCache = nil
            sessionConfig.urlCredentialStorage = nil
            sessionConfig.connectionProxyDictionary = [:]
            sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
            sessionConfig.timeoutIntervalForResource = 20
            let owner = "10000000-0000-4000-8000-000000000001"
            let account = AccountID(owner)
            let vault = InMemoryCredentialVault(tokens: [account: TokenPair(accessToken: config.token, refreshToken: UUID().uuidString)], activeAccountID: account)
            let http = LiveAPIClient(environment: environment, session: URLSession(configuration: sessionConfig), vault: vault)
            let scoped = AccountScopedHTTPClient(base: http, accountID: account)
            let documents = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let directory = documents.appendingPathComponent(config.run.uuidString.lowercased(), isDirectory: true)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let db = try NexusDatabase(path: directory.appendingPathComponent("account.sqlite").path)
            let repo = AuthenticatedFeed.makeRepository(
                context: FeedContext(accountID: owner, userID: owner, displayName: "Post Composer QA"),
                client: scoped, database: db,
                activeAccountID: { await vault.activeAccountID() }, isCurrent: { true }
            )
            _reader = State(initialValue: NexusFeedStore(repository: repo, pageSize: 20))
            setupError = false
        } catch {
            _reader = State(initialValue: nil)
            setupError = true
        }
    }

    var body: some Scene {
        WindowGroup {
            if let reader {
                NavigationStack { NexusFeedView(store: reader) }
                    .environment(\.locale, Locale(identifier: "en_US"))
                    .preferredColorScheme(.light)
            } else if setupError {
                Text("Fixture setup failed").accessibilityIdentifier("qa-setup-error")
            }
        }
    }
}
