#if os(iOS) && canImport(CallKit) && canImport(PushKit) && canImport(WebRTC)
import AVFAudio
import CallKit
import Foundation
import NexusDomain
import NexusNetworking
import NexusSecurity
import PushKit
@preconcurrency import WebRTC

public enum NexusCallRuntimeError: Error, Equatable, Sendable {
    case invalidPushPayload
    case noAuthenticatedSession
    case callNotFound
    case callAlreadyActive
    case callTransactionFailed
    case invalidPeer
    case invalidChatID
}

/// Concrete owner for PushKit, CallKit, REST, signaling, and WebRTC. The
/// runtime contains no application timer: connected state is emitted only by
/// `RTCPeerConnectionState.connected` through `CallCoordinator`.
public final class NexusCallRuntime: NSObject, CXProviderDelegate,
    PKPushRegistryDelegate, @unchecked Sendable
{
    private let provider: CXProvider
    private let callController: CXCallController
    private let coordinator: CallCoordinator
    private let rest: AccountBoundCallRESTRouter
    private let signaling: CallSignalingSession
    private let relay: CallRuntimeRelay
    private let index: CallRuntimeIndex
    private let vault: any CredentialVault
    private let callSignalingURL: URL
    private let audioSessionController: CallAudioSessionController
    private let tokenRegistrar: LiveVoIPTokenRegistrar
    private let tokenState = VoIPTokenState()
    private let lifecycle = CallRuntimeLifecycle()
    private let sessionGate = CallRuntimeSessionGate()
    private var registry: PKPushRegistry?
    private var readyTask: Task<Void, Never>?

    /// Main-actor source of truth for the native in-app call surface.
    public let presentation: NexusCallPresentationModel
    /// Live local/remote WebRTC tracks consumed by `NexusActiveCallView`.
    public let videoTracks: NexusCallVideoTrackBridge

    public init(
        client: any NexusHTTPClient,
        vault: any CredentialVault,
        callSignalingURL: URL,
        voIPDeviceName: String,
        sessionInvalidationRelay: AuthSessionInvalidationRelay,
        mandatoryUpdateRelay: MandatoryUpdateRelay = .processWide
    ) throws {
        let configuration = CXProviderConfiguration()
        configuration.supportsVideo = true
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic]
        configuration.includesCallsInRecents = false
        let provider = CXProvider(configuration: configuration)
        let callController = CXCallController()
        let audioSessionController = CallAudioSessionController()
        let index = CallRuntimeIndex()
        let presentationControls = LiveCallPresentationControls()
        let presentation = NexusCallPresentationModel(
            controls: presentationControls
        )
        let videoTracks = NexusCallVideoTrackBridge(
            presentation: presentation
        )
        let relay = CallRuntimeRelay(
            index: index,
            presentation: presentation
        )
        let revocationCoordinator =
            CallSignalingSessionRevocationCoordinator(
                vault: vault,
                relay: sessionInvalidationRelay
            )
        let transport = URLSessionCallSignalingTransport(
            credentialProvider: { sessionID in
                do {
                    guard let credential = try await vault.activeCredential(),
                          credential.accountID.rawValue == sessionID
                    else { return nil }
                    return try CallSignalingConnectionCredential(
                        activeCredential: credential
                    )
                } catch {
                    return nil
                }
            },
            sessionRevocationCoordinator: revocationCoordinator,
            mandatoryUpdateRelay: mandatoryUpdateRelay,
            inboundHandler: { event in await relay.receive(event) },
            disconnectHandler: { reason in
                await relay.disconnected(reason: reason)
            }
        )
        let signaling = CallSignalingSession(transport: transport)
        let peerFactory = try WebRTCPeerConnectionFactory(
            localICEHandler: { callID, candidate in
                try? await relay.localICE(callID: callID, candidate: candidate)
            },
            stateHandler: { callID, state in
                await relay.peerState(callID: callID, state: state)
            },
            videoBridge: videoTracks
        )
        let rest = AccountBoundCallRESTRouter(client: client)
        let reporter = NexusCallKitReporter(
            provider: provider,
            onEnded: { callID, uuid, disposition in
                await terminateCallPresentation(
                    presentation,
                    videoTracks: videoTracks,
                    uuid: uuid,
                    disposition: disposition
                )
                await index.remove(callID: callID, uuid: uuid)
            }
        )
        let coordinator = CallCoordinator(
            rest: rest,
            signaling: signaling,
            peerFactory: peerFactory,
            callKit: reporter,
            answerPreflight: audioSessionController
        )
        presentationControls.bind(
            coordinator: coordinator,
            callController: callController,
            audioSessionController: audioSessionController
        )

        self.provider = provider
        self.callController = callController
        self.index = index
        self.relay = relay
        self.signaling = signaling
        self.coordinator = coordinator
        self.rest = rest
        self.vault = vault
        self.callSignalingURL = callSignalingURL
        self.audioSessionController = audioSessionController
        self.presentation = presentation
        self.videoTracks = videoTracks
        tokenRegistrar = LiveVoIPTokenRegistrar(
            client: client,
            deviceName: voIPDeviceName
        )
        super.init()
        provider.setDelegate(self, queue: .main)
        readyTask = Task {
            await relay.bind(coordinator: coordinator, signaling: signaling)
        }
    }

    /// Register PushKit once for the process. The registry remains the single
    /// VoIP push owner while account sessions can change underneath it.
    @MainActor
    public func startPushKit() {
        guard NexusBackendReleasePolicy
            .productionVoIPPushEnrollmentEnabled,
            registry == nil
        else { return }
        let value = PKPushRegistry(queue: .main)
        value.delegate = self
        value.desiredPushTypes = [.voIP]
        registry = value
    }

    /// Requests a native CallKit outgoing transaction. The stable UUID is
    /// returned immediately after CallKit accepts the transaction; server
    /// allocation continues from CXStartCallAction without blocking UI code.
    @discardableResult
    public func startOutgoing(
        peerID: CallUserID,
        peerLabel: String? = nil,
        chatID: String? = nil,
        video: Bool
    ) async throws -> UUID {
        await readyTask?.value
        guard let credential = try await vault.activeCredential(),
              await sessionGate.hasActiveSession(
                  accountID: credential.accountID
              )
        else { throw NexusCallRuntimeError.noAuthenticatedSession }
        guard credential.accountID.rawValue != peerID.rawValue else {
            throw NexusCallRuntimeError.invalidPeer
        }
        let cleanChatID = chatID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleanChatID, !cleanChatID.isEmpty {
            guard cleanChatID.utf8.count <= 256,
                  !cleanChatID.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0)
                  })
            else { throw NexusCallRuntimeError.invalidChatID }
        }

        let callUUID = UUID()
        let request = RuntimeOutgoingRequest(
            accountID: credential.accountID,
            peerID: peerID,
            chatID: cleanChatID?.isEmpty == false ? cleanChatID : nil,
            video: video
        )
        guard await index.reserveOutgoing(uuid: callUUID, request: request)
        else { throw NexusCallRuntimeError.callAlreadyActive }

        await presentation.receive(
            .began(
                NexusActiveCallState(
                    uuid: callUUID,
                    callID: nil,
                    peerID: peerID,
                    peerLabel: peerLabel ?? peerID.rawValue,
                    direction: .outgoing,
                    mediaType: video ? .video : .audio,
                    phase: .connecting
                )
            )
        )

        let handle = CXHandle(type: .generic, value: peerID.rawValue)
        let action = CXStartCallAction(call: callUUID, handle: handle)
        action.isVideo = video
        do {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, any Error>) in
                callController.request(CXTransaction(action: action)) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            return callUUID
        } catch {
            await terminateCallPresentation(
                presentation,
                videoTracks: videoTracks,
                uuid: callUUID,
                disposition: .failed
            )
            await index.removeOutgoing(uuid: callUUID)
            throw NexusCallRuntimeError.callTransactionFailed
        }
    }

    @discardableResult
    public func startOutgoing(
        peerID rawPeerID: String,
        peerLabel: String? = nil,
        chatID: String? = nil,
        video: Bool
    ) async throws -> UUID {
        let peerID: CallUserID
        do { peerID = try CallUserID(rawPeerID) }
        catch { throw NexusCallRuntimeError.invalidPeer }
        return try await startOutgoing(
            peerID: peerID,
            peerLabel: peerLabel,
            chatID: chatID,
            video: video
        )
    }

    public func startAuthenticatedSession() async throws {
        let transition = await sessionGate.beginStart()
        do {
            try await lifecycle.run { [self] in
                let accountID = try await performStartAuthenticatedSession()
                let activated = await sessionGate.activate(
                    accountID: accountID,
                    ifCurrent: transition
                )
                if !activated {
                    await rest.deactivate()
                }
            }
        } catch {
            // A failed or superseded start must not leave an account-bound REST
            // adapter reachable while the signaling/session gate is inactive.
            await rest.deactivate()
            throw error
        }
    }

    private func performStartAuthenticatedSession() async throws -> AccountID {
        await readyTask?.value
        guard let credential = try await vault.activeCredential() else {
            throw NexusCallRuntimeError.noAuthenticatedSession
        }
        await rest.activate(accountID: credential.accountID)
        let metadata = ClientMetadata.current()
        let configuration = try CallSignalingConfiguration(
            endpointURL: callSignalingURL,
            build: metadata.build,
            version: metadata.version,
            sessionID: credential.accountID.rawValue,
            accessToken: try CallSensitiveString(
                credential.tokenPair.accessToken
            )
        )
        await relay.enableReconnecting()
        do {
            try await signaling.start(configuration: configuration)
        } catch CallSignalingSessionError.differentSessionAlreadyActive {
            throw CallSignalingSessionError.differentSessionAlreadyActive
        } catch {
            // Offline launch is not a terminal session failure. Keep the
            // authenticated runtime active and reconnect until connectivity
            // returns instead of requiring an app restart.
            await relay.disconnected()
        }
        if NexusBackendReleasePolicy.productionVoIPPushEnrollmentEnabled,
           let token = await tokenState.current()
        {
            await tokenRegistrar.ensureRegistered(
                token: token,
                accountID: credential.accountID
            )
        }
        return credential.accountID
    }

    public func stopAuthenticatedSession(unregisterToken: Bool) async {
        // Invalidate incoming-push permits before waiting behind any in-flight
        // lifecycle work. A push racing this stop either appears in the final
        // coordinator sweep or observes an invalid generation and self-ends.
        await sessionGate.beginStop()
        await relay.stopReconnecting()
        try? await lifecycle.run { [self] in
            await performStopAuthenticatedSession(
                unregisterToken: unregisterToken
            )
        }
        // A start that was already awaiting the lifecycle cannot reactivate
        // the gate after teardown: its transition token is now stale. Repeat
        // the inactive state after the serialized stop as defense in depth.
        await sessionGate.finishStop()
        await rest.deactivate()
    }

    private func performStopAuthenticatedSession(
        unregisterToken: Bool
    ) async {
        await readyTask?.value
        if unregisterToken {
            // `unregister` captures the pending/successful registration owner
            // before cancelling retries, so an ambiguous POST response can be
            // cleaned up without ever borrowing another account's credential.
            try? await tokenRegistrar.unregister()
        } else {
            await tokenRegistrar.stopRegistrationRetry()
        }
        for callUUID in await index.pendingOutgoingUUIDs() {
            let ended = await coordinator.endOutgoing(
                callUUID: callUUID,
                disposition: .remoteEnded,
                notifyPeer: true
            )
            if !ended {
                await terminateCallPresentation(
                    presentation,
                    videoTracks: videoTracks,
                    uuid: callUUID,
                    disposition: .remoteEnded
                )
            }
            await index.removeOutgoing(uuid: callUUID)
        }
        let callIDs = await coordinator.activeCallIDs()
        for callID in callIDs {
            let snapshot = await coordinator.snapshot(callID: callID)
            let indexedAuthorization = await index.authorization(for: callID)
            let ownedAuthorization = await coordinator.deliveryAuthorization(
                for: callID
            )
            let kind: LocalCallEndKind
            switch snapshot?.phase {
            case .ringing, .answering:
                kind = .reject(
                    authorization: indexedAuthorization
                        ?? ownedAuthorization
                        ?? .accessTokenAvailable
                )
            default:
                kind = .hangup
            }
            try? await coordinator.endLocally(callID: callID, kind: kind)
        }
        await signaling.stop()
        await index.removeAll()
    }

    /// Main application WebSocket events use the same reducer as the call
    /// signaling socket, so a timeout or remote hangup cannot strand CallKit.
    public func receiveMainRealtimeEvent(_ data: Data) async {
        guard data.count <= CallPayloadLimits.maximumSDPBytes
            + CallPayloadLimits.maximumICECandidateBytes + 64 * 1_024,
            let event = try? JSONDecoder.callRuntime.decode(
                CallSignalingInboundEvent.self,
                from: data
            )
        else { return }
        await relay.receive(event)
    }

    /// Receives an already bounded and decoded call event from the
    /// session-owned ordinary application socket.
    public func receiveMainRealtimeCallEvent(
        _ event: CallSignalingInboundEvent
    ) async {
        await readyTask?.value
        await relay.receive(event)
    }

    public func pushRegistry(
        _ registry: PKPushRegistry,
        didUpdate pushCredentials: PKPushCredentials,
        for type: PKPushType
    ) {
        guard type == .voIP,
              NexusBackendReleasePolicy
                  .productionVoIPPushEnrollmentEnabled
        else { return }
        let token = pushCredentials.token.map {
            String(format: "%02x", $0)
        }.joined()
        guard !token.isEmpty else { return }
        Task { [tokenState, tokenRegistrar, vault, lifecycle] in
            await tokenState.replace(token)
            try? await lifecycle.run {
                guard let credential = try await vault.activeCredential()
                else { return }
                await tokenRegistrar.ensureRegistered(
                    token: token,
                    accountID: credential.accountID
                )
            }
        }
    }

    public func pushRegistry(
        _ registry: PKPushRegistry,
        didInvalidatePushTokenFor type: PKPushType
    ) {
        guard type == .voIP,
              NexusBackendReleasePolicy
                  .productionVoIPPushEnrollmentEnabled
        else { return }
        Task { [tokenState, tokenRegistrar, lifecycle] in
            await tokenState.replace(nil)
            try? await lifecycle.run {
                try await tokenRegistrar.unregister()
            }
        }
    }

    public func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        let completion = RuntimeCompletion(completion)
        guard NexusBackendReleasePolicy
            .productionVoIPPushEnrollmentEnabled
        else {
            completion.call()
            return
        }
        guard type == .voIP,
              JSONSerialization.isValidJSONObject(payload.dictionaryPayload),
              let data = try? JSONSerialization.data(
                  withJSONObject: payload.dictionaryPayload
              )
        else {
            completion.call()
            return
        }
        Task { [weak self] in
            defer { completion.call() }
            await self?.receiveIncomingPush(data)
        }
    }

    public func provider(
        _ provider: CXProvider,
        perform action: CXStartCallAction
    ) {
        let completion = CXStartActionCompletion(action: action)
        let callUUID = action.callUUID
        Task {
            [coordinator, index, presentation, videoTracks, vault, sessionGate] in
            guard let request = await index.outgoingRequest(for: callUUID)
            else {
                completion.fail()
                await terminateCallPresentation(
                    presentation,
                    videoTracks: videoTracks,
                    uuid: callUUID,
                    disposition: .failed
                )
                return
            }
            let ownershipIsCurrent: @Sendable () async -> Bool = {
                do {
                    guard let credential = try await vault.activeCredential(),
                          credential.accountID == request.accountID
                    else { return false }
                    return await sessionGate.hasActiveSession(
                        accountID: request.accountID
                    )
                } catch {
                    return false
                }
            }
            guard await ownershipIsCurrent() else {
                completion.fail()
                await terminateCallPresentation(
                    presentation,
                    videoTracks: videoTracks,
                    uuid: callUUID,
                    disposition: .failed
                )
                await index.removeOutgoing(uuid: callUUID)
                return
            }
            do {
                try await coordinator.reserveOutgoing(
                    callUUID: callUUID,
                    peerID: request.peerID,
                    chatID: request.chatID,
                    video: request.video
                )
                guard await index.hasPendingOutgoing(uuid: callUUID) else {
                    _ = await coordinator.endOutgoing(
                        callUUID: callUUID,
                        disposition: .remoteEnded,
                        notifyPeer: false
                    )
                    completion.fail()
                    return
                }
                guard await ownershipIsCurrent() else {
                    _ = await coordinator.endOutgoing(
                        callUUID: callUUID,
                        disposition: .failed,
                        notifyPeer: false
                    )
                    completion.fail()
                    await terminateCallPresentation(
                        presentation,
                        videoTracks: videoTracks,
                        uuid: callUUID,
                        disposition: .failed
                    )
                    await index.removeOutgoing(uuid: callUUID)
                    return
                }

                completion.fulfill()
                let callID = try await coordinator.startReservedOutgoing(
                    callUUID: callUUID
                )
                await presentation.receive(
                    .allocated(uuid: callUUID, callID: callID)
                )
                guard await index.promoteOutgoing(
                    uuid: callUUID,
                    callID: callID
                ) else {
                    _ = await coordinator.endOutgoing(callUUID: callUUID)
                    return
                }
            } catch {
                completion.fail()
                await terminateCallPresentation(
                    presentation,
                    videoTracks: videoTracks,
                    uuid: callUUID,
                    disposition: .failed
                )
                await index.removeOutgoing(uuid: callUUID)
            }
        }
    }

    public func provider(
        _ provider: CXProvider,
        perform action: CXAnswerCallAction
    ) {
        let completion = CXAnswerActionCompletion(action: action)
        let callUUID = action.callUUID
        Task { [coordinator, index, presentation] in
            var resolvedCallID = await index.callID(for: callUUID)
            if resolvedCallID == nil {
                resolvedCallID = await coordinator.callID(for: callUUID)
            }
            guard let callID = resolvedCallID else {
                await completion.fail()
                return
            }
            let result = await coordinator.answer(
                callID: callID,
                action: completion
            )
            switch result {
            case .acceptedAwaitingPeerConnection:
                await presentation.receive(
                    .phase(
                        uuid: callUUID,
                        phase: .connecting,
                        connectedAt: nil
                    )
                )
            case .rejected:
                await index.remove(callID: callID, uuid: callUUID)
            }
        }
    }

    public func provider(
        _ provider: CXProvider,
        perform action: CXEndCallAction
    ) {
        let completion = CXEndActionCompletion(action: action)
        let callUUID = action.callUUID
        Task { [coordinator, index, presentation, videoTracks] in
            if await index.hasPendingOutgoing(uuid: callUUID) {
                let ended = await coordinator.endOutgoing(
                    callUUID: callUUID,
                    disposition: .remoteEnded,
                    notifyPeer: true
                )
                if !ended {
                    await terminateCallPresentation(
                        presentation,
                        videoTracks: videoTracks,
                        uuid: callUUID,
                        disposition: .remoteEnded
                    )
                }
                await index.removeOutgoing(uuid: callUUID)
                completion.fulfill()
                return
            }
            var resolvedCallID = await index.callID(for: callUUID)
            if resolvedCallID == nil {
                resolvedCallID = await coordinator.callID(for: callUUID)
            }
            guard let callID = resolvedCallID else {
                // The timeout/terminal reducer may already have removed the
                // index while this system End action was queued. Ending is
                // idempotent, so acknowledge the stale action.
                let ended = await coordinator.endOutgoing(callUUID: callUUID)
                if !ended {
                    await terminateCallPresentation(
                        presentation,
                        videoTracks: videoTracks,
                        uuid: callUUID,
                        disposition: .remoteEnded
                    )
                }
                completion.fulfill()
                return
            }
            let snapshot = await coordinator.snapshot(callID: callID)
            let indexedAuthorization = await index.authorization(for: callID)
            let ownedAuthorization = await coordinator.deliveryAuthorization(
                for: callID
            )
            let authorization = indexedAuthorization
                ?? ownedAuthorization
                ?? .accessTokenAvailable
            let kind: LocalCallEndKind
            switch snapshot?.phase {
            case .ringing, .answering:
                kind = .reject(authorization: authorization)
            default:
                kind = .hangup
            }
            try? await coordinator.endLocally(callID: callID, kind: kind)
            let disposition: CallTerminalDisposition = switch kind {
            case .hangup: .remoteEnded
            case .reject: .declinedElsewhere
            }
            await terminateCallPresentation(
                presentation,
                videoTracks: videoTracks,
                uuid: callUUID,
                disposition: disposition
            )
            await index.remove(callID: callID, uuid: callUUID)
            completion.fulfill()
        }
    }

    public func providerDidReset(_ provider: CXProvider) {
        Task { [coordinator, index, presentation, videoTracks] in
            for callUUID in await index.pendingOutgoingUUIDs() {
                let ended = await coordinator.endOutgoing(
                    callUUID: callUUID,
                    disposition: .failed,
                    notifyPeer: true
                )
                if !ended {
                    await terminateCallPresentation(
                        presentation,
                        videoTracks: videoTracks,
                        uuid: callUUID,
                        disposition: .failed
                    )
                }
                await index.removeOutgoing(uuid: callUUID)
            }
            for callID in await coordinator.activeCallIDs() {
                let snapshot = await coordinator.snapshot(callID: callID)
                let indexedAuthorization = await index.authorization(for: callID)
                let ownedAuthorization = await coordinator.deliveryAuthorization(
                    for: callID
                )
                let kind: LocalCallEndKind
                switch snapshot?.phase {
                case .ringing, .answering:
                    kind = .reject(
                        authorization: indexedAuthorization
                            ?? ownedAuthorization
                            ?? .accessTokenAvailable
                    )
                default:
                    kind = .hangup
                }
                try? await coordinator.endLocally(callID: callID, kind: kind)
            }
            await index.removeAll()
        }
    }

    public func provider(
        _ provider: CXProvider,
        timedOutPerforming action: CXAction
    ) {
        if let start = action as? CXStartCallAction {
            let completion = CXStartActionCompletion(action: start)
            let callUUID = start.callUUID
            Task { [coordinator, index, presentation, videoTracks] in
                completion.fail()
                let ended = await coordinator.endOutgoing(
                    callUUID: callUUID,
                    disposition: .failed,
                    notifyPeer: true
                )
                if !ended {
                    await terminateCallPresentation(
                        presentation,
                        videoTracks: videoTracks,
                        uuid: callUUID,
                        disposition: .failed
                    )
                }
                await index.removeOutgoing(uuid: callUUID)
            }
            return
        }
        guard let answer = action as? CXAnswerCallAction else { return }
        let completion = CXAnswerActionCompletion(action: answer)
        let callUUID = answer.callUUID
        Task { [coordinator, index] in
            await completion.fail()
            var resolvedCallID = await index.callID(for: callUUID)
            if resolvedCallID == nil {
                resolvedCallID = await coordinator.callID(for: callUUID)
            }
            guard let callID = resolvedCallID else {
                return
            }
            let indexedAuthorization = await index.authorization(for: callID)
            let ownedAuthorization = await coordinator.deliveryAuthorization(
                for: callID
            )
            let authorization = indexedAuthorization
                ?? ownedAuthorization
                ?? .accessTokenAvailable
            try? await coordinator.endLocally(
                callID: callID,
                kind: .reject(authorization: authorization)
            )
            await index.remove(callID: callID, uuid: callUUID)
        }
    }

    public func provider(
        _ provider: CXProvider,
        didActivate audioSession: AVAudioSession
    ) {
        audioSessionController.didActivate(audioSession)
    }

    public func provider(
        _ provider: CXProvider,
        didDeactivate audioSession: AVAudioSession
    ) {
        audioSessionController.didDeactivate(audioSession)
    }

    private func receiveIncomingPush(_ data: Data) async {
        await readyTask?.value
        guard let incoming = try? JSONDecoder.callRuntime.decode(
            IncomingCallPayload.self,
            from: data
        ) else { return }
        let hasStoredAccount = (try? await vault.activeAccountID()) != nil
        guard let permit = await sessionGate.issueIncomingPermit(
            hasStoredAccount: hasStoredAccount
        ) else { return }
        // A VoIP push may target another saved account. Without an explicit
        // callee/account field, prefer the payload-bound one-time secret.
        let authorization: CallDeliveryAuthorization
        if incoming.deliverySecret != nil {
            authorization = .nativeSecret
        } else if (try? await vault.activeCredential()) != nil {
            authorization = .accessTokenAvailable
        } else {
            return
        }
        guard let result = try? await coordinator.receiveIncoming(
            incoming,
            deliveryAuthorization: authorization
        ) else { return }
        switch result {
        case let .shown(uuid, _), let .duplicate(uuid):
            guard await sessionGate.isValid(permit) else {
                await coordinator.endForSessionTeardown(
                    callID: incoming.callID
                )
                await index.remove(callID: incoming.callID, uuid: uuid)
                return
            }
            await index.insert(
                callID: incoming.callID,
                uuid: uuid,
                authorization: authorization
            )
            // The local expiry watchdog can win immediately after CallKit
            // publication. Revalidate coordinator ownership after indexing so
            // an onEnded callback that ran just before insert cannot leave a
            // stale UUID mapping behind.
            guard let snapshot = await coordinator.snapshot(
                callID: incoming.callID
            ) else {
                await index.remove(callID: incoming.callID, uuid: uuid)
                return
            }
            await presentation.receive(
                .began(
                    NexusActiveCallState(
                        uuid: uuid,
                        callID: incoming.callID,
                        peerID: incoming.callerID,
                        peerLabel: incoming.callerID.rawValue,
                        direction: .incoming,
                        mediaType: snapshot.mediaType,
                        phase: Self.presentationPhase(for: snapshot.phase),
                        connectedAt: snapshot.connectedAt
                    )
                )
            )
            Task { [coordinator, sessionGate] in
                guard await sessionGate.isValid(permit) else { return }
                _ = await coordinator.acknowledgeDelivery(
                    callID: incoming.callID,
                    authorization: authorization,
                    sessionIsValid: {
                        await sessionGate.isValid(permit)
                    }
                )
            }
        case .expired:
            break
        }
    }

    private static func presentationPhase(
        for phase: ManagedCallPhase
    ) -> NexusCallPresentationPhase {
        switch phase {
        case .ringing: .ringing
        case .answering, .connecting: .connecting
        case .connected: .connected
        }
    }
}

