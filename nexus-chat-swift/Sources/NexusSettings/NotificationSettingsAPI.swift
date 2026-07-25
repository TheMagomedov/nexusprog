import Foundation
import NexusNetworking

public protocol NotificationSettingsRemoteAPI: Sendable {
    func load() async throws -> NotificationSettings
    func update(
        _ settings: NotificationSettings
    ) async throws -> NotificationSettings
}

/// Exact native transport for the 2026-07-15 notification-settings contract.
/// Responses are intentionally bounded and all four booleans are required.
public struct LiveNotificationSettingsRemoteAPI:
    NotificationSettingsRemoteAPI, Sendable
{
    public static let path = "/users/me/notification-settings"
    public static let maximumResponseBytes = 16_384

    private let client: any NexusHTTPClient

    public init(client: any NexusHTTPClient) {
        self.client = client
    }

    public func load() async throws -> NotificationSettings {
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: Self.path,
                requiresAuthentication: true,
                timeout: .seconds(20)
            )
        )
        return try decode(response)
    }

    public func update(
        _ settings: NotificationSettings
    ) async throws -> NotificationSettings {
        let request = try APIRequest.json(
            method: .put,
            path: Self.path,
            body: settings,
            requiresAuthentication: true,
            allowsAuthenticationRetry: true,
            timeout: .seconds(20),
            encoder: JSONEncoder()
        )
        let response = try await client.send(request)
        return try decode(response)
    }

    private func decode(_ response: HTTPResponse) throws
        -> NotificationSettings
    {
        guard response.statusCode == 200 else {
            if !response.isSuccess { throw response.mappedError() }
            throw NotificationSettingsRemoteError.malformedResponse
        }
        guard !response.body.isEmpty else {
            throw NotificationSettingsRemoteError.malformedResponse
        }
        guard response.body.count <= Self.maximumResponseBytes else {
            throw NotificationSettingsRemoteError.responseTooLarge
        }
        do {
            // Strict Bool decoding rejects strings/numbers instead of silently
            // treating unsupported wire values as enabled.
            return try JSONDecoder().decode(
                NotificationSettings.self,
                from: response.body
            )
        } catch {
            throw NotificationSettingsRemoteError.malformedResponse
        }
    }
}
