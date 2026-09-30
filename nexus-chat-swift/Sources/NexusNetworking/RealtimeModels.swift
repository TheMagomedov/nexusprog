import Foundation
import CoreFoundation
import NexusDomain

/// Transport limits for WebSocket protocol v2. These are client safety
/// limits, not assumptions about the backend replay page size.
public enum RealtimeProtocolLimits {
    public static let maximumFrameBytes = 128 * 1_024
    public static let maximumBatchItems = 64
    public static let maximumEventNameBytes = 64
    public static let maximumEventIDBytes = 256
    public static let maximumTraceIDBytes = 256
    public static let maximumScopeItems = 32
    public static let maximumScopeBytes = 64
    public static let maximumCapabilityItems = 32
    public static let maximumCapabilityBytes = 64
    public static let maximumContractItems = 16
    public static let maximumContractIDBytes = 128
    public static let maximumOperationIDBytes = 128
    public static let maximumOperationPayloadBytes = 64 * 1_024
    public static let maximumOperationResultBytes = 64 * 1_024
    public static let maximumRememberedOperationBindings = 4_096
    public static let maximumErrorCodeBytes = 128
    public static let maximumErrorMessageBytes = 2 * 1_024
}

public enum RealtimeProtocolError: Error, Equatable, Sendable {
    case invalidCursor
    case invalidEvent
    case invalidOperation
    case invalidOperationID
    case invalidPayload
    case payloadTooLarge
}

/// Metadata shared by every durable server event. `sequence` is normalized to
/// the effective cursor because protocol v2 permits either field as an alias,
/// while rejecting contradictory values.
public struct RealtimeDurableMetadata: Equatable, Sendable {
    public let eventID: String
    public let cursor: Int64
    public let sequence: Int64
    public let traceID: String?
    public let replayed: Bool

    public init(
        eventID: String,
        cursor: Int64,
        sequence: Int64? = nil,
        traceID: String? = nil,
        replayed: Bool = false
    ) throws {
        guard RealtimeWireValue.isSafeString(
            eventID,
            maximumBytes: RealtimeProtocolLimits.maximumEventIDBytes
        ) else { throw RealtimeProtocolError.invalidEvent }
        guard cursor >= 0, sequence.map({ $0 == cursor }) ?? true else {
            throw RealtimeProtocolError.invalidCursor
        }
        if let traceID {
            guard RealtimeWireValue.isSafeString(
                traceID,
                maximumBytes: RealtimeProtocolLimits.maximumTraceIDBytes
            ) else { throw RealtimeProtocolError.invalidEvent }
        }
        self.eventID = eventID
        self.cursor = cursor
        self.sequence = cursor
        self.traceID = traceID
        self.replayed = replayed
    }
}