/// Ends and clears one presentation in a single main-actor turn. A delayed
/// terminal callback for an older UUID can therefore never clear a newer
/// call's renderer tracks.
@MainActor
private func terminateCallPresentation(
    _ presentation: NexusCallPresentationModel,
    videoTracks: NexusCallVideoTrackBridge,
    uuid: UUID,
    disposition: CallTerminalDisposition
) {
    guard presentation.state?.id == uuid else { return }
    presentation.receive(.ended(uuid: uuid, disposition: disposition))
    videoTracks.clearAll()
}

private actor CallRuntimeRelay {
    private let index: CallRuntimeIndex
    private let presentation: NexusCallPresentationModel
    private var coordinator: CallCoordinator?
    private var signaling: CallSignalingSession?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectionEnabled = false
    private var reconnectRequestedWhileRunning = false

    init(
        index: CallRuntimeIndex,
        presentation: NexusCallPresentationModel
    ) {
        self.index = index
        self.presentation = presentation
    }

    func bind(
        coordinator: CallCoordinator,
        signaling: CallSignalingSession
    ) {
        self.coordinator = coordinator
        self.signaling = signaling
    }

    func receive(_ event: CallSignalingInboundEvent) async {
        if let incoming = event.incomingPayload,
           let coordinator
        {
            if let result = try? await coordinator.receiveIncoming(
                incoming,
                deliveryAuthorization: .accessTokenAvailable
            ) {
                switch result {
                case let .shown(uuid, _), let .duplicate(uuid):
                    await index.insert(
                        callID: incoming.callID,
                        uuid: uuid,
                        authorization: .accessTokenAvailable
                    )
                    if let snapshot = await coordinator.snapshot(
                        callID: incoming.callID
                    ) {
                        await presentation.receive(
                            .began(
                                NexusActiveCallState(
                                    uuid: uuid,
                                    callID: incoming.callID,
                                    peerID: incoming.callerID,
                                    peerLabel: incoming.callerID.rawValue,
                                    direction: .incoming,
                                    mediaType: snapshot.mediaType,
                                    phase: Self.presentationPhase(
                                        for: snapshot.phase
                                    ),
                                    connectedAt: snapshot.connectedAt
                                )
                            )
                        )
                        Task { [coordinator] in
                            _ = await coordinator.acknowledgeDelivery(
                                callID: incoming.callID,
                                authorization: .accessTokenAvailable
                            )
                        }
                    } else {
                        await index.remove(
                            callID: incoming.callID,
                            uuid: uuid
                        )
                    }
                case .expired:
                    break
                }
            }
        }
        await coordinator?.receiveRealtime(event)
        if event.terminalDisposition != nil {
            await index.remove(callID: event.callID)
        }
    }

    func localICE(callID: CallID, candidate: CallICECandidate) async throws {
        try await coordinator?.localICEGenerated(
            callID: callID,
            candidate: candidate
        )
    }

    func peerState(callID: CallID, state: CallPeerConnectionState) async {
        guard let snapshot = await coordinator?.peerConnectionStateChanged(
            callID: callID,
            state: state
        ) else { return }
        let phase: NexusCallPresentationPhase = switch snapshot.phase {
        case .ringing: .ringing
        case .answering, .connecting: .connecting
        case .connected: .connected
        }
        await presentation.receive(
            .phase(
                uuid: snapshot.callUUID,
                phase: phase,
                connectedAt: snapshot.connectedAt
            )
        )
    }

    func disconnected(
        reason: CallSignalingDisconnectReason = .transient
    ) async {
        guard reconnectionEnabled, let signaling else { return }
        await signaling.markDisconnected()
        guard reason.shouldReconnect else {
            stopReconnecting()
            return
        }
        if reconnectTask != nil {
            // A socket can close after didOpen but before the reconnect task
            // has published success. Preserve that edge instead of dropping
            // the only event that would start the next attempt.
            reconnectRequestedWhileRunning = true
            return
        }
        reconnectTask = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(
                    for: CallReconnectBackoff.duration(attempt: attempt)
                )
                guard !Task.isCancelled else { return }
                do {
                    try await signaling.reconnect()
                    if let coordinator = await self?.coordinator {
                        _ = await coordinator.recoverAfterSignalingReconnect()
                    }
                    if await self?.finishReconnectAttempt() == true { return }
                    attempt = 0
                } catch {
                    await signaling.markDisconnected()
                    attempt = min(attempt + 1, 5)
                }
            }
        }
    }

    func stopReconnecting() {
        reconnectionEnabled = false
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectRequestedWhileRunning = false
    }

    func enableReconnecting() { reconnectionEnabled = true }

    private static func presentationPhase(
        for phase: ManagedCallPhase
    ) -> NexusCallPresentationPhase {
        switch phase {
        case .ringing: .ringing
        case .answering, .connecting: .connecting
        case .connected: .connected
        }
    }

    private func finishReconnectAttempt() -> Bool {
        if reconnectRequestedWhileRunning {
            reconnectRequestedWhileRunning = false
            return false
        }
        reconnectTask = nil
        return true
    }
}

