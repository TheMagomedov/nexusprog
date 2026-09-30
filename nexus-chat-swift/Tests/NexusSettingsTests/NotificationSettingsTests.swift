import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusSettings

@Suite("Notification settings parity")
struct NotificationSettingsTests {
    private let enabledJSON = Data(
        #"{"messages":true,"calls":true,"channels":true,"mentions":true}"#.utf8
    )

    @Test("GET uses the exact authenticated account-scoped contract")
    func exactLoadRequest() async throws {
        let accountID = AccountID("account-a")
        let base = RecordingNotificationHTTPClient(responses: [
            HTTPResponse(statusCode: 200, headers: [:], body: enabledJSON),
        ])
        let api = LiveNotificationSettingsRemoteAPI(
            client: AccountScopedHTTPClient(base: base, accountID: accountID)
        )

        let value = try await api.load()
        #expect(value == .allEnabled)

        let request = try #require(await base.requests.first)
        #expect(request.method == .get)
        #expect(request.path == "/users/me/notification-settings")
        #expect(request.requiresAuthentication)
        #expect(request.allowsAuthenticationRetry)
        #expect(request.expectedAccountID == accountID)
        #expect(request.body == nil)
        #expect(request.query.isEmpty)
    }

    @Test("PUT sends exactly the four backend boolean fields")
    func exactUpdateJSON() async throws {
        let accountID = AccountID("account-put")
        let returned = NotificationSettings(
            messages: false,
            calls: true,
            channels: false,
            mentions: true
        )
        let responseBody = try JSONEncoder().encode(returned)
        let base = RecordingNotificationHTTPClient(responses: [
            HTTPResponse(statusCode: 200, headers: [:], body: responseBody),
        ])
        let api = LiveNotificationSettingsRemoteAPI(
            client: AccountScopedHTTPClient(base: base, accountID: accountID)
        )

        #expect(try await api.update(returned) == returned)
        let request = try #require(await base.requests.first)
        #expect(request.method == .put)
        #expect(request.path == "/users/me/notification-settings")
        #expect(request.headers["Content-Type"] == "application/json")
        #expect(request.requiresAuthentication)
        #expect(request.allowsAuthenticationRetry)
        #expect(request.expectedAccountID == accountID)

        let requestBody = try #require(request.body)
        let decodedObject = try JSONSerialization.jsonObject(with: requestBody)
        let object = try #require(decodedObject as? [String: Any])
        #expect(Set(object.keys) == [
            "messages", "calls", "channels", "mentions",
        ])
        #expect(object["messages"] as? Bool == false)
        #expect(object["calls"] as? Bool == true)
        #expect(object["channels"] as? Bool == false)
        #expect(object["mentions"] as? Bool == true)
    }

    @Test("Decoder requires all booleans and enforces the response bound")
    func strictBoundedDecoder() async {
        let missingField = Data(
            #"{"messages":true,"calls":true,"channels":true}"#.utf8
        )
        let wrongType = Data(
            #"{"messages":"false","calls":true,"channels":true,"mentions":true}"#.utf8
        )
        let oversized = Data(
            repeating: 0x20,
            count: LiveNotificationSettingsRemoteAPI.maximumResponseBytes + 1
        )

        for body in [missingField, wrongType] {
            let client = RecordingNotificationHTTPClient(responses: [
                HTTPResponse(statusCode: 200, headers: [:], body: body),
            ])
            let api = LiveNotificationSettingsRemoteAPI(client: client)
            await #expect(
                throws: NotificationSettingsRemoteError.malformedResponse
            ) {
                try await api.load()
            }
        }

        let largeClient = RecordingNotificationHTTPClient(responses: [
            HTTPResponse(statusCode: 200, headers: [:], body: oversized),
        ])
        let largeAPI = LiveNotificationSettingsRemoteAPI(client: largeClient)
        await #expect(
            throws: NotificationSettingsRemoteError.responseTooLarge
        ) {
            try await largeAPI.load()
        }
    }

    @Test("UserDefaults fallback is isolated by exact account")
    func cacheAccountIsolation() async throws {
        let suite = "NexusSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = UserDefaultsNotificationSettingsCache(suiteName: suite)
        let firstID = AccountID("account-one")
        let secondID = AccountID("account-two")
        let first = NotificationSettings(
            messages: false,
            calls: true,
            channels: false,
            mentions: true
        )

        try await cache.save(first, accountID: firstID)

        #expect(try await cache.load(accountID: firstID) == first)
        #expect(try await cache.load(accountID: secondID) == nil)

        let keys = defaults.dictionaryRepresentation().keys.filter {
            $0.hasPrefix("nexus.notification-settings.v1.")
        }
        #expect(keys == ["nexus.notification-settings.v1.account-one"])
    }

    @Test("Load falls back to only the owning account cache")
    func cachedLoadFallback() async throws {
        let accountID = AccountID("cached-owner")
        let cached = NotificationSettings(
            messages: true,
            calls: false,
            channels: true,
            mentions: false
        )
        let cache = MemoryNotificationSettingsCache(values: [accountID: cached])
        let remote = NotificationSettingsRemoteStub(
            loaded: .failure(.transport),
            updated: .failure(.transport)
        )
        let repository = NotificationSettingsRepository(
            accountID: accountID,
            remote: remote,
            cache: cache
        )

        let result = try await repository.load()
        #expect(result.settings == cached)
        #expect(result.source == .cache)
        #expect(result.warning != nil)
        #expect(await cache.value(for: AccountID("another-account")) == nil)
    }

    @Test("Realtime reconciliation accepts remote settings only")
    @MainActor
    func authoritativeStoreReconciliation() async {
        let accountID = AccountID("reconcile-owner")
        let cached = NotificationSettings.allDisabled
        let fallbackStore = NotificationSettingsStore(
            repository: NotificationSettingsRepository(
                accountID: accountID,
                remote: NotificationSettingsRemoteStub(
                    loaded: .failure(.transport),
                    updated: .failure(.transport)
                ),
                cache: MemoryNotificationSettingsCache(
                    values: [accountID: cached]
                )
            )
        )
        #expect(!(await fallbackStore.reconcileAuthoritatively()))
        #expect(fallbackStore.source == .cache)

        let remoteStore = NotificationSettingsStore(
            repository: NotificationSettingsRepository(
                accountID: accountID,
                remote: NotificationSettingsRemoteStub(
                    loaded: .success(.allEnabled),
                    updated: .failure(.transport)
                ),
                cache: MemoryNotificationSettingsCache()
            )
        )
        #expect(await remoteStore.reconcileAuthoritatively())
        #expect(remoteStore.source == .remote)
    }

    @Test("Failed server save rolls UI and persistent fallback back")
    @MainActor
    func failedSaveRollsBack() async throws {
        let accountID = AccountID("rollback-owner")
        let initial = NotificationSettings(
            messages: true,
            calls: false,
            channels: true,
            mentions: true
        )
        let cache = MemoryNotificationSettingsCache(values: [accountID: initial])
        let remote = NotificationSettingsRemoteStub(
            loaded: .success(initial),
            updated: .failure(.transport)
        )
        let store = NotificationSettingsStore(
            repository: NotificationSettingsRepository(
                accountID: accountID,
                remote: remote,
                cache: cache
            )
        )
        store.load()
        await store.waitForCurrentOperation()
        #expect(store.settings == initial)

        store.set(.calls, enabled: true)
        #expect(store.settings.calls)
        await store.waitForCurrentOperation()

        #expect(store.settings == initial)
        #expect(
            store.errorMessage
                == "Нет подключения. Проверьте интернет и повторите."
        )
        #expect(store.noticeMessage == nil)
        #expect(await cache.value(for: accountID) == initial)
        #expect(await remote.updateInputs == [
            initial.setting(.calls, enabled: true),
        ])
    }

    @Test("Master is derived and successful save accepts server truth")
    @MainActor
    func masterToggleUsesServerTruth() async {
        let accountID = AccountID("master-owner")
        let serverTruth = NotificationSettings(
            messages: false,
            calls: true,
            channels: false,
            mentions: false
        )
        let cache = MemoryNotificationSettingsCache()
        let remote = NotificationSettingsRemoteStub(
            loaded: .success(.allEnabled),
            updated: .success(serverTruth)
        )
        let store = NotificationSettingsStore(
            repository: NotificationSettingsRepository(
                accountID: accountID,
                remote: remote,
                cache: cache
            )
        )
        store.load()
        await store.waitForCurrentOperation()
        store.setMasterEnabled(false)
        await store.waitForCurrentOperation()

        #expect(await remote.updateInputs == [.allDisabled])
        #expect(store.settings == serverTruth)
        #expect(store.settings.anyEnabled)
        #expect(store.noticeMessage != nil)
        #expect(await cache.value(for: accountID) == serverTruth)
    }

    @Test("Settings UI exposes only the four authoritative backend categories")
    func presentationMatchesBackendContract() {
        let categories = NotificationCategory.allCases

        #expect(categories.map(\.rawValue) == [
            "messages", "calls", "channels", "mentions",
        ])
        #expect(Set(categories.map(\.title)).count == categories.count)
        #expect(Set(categories.map(\.systemImage)).count == categories.count)
        #expect(categories.allSatisfy { !$0.subtitle.isEmpty })
    }

    @Test("Store never presents arbitrary localized transport diagnostics")
    @MainActor
    func localizedDiagnosticsAreRedacted() async {
        let accountID = AccountID("redacted-owner")
        let store = NotificationSettingsStore(
            repository: NotificationSettingsRepository(
                accountID: accountID,
                remote: LeakyNotificationSettingsRemote(),
                cache: MemoryNotificationSettingsCache()
            )
        )

        store.load()
        await store.waitForCurrentOperation()
        store.set(.messages, enabled: false)
        await store.waitForCurrentOperation()

        #expect(
            store.errorMessage
                == "Не удалось выполнить действие. Попробуйте ещё раз."
        )
        #expect(store.errorMessage?.contains("access_token") == false)
        #expect(store.errorMessage?.contains("internal.example") == false)
    }
}

