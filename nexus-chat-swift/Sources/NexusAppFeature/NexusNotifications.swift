import Foundation
import NexusDomain
import NexusNetworking
import NexusSecurity

// MARK: - Untrusted notification/deep-link parsing

public struct NexusPushPayload: Equatable, Sendable {
    /// Account that the backend bound the notification to. Push input is
    /// untrusted, so navigation/background work must still compare this value
    /// with both the authenticated route and the active credential.
    public let accountID: String?
    public let eventID: String?
    public let event: String?
    public let notificationReason: String?
    public let chatID: String?
    public let messageID: String?
    public let threadRootMessageID: String?
    public let replyToMessageID: String?
    public let callID: String?

    public init(
        accountID: String?,
        eventID: String?,
        event: String?,
        notificationReason: String?,
        chatID: String?,
        messageID: String?,
        threadRootMessageID: String?,
        replyToMessageID: String?,
        callID: String?
    ) {
        self.accountID = accountID
        self.eventID = eventID
        self.event = event
        self.notificationReason = notificationReason
        self.chatID = chatID
        self.messageID = messageID
        self.threadRootMessageID = threadRootMessageID
        self.replyToMessageID = replyToMessageID
        self.callID = callID
    }

    public var isMessageNotification: Bool {
        Self.messageEvents.contains(event ?? "")
            || Self.messageReasons.contains(notificationReason ?? "")
    }

    public var isCallNotification: Bool {
        Self.callEvents.contains(event ?? "")
    }

    public var stableMessageRouteKey: String? {
        guard let chatID else { return nil }
        return [chatID, threadRootMessageID ?? "", messageID ?? ""]
            .joined(separator: ":")
    }

    private static let messageEvents: Set<String> = [
        "message", "message_created", "new_message", "reply",
        "reply_added", "reply_mention", "thread_reply",
        "thread_reply_added",
    ]
    private static let messageReasons: Set<String> = [
        "direct_mention", "reply_mention", "thread_followed",
    ]
    private static let callEvents: Set<String> = [
        "incoming_call", "call_handled_elsewhere", "call_timeout", "hangup",
        "reject",
    ]
}

/// Bounded native APNs/FCM parser for the verified routing aliases retained by
/// the migration contract. Push payloads are untrusted: only scalar routing
/// values survive and malformed wrappers are ignored without throwing.
public enum NexusPushPayloadParser {
    private static let maximumWrapperDepth = 5
    private static let maximumVisitedEntries = 256
    private static let maximumJSONWrapperLength = 64 * 1_024
    private static let wrapperKeys = [
        "data", "payload", "route", "deep_link", "deepLink", "target",
    ]

    public static func parse(_ raw: [AnyHashable: Any]) -> NexusPushPayload {
        var flattened: [String: Any] = [:]
        var visitedEntries = 0

        func merge(_ rawValue: Any, depth: Int) {
            guard depth <= maximumWrapperDepth,
                  visitedEntries < maximumVisitedEntries,
                  let source = decodedMap(rawValue)
            else { return }

            for (key, value) in source {
                guard visitedEntries < maximumVisitedEntries else { break }
                visitedEntries += 1
                guard !wrapperKeys.contains(key) else { continue }
                guard isRouteScalar(value) else { continue }
                flattened[canonicalKey(key)] = value
            }
            for wrapper in wrapperKeys where source[wrapper] != nil {
                merge(source[wrapper] as Any, depth: depth + 1)
            }
        }

        merge(raw, depth: 0)
        return NexusPushPayload(
            accountID: optional(flattened, keys: ["account_id"]),
            eventID: optional(flattened, keys: [
                "event_id", "google.message_id",
            ]),
            event: normalizedToken(optional(flattened, keys: [
                "event", "event_type", "type", "action",
            ])),
            notificationReason: normalizedToken(optional(
                flattened,
                keys: ["notification_reason"]
            )),
            chatID: optional(flattened, keys: ["chat_id"]),
            messageID: optional(flattened, keys: [
                "reply_message_id", "message_id",
            ]),
            threadRootMessageID: optional(
                flattened,
                keys: ["thread_root_message_id"]
            ),
            replyToMessageID: optional(
                flattened,
                keys: ["reply_to_message_id"]
            ),
            callID: optional(flattened, keys: ["call_id", "callId"])
        )
    }

