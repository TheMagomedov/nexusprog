import Foundation
import NexusCore
import NexusMessaging
import NexusProfile

/// Bridges the account-scoped entitlements contract into messaging without
/// copying entitlement values into UI state or trusting a stale local plan.
/// A short cache avoids a second request when repository validation is
/// immediately followed by the actual multipart upload.
actor ProfileEntitlementAttachmentUploadLimitProvider:
    MessagingAttachmentUploadLimitProviding
{
    private let api: any ProfileRemoteAPI
    private let cacheLifetime: TimeInterval
    private var cached: (bytes: Int64, expiresAt: Date)?
    private var inFlight: Task<Int64, Error>?

    init(
        api: any ProfileRemoteAPI,
        cacheLifetime: TimeInterval = 300
    ) {
        self.api = api
        self.cacheLifetime = max(0, cacheLifetime)
    }

    func maximumUploadBytes() async throws -> Int64 {
        let now = Date()
        if let cached, cached.expiresAt > now { return cached.bytes }
        if let inFlight { return try await inFlight.value }

        let api = api
        let task = Task<Int64, Error> {
            let value = try await api.loadEntitlements()
            guard value.plan != .unverified,
                  value.maximumFileSizeBytes > 0
            else {
                throw NexusError.invariantViolation(
                    "Сервер пока не подтвердил лимит отправки файлов"
                )
            }
            return value.maximumFileSizeBytes
        }
        inFlight = task
        do {
            let bytes = try await task.value
            cached = (
                bytes,
                now.addingTimeInterval(cacheLifetime)
            )
            inFlight = nil
            return bytes
        } catch {
            inFlight = nil
            throw error
        }
    }

    func invalidate() {
        cached = nil
        inFlight?.cancel()
        inFlight = nil
    }
}
