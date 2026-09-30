import Foundation

/// A bounded FIFO memory of ICE candidates. WebRTC can legitimately repeat a
/// candidate, but an untrusted peer must not grow per-call dedupe state without
/// bound by continuously sending unique candidates.
struct BoundedICEDeduplicator: Sendable {
    static let capacity = 256

    private let limit: Int
    private var insertionOrder: [CallICECandidate] = []

    init(capacity: Int = Self.capacity) {
        limit = max(1, min(capacity, Self.capacity))
    }

    var count: Int { insertionOrder.count }

    mutating func insert(_ candidate: CallICECandidate) -> Bool {
        guard !insertionOrder.contains(candidate) else { return false }
        if insertionOrder.count >= limit {
            insertionOrder.removeFirst()
        }
        insertionOrder.append(candidate)
        return true
    }
}

enum CallDeliveryAcknowledgementRetryPolicy {
    static let maximumAttempts = 3

    static func delay(afterFailedAttempt attempt: Int) -> Duration {
        let boundedAttempt = max(0, min(attempt, maximumAttempts - 2))
        return .milliseconds(250 * Int64(1 << boundedAttempt))
    }
}

enum CallPeerDisconnectRecoveryPolicy {
    /// WebRTC `.disconnected` is explicitly transient. Give ICE a short chance
    /// to recover, then consult the authoritative call record rather than
    /// guessing that the peer has ended the call.
    static let gracePeriod: Duration = .seconds(2)
}