    private static func decodedMap(_ raw: Any) -> [String: Any]? {
        if let value = raw as? [AnyHashable: Any] {
            return value.reduce(into: [:]) { result, entry in
                result[String(describing: entry.key)] = entry.value
            }
        }
        if let value = raw as? [String: Any] { return value }
        guard let string = raw as? String,
              !string.isEmpty,
              string.utf8.count <= maximumJSONWrapperLength,
              let data = string.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let value = object as? [String: Any]
        else { return nil }
        return value
    }

    private static func isRouteScalar(_ value: Any) -> Bool {
        !(value is NSNull) && !(value is [Any])
            && !(value is [AnyHashable: Any]) && !(value is NSDictionary)
    }

    private static func optional(
        _ values: [String: Any],
        keys: [String]
    ) -> String? {
        for key in keys {
            guard let raw = values[key] else { continue }
            let value: String
            if let string = raw as? String {
                value = string
            } else if let number = raw as? NSNumber {
                value = number.stringValue
            } else {
                value = String(describing: raw)
            }
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
        }
        return nil
    }

    private static func canonicalKey(_ key: String) -> String {
        switch key {
        case "chatId", "conversation_id", "conversationId", "room_id", "roomId":
            "chat_id"
        case "messageId": "message_id"
        case "replyMessageId": "reply_message_id"
        case "threadRootMessageId", "thread_id", "threadId":
            "thread_root_message_id"
        case "replyToMessageId": "reply_to_message_id"
        case "notificationReason": "notification_reason"
        case "notificationTap": "notification_tap"
        case "accountId": "account_id"
        case "eventId", "gcm.message_id": "event_id"
        default: key
        }
    }

    private static func normalizedToken(_ value: String?) -> String? {
        guard let value else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var result = ""
        for scalar in clean.unicodeScalars {
            if scalar == "-" || scalar == " " {
                result.append("_")
                continue
            }
            if CharacterSet.uppercaseLetters.contains(scalar),
               let last = result.unicodeScalars.last,
               CharacterSet.lowercaseLetters.union(.decimalDigits)
                .contains(last)
            {
                result.append("_")
            }
            result.append(String(scalar).lowercased())
        }
        return result
    }
}

public struct NexusChatRoute: Equatable, Hashable, Sendable {
    public let chatID: String
    public let messageID: String?
    public let threadRootMessageID: String?

    public init(
        chatID: String,
        messageID: String? = nil,
        threadRootMessageID: String? = nil
    ) {
        self.chatID = chatID
        self.messageID = messageID
        self.threadRootMessageID = threadRootMessageID
    }
}

public enum NexusAppRoute: Equatable, Hashable, Sendable {
    case chat(NexusChatRoute)
    case profile(userID: String)
    case callHistory(callID: String)
    case invite(code: String)

    public var replayKey: String {
        switch self {
        case let .chat(target):
            "chat:\(target.chatID):\(target.threadRootMessageID ?? ""):\(target.messageID ?? "")"
        case let .profile(userID): "profile:\(userID)"
        case let .callHistory(callID): "call:\(callID)"
        case let .invite(code): "invite:\(code)"
        }
    }
}

public enum NexusNotificationRouteParser {
    /// `openedBySystemTap` is trusted lifecycle context supplied by
    /// UNUserNotificationCenter. A payload-controlled `notification_tap` value
    /// can never create navigation by itself.
    public static func route(
        for payload: NexusPushPayload,
        openedBySystemTap: Bool
    ) -> NexusAppRoute? {
        guard openedBySystemTap else { return nil }
        if payload.isMessageNotification,
           let chatID = cleanIdentifier(payload.chatID)
        {
            return .chat(NexusChatRoute(
                chatID: chatID,
                messageID: cleanIdentifier(payload.messageID),
                threadRootMessageID: cleanIdentifier(
                    payload.threadRootMessageID
                )
            ))
        }
        if payload.isCallNotification,
           let callID = cleanIdentifier(payload.callID)
        {
            return .callHistory(callID: callID)
        }
        return nil
    }
}