private final class LiveCallPresentationControls:
    NexusCallPresentationControlling, @unchecked Sendable
{
    private struct Dependencies {
        let coordinator: CallCoordinator
        let callController: CXCallController
        let audioSessionController: CallAudioSessionController
    }

    private let lock = NSLock()
    private var dependencies: Dependencies?

    func bind(
        coordinator: CallCoordinator,
        callController: CXCallController,
        audioSessionController: CallAudioSessionController
    ) {
        lock.withLock {
            dependencies = Dependencies(
                coordinator: coordinator,
                callController: callController,
                audioSessionController: audioSessionController
            )
        }
    }

    func setMuted(callUUID: UUID, muted: Bool) async -> Bool {
        guard let coordinator = currentDependencies()?.coordinator else {
            return false
        }
        return await coordinator.setMuted(callUUID: callUUID, muted: muted)
    }

    func setCameraEnabled(callUUID: UUID, enabled: Bool) async -> Bool {
        guard let coordinator = currentDependencies()?.coordinator else {
            return false
        }
        return await coordinator.setCameraEnabled(
            callUUID: callUUID,
            enabled: enabled
        )
    }

    func setSpeakerEnabled(callUUID _: UUID, enabled: Bool) async -> Bool {
        guard let audioSessionController = currentDependencies()?
            .audioSessionController
        else { return false }
        return await audioSessionController.setSpeakerEnabled(enabled)
    }

    func end(callUUID: UUID) async -> Bool {
        guard let callController = currentDependencies()?.callController
        else { return false }
        let action = CXEndCallAction(call: callUUID)
        return await withCheckedContinuation { continuation in
            callController.request(CXTransaction(action: action)) { error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    private func currentDependencies() -> Dependencies? {
        lock.withLock { dependencies }
    }
}

private struct RuntimeOutgoingRequest: Sendable {
    let accountID: AccountID
    let peerID: CallUserID
    let chatID: String?
    let video: Bool
}

private actor CallRuntimeIndex {
    private var byUUID: [UUID: CallID] = [:]
    private var byCallID: [CallID: UUID] = [:]
    private var authorizations: [CallID: CallDeliveryAuthorization] = [:]
    private var pendingOutgoing: [UUID: RuntimeOutgoingRequest] = [:]

    func reserveOutgoing(
        uuid: UUID,
        request: RuntimeOutgoingRequest
    ) -> Bool {
        guard byCallID.isEmpty, pendingOutgoing.isEmpty else { return false }
        pendingOutgoing[uuid] = request
        return true
    }

    func outgoingRequest(for uuid: UUID) -> RuntimeOutgoingRequest? {
        pendingOutgoing[uuid]
    }

    func hasPendingOutgoing(uuid: UUID) -> Bool {
        pendingOutgoing[uuid] != nil
    }

    func pendingOutgoingUUIDs() -> [UUID] {
        Array(pendingOutgoing.keys)
    }

    func promoteOutgoing(uuid: UUID, callID: CallID) -> Bool {
        guard pendingOutgoing.removeValue(forKey: uuid) != nil,
              byCallID.isEmpty,
              byUUID[uuid] == nil
        else { return false }
        byUUID[uuid] = callID
        byCallID[callID] = uuid
        authorizations[callID] = .accessTokenAvailable
        return true
    }

    func removeOutgoing(uuid: UUID) {
        pendingOutgoing.removeValue(forKey: uuid)
    }

    func insert(
        callID: CallID,
        uuid: UUID,
        authorization: CallDeliveryAuthorization
    ) {
        byUUID[uuid] = callID
        byCallID[callID] = uuid
        authorizations[callID] = authorization
    }

    func callID(for uuid: UUID) -> CallID? { byUUID[uuid] }
    func callIDs() -> [CallID] { Array(byCallID.keys) }
    func authorization(for callID: CallID) -> CallDeliveryAuthorization? {
        authorizations[callID]
    }

    func remove(callID: CallID, uuid: UUID? = nil) {
        let resolvedUUID = uuid ?? byCallID[callID]
        if let resolvedUUID {
            byUUID.removeValue(forKey: resolvedUUID)
            pendingOutgoing.removeValue(forKey: resolvedUUID)
        }
        byCallID.removeValue(forKey: callID)
        authorizations.removeValue(forKey: callID)
    }

    func removeAll() {
        byUUID.removeAll()
        byCallID.removeAll()
        authorizations.removeAll()
        pendingOutgoing.removeAll()
    }
}

private actor VoIPTokenState {
    private var token: String?
    func replace(_ value: String?) { token = value }
    func current() -> String? { token }
}

private actor LiveVoIPTokenRegistrar {
    private struct Registration: Equatable, Sendable {
        let accountID: AccountID
        let token: String
    }

    private struct Body: Encodable, Sendable {
        let token: String
        let deviceName: String
        let deviceType = "ios"
    }

    private let client: any NexusHTTPClient
    private let deviceName: String
    private var registration: Registration?
    private var pendingRegistration: Registration?
    private var retryTask: Task<Void, Never>?

    init(client: any NexusHTTPClient, deviceName: String) {
        self.client = client
        let clean = deviceName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        self.deviceName = clean.isEmpty ? "ios-device" : String(
            clean.prefix(128)
        )
    }

    func ensureRegistered(token: String, accountID: AccountID) {
        guard NexusBackendReleasePolicy
            .productionVoIPPushEnrollmentEnabled,
            VoIPPushTokenContract.accepts(token)
        else {
            return
        }
        let next = Registration(accountID: accountID, token: token)
        guard registration != next else { return }
        guard pendingRegistration != next || retryTask == nil else { return }
        retryTask?.cancel()
        pendingRegistration = next
        retryTask = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    try await self.performRegister(next)
                    await self.registrationSucceeded(next)
                    return
                } catch {
                    guard await self.shouldContinueRegistration(next) else {
                        return
                    }
                    let delay = CallReconnectBackoff.duration(
                        attempt: attempt
                    )
                    attempt = min(attempt + 1, 5)
                    try? await Task.sleep(
                        for: delay
                    )
                }
            }
        }
    }

    func stopRegistrationRetry() {
        retryTask?.cancel()
        retryTask = nil
        pendingRegistration = nil
    }

    private func performRegister(_ next: Registration) async throws {
        let response = try await client.send(
            .json(
                method: .post,
                path: "/users/me/voip-token",
                body: Body(token: next.token, deviceName: deviceName),
                allowsAuthenticationRetry: true,
                expectedAccountID: next.accountID,
                timeout: .seconds(20)
            )
        )
        try response.requireSuccess()
    }

    private func registrationSucceeded(_ next: Registration) {
        guard pendingRegistration == next else { return }
        registration = next
        pendingRegistration = nil
        retryTask = nil
    }

    private func shouldContinueRegistration(_ next: Registration) -> Bool {
        !Task.isCancelled && pendingRegistration == next
    }

    func unregister() async throws {
        // A lost DELETE response is ambiguous: the backend may already have
        // removed the token. Clearing the local memo first forces the next
        // authenticated start to perform an idempotent POST registration.
        let accountID = registration?.accountID
            ?? pendingRegistration?.accountID
        stopRegistrationRetry()
        registration = nil
        // With no locally owned registration there is nothing authoritative
        // to unregister. Never let a token invalidation race delete the newly
        // selected account's server binding by using an unscoped credential.
        guard let accountID else { return }
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/users/me/voip-token",
                requiresAuthentication: true,
                allowsAuthenticationRetry: true,
                expectedAccountID: accountID,
                timeout: .seconds(20)
            )
        )
        try response.requireSuccess()
    }
}