/// A bounded, forward-compatible durable event. The original JSON object is
/// retained as data so persistence/reducer layers can decode event-specific
/// fields without making the transport parser guess their schema.
public struct RealtimeDurableEvent: Equatable, Sendable,
    CustomStringConvertible
{
    public let event: String
    public let metadata: RealtimeDurableMetadata
    public let payload: Data

    public var description: String {
        "RealtimeDurableEvent(event: \(event), cursor: \(metadata.cursor), payload: <redacted>)"
    }

    public var libraryChange: RealtimeLibraryChange? {
        RealtimeLibraryChange.parse(event: self)
    }

    public static func parse(frame data: Data) -> [Self] {
        guard !data.isEmpty,
              data.count <= RealtimeProtocolLimits.maximumFrameBytes,
              let root = try? JSONSerialization.jsonObject(with: data)
        else { return [] }

        if let object = root as? [String: Any] {
            return parse(object: object).map { [$0] } ?? []
        }
        guard let objects = root as? [[String: Any]],
              objects.count <= RealtimeProtocolLimits.maximumBatchItems
        else { return [] }
        var events: [Self] = []
        events.reserveCapacity(objects.count)
        for object in objects {
            if let event = parse(object: object) {
                events.append(event)
            } else if claimsDurableMetadata(object) {
                // A later cumulative ACK must not cross a malformed durable
                // item that appeared earlier in the same delivery batch.
                return []
            }
        }
        return events
    }

    static func parse(object: [String: Any]) -> Self? {
        guard let event = RealtimeWireValue.safeString(
            object["event"],
            maximumBytes: RealtimeProtocolLimits.maximumEventNameBytes,
            normalized: true
        ), !isControlOrEphemeral(event, object: object),
        let eventID = RealtimeWireValue.safeString(
            object["event_id"],
            maximumBytes: RealtimeProtocolLimits.maximumEventIDBytes
        ) else { return nil }

        let cursor = RealtimeWireValue.nonnegativeInteger(object["cursor"])
        let sequence = RealtimeWireValue.nonnegativeInteger(object["sequence"])
        guard cursor != nil || sequence != nil else { return nil }
        let effectiveCursor = cursor ?? sequence!
        guard cursor.map({ $0 == effectiveCursor }) ?? true,
              sequence.map({ $0 == effectiveCursor }) ?? true
        else { return nil }

        let traceID: String?
        if object.keys.contains("trace_id") {
            guard let value = RealtimeWireValue.safeString(
                object["trace_id"],
                maximumBytes: RealtimeProtocolLimits.maximumTraceIDBytes
            ) else { return nil }
            traceID = value
        } else {
            traceID = nil
        }

        let replayed: Bool
        if object.keys.contains("replayed") {
            guard let value = RealtimeWireValue.boolean(object["replayed"])
            else { return nil }
            replayed = value
        } else {
            replayed = false
        }

        guard JSONSerialization.isValidJSONObject(object),
              let payload = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.sortedKeys]
              ), payload.count <= RealtimeProtocolLimits.maximumFrameBytes,
              let metadata = try? RealtimeDurableMetadata(
                  eventID: eventID,
                  cursor: effectiveCursor,
                  sequence: effectiveCursor,
                  traceID: traceID,
                  replayed: replayed
              )
        else { return nil }
        return Self(event: event, metadata: metadata, payload: payload)
    }

    private static func isControlOrEphemeral(
        _ event: String,
        object: [String: Any]
    ) -> Bool {
        if object["call_id"] != nil { return true }
        switch event {
        case "connected", "replay_complete", "replay_reset_required",
             "operation_ack", "event_ack", "client_ack", "resume", "ping",
             "pong", "typing", "presence", "online_status", "heartbeat",
             "offer", "answer", "ice", "camera_state", "reject", "hangup":
            return true
        default:
            return event.hasPrefix("call_")
        }
    }

    private static func claimsDurableMetadata(_ object: [String: Any]) -> Bool {
        object.keys.contains("event_id")
            && (object.keys.contains("cursor")
                || object.keys.contains("sequence"))
    }
}

public enum RealtimeLibrary: String, Equatable, Sendable, Codable {
    case gifs
    case stickers
}

/// Typed invalidation for a GIF/sticker library. `revision` is only a lower
/// bound hint; callers must reconcile the authoritative REST snapshot.
public struct RealtimeLibraryChange: Equatable, Sendable {
    public let library: RealtimeLibrary
    public let revision: Int64
    public let metadata: RealtimeDurableMetadata

    static func parse(event: RealtimeDurableEvent) -> Self? {
        let expectedLibrary: RealtimeLibrary
        switch event.event {
        case "gif_library_changed":
            expectedLibrary = .gifs
        case "sticker_library_changed":
            expectedLibrary = .stickers
        default:
            return nil
        }
        guard let object = try? JSONSerialization.jsonObject(
            with: event.payload
        ) as? [String: Any],
        let rawLibrary = RealtimeWireValue.safeString(
            object["library"], maximumBytes: 32, normalized: true
        ), let library = RealtimeLibrary(rawValue: rawLibrary),
        library == expectedLibrary,
        let revision = RealtimeWireValue.nonnegativeInteger(object["revision"])
        else { return nil }
        return Self(
            library: library,
            revision: revision,
            metadata: event.metadata
        )
    }
}