// MARK: - Foreground presentation

/// UIKit-independent foreground delivery decision. `.badgeOnly` deliberately
/// keeps the app icon/unread signal while avoiding a duplicate banner, list
/// row, or sound for content that is already visible or authoritatively muted.
public enum NexusForegroundNotificationPresentation: Equatable, Sendable {
    case none
    case badgeOnly
    case alert
}

/// Pure policy over local, immutable snapshots. Untrusted notification input
/// can affect foreground UI only when its account owner matches both the
/// authenticated route and the active credential. Optional mute/settings
/// values mean "not authoritative" and therefore never suppress delivery.
enum NexusForegroundNotificationPolicy {
    static func presentation(
        payload: NexusPushPayload,
        authenticatedAccountID: AccountID?,
        credentialAccountID: AccountID?,
        visibleChatID: String?,
        authoritativeChatIsMuted: Bool?,
        authoritativeCategoryIsEnabled: Bool?
    ) -> NexusForegroundNotificationPresentation {
        guard NexusNotificationAccountPolicy.authorizedAccountID(
            payload: payload,
            authenticatedAccountID: authenticatedAccountID,
            credentialAccountID: credentialAccountID
        ) != nil else { return .none }

        if authoritativeCategoryIsEnabled == false {
            return .badgeOnly
        }

        if payload.isMessageNotification,
           authoritativeChatIsMuted == true
        {
            return .badgeOnly
        }

        if payload.isMessageNotification,
           let payloadChatID = NexusNotificationAccountPolicy
            .boundedIdentifier(payload.chatID),
           payloadChatID == visibleChatID
        {
            return .badgeOnly
        }

        // Calls and future/security-critical events retain the existing
        // foreground presentation unless a verified setting above applies.
        return .alert
    }
}

/// Bounds the only asynchronous foreground-policy input (an actor-isolated
/// Keychain snapshot). REST reconciliation is intentionally scheduled after
/// policy authorization and never awaited by this deadline.
@MainActor
public enum NexusForegroundNotificationDeadline {
    public static func resolve(
        timeout: Duration = .seconds(1),
        operation: @escaping @MainActor () async
            -> NexusForegroundNotificationPresentation
    ) async -> NexusForegroundNotificationPresentation {
        let race = NexusForegroundNotificationDeadlineRace(timeout: timeout)
        return await race.run(operation: operation)
    }
}

@MainActor
private final class NexusForegroundNotificationDeadlineRace {
    private enum Winner {
        case operation
        case timeout
    }

    private let timeout: Duration
    private var continuation: CheckedContinuation<
        NexusForegroundNotificationPresentation,
        Never
    >?
    private var operationTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?

    init(timeout: Duration) {
        self.timeout = timeout
    }

    func run(
        operation: @escaping @MainActor () async
            -> NexusForegroundNotificationPresentation
    ) async -> NexusForegroundNotificationPresentation {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            operationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await operation()
                finish(result, winner: .operation)
            }
            timeoutTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                finish(.none, winner: .timeout)
            }
        }
    }

    private func finish(
        _ result: NexusForegroundNotificationPresentation,
        winner: Winner
    ) {
        guard let continuation else { return }
        self.continuation = nil
        switch winner {
        case .operation:
            timeoutTask?.cancel()
        case .timeout:
            operationTask?.cancel()
        }
        operationTask = nil
        timeoutTask = nil
        continuation.resume(returning: result)
    }
}

/// A bounded, serial foreground invalidation lane. Stable duplicates are
/// coalesced only while pending/in flight; no completed key is retained, so a
/// foreground delivery can never consume a later background invalidation.
/// When the exact queue is saturated, callers provide one broad authoritative
/// refresh which safely covers all subsequently coalesced foreground hints.
@MainActor
final class NexusForegroundNotificationReconciliationQueue {
    typealias Operation = @MainActor () async -> Void

    private struct Work {
        let stableKey: String?
        let operation: Operation
    }