private struct CallRuntimeSessionPermit: Sendable {
    let generation: UInt64
}

private actor CallRuntimeSessionGate {
    private enum State {
        case unknown
        case active(AccountID)
        case inactive
    }

    private var state: State = .unknown
    private var generation: UInt64 = 0
    private var transitionGeneration: UInt64 = 0

    func beginStart() -> UInt64 {
        transitionGeneration &+= 1
        return transitionGeneration
    }

    func activate(accountID: AccountID, ifCurrent transition: UInt64) -> Bool {
        guard transition == transitionGeneration else { return false }
        if case let .active(existing) = state, existing != accountID {
            generation &+= 1
        }
        state = .active(accountID)
        return true
    }

    func beginStop() {
        transitionGeneration &+= 1
        generation &+= 1
        state = .inactive
    }

    func finishStop() {
        generation &+= 1
        state = .inactive
    }

    func issueIncomingPermit(
        hasStoredAccount: Bool
    ) -> CallRuntimeSessionPermit? {
        switch state {
        case .active:
            CallRuntimeSessionPermit(generation: generation)
        case .unknown:
            // Cold-launch PushKit may race session bootstrap, but a native
            // delivery secret alone never revives a fully logged-out client.
            hasStoredAccount
                ? CallRuntimeSessionPermit(generation: generation) : nil
        case .inactive:
            nil
        }
    }

    func isValid(_ permit: CallRuntimeSessionPermit) -> Bool {
        guard permit.generation == generation else { return false }
        if case .inactive = state { return false }
        return true
    }

    func hasActiveSession(accountID: AccountID) -> Bool {
        if case let .active(activeAccountID) = state {
            return activeAccountID == accountID
        }
        return false
    }
}