/// Forward-compatible scope value used by replay reset. Unknown bounded values
/// remain available to the reconciliation owner instead of being discarded.
public struct RealtimeReconciliationScope: RawRepresentable, Hashable,
    Sendable, Codable
{
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let profile = Self(rawValue: "profile")
    public static let chats = Self(rawValue: "chats")
    public static let messages = Self(rawValue: "messages")
    public static let unread = Self(rawValue: "unread")
    public static let sessions = Self(rawValue: "sessions")
    public static let settings = Self(rawValue: "settings")
    public static let stickers = Self(rawValue: "stickers")
    public static let gifs = Self(rawValue: "gifs")
}

public struct RealtimeConnected: Equatable, Sendable {
    public let protocolVersion: Int
    public let capabilities: Set<String>
    public let eventCatalogVersion: String?
    public let contractIDs: Set<String>
    /// Diagnostic server head. It is deliberately not named/applied as a local
    /// cursor and must never advance durable client state.
    public let serverCursor: Int64?
    public let resumeFrom: Int64?
}

public struct RealtimeReplayComplete: Equatable, Sendable {
    public let fromCursor: Int64
    public let nextCursor: Int64
    public let latestCursor: Int64
    public let hasMore: Bool
    public let resetRequired: Bool
}

public struct RealtimeReplayResetRequired: Equatable, Sendable {
    public let reason: String
    public let requestedCursor: Int64?
    public let oldestCursor: Int64?
    public let latestCursor: Int64?
    public let scopes: Set<RealtimeReconciliationScope>
}

public enum RealtimeServerControl: Equatable, Sendable {
    case connected(RealtimeConnected)
    case replayComplete(RealtimeReplayComplete)
    case replayResetRequired(RealtimeReplayResetRequired)

    public static func parse(frame data: Data) -> Self? {
        guard !data.isEmpty,
              data.count <= RealtimeProtocolLimits.maximumFrameBytes,
              let object = try? JSONSerialization.jsonObject(with: data)
                  as? [String: Any]
        else { return nil }
        return parse(object: object)
    }