    private let maximumPendingCount: Int
    private var pending: [Work] = []
    private var pendingStableKeys = Set<String>()
    private var inFlightStableKey: String?
    private var overflowWork: Work?
    private var generation = UUID()
    private var drainID: UUID?
    private var drainTask: Task<Void, Never>?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    init(maximumPendingCount: Int = 32) {
        self.maximumPendingCount = max(1, maximumPendingCount)
    }

    func enqueue(
        stableKey: String?,
        operation: @escaping Operation,
        overflowOperation: @escaping Operation
    ) {
        if let stableKey,
           pendingStableKeys.contains(stableKey)
            || inFlightStableKey == stableKey
        {
            return
        }

        if overflowWork != nil {
            // Keep the latest immutable account/session snapshot. The broad
            // operation already covers this and every earlier overflow hint.
            overflowWork = Work(
                stableKey: nil,
                operation: overflowOperation
            )
        } else if pending.count < maximumPendingCount {
            pending.append(Work(
                stableKey: stableKey,
                operation: operation
            ))
            if let stableKey { pendingStableKeys.insert(stableKey) }
        } else {
            overflowWork = Work(
                stableKey: nil,
                operation: overflowOperation
            )
        }
        startDrainIfNeeded()
    }

    func cancelAll() {
        generation = UUID()
        pending.removeAll(keepingCapacity: false)
        pendingStableKeys.removeAll(keepingCapacity: false)
        overflowWork = nil
        drainTask?.cancel()
        if drainTask == nil {
            inFlightStableKey = nil
            resumeIdleWaiters()
        }
    }

    /// Cancels pending work synchronously, while the returned task joins the
    /// exact in-flight operation even when its transport ignores cancellation.
    func beginCancellationBarrier() -> Task<Void, Never> {
        let task = drainTask
        cancelAll()
        return Task { await task?.value }
    }

    func waitUntilIdle() async {
        guard drainTask != nil || !pending.isEmpty || overflowWork != nil
        else { return }
        await withCheckedContinuation { continuation in
            idleWaiters.append(continuation)
        }
    }

    private func startDrainIfNeeded() {
        guard drainTask == nil,
              !pending.isEmpty || overflowWork != nil
        else { return }
        let id = UUID()
        let expectedGeneration = generation
        drainID = id
        drainTask = Task { @MainActor [weak self] in
            await self?.drain(id: id, generation: expectedGeneration)
        }
    }

    private func drain(id: UUID, generation expectedGeneration: UUID) async {
        while !Task.isCancelled, generation == expectedGeneration {
            let work: Work
            if !pending.isEmpty {
                work = pending.removeFirst()
                if let stableKey = work.stableKey {
                    pendingStableKeys.remove(stableKey)
                }
            } else if let overflowWork {
                work = overflowWork
                self.overflowWork = nil
            } else {
                break
            }

            inFlightStableKey = work.stableKey
            await work.operation()
            if generation == expectedGeneration {
                inFlightStableKey = nil
            }
        }
        finishDrain(id: id)
    }

    private func finishDrain(id: UUID) {
        guard drainID == id else { return }
        drainID = nil
        drainTask = nil
        inFlightStableKey = nil
        if pending.isEmpty, overflowWork == nil {
            resumeIdleWaiters()
        } else {
            startDrainIfNeeded()
        }
    }

    private func resumeIdleWaiters() {
        let waiters = idleWaiters
        idleWaiters.removeAll(keepingCapacity: false)
        for waiter in waiters { waiter.resume() }
    }
}

public enum NexusDeepLinkParser {
    private static let inviteHosts: Set<String> = [
        "app.nexus-corp.ru", "nexus-corp.ru", "www.nexus-corp.ru",
    ]

    public static func parse(_ url: URL) -> NexusAppRoute? {
        guard url.user == nil, url.password == nil else { return nil }
        let scheme = (url.scheme ?? "").lowercased()
        let host = (url.host ?? "").lowercased()
        let segments = url.path.split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        if scheme == "nexus" {
            guard segments.count == 1,
                  let value = cleanIdentifier(segments[0])
            else { return nil }
            switch host {
            case "user", "profile": return .profile(userID: value)
            case "join", "invite": return .invite(code: value)
            default: return nil
            }
        }

        guard scheme == "https", segments.count == 2,
              let value = cleanIdentifier(segments[1])
        else { return nil }
        let kind = segments[0].lowercased()
        if host == "app.nexus-corp.ru", kind == "user" || kind == "profile" {
            return .profile(userID: value)
        }
        if inviteHosts.contains(host), kind == "join" || kind == "invite" {
            return .invite(code: value)
        }
        return nil
    }
}