private actor LeakyNotificationSettingsRemote:
    NotificationSettingsRemoteAPI
{
    func load() -> NotificationSettings { .allEnabled }

    func update(
        _ settings: NotificationSettings
    ) throws -> NotificationSettings {
        _ = settings
        throw LeakyNotificationSettingsError()
    }
}

private struct LeakyNotificationSettingsError: LocalizedError, Sendable {
    var errorDescription: String? {
        "https://internal.example/settings?access_token=top-secret"
    }
}

private actor RecordingNotificationHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var requests: [APIRequest] = []

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: APIRequest) throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }
}

private actor MemoryNotificationSettingsCache: NotificationSettingsCache {
    private var values: [AccountID: NotificationSettings]

    init(values: [AccountID: NotificationSettings] = [:]) {
        self.values = values
    }

    func load(accountID: AccountID) -> NotificationSettings? {
        values[accountID]
    }

    func save(
        _ settings: NotificationSettings,
        accountID: AccountID
    ) {
        values[accountID] = settings
    }

    func value(for accountID: AccountID) -> NotificationSettings? {
        values[accountID]
    }
}

private actor NotificationSettingsRemoteStub: NotificationSettingsRemoteAPI {
    private let loaded: Result<NotificationSettings, NexusError>
    private let updated: Result<NotificationSettings, NexusError>
    private(set) var updateInputs: [NotificationSettings] = []

    init(
        loaded: Result<NotificationSettings, NexusError>,
        updated: Result<NotificationSettings, NexusError>
    ) {
        self.loaded = loaded
        self.updated = updated
    }

    func load() throws -> NotificationSettings {
        try loaded.get()
    }

    func update(
        _ settings: NotificationSettings
    ) throws -> NotificationSettings {
        updateInputs.append(settings)
        return try updated.get()
    }
}