    static func parse(object: [String: Any]) -> Self? {
        guard let event = RealtimeWireValue.safeString(
            object["event"],
            maximumBytes: RealtimeProtocolLimits.maximumEventNameBytes,
            normalized: true
        ) else { return nil }

        switch event {
        case "connected":
            guard let rawVersion = RealtimeWireValue.nonnegativeInteger(
                object["protocol_version"]
            ), rawVersion > 0, rawVersion <= Int64(Int.max),
            let capabilities = RealtimeWireValue.stringSet(
                object["capabilities"],
                maximumItems: RealtimeProtocolLimits.maximumCapabilityItems,
                maximumBytes: RealtimeProtocolLimits.maximumCapabilityBytes
            ) else { return nil }
            let cursor = optionalCursor(object, key: "cursor")
            let resumeFrom = optionalCursor(object, key: "resume_from")
            let eventCatalogVersion: String?
            if object.keys.contains("event_catalog_version") {
                guard let value = RealtimeWireValue.safeString(
                    object["event_catalog_version"],
                    maximumBytes: RealtimeProtocolLimits.maximumCapabilityBytes
                ) else { return nil }
                eventCatalogVersion = value
            } else {
                eventCatalogVersion = nil
            }
            let contractIDs: Set<String>
            if object.keys.contains("contract_ids") {
                guard let values = RealtimeWireValue.stringSet(
                    object["contract_ids"],
                    maximumItems: RealtimeProtocolLimits.maximumContractItems,
                    maximumBytes: RealtimeProtocolLimits.maximumContractIDBytes
                ) else { return nil }
                contractIDs = values
            } else {
                contractIDs = []
            }
            guard cursor.isValid, resumeFrom.isValid else { return nil }
            return .connected(
                RealtimeConnected(
                    protocolVersion: Int(rawVersion),
                    capabilities: capabilities,
                    eventCatalogVersion: eventCatalogVersion,
                    contractIDs: contractIDs,
                    serverCursor: cursor.value,
                    resumeFrom: resumeFrom.value
                )
            )

        case "replay_complete":
            guard let from = RealtimeWireValue.nonnegativeInteger(
                object["from_cursor"]
            ), let next = RealtimeWireValue.nonnegativeInteger(
                object["next_cursor"]
            ), let latest = RealtimeWireValue.nonnegativeInteger(
                object["latest_cursor"]
            ), let hasMore = RealtimeWireValue.boolean(object["has_more"]),
            let resetRequired = RealtimeWireValue.boolean(
                object["reset_required"]
            ), latest >= next,
            resetRequired || next >= from,
            !hasMore || (!resetRequired && next > from)
            else { return nil }
            return .replayComplete(
                RealtimeReplayComplete(
                    fromCursor: from,
                    nextCursor: next,
                    latestCursor: latest,
                    hasMore: hasMore,
                    resetRequired: resetRequired
                )
            )

        case "replay_reset_required":
            guard let reason = RealtimeWireValue.safeString(
                object["reason"], maximumBytes: 128, normalized: true
            ), let scopes = RealtimeWireValue.scopeSet(object["scope"])
            else { return nil }
            let requested = optionalCursor(object, key: "requested_cursor")
            let oldest = optionalCursor(object, key: "oldest_cursor")
            let latest = optionalCursor(object, key: "latest_cursor")
            guard requested.isValid, oldest.isValid, latest.isValid else {
                return nil
            }
            return .replayResetRequired(
                RealtimeReplayResetRequired(
                    reason: reason,
                    requestedCursor: requested.value,
                    oldestCursor: oldest.value,
                    latestCursor: latest.value,
                    scopes: scopes
                )
            )

        default:
            return nil
        }
    }

    private static func optionalCursor(
        _ object: [String: Any],
        key: String
    ) -> (isValid: Bool, value: Int64?) {
        guard object.keys.contains(key) else { return (true, nil) }
        guard let cursor = RealtimeWireValue.nonnegativeInteger(object[key])
        else { return (false, nil) }
        return (true, cursor)
    }
}

public enum RealtimeReplayAction: Equatable, Sendable {
    case waitForDurableRecovery
    case resume(cursor: Int64)
    case readyForOperations
}

/// Pure replay-page policy shared by transports and unit tests. A page can
/// advance only when every durable event on it crossed the commit boundary;
/// reset flows remain blocked until their REST rebuild records a cursor.
public enum RealtimeReplayPlanner {
    public static func action(
        after page: RealtimeReplayComplete,
        pageBlocked: Bool,
        resetObserved: Bool
    ) -> RealtimeReplayAction {
        guard !pageBlocked, !resetObserved else {
            return .waitForDurableRecovery
        }
        return page.hasMore
            ? .resume(cursor: page.nextCursor)
            : .readyForOperations
    }
}

public enum RealtimeEventCommitOutcome: Equatable, Sendable {
    case applied
    case duplicate
}

public typealias RealtimeDurableEventCommitHandler = @Sendable (
    RealtimeDurableEvent
) async throws -> RealtimeEventCommitOutcome

public struct RealtimeEventAcknowledgement: Equatable, Sendable,
    CustomStringConvertible
{
    public let eventID: String
    public let cursor: Int64
    public let frame: Data

    public var description: String {
        "RealtimeEventAcknowledgement(cursor: \(cursor), eventID: <redacted>)"
    }

    public init(eventID: String, cursor: Int64) throws {
        guard RealtimeWireValue.isSafeString(
            eventID,
            maximumBytes: RealtimeProtocolLimits.maximumEventIDBytes
        ) else { throw RealtimeProtocolError.invalidEvent }
        guard cursor >= 0 else { throw RealtimeProtocolError.invalidCursor }
        let object: [String: Any] = [
            "event": "event_ack",
            "event_id": eventID,
            "cursor": cursor,
        ]
        guard let frame = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.sortedKeys]
        ) else { throw RealtimeProtocolError.invalidPayload }
        self.eventID = eventID
        self.cursor = cursor
        self.frame = frame
    }

    public init(committedEvent event: RealtimeDurableEvent) throws {
        self = try Self(
            eventID: event.metadata.eventID,
            cursor: event.metadata.cursor
        )
    }
}