private func cleanIdentifier(_ value: String?) -> String? {
    guard let value else { return nil }
    let decoded = value.removingPercentEncoding ?? value
    let clean = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty, clean.utf8.count <= 512,
          clean != ".", clean != "..", !clean.contains("/"),
          clean.unicodeScalars.allSatisfy({
              !CharacterSet.controlCharacters.contains($0)
          })
    else { return nil }
    return clean
}

public struct NexusRouteReplayGuard: Sendable {
    public let window: TimeInterval
    public let maximumEntries: Int
    private var accepted: [String: Date] = [:]

    public init(window: TimeInterval = 5, maximumEntries: Int = 64) {
        self.window = max(0, window)
        self.maximumEntries = max(1, maximumEntries)
    }

    public mutating func claim(_ route: NexusAppRoute, at now: Date = .now)
        -> Bool
    {
        accepted = accepted.filter { now.timeIntervalSince($0.value) < window }
        let key = route.replayKey
        guard accepted[key] == nil else { return false }
        if accepted.count >= maximumEntries,
           let oldest = accepted.min(by: { $0.value < $1.value })?.key
        {
            accepted.removeValue(forKey: oldest)
        }
        accepted[key] = now
        return true
    }
}

public enum NexusRouteSource: Equatable, Sendable {
    case notificationTap
    case externalDeepLink
}

public struct PendingNexusAppRoute: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let route: NexusAppRoute
    public let source: NexusRouteSource
    public let accountID: AccountID?

    public init(
        id: UUID = UUID(),
        route: NexusAppRoute,
        source: NexusRouteSource,
        accountID: AccountID?
    ) {
        self.id = id
        self.route = route
        self.source = source
        self.accountID = accountID
    }
}

// MARK: - FCM token lifecycle (the backend does not accept raw APNs tokens)

public enum PushTokenContractError: Error, Equatable, Sendable {
    case invalidToken
    case accountChanged
    case releaseDisabled
}

public protocol PushTokenRemoteAPI: Sendable {
    func register(
        token: String,
        deviceName: String,
        accountID: AccountID
    ) async throws
    func unregister(accountID: AccountID) async throws
}

public actor LivePushTokenRemoteAPI: PushTokenRemoteAPI {
    private let client: any NexusHTTPClient
    private let vault: any CredentialVault

    public init(client: any NexusHTTPClient, vault: any CredentialVault) {
        self.client = client
        self.vault = vault
    }

    public func register(
        token: String,
        deviceName: String,
        accountID: AccountID
    ) async throws {
        guard NexusBackendReleasePolicy
            .productionMessagePushEnrollmentEnabled
        else { throw PushTokenContractError.releaseDisabled }
        try await registerAfterReleaseAuthorization(
            token: token,
            deviceName: deviceName,
            accountID: accountID
        )
    }

    /// Qualification-only wire path. Production callers must enter through
    /// `register`, which enforces the immutable release policy above.
    func registerAfterReleaseAuthorization(
        token: String,
        deviceName: String,
        accountID: AccountID
    ) async throws {
        struct Body: Encodable, Sendable {
            let token: String
            let deviceName: String
            let deviceType: String
            let capabilities: [String]
        }
        guard try await vault.activeAccountID() == accountID else {
            throw PushTokenContractError.accountChanged
        }
        let request = try APIRequest.json(
            method: .post,
            path: "/users/me/push-token",
            body: Body(
                token: token,
                deviceName: deviceName,
                deviceType: "ios",
                capabilities: []
            ),
            expectedAccountID: accountID,
            timeout: .seconds(15)
        )
        let response = try await client.send(request)
        try response.requireSuccess()
        guard try await vault.activeAccountID() == accountID else {
            throw PushTokenContractError.accountChanged
        }
    }

    public func unregister(accountID: AccountID) async throws {
        guard try await vault.activeAccountID() == accountID else {
            throw PushTokenContractError.accountChanged
        }
        let response = try await client.send(APIRequest(
            method: .delete,
            path: "/users/me/push-token",
            expectedAccountID: accountID,
            timeout: .seconds(15)
        ))
        try response.requireSuccess()
        guard try await vault.activeAccountID() == accountID else {
            throw PushTokenContractError.accountChanged
        }
    }
}