/// Serializes CallKit, REST, signaling, and peer-connection state for every
/// call_id. It deliberately has no "accepted" state that can be reached by a
/// CallKit tap alone.
public actor CallCoordinator {
    private enum Direction {
        case incoming
        case outgoing
    }

    private struct ManagedCall {
        let callID: CallID
        let callUUID: UUID
        let callerID: CallUserID
        let mediaType: CallMediaType
        let direction: Direction
        let peerRoutingID: CallID
        let deliveryAuthorization: CallDeliveryAuthorization
        let deliverySecret: CallSensitiveString?
        let expiresAt: Date
        let expiryGeneration: UInt64
        var offer: CallSessionDescription?
        var phase: ManagedCallPhase
        var peer: (any CallPeerConnection)?
        var remoteDescriptionSet: Bool
        var localAnswerSet: Bool
        var answerSent: Bool
        var remoteAnswerApplied: Bool
        var bufferedRemoteICE: [CallICECandidate]
        var observedRemoteICE: BoundedICEDeduplicator
        var bufferedLocalICE: [CallICECandidate]
        var observedLocalICE: BoundedICEDeduplicator
        var connectedAt: Date?
        var peerConnectionState: CallPeerConnectionState
        var deliveryAcknowledged: Bool
        var deliveryAcknowledgementExhausted: Bool
        var answerAttemptID: UUID?
        var pendingAnswerAction: (any CallAnswerActionCompleting)?
    }

    private struct ManagedCallIdentity: Equatable, Sendable {
        let callID: CallID
        let callUUID: UUID
        let expiryGeneration: UInt64
    }

    private struct DeliveryAcknowledgementOperation {
        let identity: ManagedCallIdentity
        let task: Task<Bool, Never>
    }

    private struct PeerDisconnectRecoveryOperation {
        let identity: ManagedCallIdentity
        let generation: UInt64
        let task: Task<Void, Never>
    }

    private struct PendingOutgoingCall {
        let callUUID: UUID
        let peerID: CallUserID
        let chatID: String?
        let mediaType: CallMediaType
        let peerRoutingID: CallID
        let generation: UInt64
        var startAttempted: Bool
        var peer: (any CallPeerConnection)?
        var localOffer: CallSessionDescription?
        var bufferedLocalICE: [CallICECandidate]
        var observedLocalICE: BoundedICEDeduplicator
    }

    private let rest: any CallRESTServing
    private let signaling: any CallSignalingSending
    private let peerFactory: any CallPeerConnectionFactory
    private let callKit: any CallKitReporting
    private let answerPreflight: any CallAnswerPreflighting
    private let now: @Sendable () -> Date
    private let uuid: @Sendable () -> UUID
    private let expirySleep: CallExpirySleep
    private let deliveryAcknowledgementSleep: CallExpirySleep
    private let peerDisconnectSleep: CallExpirySleep
    private var calls: [CallID: ManagedCall] = [:]
    private var expiryTasks: [CallID: Task<Void, Never>] = [:]
    private var deliveryAcknowledgementOperations:
        [CallID: DeliveryAcknowledgementOperation] = [:]
    private var peerDisconnectRecoveryOperations:
        [CallID: PeerDisconnectRecoveryOperation] = [:]
    private var pendingOutgoingCalls: [UUID: PendingOutgoingCall] = [:]
    private var pendingOutgoingUUIDByRoute: [CallID: UUID] = [:]
    private var canonicalCallIDByPeerRoute: [CallID: CallID] = [:]
    private var earlyOutgoingTerminalEvents: [CallID: CallTerminalDisposition] = [:]
    private var earlyOutgoingNonterminalEvents: [CallID: [CallSignalingInboundEvent]] = [:]
    private var outgoingTimeoutTasks: [UUID: Task<Void, Never>] = [:]
    private var nextExpiryGeneration: UInt64 = 0
    private var nextPeerDisconnectRecoveryGeneration: UInt64 = 0
    private var nextOutgoingGeneration: UInt64 = 0
    private let outgoingTimeout: Duration
    private let outgoingSleep: CallExpirySleep

    public init(
        rest: any CallRESTServing,
        signaling: any CallSignalingSending,
        peerFactory: any CallPeerConnectionFactory,
        callKit: any CallKitReporting,
        answerPreflight: any CallAnswerPreflighting,
        now: @escaping @Sendable () -> Date = Date.init,
        uuid: @escaping @Sendable () -> UUID = UUID.init,
        expirySleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        },
        outgoingTimeout: Duration = .seconds(45),
        outgoingSleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        },
        deliveryAcknowledgementSleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        },
        peerDisconnectSleep: @escaping CallExpirySleep = { duration in
            try await Task.sleep(for: duration)
        }
    ) {
        self.rest = rest
        self.signaling = signaling
        self.peerFactory = peerFactory
        self.callKit = callKit
        self.answerPreflight = answerPreflight
        self.now = now
        self.uuid = uuid
        self.expirySleep = expirySleep
        self.outgoingTimeout = outgoingTimeout
        self.outgoingSleep = outgoingSleep
        self.deliveryAcknowledgementSleep = deliveryAcknowledgementSleep
        self.peerDisconnectSleep = peerDisconnectSleep
    }

    @discardableResult
    public func receiveIncoming(
        _ payload: IncomingCallPayload,
        deliveryAuthorization: CallDeliveryAuthorization
    ) async throws -> IncomingCallResult {
        _ = deliveryAuthorization
        if let existing = calls[payload.callID] {
            return .duplicate(uuid: existing.callUUID)
        }
        guard pendingOutgoingCalls.isEmpty else {
            throw CallCoordinatorError.callAlreadyActive
        }
        guard payload.expiresAt > now() else { return .expired }
        try payload.offer?.validateSize()

        let callUUID = uuid()
        nextExpiryGeneration &+= 1
        let expiryGeneration = nextExpiryGeneration
        calls[payload.callID] = ManagedCall(
            callID: payload.callID,
            callUUID: callUUID,
            callerID: payload.callerID,
            mediaType: payload.mediaType,
            direction: .incoming,
            peerRoutingID: payload.callID,
            deliveryAuthorization: deliveryAuthorization,
            deliverySecret: payload.deliverySecret,
            expiresAt: payload.expiresAt,
            expiryGeneration: expiryGeneration,
            offer: payload.offer,
            phase: .ringing,
            peer: nil,
            remoteDescriptionSet: false,
            localAnswerSet: false,
            answerSent: false,
            remoteAnswerApplied: false,
            bufferedRemoteICE: [],
            observedRemoteICE: BoundedICEDeduplicator(),
            bufferedLocalICE: [],
            observedLocalICE: BoundedICEDeduplicator(),
            connectedAt: nil,
            peerConnectionState: .new,
            deliveryAcknowledged: false,
            deliveryAcknowledgementExhausted: false,
            answerAttemptID: nil,
            pendingAnswerAction: nil
        )

        do {
            try await callKit.reportIncoming(
                CallKitIncomingCall(
                    callID: payload.callID,
                    uuid: callUUID,
                    callerID: payload.callerID,
                    hasVideo: payload.mediaType == .video
                )
            )
        } catch {
            _ = removeCall(callID: payload.callID)
            throw error
        }

        guard calls[payload.callID]?.expiryGeneration == expiryGeneration else {
            return .expired
        }
        guard payload.expiresAt > now() else {
            await terminate(callID: payload.callID, disposition: .unanswered)
            return .expired
        }
        scheduleExpiryWatchdog(
            callID: payload.callID,
            expiresAt: payload.expiresAt,
            generation: expiryGeneration
        )

        // Delivery acknowledgement is intentionally not awaited here. CallKit
        // can issue Answer/End immediately after reportNewIncomingCall; the
        // runtime must publish call_id <-> UUID before any network round trip.
        return .shown(uuid: callUUID, deliveryAcknowledged: false)
    }

    /// Called by the runtime only after it has indexed the newly reported
    /// CallKit UUID. Failure is retriable and never fabricates an answered call.
    @discardableResult
    public func acknowledgeDelivery(
        callID: CallID,
        authorization: CallDeliveryAuthorization,
        sessionIsValid: @escaping @Sendable () async -> Bool = { true }
    ) async -> Bool {
        guard let call = calls[callID],
              call.deliveryAuthorization == authorization
        else { return false }
        if call.deliveryAcknowledged { return true }
        guard !call.deliveryAcknowledgementExhausted else { return false }

        let identity = managedCallIdentity(call)
        let task: Task<Bool, Never>
        if let operation = deliveryAcknowledgementOperations[callID],
           operation.identity == identity
        {
            task = operation.task
        } else {
            task = Task { [weak self] in
                guard let self else { return false }
                return await self.performDeliveryAcknowledgement(
                    identity: identity,
                    authorization: authorization,
                    sessionIsValid: sessionIsValid
                )
            }
            deliveryAcknowledgementOperations[callID] =
                DeliveryAcknowledgementOperation(
                    identity: identity,
                    task: task
                )
        }

        // The retry train belongs to this call/session generation, not to an
        // arbitrary waiter. A duplicate delivery callback may be cancelled
        // without sabotaging the owner operation; call removal is the sole
        // cancellation authority for the shared task.
        let result = await task.value
        if deliveryAcknowledgementOperations[callID]?.identity == identity {
            deliveryAcknowledgementOperations.removeValue(forKey: callID)
        }
        return result
    }

    private func performDeliveryAcknowledgement(
        identity: ManagedCallIdentity,
        authorization: CallDeliveryAuthorization,
        sessionIsValid: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        for attempt in 0..<CallDeliveryAcknowledgementRetryPolicy.maximumAttempts {
            guard await canAcknowledgeDelivery(
                identity: identity,
                authorization: authorization,
                sessionIsValid: sessionIsValid
            ) else {
                markDeliveryAcknowledgementExhausted(ifCurrent: identity)
                return false
            }
            guard let call = calls[identity.callID] else { return false }

            do {
                switch authorization {
                case .accessTokenAvailable:
                    try await rest.delivered(
                        callID: identity.callID,
                        body: CallDeliveredBody()
                    )
                case .nativeSecret:
                    guard let secret = call.deliverySecret else {
                        throw CallCoordinatorError.missingDeliverySecret
                    }
                    try await rest.nativeDelivered(
                        callID: identity.callID,
                        body: CallNativeDeliveredBody(deliverySecret: secret)
                    )
                }
                guard !Task.isCancelled, await sessionIsValid(),
                      deliveryCallMatches(
                          identity,
                          authorization: authorization
                      )
                else {
                    markDeliveryAcknowledgementExhausted(ifCurrent: identity)
                    return false
                }
                calls[identity.callID]?.deliveryAcknowledged = true
                return true
            } catch {
                guard deliveryCallMatches(
                    identity,
                    authorization: authorization
                ) else { return false }
                // The live REST adapter normalizes timeouts, 5xx responses and
                // lower transport failures to `.transport`. Authentication,
                // authorization, conflict and rate-limit responses require a
                // different owner/server decision and must not be hammered on
                // this fixed 250/500 ms schedule.
                guard (error as? CallServerError) == .transport else {
                    markDeliveryAcknowledgementExhausted(ifCurrent: identity)
                    return false
                }
                guard attempt + 1
                    < CallDeliveryAcknowledgementRetryPolicy.maximumAttempts
                else {
                    markDeliveryAcknowledgementExhausted(ifCurrent: identity)
                    return false
                }
                do {
                    try await deliveryAcknowledgementSleep(
                        CallDeliveryAcknowledgementRetryPolicy.delay(
                            afterFailedAttempt: attempt
                        )
                    )
                } catch {
                    markDeliveryAcknowledgementExhausted(ifCurrent: identity)
                    return false
                }
            }
        }
        markDeliveryAcknowledgementExhausted(ifCurrent: identity)
        return false
    }

    private func canAcknowledgeDelivery(
        identity: ManagedCallIdentity,
        authorization: CallDeliveryAuthorization,
        sessionIsValid: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        guard !Task.isCancelled,
              deliveryCallMatches(identity, authorization: authorization),
              await sessionIsValid()
        else { return false }
        return !Task.isCancelled
            && deliveryCallMatches(identity, authorization: authorization)
    }

    private func deliveryCallMatches(
        _ identity: ManagedCallIdentity,
        authorization: CallDeliveryAuthorization
    ) -> Bool {
        guard let call = calls[identity.callID] else { return false }
        return managedCallIdentity(call) == identity
            && call.deliveryAuthorization == authorization
            && !call.deliveryAcknowledged
            && !call.deliveryAcknowledgementExhausted
    }

    private func markDeliveryAcknowledgementExhausted(
        ifCurrent identity: ManagedCallIdentity
    ) {
        guard let call = calls[identity.callID],
              managedCallIdentity(call) == identity,
              !call.deliveryAcknowledged
        else { return }
        calls[identity.callID]?.deliveryAcknowledgementExhausted = true
    }

    /// Reserves the CallKit UUID before any asynchronous outgoing work begins.
    /// The returned identifier is local-only and exists solely to route early
    /// WebRTC callbacks until `/calls/start` allocates the authoritative ID.
    @discardableResult
    public func reserveOutgoing(
        callUUID: UUID,
        peerID: CallUserID,
        chatID: String? = nil,
        video: Bool
    ) throws -> CallID {
        guard pendingOutgoingCalls[callUUID] == nil,
              !calls.values.contains(where: { $0.callUUID == callUUID })
        else { throw CallCoordinatorError.duplicateOutgoingStart }
        guard calls.isEmpty, pendingOutgoingCalls.isEmpty else {
            throw CallCoordinatorError.callAlreadyActive
        }

        let peerRoutingID = try CallID(
            "local-outgoing-\(callUUID.uuidString.lowercased())"
        )
        let cleanChatID = chatID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleanChatID, !cleanChatID.isEmpty {
            guard cleanChatID.utf8.count <= 256,
                  !cleanChatID.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0)
                  })
            else { throw CallCoordinatorError.invalidChatID }
        }
        nextOutgoingGeneration &+= 1
        let generation = nextOutgoingGeneration
        pendingOutgoingCalls[callUUID] = PendingOutgoingCall(
            callUUID: callUUID,
            peerID: peerID,
            chatID: cleanChatID?.isEmpty == false ? cleanChatID : nil,
            mediaType: video ? .video : .audio,
            peerRoutingID: peerRoutingID,
            generation: generation,
            startAttempted: false,
            peer: nil,
            localOffer: nil,
            bufferedLocalICE: [],
            observedLocalICE: BoundedICEDeduplicator()
        )
        pendingOutgoingUUIDByRoute[peerRoutingID] = callUUID
        scheduleOutgoingTimeout(callUUID: callUUID, generation: generation)
        return peerRoutingID
    }

    /// Executes the authoritative legacy outgoing sequence:
    /// TURN -> peer/tracks -> local offer -> `/calls/start` -> WS offer -> ICE.
    public func startReservedOutgoing(callUUID: UUID) async throws -> CallID {
        guard var pending = pendingOutgoingCalls[callUUID] else {
            throw CallCoordinatorError.outgoingCancelled
        }
        guard !pending.startAttempted else {
            throw CallCoordinatorError.duplicateOutgoingStart
        }
        pending.startAttempted = true
        pendingOutgoingCalls[callUUID] = pending
        let generation = pending.generation

        await callKit.reportOutgoingStartedConnecting(
            uuid: callUUID,
            at: now()
        )

        var localPeer: (any CallPeerConnection)?
        do {
            try ensurePendingOutgoing(callUUID: callUUID, generation: generation)
            guard await answerPreflight.prepareForAnswer() else {
                throw CallCoordinatorError.microphonePermissionDenied
            }
            try ensurePendingOutgoing(callUUID: callUUID, generation: generation)

            let iceServers = try await rest.iceServers()
            try ensurePendingOutgoing(callUUID: callUUID, generation: generation)
            guard !iceServers.isEmpty else {
                throw CallCoordinatorError.outgoingStartFailed
            }

            let peer = try await peerFactory.makePeerConnection(
                callID: pending.peerRoutingID,
                iceServers: iceServers
            )
            localPeer = peer
            guard updatePendingOutgoingPeer(
                peer,
                callUUID: callUUID,
                generation: generation
            ) else {
                await peer.close()
                throw CallCoordinatorError.outgoingCancelled
            }

            try await peer.addLocalTracks(video: pending.mediaType == .video)
            try ensurePendingOutgoing(callUUID: callUUID, generation: generation)
            let offer = try await peer.createOffer()
            guard offer.type == .offer else {
                throw CallCoordinatorError.invalidOffer
            }
            try offer.validateSize()
            try ensurePendingOutgoing(callUUID: callUUID, generation: generation)
            try await peer.setLocalDescription(offer)
            try ensurePendingOutgoing(callUUID: callUUID, generation: generation)
            pendingOutgoingCalls[callUUID]?.localOffer = offer

            let response = try await rest.start(
                body: CallStartBody(
                    peerID: pending.peerID,
                    mediaType: pending.mediaType,
                    chatID: pending.chatID,
                    offer: offer
                )
            )
            if let earlyDisposition = earlyOutgoingTerminalEvents.removeValue(
                forKey: response.callID
            ) {
                await failPendingOutgoing(
                    callUUID: callUUID,
                    generation: generation,
                    peer: peer,
                    disposition: earlyDisposition
                )
                throw CallCoordinatorError.outgoingCancelled
            }
            if response.status?.isTerminal == true {
                throw CallCoordinatorError.serverDidNotActivate(
                    status: response.status?.rawValue ?? "terminal"
                )
            }
            guard let current = currentPendingOutgoing(
                callUUID: callUUID,
                generation: generation
            ) else {
                await cleanUpServerCall(
                    callID: response.callID,
                    peerID: pending.peerID
                )
                throw CallCoordinatorError.outgoingCancelled
            }
            guard calls[response.callID] == nil else {
                await cleanUpServerCall(
                    callID: response.callID,
                    peerID: pending.peerID
                )
                throw CallCoordinatorError.callAlreadyActive
            }
            guard calls.isEmpty else {
                await cleanUpServerCall(
                    callID: response.callID,
                    peerID: pending.peerID
                )
                throw CallCoordinatorError.callAlreadyActive
            }

            pendingOutgoingCalls.removeValue(forKey: callUUID)
            pendingOutgoingUUIDByRoute.removeValue(forKey: current.peerRoutingID)
            earlyOutgoingTerminalEvents.removeAll(keepingCapacity: true)
            let earlyNonterminalEvents = earlyOutgoingNonterminalEvents
                .removeValue(forKey: response.callID) ?? []
            earlyOutgoingNonterminalEvents.removeAll(keepingCapacity: true)
            canonicalCallIDByPeerRoute[current.peerRoutingID] = response.callID
            calls[response.callID] = ManagedCall(
                callID: response.callID,
                callUUID: callUUID,
                callerID: current.peerID,
                mediaType: current.mediaType,
                direction: .outgoing,
                peerRoutingID: current.peerRoutingID,
                deliveryAuthorization: .accessTokenAvailable,
                deliverySecret: nil,
                expiresAt: .distantFuture,
                expiryGeneration: generation,
                offer: offer,
                phase: .connecting,
                peer: peer,
                remoteDescriptionSet: false,
                localAnswerSet: false,
                answerSent: false,
                remoteAnswerApplied: false,
                bufferedRemoteICE: [],
                observedRemoteICE: BoundedICEDeduplicator(),
                bufferedLocalICE: current.bufferedLocalICE,
                observedLocalICE: current.observedLocalICE,
                connectedAt: nil,
                peerConnectionState: .new,
                deliveryAcknowledged: false,
                deliveryAcknowledgementExhausted: false,
                answerAttemptID: nil,
                pendingAnswerAction: nil
            )

            // REST owns call allocation. The signaling duplicate is best effort
            // and remains queued by the single authenticated signaling session.
            try? await signaling.send(
                .offer(
                    to: current.peerID,
                    callID: response.callID,
                    sdp: offer.sdp,
                    video: current.mediaType == .video
                )
            )
            guard calls[response.callID]?.callUUID == callUUID else {
                throw CallCoordinatorError.outgoingCancelled
            }
            calls[response.callID]?.answerSent = true
            let bufferedLocalICE = calls[response.callID]?.bufferedLocalICE ?? []
            calls[response.callID]?.bufferedLocalICE.removeAll(keepingCapacity: true)
            for candidate in bufferedLocalICE {
                try? await transmitLocalICE(
                    callID: response.callID,
                    candidate: candidate
                )
            }
            for event in earlyNonterminalEvents {
                await receiveRealtime(event)
            }
            guard calls[response.callID]?.callUUID == callUUID else {
                throw CallCoordinatorError.outgoingCancelled
            }
            return response.callID
        } catch let error as CallCoordinatorError {
            await failPendingOutgoing(
                callUUID: callUUID,
                generation: generation,
                peer: localPeer,
                disposition: .failed
            )
            throw error
        } catch {
            await failPendingOutgoing(
                callUUID: callUUID,
                generation: generation,
                peer: localPeer,
                disposition: .failed
            )
            throw CallCoordinatorError.outgoingStartFailed
        }
    }

    /// Ends both pre-allocation and server-allocated outgoing calls by their
    /// stable CallKit UUID. This is the race-safe path for CXEndCallAction.
    @discardableResult
    public func endOutgoing(
        callUUID: UUID,
        disposition: CallTerminalDisposition = .remoteEnded,
        notifyPeer: Bool = true
    ) async -> Bool {
        if let pending = removePendingOutgoing(callUUID: callUUID) {
            await pending.peer?.close()
            await callKit.reportEnded(
                callID: pending.peerRoutingID,
                uuid: pending.callUUID,
                at: now(),
                disposition: disposition
            )
            return true
        }
        guard let callID = calls.first(where: {
            $0.value.callUUID == callUUID && $0.value.direction == .outgoing
        })?.key,
            let call = removeCall(callID: callID)
        else { return false }
        await call.pendingAnswerAction?.fail()
        await call.peer?.close()
        await callKit.reportEnded(
            callID: callID,
            uuid: call.callUUID,
            at: now(),
            disposition: disposition
        )
        if notifyPeer {
            await cleanUpServerCall(callID: callID, peerID: call.callerID)
        }
        return true
    }

    /// Performs the mandatory two-phase answer handoff. `action.fulfill()` is
    /// unreachable until local SDP is installed and REST returns status=active.
    public func answer(
        callID: CallID,
        action: any CallAnswerActionCompleting
    ) async -> CallAnswerResult {
        guard var call = calls[callID] else {
            await action.fail()
            return .rejected(.callNotFound)
        }
        guard call.expiresAt > now() else {
            await expire(callID: callID, action: action)
            return .rejected(.expired)
        }
        guard call.phase == .ringing, call.answerAttemptID == nil else {
            await action.fail()
            return .rejected(.duplicateAnswer)
        }

        let attemptID = UUID()
        call.phase = .answering
        call.answerAttemptID = attemptID
        call.pendingAnswerAction = action
        calls[callID] = call
        cancelExpiryWatchdog(callID: callID)

        var localPeer: (any CallPeerConnection)?
        do {
            let preflightAccepted = await answerPreflight.prepareForAnswer()
            guard stillAnswering(callID: callID, attemptID: attemptID) else {
                return .rejected(.callNotFound)
            }
            guard preflightAccepted else {
                await abortAnswer(
                    callID: callID,
                    attemptID: attemptID,
                    error: .microphonePermissionDenied,
                    disposition: .failed
                )
                return .rejected(.microphonePermissionDenied)
            }
            let setup = try await rest.setup(callID: callID)
            guard stillAnswering(callID: callID, attemptID: attemptID) else {
                return .rejected(.callNotFound)
            }
            if setup.terminal || setup.status.isTerminal {
                await abortAnswer(
                    callID: callID,
                    attemptID: attemptID,
                    error: .callNotFound,
                    disposition: .remoteEnded
                )
                return .rejected(.callNotFound)
            }

            if let setupOffer = setup.offer {
                try setupOffer.validateSize()
                calls[callID]?.offer = setupOffer
            }
            for candidate in setup.remoteICECandidates {
                bufferRemoteICE(candidate, callID: callID)
            }
            guard let authoritativeCall = calls[callID] else {
                return .rejected(.callNotFound)
            }
            guard let authoritativeOffer = authoritativeCall.offer else {
                throw CallCoordinatorError.invalidOffer
            }

            var iceServers = setup.iceServers
            if iceServers.isEmpty {
                // `/setup` owns call state/SDP/ICE, while the current backend
                // exposes TURN credentials through the dedicated endpoint.
                iceServers = try await rest.iceServers()
                try ensureStillAnswering(callID: callID, attemptID: attemptID)
            }
            guard !iceServers.isEmpty else {
                throw CallCoordinatorError.peerConnectionFailed
            }

            let peer = try await peerFactory.makePeerConnection(
                callID: callID,
                iceServers: iceServers
            )
            localPeer = peer
            guard stillAnswering(callID: callID, attemptID: attemptID) else {
                await peer.close()
                return .rejected(.callNotFound)
            }
            calls[callID]?.peer = peer

            try await peer.addLocalTracks(video: authoritativeCall.mediaType == .video)
            try ensureStillAnswering(callID: callID, attemptID: attemptID)
            try await peer.setRemoteDescription(authoritativeOffer)
            try ensureStillAnswering(callID: callID, attemptID: attemptID)
            calls[callID]?.remoteDescriptionSet = true

            let buffered = calls[callID]?.bufferedRemoteICE ?? []
            calls[callID]?.bufferedRemoteICE.removeAll(keepingCapacity: true)
            for candidate in buffered {
                try await peer.addRemoteICECandidate(candidate)
                try ensureStillAnswering(callID: callID, attemptID: attemptID)
            }

            let answer = try await peer.createAnswer()
            try ensureStillAnswering(callID: callID, attemptID: attemptID)
            guard answer.type == .answer else { throw CallCoordinatorError.invalidOffer }
            try answer.validateSize()
            try await peer.setLocalDescription(answer)
            try ensureStillAnswering(callID: callID, attemptID: attemptID)
            calls[callID]?.localAnswerSet = true

            let response = try await rest.answer(
                callID: callID,
                body: CallAnswerBody(
                    sdp: answer.sdp,
                    video: authoritativeCall.mediaType == .video
                )
            )
            try ensureStillAnswering(callID: callID, attemptID: attemptID)
            guard response.status == .active else {
                throw CallCoordinatorError.serverDidNotActivate(
                    status: response.status.rawValue
                )
            }

            // Linearization point: REST has accepted the actual SDP answer.
            cancelExpiryWatchdog(callID: callID)
            calls[callID]?.answerSent = true
            calls[callID]?.phase = .connecting
            calls[callID]?.answerAttemptID = nil
            calls[callID]?.pendingAnswerAction = nil
            let bufferedLocalICE = calls[callID]?.bufferedLocalICE ?? []
            calls[callID]?.bufferedLocalICE.removeAll(keepingCapacity: true)
            await action.fulfill()

            // REST is authoritative. Signaling duplication is best effort and
            // uses only the exact event=answer / sdp field contract.
            try? await signaling.send(
                .answer(
                    to: authoritativeCall.callerID,
                    callID: callID,
                    sdp: answer.sdp,
                    video: authoritativeCall.mediaType == .video
                )
            )
            for candidate in bufferedLocalICE {
                try? await transmitLocalICE(callID: callID, candidate: candidate)
            }
            return .acceptedAwaitingPeerConnection
        } catch let error as CallServerError where error.isTerminalStateRace {
            await abortAnswer(
                callID: callID,
                attemptID: attemptID,
                error: .callNotFound,
                disposition: .remoteEnded
            )
            return .rejected(.callNotFound)
        } catch let error as CallCoordinatorError {
            await abortAnswer(
                callID: callID,
                attemptID: attemptID,
                peer: localPeer,
                error: error,
                disposition: .failed
            )
            return .rejected(error)
        } catch {
            await abortAnswer(
                callID: callID,
                attemptID: attemptID,
                peer: localPeer,
                error: .peerConnectionFailed,
                disposition: .failed
            )
            return .rejected(.peerConnectionFailed)
        }
    }

    /// Called by the WebRTC delegate. Connected UI/timing starts only here.
    @discardableResult
    public func peerConnectionStateChanged(
        callID peerRoutingID: CallID,
        state: CallPeerConnectionState
    ) async -> ManagedCallSnapshot? {
        if let pendingUUID = pendingOutgoingUUIDByRoute[peerRoutingID],
           let pending = pendingOutgoingCalls[pendingUUID]
        {
            if state == .failed || state == .closed {
                await failPendingOutgoing(
                    callUUID: pendingUUID,
                    generation: pending.generation,
                    peer: pending.peer,
                    disposition: .failed
                )
            }
            return nil
        }
        let callID = canonicalCallIDByPeerRoute[peerRoutingID] ?? peerRoutingID
        guard var call = calls[callID] else { return nil }
        switch state {
        case .connected:
            cancelPeerDisconnectRecovery(callID: callID)
            call.peerConnectionState = .connected
            guard call.answerSent else {
                calls[callID] = call
                return snapshot(callID: callID)
            }
            let wasConnected = call.connectedAt != nil
            call.phase = .connected
            if call.connectedAt == nil { call.connectedAt = now() }
            calls[callID] = call
            if call.direction == .outgoing, !wasConnected,
               let connectedAt = call.connectedAt
            {
                cancelOutgoingTimeout(callUUID: call.callUUID)
                await callKit.reportOutgoingConnected(
                    callID: callID,
                    uuid: call.callUUID,
                    at: connectedAt
                )
            }
        case .failed, .closed:
            await terminate(callID: callID, disposition: .failed)
        case .disconnected:
            call.peerConnectionState = .disconnected
            calls[callID] = call
            if call.peer != nil {
                schedulePeerDisconnectRecovery(
                    identity: managedCallIdentity(call)
                )
            }
        case .new, .connecting:
            cancelPeerDisconnectRecovery(callID: callID)
            call.peerConnectionState = state
            calls[callID] = call
        }
        return snapshot(callID: callID)
    }

    /// Called by the WebRTC delegate for every local candidate.
    public func localICEGenerated(
        callID peerRoutingID: CallID,
        candidate: CallICECandidate
    ) async throws {
        try candidate.validateSize()
        if let pendingUUID = pendingOutgoingUUIDByRoute[peerRoutingID],
           var pending = pendingOutgoingCalls[pendingUUID]
        {
            guard pending.observedLocalICE.insert(candidate) else {
                return
            }
            if pending.bufferedLocalICE.count
                >= BoundedICEDeduplicator.capacity
            {
                pending.bufferedLocalICE.removeFirst()
            }
            pending.bufferedLocalICE.append(candidate)
            pendingOutgoingCalls[pendingUUID] = pending
            return
        }
        let callID = canonicalCallIDByPeerRoute[peerRoutingID] ?? peerRoutingID
        guard var call = calls[callID], call.peer != nil else {
            throw CallCoordinatorError.callNotFound
        }
        guard call.observedLocalICE.insert(candidate) else { return }
        if !call.answerSent {
            if call.bufferedLocalICE.count
                >= BoundedICEDeduplicator.capacity
            {
                call.bufferedLocalICE.removeFirst()
            }
            call.bufferedLocalICE.append(candidate)
            calls[callID] = call
            return
        }
        calls[callID] = call
        try await transmitLocalICE(callID: callID, candidate: candidate)
    }

    private func transmitLocalICE(
        callID: CallID,
        candidate: CallICECandidate
    ) async throws {
        guard let call = calls[callID], call.answerSent else {
            throw CallCoordinatorError.callNotFound
        }
        _ = call
        // The REST route journals and forwards candidates server-side. A
        // disconnected WebSocket only queues in process memory, which loses
        // candidates on termination while reporting apparent success.
        try await rest.sendICE(
            callID: callID,
            body: CallICEBody(candidate: candidate)
        )
    }

    /// Remote candidates may arrive before setRemoteDescription and are then
    /// held in a deduplicated, bounded per-call buffer.
    public func receiveRemoteICE(
        callID: CallID,
        candidate: CallICECandidate
    ) async throws {
        try candidate.validateSize()
        guard var call = calls[callID] else { throw CallCoordinatorError.callNotFound }
        guard call.observedRemoteICE.insert(candidate) else { return }
        if call.remoteDescriptionSet, let peer = call.peer {
            calls[callID] = call
            try await peer.addRemoteICECandidate(candidate)
        } else {
            if call.bufferedRemoteICE.count
                >= BoundedICEDeduplicator.capacity
            {
                call.bufferedRemoteICE.removeFirst()
            }
            call.bufferedRemoteICE.append(candidate)
            calls[callID] = call
        }
    }

    /// Both the call signaling socket and the main app socket feed this same
    /// reducer so neither path can leave CallKit alive after a terminal event.
    public func receiveRealtime(_ event: CallSignalingInboundEvent) async {
        if let disposition = event.terminalDisposition {
            if calls[event.callID] != nil {
                await terminate(callID: event.callID, disposition: disposition)
            } else if !pendingOutgoingCalls.isEmpty {
                if earlyOutgoingTerminalEvents.count >= 8,
                   let oldest = earlyOutgoingTerminalEvents.keys.first
                {
                    earlyOutgoingTerminalEvents.removeValue(forKey: oldest)
                }
                earlyOutgoingTerminalEvents[event.callID] = disposition
            }
            return
        }
        if let candidate = event.candidate {
            guard calls[event.callID] != nil else {
                bufferEarlyOutgoingNonterminal(event)
                return
            }
            try? await receiveRemoteICE(callID: event.callID, candidate: candidate)
            return
        }
        if let answer = event.answer {
            guard calls[event.callID] != nil else {
                bufferEarlyOutgoingNonterminal(event)
                return
            }
            guard event.fromUserID == nil
                || event.fromUserID == calls[event.callID]?.callerID
            else { return }
            await applyRemoteAnswer(callID: event.callID, answer: answer)
            return
        }
        if let offer = event.offer,
           var call = calls[event.callID],
           !call.remoteDescriptionSet
        {
            call.offer = offer
            calls[event.callID] = call
            return
        }
    }

    /// Reconciles every live call after socket reconnect through authoritative
    /// GET /setup. Terminal status wins over all cached SDP/ICE.
    public func recoverAfterSignalingReconnect() async -> [CallID: CallRecoveryResult] {
        let callIDs = Array(calls.keys)
        var outcomes: [CallID: CallRecoveryResult] = [:]
        for callID in callIDs {
            do {
                let setup = try await rest.setup(callID: callID)
                guard calls[callID] != nil else {
                    outcomes[callID] = .terminal
                    continue
                }
                if setup.terminal || setup.status.isTerminal {
                    await terminate(callID: callID, disposition: .remoteEnded)
                    outcomes[callID] = .terminal
                    continue
                }
                if let offer = setup.offer,
                   calls[callID]?.remoteDescriptionSet == false
                {
                    calls[callID]?.offer = offer
                }
                if let answer = setup.answer,
                   calls[callID]?.direction == .outgoing
                {
                    await applyRemoteAnswer(callID: callID, answer: answer)
                }
                guard calls[callID] != nil else {
                    outcomes[callID] = .terminal
                    continue
                }
                for candidate in setup.remoteICECandidates {
                    try await receiveRemoteICE(callID: callID, candidate: candidate)
                }
                if let call = calls[callID],
                   call.direction == .outgoing,
                   !call.remoteAnswerApplied,
                   let offer = call.offer
                {
                    try? await signaling.send(
                        .offer(
                            to: call.callerID,
                            callID: callID,
                            sdp: offer.sdp,
                            video: call.mediaType == .video
                        )
                    )
                }
                outcomes[callID] = .recovered
            } catch {
                outcomes[callID] = .unavailable
            }
        }
        return outcomes
    }

    public func endLocally(callID: CallID, kind: LocalCallEndKind) async throws {
        guard let call = removeCall(callID: callID) else {
            throw CallCoordinatorError.callNotFound
        }
        await call.pendingAnswerAction?.fail()
        await call.peer?.close()
        await callKit.reportEnded(
            callID: callID,
            uuid: call.callUUID,
            at: now(),
            disposition: kind.disposition
        )

        do {
            switch kind {
            case .hangup:
                try await rest.hangup(callID: callID)
            case let .reject(authorization):
                switch authorization {
                case .accessTokenAvailable:
                    try await rest.reject(callID: callID)
                case .nativeSecret:
                    guard let secret = call.deliverySecret else {
                        throw CallCoordinatorError.missingDeliverySecret
                    }
                    try await rest.nativeReject(
                        callID: callID,
                        body: CallNativeRejectBody(deliverySecret: secret)
                    )
                }
            }
        } catch {
            let fallback: CallSignalingOutboundEvent = switch kind {
            case .hangup:
                .hangup(to: call.callerID, callID: callID)
            case .reject:
                .reject(to: call.callerID, callID: callID)
            }
            try await signaling.send(fallback)
        }
    }

    public func snapshot(callID: CallID) -> ManagedCallSnapshot? {
        guard let call = calls[callID] else { return nil }
        return ManagedCallSnapshot(
            callID: call.callID,
            callUUID: call.callUUID,
            phase: call.phase,
            mediaType: call.mediaType,
            connectedAt: call.connectedAt,
            bufferedRemoteICECount: call.bufferedRemoteICE.count
        )
    }

    public func setMuted(callUUID: UUID, muted: Bool) async -> Bool {
        if let pending = pendingOutgoingCalls[callUUID], let peer = pending.peer {
            return await peer.setAudioEnabled(!muted)
        }
        guard let peer = calls.values.first(where: {
            $0.callUUID == callUUID
        })?.peer else { return false }
        return await peer.setAudioEnabled(!muted)
    }

    public func setCameraEnabled(
        callUUID: UUID,
        enabled: Bool
    ) async -> Bool {
        if let pending = pendingOutgoingCalls[callUUID],
           pending.mediaType == .video,
           let peer = pending.peer
        {
            return await peer.setVideoEnabled(enabled)
        }
        guard let call = calls.values.first(where: {
            $0.callUUID == callUUID
        }), call.mediaType == .video, let peer = call.peer else { return false }
        return await peer.setVideoEnabled(enabled)
    }

    public func activeCallCount() -> Int {
        calls.count + pendingOutgoingCalls.count
    }

    public func activeCallIDs() -> [CallID] { Array(calls.keys) }

    public func callID(for uuid: UUID) -> CallID? {
        calls.first(where: { $0.value.callUUID == uuid })?.key
    }

    public func deliveryAuthorization(
        for callID: CallID
    ) -> CallDeliveryAuthorization? {
        calls[callID]?.deliveryAuthorization
    }

    /// Session teardown is local and authoritative for presentation. It must
    /// not wait for REST/signaling before removing a stale CallKit surface.
    public func endForSessionTeardown(callID: CallID) async {
        await terminate(callID: callID, disposition: .remoteEnded)
    }

    private func bufferRemoteICE(_ candidate: CallICECandidate, callID: CallID) {
        guard var call = calls[callID],
              call.observedRemoteICE.insert(candidate)
        else { return }
        if call.bufferedRemoteICE.count >= BoundedICEDeduplicator.capacity {
            call.bufferedRemoteICE.removeFirst()
        }
        call.bufferedRemoteICE.append(candidate)
        calls[callID] = call
    }

    private func applyRemoteAnswer(
        callID: CallID,
        answer: CallSessionDescription
    ) async {
        guard var call = calls[callID],
              call.direction == .outgoing,
              !call.remoteAnswerApplied,
              let peer = call.peer,
              answer.type == .answer
        else { return }
        do {
            try answer.validateSize()
            // Claim the answer before the await. A realtime event and `/setup`
            // recovery can race, but setRemoteDescription must occur once.
            call.remoteAnswerApplied = true
            calls[callID] = call
            try await peer.setRemoteDescription(answer)
            guard calls[callID]?.remoteAnswerApplied == true else { return }
            calls[callID]?.remoteDescriptionSet = true
            let buffered = calls[callID]?.bufferedRemoteICE ?? []
            calls[callID]?.bufferedRemoteICE.removeAll(keepingCapacity: true)
            for candidate in buffered {
                try await peer.addRemoteICECandidate(candidate)
                guard calls[callID]?.remoteAnswerApplied == true else { return }
            }
        } catch {
            await terminate(callID: callID, disposition: .failed)
        }
    }

    private func currentPendingOutgoing(
        callUUID: UUID,
        generation: UInt64
    ) -> PendingOutgoingCall? {
        guard let pending = pendingOutgoingCalls[callUUID],
              pending.generation == generation
        else { return nil }
        return pending
    }

    private func ensurePendingOutgoing(
        callUUID: UUID,
        generation: UInt64
    ) throws {
        guard currentPendingOutgoing(
            callUUID: callUUID,
            generation: generation
        ) != nil else { throw CallCoordinatorError.outgoingCancelled }
        guard calls.isEmpty else {
            throw CallCoordinatorError.callAlreadyActive
        }
    }

    private func updatePendingOutgoingPeer(
        _ peer: any CallPeerConnection,
        callUUID: UUID,
        generation: UInt64
    ) -> Bool {
        guard var pending = currentPendingOutgoing(
            callUUID: callUUID,
            generation: generation
        ) else { return false }
        pending.peer = peer
        pendingOutgoingCalls[callUUID] = pending
        return true
    }

    private func removePendingOutgoing(
        callUUID: UUID,
        generation: UInt64? = nil
    ) -> PendingOutgoingCall? {
        guard let pending = pendingOutgoingCalls[callUUID],
              generation == nil || pending.generation == generation
        else { return nil }
        pendingOutgoingCalls.removeValue(forKey: callUUID)
        pendingOutgoingUUIDByRoute.removeValue(forKey: pending.peerRoutingID)
        earlyOutgoingTerminalEvents.removeAll(keepingCapacity: true)
        earlyOutgoingNonterminalEvents.removeAll(keepingCapacity: true)
        cancelOutgoingTimeout(callUUID: callUUID)
        return pending
    }

    private func bufferEarlyOutgoingNonterminal(
        _ event: CallSignalingInboundEvent
    ) {
        guard !pendingOutgoingCalls.isEmpty else { return }
        let total = earlyOutgoingNonterminalEvents.values.reduce(0) {
            $0 + $1.count
        }
        guard total < 256 else { return }
        earlyOutgoingNonterminalEvents[event.callID, default: []].append(event)
    }

    private func failPendingOutgoing(
        callUUID: UUID,
        generation: UInt64,
        peer suppliedPeer: (any CallPeerConnection)?,
        disposition: CallTerminalDisposition
    ) async {
        guard let pending = removePendingOutgoing(
            callUUID: callUUID,
            generation: generation
        ) else {
            return
        }
        await (pending.peer ?? suppliedPeer)?.close()
        await callKit.reportEnded(
            callID: pending.peerRoutingID,
            uuid: pending.callUUID,
            at: now(),
            disposition: disposition
        )
    }

    private func cleanUpServerCall(callID: CallID, peerID: CallUserID) async {
        do {
            try await rest.hangup(callID: callID)
        } catch {
            try? await signaling.send(.hangup(to: peerID, callID: callID))
        }
    }

    private func scheduleOutgoingTimeout(
        callUUID: UUID,
        generation: UInt64
    ) {
        cancelOutgoingTimeout(callUUID: callUUID)
        let outgoingSleep = self.outgoingSleep
        let timeout = outgoingTimeout
        outgoingTimeoutTasks[callUUID] = Task { [weak self] in
            do {
                try await outgoingSleep(timeout)
            } catch {
                return
            }
            await self?.outgoingTimeoutFired(
                callUUID: callUUID,
                generation: generation
            )
        }
    }

    private func cancelOutgoingTimeout(callUUID: UUID) {
        outgoingTimeoutTasks.removeValue(forKey: callUUID)?.cancel()
    }

    private func outgoingTimeoutFired(
        callUUID: UUID,
        generation: UInt64
    ) async {
        if pendingOutgoingCalls[callUUID]?.generation == generation {
            _ = await endOutgoing(
                callUUID: callUUID,
                disposition: .unanswered,
                notifyPeer: false
            )
            return
        }
        guard calls.values.contains(where: {
            $0.callUUID == callUUID
                && $0.direction == .outgoing
                && $0.expiryGeneration == generation
                && $0.phase != .connected
        }) else { return }
        _ = await endOutgoing(
            callUUID: callUUID,
            disposition: .unanswered,
            notifyPeer: true
        )
    }

    private func stillAnswering(callID: CallID, attemptID: UUID) -> Bool {
        calls[callID]?.answerAttemptID == attemptID
    }

    private func ensureStillAnswering(callID: CallID, attemptID: UUID) throws {
        guard stillAnswering(callID: callID, attemptID: attemptID) else {
            throw CallCoordinatorError.callNotFound
        }
    }

    private func expire(
        callID: CallID,
        action: any CallAnswerActionCompleting
    ) async {
        guard let call = removeCall(callID: callID) else {
            await action.fail()
            return
        }
        await action.fail()
        await call.peer?.close()
        await callKit.reportEnded(
            callID: callID,
            uuid: call.callUUID,
            at: now(),
            disposition: .unanswered
        )
    }

    private func abortAnswer(
        callID: CallID,
        attemptID: UUID,
        peer suppliedPeer: (any CallPeerConnection)? = nil,
        error: CallCoordinatorError,
        disposition: CallTerminalDisposition
    ) async {
        guard calls[callID]?.answerAttemptID == attemptID,
              let call = removeCall(callID: callID)
        else {
            await suppliedPeer?.close()
            return
        }
        await (suppliedPeer ?? call.peer)?.close()
        await call.pendingAnswerAction?.fail()
        await callKit.reportEnded(
            callID: callID,
            uuid: call.callUUID,
            at: now(),
            disposition: disposition
        )
        _ = error // Kept explicit so no sensitive lower-level error escapes.
    }

    private func terminate(
        callID: CallID,
        disposition: CallTerminalDisposition
    ) async {
        guard let call = removeCall(callID: callID) else { return }
        await call.pendingAnswerAction?.fail()
        await call.peer?.close()
        await callKit.reportEnded(
            callID: callID,
            uuid: call.callUUID,
            at: now(),
            disposition: disposition
        )
    }

    private func managedCallIdentity(_ call: ManagedCall) -> ManagedCallIdentity {
        ManagedCallIdentity(
            callID: call.callID,
            callUUID: call.callUUID,
            expiryGeneration: call.expiryGeneration
        )
    }

    private func schedulePeerDisconnectRecovery(
        identity: ManagedCallIdentity
    ) {
        if peerDisconnectRecoveryOperations[identity.callID]?.identity
            == identity
        {
            return
        }
        cancelPeerDisconnectRecovery(callID: identity.callID)
        nextPeerDisconnectRecoveryGeneration &+= 1
        let generation = nextPeerDisconnectRecoveryGeneration
        let sleep = peerDisconnectSleep
        let task = Task { [weak self] in
            do {
                try await sleep(CallPeerDisconnectRecoveryPolicy.gracePeriod)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.peerDisconnectGraceElapsed(
                identity: identity,
                generation: generation
            )
        }
        peerDisconnectRecoveryOperations[identity.callID] =
            PeerDisconnectRecoveryOperation(
                identity: identity,
                generation: generation,
                task: task
            )
    }

    private func peerDisconnectGraceElapsed(
        identity: ManagedCallIdentity,
        generation: UInt64
    ) async {
        guard let operation = peerDisconnectRecoveryOperations[
            identity.callID
        ], operation.identity == identity, operation.generation == generation,
            let call = calls[identity.callID],
            managedCallIdentity(call) == identity,
            call.peerConnectionState == .disconnected
        else { return }

        do {
            let setup = try await rest.setup(callID: identity.callID)
            guard let current = calls[identity.callID],
                  managedCallIdentity(current) == identity
            else { return }
            // Backend status is authoritative even if ICE reconnects while the
            // setup request is in flight. A nonterminal response never ends a
            // call solely because WebRTC emitted its transient state.
            if setup.terminal || setup.status.isTerminal {
                await terminate(
                    callID: identity.callID,
                    disposition: .remoteEnded
                )
                return
            }
        } catch {
            // Transport failure says nothing about call terminality. Keep the
            // local call and let signaling/peer state deliver later evidence.
        }
        finishPeerDisconnectRecovery(
            callID: identity.callID,
            generation: generation
        )
    }

    private func finishPeerDisconnectRecovery(
        callID: CallID,
        generation: UInt64
    ) {
        guard peerDisconnectRecoveryOperations[callID]?.generation
            == generation
        else { return }
        peerDisconnectRecoveryOperations.removeValue(forKey: callID)
    }

    private func cancelPeerDisconnectRecovery(callID: CallID) {
        peerDisconnectRecoveryOperations.removeValue(forKey: callID)?
            .task.cancel()
    }

    private func removeCall(callID: CallID) -> ManagedCall? {
        let call = calls.removeValue(forKey: callID)
        deliveryAcknowledgementOperations.removeValue(forKey: callID)?
            .task.cancel()
        cancelPeerDisconnectRecovery(callID: callID)
        cancelExpiryWatchdog(callID: callID)
        if let call, call.direction == .outgoing {
            canonicalCallIDByPeerRoute.removeValue(forKey: call.peerRoutingID)
            cancelOutgoingTimeout(callUUID: call.callUUID)
        }
        return call
    }

    private func scheduleExpiryWatchdog(
        callID: CallID,
        expiresAt: Date,
        generation: UInt64
    ) {
        cancelExpiryWatchdog(callID: callID)
        let delay = max(0, expiresAt.timeIntervalSince(now()))
        let expirySleep = self.expirySleep
        expiryTasks[callID] = Task { [weak self] in
            do {
                try await expirySleep(.seconds(delay))
            } catch {
                return
            }
            await self?.expiryWatchdogFired(
                callID: callID,
                generation: generation
            )
        }
    }

    private func cancelExpiryWatchdog(callID: CallID) {
        expiryTasks.removeValue(forKey: callID)?.cancel()
    }

    private func expiryWatchdogFired(
        callID: CallID,
        generation: UInt64
    ) async {
        guard let call = calls[callID],
              call.expiryGeneration == generation,
              call.phase == .ringing
        else { return }
        await terminate(callID: callID, disposition: .unanswered)
        // The local deadline is also a server cleanup boundary. Prefer the
        // authenticated REST hangup and fall back to the already-authenticated
        // signaling session; never leave a still-ringing backend record merely
        // because CallKit was closed locally.
        await cleanUpServerCall(callID: callID, peerID: call.callerID)
    }
}

private extension LocalCallEndKind {
    var disposition: CallTerminalDisposition {
        switch self {
        case .hangup: .remoteEnded
        case .reject: .declinedElsewhere
        }
    }
}