public struct RealtimeOperationKind: RawRepresentable, Hashable, Sendable,
    Codable
{
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let message = Self(rawValue: "message")
    public static let messageEdit = Self(rawValue: "message_edit")
    public static let messageDelete = Self(rawValue: "message_delete")
    public static let read = Self(rawValue: "read")
    public static let reaction = Self(rawValue: "reaction")
    public static let forward = Self(rawValue: "forward")
    public static let messagePin = Self(rawValue: "message_pin")
    public static let messageUnpin = Self(rawValue: "message_unpin")

    public var isSupportedDurableOperation: Bool {
        Self.supported.contains(self)
    }

    private static let supported: Set<Self> = [
        .message, .messageEdit, .messageDelete, .read, .reaction, .forward,
        .messagePin, .messageUnpin,
    ]
}

/// An idempotent outbound mutation. `payload` is canonical JSON containing
/// only event-specific fields; transport-owned fields are injected into
/// `frame` and cannot be overridden by callers.
public struct RealtimeDurableOperation: Equatable, Sendable,
    CustomStringConvertible
{
    public let operation: RealtimeOperationKind
    public let operationID: String
    public let payload: Data
    public let frame: Data

    public var description: String {
        "RealtimeDurableOperation(operation: \(operation.rawValue), operationID: <redacted>, payload: <redacted>)"
    }

    public init(
        operation: RealtimeOperationKind,
        operationID: String,
        payload: Data
    ) throws {
        guard operation.isSupportedDurableOperation,
              RealtimeWireValue.isSafeString(
                  operation.rawValue,
                  maximumBytes: RealtimeProtocolLimits.maximumEventNameBytes
              )
        else { throw RealtimeProtocolError.invalidOperation }
        guard RealtimeWireValue.isSafeString(
            operationID,
            maximumBytes: RealtimeProtocolLimits.maximumOperationIDBytes
        ) else { throw RealtimeProtocolError.invalidOperationID }
        guard payload.count <= RealtimeProtocolLimits.maximumOperationPayloadBytes
        else { throw RealtimeProtocolError.payloadTooLarge }
        guard let object = try? JSONSerialization.jsonObject(with: payload)
            as? [String: Any],
        !object.keys.contains("event"),
        !object.keys.contains("operation_id"),
        !object.keys.contains("idempotency_key"),
        JSONSerialization.isValidJSONObject(object),
        let canonicalPayload = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.sortedKeys]
        ), canonicalPayload.count
            <= RealtimeProtocolLimits.maximumOperationPayloadBytes
        else { throw RealtimeProtocolError.invalidPayload }

        var frameObject = object
        frameObject["event"] = operation.rawValue
        frameObject["operation_id"] = operationID
        frameObject["idempotency_key"] = operationID
        guard let frame = try? JSONSerialization.data(
            withJSONObject: frameObject,
            options: [.sortedKeys]
        ), frame.count <= RealtimeProtocolLimits.maximumFrameBytes
        else { throw RealtimeProtocolError.payloadTooLarge }

        self.operation = operation
        self.operationID = operationID
        self.payload = canonicalPayload
        self.frame = frame
    }
}

public enum RealtimeOperationStatus: String, Equatable, Sendable, Codable {
    case accepted
    case duplicate
    case rejected
}

public struct RealtimeOperationFailure: Equatable, Sendable {
    public let code: String?
    public let message: String?
}

public enum RealtimeOperationResolution: Equatable, Sendable {
    case succeeded
    case retrySameOperation
    case terminalFailure
    case fatalOperationIDConflict
}

