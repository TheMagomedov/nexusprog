import Foundation
import NexusCore
import NexusDomain

public protocol NotificationSettingsCache: Sendable {
    func load(accountID: AccountID) async throws -> NotificationSettings?
    func save(
        _ settings: NotificationSettings,
        accountID: AccountID
    ) async throws
}

/// Small account-scoped fallback cache. It is read only when loading; a failed
/// server mutation never updates this cache and can therefore be rolled back.
public actor UserDefaultsNotificationSettingsCache:
    NotificationSettingsCache
{
    private static let keyPrefix = "nexus.notification-settings.v1."
    private static let maximumCachedBytes = 16_384

    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    public func load(accountID: AccountID) throws -> NotificationSettings? {
        let defaults = makeDefaults()
        let key = try cacheKey(accountID)
        guard let data = defaults.data(forKey: key) else { return nil }
        guard !data.isEmpty, data.count <= Self.maximumCachedBytes else {
            defaults.removeObject(forKey: key)
            throw NexusError.storage
        }
        do {
            return try JSONDecoder().decode(NotificationSettings.self, from: data)
        } catch {
            defaults.removeObject(forKey: key)
            throw NexusError.storage
        }
    }

    public func save(
        _ settings: NotificationSettings,
        accountID: AccountID
    ) throws {
        let data = try JSONEncoder().encode(settings)
        guard data.count <= Self.maximumCachedBytes else {
            throw NexusError.storage
        }
        makeDefaults().set(data, forKey: try cacheKey(accountID))
    }

    private func cacheKey(_ accountID: AccountID) throws -> String {
        let value = accountID.rawValue
        guard !value.isEmpty,
              value.utf8.count <= 160,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            throw NexusError.invalidInput(
                field: "account_id",
                message: "Не выбран аккаунт для настроек уведомлений"
            )
        }
        // The raw account suffix deliberately matches the app's existing
        // confirmed-deletion preference purger and is never sent over network.
        return Self.keyPrefix + value
    }

    private func makeDefaults() -> UserDefaults {
        guard let suiteName, let defaults = UserDefaults(suiteName: suiteName)
        else { return .standard }
        return defaults
    }
}

public struct NotificationSettingsRepository: Sendable {
    private let accountID: AccountID
    private let remote: any NotificationSettingsRemoteAPI
    private let cache: any NotificationSettingsCache

    public init(
        accountID: AccountID,
        remote: any NotificationSettingsRemoteAPI,
        cache: any NotificationSettingsCache
    ) {
        self.accountID = accountID
        self.remote = remote
        self.cache = cache
    }

    public func load() async throws -> NotificationSettingsLoadResult {
        let cached: NotificationSettings?
        do {
            cached = try await cache.load(accountID: accountID)
        } catch {
            cached = nil
        }

        do {
            let server = try await remote.load()
            // A cache write failure cannot downgrade an authoritative response.
            try? await cache.save(server, accountID: accountID)
            return NotificationSettingsLoadResult(
                settings: server,
                source: .remote
            )
        } catch {
            if Self.isCancellation(error) { throw error }
            let fallback = cached ?? .allEnabled
            return NotificationSettingsLoadResult(
                settings: fallback,
                source: cached == nil ? .defaults : .cache,
                warning: cached == nil
                    ? "Не удалось обновить настройки с сервера. Показаны значения по умолчанию."
                    : "Не удалось обновить настройки с сервера. Показаны сохранённые значения."
            )
        }
    }

    public func save(
        _ settings: NotificationSettings
    ) async throws -> NotificationSettings {
        // Server-first ordering is a correctness boundary: a rejected PUT must
        // leave the persisted fallback unchanged.
        let server = try await remote.update(settings)
        try? await cache.save(server, accountID: accountID)
        return server
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? NexusError) == .cancelled
    }
}