private actor CallRuntimeLifecycle {
    private var tail = Task<Void, Never> {}

    func run<Value: Sendable>(
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let predecessor = tail
        let task = Task<Value, Error> {
            await predecessor.value
            return try await operation()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }
}

private final class RuntimeCompletion: @unchecked Sendable {
    private let body: () -> Void
    private let lock = NSLock()
    private var completed = false
    init(_ body: @escaping () -> Void) { self.body = body }
    func call() {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        lock.unlock()
        body()
    }
}

private final class CXEndActionCompletion: @unchecked Sendable {
    private let action: CXEndCallAction
    private let lock = NSLock()
    private var completed = false
    init(action: CXEndCallAction) { self.action = action }
    func fulfill() { finish { action.fulfill() } }
    func fail() { finish { action.fail() } }
    private func finish(_ body: () -> Void) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        lock.unlock()
        body()
    }
}

private final class CXStartActionCompletion: @unchecked Sendable {
    private let action: CXStartCallAction
    private let lock = NSLock()
    private var completed = false
    init(action: CXStartCallAction) { self.action = action }
    func fulfill() { finish { action.fulfill() } }
    func fail() { finish { action.fail() } }
    private func finish(_ body: () -> Void) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        lock.unlock()
        body()
    }
}

private extension JSONDecoder {
    static var callRuntime: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
#endif