public struct RealtimeOperationAcknowledgement: Equatable, Sendable,
    CustomStringConvertible
{
    public let operation: RealtimeOperationKind
    public let operationID: String
    public let status: RealtimeOperationStatus
    public let retryable: Bool
    public let serverTimestamp: String?
    public let traceID: String?
    public let result: Data?
    public let failure: RealtimeOperationFailure?
    /// Diagnostic only. This value never advances the applied event cursor.
    public let serverEventCursor: Int64?

    public var resolution: RealtimeOperationResolution {
        switch status {
        case .accepted, .duplicate:
            return .succeeded
        case .rejected:
            if failure?.code == "operation_id_reused_with_different_payload" {
                return .fatalOperationIDConflict
            }
            return retryable ? .retrySameOperation : .terminalFailure
        }
    }

    public var description: String {
        "RealtimeOperationAcknowledgement(operation: \(operation.rawValue), status: \(status.rawValue), identifiers/result: <redacted>)"
    }

    public static func parse(frame data: Data) -> Self? {
        guard !data.isEmpty,
              data.count <= RealtimeProtocolLimits.maximumFrameBytes,
              let root = try? JSONSerialization.jsonObject(with: data)
                  as? [String: Any]
        else { return nil }
        let object = (root["ack"] as? [String: Any]) ?? root
        return parse(object: object)
    }

    static func parse(object: [String: Any]) -> Self? {
        guard RealtimeWireValue.safeString(
            object["event"],
            maximumBytes: RealtimeProtocolLimits.maximumEventNameBytes,
            normalized: true
        ) == "operation_ack",
        let rawOperation = RealtimeWireValue.safeString(
            object["operation"],
            maximumBytes: RealtimeProtocolLimits.maximumEventNameBytes,
            normalized: true
        ), let operationID = operationID(in: object),
        let rawStatus = RealtimeWireValue.safeString(
            object["status"], maximumBytes: 32, normalized: true
        ), let status = RealtimeOperationStatus(rawValue: rawStatus)
        else { return nil }

        let retryable: Bool
        if object.keys.contains("retryable") {
            guard let value = RealtimeWireValue.boolean(object["retryable"])
            else { return nil }
            retryable = value
        } else {
            retryable = false
        }
        guard status == .rejected || !retryable else { return nil }

        let serverTimestamp = optionalSafeString(
            object, key: "server_ts", maximumBytes: 64
        )
        let traceID = optionalSafeString(
            object,
            key: "trace_id",
            maximumBytes: RealtimeProtocolLimits.maximumTraceIDBytes
        )
        guard serverTimestamp.isValid, traceID.isValid else { return nil }

        let serverCursor = optionalCursor(object, key: "server_event_cursor")
        guard serverCursor.isValid else { return nil }

        let result = encodedOptionalValue(
            object, key: "result",
            maximumBytes: RealtimeProtocolLimits.maximumOperationResultBytes
        )
        guard result.isValid else { return nil }
        let failure = parseFailure(object["error"] ?? object["detail"])
        if object.keys.contains("error") || object.keys.contains("detail") {
            guard failure.isValid else { return nil }
        }

        return Self(
            operation: RealtimeOperationKind(rawValue: rawOperation),
            operationID: operationID,
            status: status,
            retryable: retryable,
            serverTimestamp: serverTimestamp.value,
            traceID: traceID.value,
            result: result.value,
            failure: failure.value,
            serverEventCursor: serverCursor.value
        )
    }

    private static func operationID(in object: [String: Any]) -> String? {
        let operationID = RealtimeWireValue.safeString(
            object["operation_id"],
            maximumBytes: RealtimeProtocolLimits.maximumOperationIDBytes
        )
        let idempotencyKey = RealtimeWireValue.safeString(
            object["idempotency_key"],
            maximumBytes: RealtimeProtocolLimits.maximumOperationIDBytes
        )
        guard operationID != nil || idempotencyKey != nil,
              operationID == nil || idempotencyKey == nil
                || operationID == idempotencyKey
        else { return nil }
        return operationID ?? idempotencyKey
    }

    private static func optionalSafeString(
        _ object: [String: Any],
        key: String,
        maximumBytes: Int
    ) -> (isValid: Bool, value: String?) {
        guard object.keys.contains(key) else { return (true, nil) }
        guard let value = RealtimeWireValue.safeString(
            object[key], maximumBytes: maximumBytes
        ) else { return (false, nil) }
        return (true, value)
    }

    private static func optionalCursor(
        _ object: [String: Any],
        key: String
    ) -> (isValid: Bool, value: Int64?) {
        guard object.keys.contains(key) else { return (true, nil) }
        guard let value = RealtimeWireValue.nonnegativeInteger(object[key])
        else { return (false, nil) }
        return (true, value)
    }

    private static func encodedOptionalValue(
        _ object: [String: Any],
        key: String,
        maximumBytes: Int
    ) -> (isValid: Bool, value: Data?) {
        guard object.keys.contains(key) else { return (true, nil) }
        guard let value = object[key], !(value is NSNull),
              JSONSerialization.isValidJSONObject(["value": value]),
              let data = try? JSONSerialization.data(
                  withJSONObject: value,
                  options: [.fragmentsAllowed, .sortedKeys]
              ), data.count <= maximumBytes
        else {
            return object[key] is NSNull ? (true, nil) : (false, nil)
        }
        return (true, data)
    }

    private static func parseFailure(
        _ value: Any?
    ) -> (isValid: Bool, value: RealtimeOperationFailure?) {
        guard let value, !(value is NSNull) else { return (true, nil) }
        if let string = RealtimeWireValue.safeString(
            value,
            maximumBytes: RealtimeProtocolLimits.maximumErrorCodeBytes,
            normalized: true
        ) {
            return (
                true,
                RealtimeOperationFailure(code: string, message: nil)
            )
        }
        guard let object = value as? [String: Any] else {
            return (false, nil)
        }
        let code = optionalSafeString(
            object,
            key: "code",
            maximumBytes: RealtimeProtocolLimits.maximumErrorCodeBytes
        )
        let message = optionalSafeString(
            object,
            key: "message",
            maximumBytes: RealtimeProtocolLimits.maximumErrorMessageBytes
        )
        guard code.isValid, message.isValid,
              code.value != nil || message.value != nil
        else { return (false, nil) }
        return (
            true,
            RealtimeOperationFailure(
                code: code.value,
                message: message.value
            )
        )
    }
}