/// Public facade used by the application target, which intentionally links
/// only `NexusAppFeature` rather than the lower-level networking product.
public enum NexusApplicationReleasePolicy {
    public static var productionMessagePushEnrollmentEnabled: Bool {
        NexusBackendReleasePolicy.productionMessagePushEnrollmentEnabled
    }
}

public struct PushRegistrationRetryPolicy: Equatable, Sendable {
    private static let delays: [Duration] = [
        .seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(30),
        .seconds(60), .seconds(120), .seconds(180),
    ]

    public init() {}

    /// Attempts continue indefinitely; the final delay is a cap, not a limit.
    public func delay(afterFailedAttempt attempt: Int) -> Duration {
        Self.delays[min(max(0, attempt), Self.delays.count - 1)]
    }
}

public protocol PushRegistrationSleeping: Sendable {
    func sleep(for duration: Duration) async throws
}

public struct SystemPushRegistrationSleeper: PushRegistrationSleeping {
    public init() {}
    public func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}

/// Serializes externally visible push mutations per account. Cancelling the
/// caller cannot cancel a transport that has already reached the server, so
/// the lane retains that operation and makes every later POST/DELETE wait for
/// it. Different accounts remain independent.
private actor PushTokenRemoteMutationLane {
    private var tails: [AccountID: Task<Void, Never>] = [:]

    func perform(
        accountID: AccountID,
        _ operation: @escaping @Sendable () async throws -> Void
    ) async throws {
        let predecessor = tails[accountID]
        let result = Task<Result<Void, any Error>, Never> {
            await predecessor?.value
            do {
                try await operation()
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        tails[accountID] = Task {
            _ = await result.value
        }
        try await result.value.get()
    }
}

public actor PushTokenRegistrationCoordinator {
    private let remote: any PushTokenRemoteAPI
    private let deviceName: String
    private let retryPolicy: PushRegistrationRetryPolicy
    private let sleeper: any PushRegistrationSleeping
    private let remoteMutationLane = PushTokenRemoteMutationLane()

    private var accountID: AccountID?
    private var registrationToken: String?
    private var lastRegistered: Registration?
    private var generation = UUID()
    private var accountSynchronizationSequence: UInt64 = 0
    private var retryTask: Task<Void, Never>?
    private var activeRegistration: Registration?
    private var unregistration: Unregistration?

    public init(
        remote: any PushTokenRemoteAPI,
        deviceName: String,
        retryPolicy: PushRegistrationRetryPolicy = .init(),
        sleeper: any PushRegistrationSleeping = SystemPushRegistrationSleeper()
    ) {
        self.remote = remote
        self.deviceName = deviceName
        self.retryPolicy = retryPolicy
        self.sleeper = sleeper
    }

    #if DEBUG
    func activeAccountForTesting() -> AccountID? { accountID }
    #endif

    deinit { retryTask?.cancel() }

    public func updateActiveAccount(_ value: AccountID?) {
        accountSynchronizationSequence &+= 1
        applyActiveAccount(value)
    }

    /// Applies coordinator-authored desired state in route order, even when
    /// actor hops enqueue an older `.task` continuation after a newer one.
    /// Unversioned callers remain supported for process-level teardown.
    func updateActiveAccount(
        _ value: AccountID?,
        synchronizationSequence: UInt64
    ) {
        guard synchronizationSequence > accountSynchronizationSequence else {
            return
        }
        accountSynchronizationSequence = synchronizationSequence
        applyActiveAccount(value)
    }

    /// Consumes a route generation without changing the current desired
    /// account. Cold-launch bootstrapping uses this to preserve a valid stored
    /// binding while still rejecting an older queued route continuation.
    func preserveActiveAccount(synchronizationSequence: UInt64) {
        guard synchronizationSequence > accountSynchronizationSequence else {
            return
        }
        accountSynchronizationSequence = synchronizationSequence
    }

    private func applyActiveAccount(_ value: AccountID?) {
        guard accountID != value else { return }
        accountID = value
        lastRegistered = nil
        restartRegistration()
    }

    public func updateFCMRegistrationToken(_ rawValue: String?) {
        let value = Self.validToken(rawValue)
        guard registrationToken != value else { return }
        registrationToken = value
        lastRegistered = nil
        restartRegistration()
    }

    public func unregister(accountID target: AccountID) async {
        await unregister(
            accountID: target,
            synchronizationSequence: nil
        )
    }

    func unregister(
        accountID target: AccountID,
        synchronizationSequence: UInt64
    ) async {
        await unregister(
            accountID: target,
            synchronizationSequence: Optional(synchronizationSequence)
        )
    }

    private func unregister(
        accountID target: AccountID,
        synchronizationSequence: UInt64?
    ) async {
        // A delayed teardown request must not cancel the replacement
        // account's registration task before proving ownership.
        guard accountID == nil || accountID == target else { return }
        guard claimAccountSynchronization(synchronizationSequence) else {
            return
        }
        // A nil state still consumes the teardown sequence: this rejects an
        // older account update which was queued before logout but reaches the
        // actor only after teardown.
        guard accountID == target else { return }
        let registrationTask = retryTask
        registrationTask?.cancel()
        retryTask = nil
        activeRegistration = nil
        generation = UUID()
        let teardownGeneration = generation
        let teardownSequence = accountSynchronizationSequence
        // Clear ownership before yielding. A queued FCM token update can then
        // only refresh the token value; it cannot start another POST for the
        // account being logged out.
        accountID = nil
        lastRegistered = nil
        // Cancellation is cooperative. Wait for an already-issued POST to
        // settle before sending DELETE so a non-cooperative transport cannot
        // complete registration after the unregister request.
        await registrationTask?.value
        // Actor reentrancy permits a new login while the old transport is
        // settling. The old logout no longer owns teardown in that case.
        guard generation == teardownGeneration,
              accountSynchronizationSequence == teardownSequence,
              accountID == nil
        else { return }

        // Once DELETE is issued, a same-account replacement registration must
        // wait behind it. Otherwise a slow DELETE could erase the new binding
        // after its POST has already succeeded.
        let unregistrationID = UUID()
        let remote = remote
        let remoteMutationLane = remoteMutationLane
        let unregistrationTask = Task<Void, Never> {
            try? await remoteMutationLane.perform(accountID: target) {
                try await remote.unregister(accountID: target)
            }
        }
        unregistration = Unregistration(
            id: unregistrationID,
            accountID: target,
            task: unregistrationTask
        )
        await unregistrationTask.value
        if unregistration?.id == unregistrationID {
            unregistration = nil
        }
    }

    public func cancel() {
        guard claimAccountSynchronization(nil) else { return }
        applyCancellation()
    }

    func cancel(synchronizationSequence: UInt64) {
        guard claimAccountSynchronization(synchronizationSequence) else {
            return
        }
        applyCancellation()
    }

    /// Privacy teardown joins already-issued POST/DELETE work instead of
    /// treating cooperative cancellation as remote completion.
    func cancelAndWait(synchronizationSequence: UInt64) async {
        guard claimAccountSynchronization(synchronizationSequence) else {
            return
        }
        let registrationTask = retryTask
        let unregistrationTask = unregistration?.task
        applyCancellation()
        await registrationTask?.value
        await unregistrationTask?.value
    }

    private func applyCancellation() {
        retryTask?.cancel()
        retryTask = nil
        activeRegistration = nil
        generation = UUID()
        accountID = nil
        lastRegistered = nil
    }

    private func claimAccountSynchronization(_ sequence: UInt64?) -> Bool {
        if let sequence {
            guard sequence > accountSynchronizationSequence else {
                return false
            }
            accountSynchronizationSequence = sequence
        } else {
            accountSynchronizationSequence &+= 1
        }
        return true
    }

    private func restartRegistration() {
        retryTask?.cancel()
        retryTask = nil
        activeRegistration = nil
        generation = UUID()
        guard let accountID, let registrationToken else { return }
        let desired = Registration(accountID: accountID, token: registrationToken)
        guard desired != lastRegistered else { return }
        let expectedGeneration = generation
        let unregistrationBarrier = unregistration.flatMap {
            $0.accountID == desired.accountID ? $0.task : nil
        }
        activeRegistration = desired
        retryTask = Task { [weak self] in
            await unregistrationBarrier?.value
            guard !Task.isCancelled else { return }
            await self?.registerUntilSuccessful(
                desired,
                generation: expectedGeneration
            )
        }
    }

    private func registerUntilSuccessful(
        _ desired: Registration,
        generation expectedGeneration: UUID
    ) async {
        var failedAttempt = 0
        while !Task.isCancelled,
              generation == expectedGeneration,
              accountID == desired.accountID,
              registrationToken == desired.token
        {
            do {
                let remote = remote
                let deviceName = deviceName
                try await remoteMutationLane.perform(
                    accountID: desired.accountID
                ) { [weak self] in
                    // The operation may have waited behind an already-issued
                    // mutation. Re-prove ownership immediately before making
                    // another externally visible POST.
                    guard await self?.authorizesRegistration(
                        desired,
                        generation: expectedGeneration
                    ) == true else { throw CancellationError() }
                    try await remote.register(
                        token: desired.token,
                        deviceName: deviceName,
                        accountID: desired.accountID
                    )
                }
                guard generation == expectedGeneration,
                      accountID == desired.accountID,
                      registrationToken == desired.token
                else { return }
                lastRegistered = desired
                retryTask = nil
                activeRegistration = nil
                return
            } catch PushTokenContractError.accountChanged {
                guard generation == expectedGeneration,
                      accountID == desired.accountID,
                      registrationToken == desired.token
                else { return }
                retryTask = nil
                activeRegistration = nil
                return
            } catch PushTokenContractError.releaseDisabled {
                guard generation == expectedGeneration else { return }
                retryTask = nil
                activeRegistration = nil
                return
            } catch {
                guard generation == expectedGeneration,
                      accountID == desired.accountID,
                      registrationToken == desired.token
                else { return }
                let delay = retryPolicy.delay(
                    afterFailedAttempt: failedAttempt
                )
                failedAttempt += 1
                do {
                    try await sleeper.sleep(for: delay)
                } catch {
                    return
                }
            }
        }
    }

    private func authorizesRegistration(
        _ desired: Registration,
        generation expectedGeneration: UUID
    ) -> Bool {
        generation == expectedGeneration
            && accountID == desired.accountID
            && registrationToken == desired.token
    }

    /// Internal diagnostics used by deterministic lifecycle regression tests;
    /// no token value leaves the actor.
    func ownsActiveRegistration(for accountID: AccountID) -> Bool {
        retryTask != nil && activeRegistration?.accountID == accountID
    }

    private static func validToken(_ rawValue: String?) -> String? {
        guard let value = rawValue?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ), !value.isEmpty, value.utf8.count <= 8_192,
        value.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0)
        }) else { return nil }
        return value
    }

    private struct Registration: Equatable, Sendable {
        let accountID: AccountID
        let token: String
    }

    private struct Unregistration: Sendable {
        let id: UUID
        let accountID: AccountID
        let task: Task<Void, Never>
    }
}

@MainActor
public enum NexusPushInstallIdentity {
    public static let legacyInstallIDKey = "push_install_id_v1"

    public static func deviceName(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: legacyInstallIDKey),
           isValidInstallID(existing)
        {
            return "ios-\(existing)"
        }
        var generator = SystemRandomNumberGenerator()
        let value = (0..<12).map { _ in
            String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator))
        }.joined()
        defaults.set(value, forKey: legacyInstallIDKey)
        return "ios-\(value)"
    }

    private static func isValidInstallID(_ value: String) -> Bool {
        value.count == 24 && value.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0)
        }
    }
}