public enum RealtimeOperationTransportError: Error, Equatable, Sendable {
    case notConnected
    case operationAlreadyPending
    case operationBindingCapacityExceeded
    case operationIDConflict
    case acknowledgementMismatch
    case timeout
}

/// Public boundary used by outbox owners. Successful WebSocket transmission is
/// intentionally not exposed as success; completion requires operation_ack.
public protocol RealtimeDurableOperationSending: Sendable {
    func sendDurableOperation(
        _ operation: RealtimeDurableOperation,
        timeout: Duration
    ) async throws -> RealtimeOperationAcknowledgement
}

public extension RealtimeDurableOperationSending {
    func sendDurableOperation(
        _ operation: RealtimeDurableOperation
    ) async throws -> RealtimeOperationAcknowledgement {
        try await sendDurableOperation(operation, timeout: .seconds(20))
    }
}

/// Module-internal bounded scalar parser shared by WebSocket frames and the
/// authenticated REST operation-status fallback.
enum RealtimeWireValue {
    static func isSafeString(_ value: String, maximumBytes: Int) -> Bool {
        !value.isEmpty
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.utf8.count <= maximumBytes
            && !value.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
    }

    static func safeString(
        _ value: Any?,
        maximumBytes: Int,
        normalized: Bool = false
    ) -> String? {
        guard let value = value as? String,
              isSafeString(value, maximumBytes: maximumBytes)
        else { return nil }
        return normalized ? value.lowercased() : value
    }

    static func nonnegativeInteger(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID()
        else { return nil }
        let string = number.stringValue
        guard !string.contains("."), !string.contains("e"),
              !string.contains("E"), let integer = Int64(string), integer >= 0
        else { return nil }
        return integer
    }

    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID()
        else { return nil }
        return number.boolValue
    }

    static func stringSet(
        _ value: Any?,
        maximumItems: Int,
        maximumBytes: Int
    ) -> Set<String>? {
        guard let values = value as? [Any], values.count <= maximumItems
        else { return nil }
        var result = Set<String>()
        for raw in values {
            guard let value = safeString(
                raw,
                maximumBytes: maximumBytes,
                normalized: true
            ) else { return nil }
            result.insert(value)
        }
        return result
    }

    static func scopeSet(_ value: Any?) -> Set<RealtimeReconciliationScope>? {
        guard let values = value as? [Any],
              values.count <= RealtimeProtocolLimits.maximumScopeItems
        else { return nil }
        var result = Set<RealtimeReconciliationScope>()
        for raw in values {
            guard let value = safeString(
                raw,
                maximumBytes: RealtimeProtocolLimits.maximumScopeBytes,
                normalized: true
            ) else { return nil }
            result.insert(RealtimeReconciliationScope(rawValue: value))
        }
        return result
    }
}

public struct RealtimeEventEnvelope: Equatable, Sendable {
    public let eventID: EventID
    public let accountID: AccountID
    public let type: String
    public let version: Int64
    public let sequence: Int64?
    public let entityID: String?
    public let occurredAt: Date
    public let payload: Data

    public init(
        eventID: EventID,
        accountID: AccountID,
        type: String,
        version: Int64,
        sequence: Int64? = nil,
        entityID: String? = nil,
        occurredAt: Date,
        payload: Data
    ) {
        self.eventID = eventID
        self.accountID = accountID
        self.type = type
        self.version = version
        self.sequence = sequence
        self.entityID = entityID
        self.occurredAt = occurredAt
        self.payload = payload
    }
}

public enum EventAdmission: Equatable, Sendable {
    case apply
    case duplicate
    case stale
    case reconcile(expectedAfter: Int64, received: Int64)
}

/// Admission control only. Durable event IDs/versions live in persistence.
public actor RealtimeAdmissionController {
    private var recentEventIDs: Set<EventID> = []
    private var versions: [String: Int64] = [:]
    private let recentLimit: Int

    public init(recentLimit: Int = 4_096) {
        self.recentLimit = max(128, recentLimit)
    }

    public func admit(_ event: RealtimeEventEnvelope) -> EventAdmission {
        if recentEventIDs.contains(event.eventID) { return .duplicate }

        guard let entityID = event.entityID else { return .apply }
        let key = entityKey(for: event, entityID: entityID)
        let current = versions[key] ?? -1
        if event.version < current { return .stale }
        if event.version > current + 1, current >= 0 {
            return .reconcile(expectedAfter: current, received: event.version)
        }
        return .apply
    }

    /// Call only after the reducer state has crossed its durable boundary.
    public func markApplied(_ event: RealtimeEventEnvelope) {
        if recentEventIDs.count >= recentLimit {
            // This is only an in-memory accelerator. Durable deduplication is
            // performed by NexusPersistence.
            recentEventIDs.removeAll(keepingCapacity: true)
        }
        recentEventIDs.insert(event.eventID)
        guard let entityID = event.entityID else { return }
        let key = entityKey(for: event, entityID: entityID)
        versions[key] = max(versions[key] ?? -1, event.version)
    }

    private func entityKey(
        for event: RealtimeEventEnvelope,
        entityID: String
    ) -> String {
        // update/delete/read variants share one entity version stream.
        let namespace = event.type.split(separator: ".", maxSplits: 1)
            .first.map(String.init) ?? "entity"
        return "\(event.accountID.rawValue)|\(namespace)|\(entityID)"
    }
}
