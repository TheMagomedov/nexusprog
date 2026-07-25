import Foundation
import Observation

public enum NexusCallDirection: Equatable, Sendable {
    case incoming
    case outgoing
}

public enum NexusCallPresentationPhase: Int, Equatable, Sendable {
    case ringing
    case connecting
    case connected
    case ended
}

public struct NexusActiveCallState: Equatable, Sendable, Identifiable {
    public let id: UUID
    public var callID: CallID?
    public let peerID: CallUserID
    public var peerLabel: String
    public let direction: NexusCallDirection
    public let mediaType: CallMediaType
    public var phase: NexusCallPresentationPhase
    public var connectedAt: Date?
    public var isMuted: Bool
    public var isCameraEnabled: Bool
    public var isSpeakerEnabled: Bool
    public var hasRemoteVideo: Bool
    public var endDisposition: CallTerminalDisposition?

    public init(
        uuid: UUID,
        callID: CallID?,
        peerID: CallUserID,
        peerLabel: String,
        direction: NexusCallDirection,
        mediaType: CallMediaType,
        phase: NexusCallPresentationPhase,
        connectedAt: Date? = nil,
        isMuted: Bool = false,
        isCameraEnabled: Bool? = nil,
        isSpeakerEnabled: Bool = false,
        hasRemoteVideo: Bool = false,
        endDisposition: CallTerminalDisposition? = nil
    ) {
        id = uuid
        self.callID = callID
        self.peerID = peerID
        let cleanLabel = peerLabel.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        self.peerLabel = cleanLabel.isEmpty ? peerID.rawValue : cleanLabel
        self.direction = direction
        self.mediaType = mediaType
        self.phase = phase
        self.connectedAt = phase == .connected ? connectedAt : nil
        self.isMuted = isMuted
        self.isCameraEnabled = isCameraEnabled ?? (mediaType == .video)
        self.isSpeakerEnabled = isSpeakerEnabled
        self.hasRemoteVideo = hasRemoteVideo
        self.endDisposition = endDisposition
    }

    public func elapsed(at date: Date) -> TimeInterval {
        guard phase == .connected, let connectedAt else { return 0 }
        return max(0, date.timeIntervalSince(connectedAt))
    }
}

public enum NexusCallPresentationEvent: Equatable, Sendable {
    case began(NexusActiveCallState)
    case allocated(uuid: UUID, callID: CallID)
    case phase(
        uuid: UUID,
        phase: NexusCallPresentationPhase,
        connectedAt: Date?
    )
    case controls(
        uuid: UUID,
        muted: Bool?,
        cameraEnabled: Bool?,
        speakerEnabled: Bool?
    )
    case remoteVideo(uuid: UUID, available: Bool)
    case ended(uuid: UUID, disposition: CallTerminalDisposition)
    case dismiss(uuid: UUID)
}

public enum NexusCallPresentationReducer {
    public static func reduce(
        _ state: inout NexusActiveCallState?,
        event: NexusCallPresentationEvent
    ) {
        switch event {
        case let .began(next):
            if let current = state {
                // A call UUID is single-use. Duplicate pushes/start callbacks
                // must not reset controls or revive a terminal presentation.
                guard current.phase == .ended, current.id != next.id else {
                    return
                }
            }
            state = next

        case let .allocated(uuid, callID):
            guard state?.id == uuid, state?.phase != .ended else { return }
            state?.callID = callID

        case let .phase(uuid, phase, connectedAt):
            guard var current = state, current.id == uuid,
                  current.phase != .ended,
                  phase.rawValue >= current.phase.rawValue
            else { return }
            if phase == .connected {
                guard let connectedAt else { return }
                current.connectedAt = current.connectedAt ?? connectedAt
            } else if phase != .ended {
                current.connectedAt = nil
            }
            current.phase = phase
            state = current

        case let .controls(uuid, muted, cameraEnabled, speakerEnabled):
            guard var current = state, current.id == uuid,
                  current.phase != .ended
            else { return }
            if let muted { current.isMuted = muted }
            if let cameraEnabled, current.mediaType == .video {
                current.isCameraEnabled = cameraEnabled
            }
            if let speakerEnabled { current.isSpeakerEnabled = speakerEnabled }
            state = current

        case let .remoteVideo(uuid, available):
            guard var current = state, current.id == uuid,
                  current.phase != .ended,
                  current.mediaType == .video
            else { return }
            current.hasRemoteVideo = available
            state = current

        case let .ended(uuid, disposition):
            guard var current = state, current.id == uuid,
                  current.phase != .ended
            else { return }
            current.phase = .ended
            current.endDisposition = disposition
            current.hasRemoteVideo = false
            state = current

        case let .dismiss(uuid):
            guard state?.id == uuid, state?.phase == .ended else { return }
            state = nil
        }
    }
}

public protocol NexusCallPresentationControlling: Sendable {
    func setMuted(callUUID: UUID, muted: Bool) async -> Bool
    func setCameraEnabled(callUUID: UUID, enabled: Bool) async -> Bool
    func setSpeakerEnabled(callUUID: UUID, enabled: Bool) async -> Bool
    func end(callUUID: UUID) async -> Bool
}

@MainActor
@Observable
public final class NexusCallPresentationModel {
    public private(set) var state: NexusActiveCallState?
    @ObservationIgnored private let controls: any NexusCallPresentationControlling

    public nonisolated init(controls: any NexusCallPresentationControlling) {
        self.controls = controls
    }

    public var isPresented: Bool {
        guard let state else { return false }
        return state.phase != .ended
    }

    public func receive(_ event: NexusCallPresentationEvent) {
        NexusCallPresentationReducer.reduce(&state, event: event)
    }

    public func toggleMute() async {
        guard let current = controllableState else { return }
        let next = !current.isMuted
        guard await controls.setMuted(callUUID: current.id, muted: next),
              state?.id == current.id, state?.phase != .ended
        else { return }
        receive(
            .controls(
                uuid: current.id,
                muted: next,
                cameraEnabled: nil,
                speakerEnabled: nil
            )
        )
    }

    public func toggleCamera() async {
        guard let current = controllableState, current.mediaType == .video
        else { return }
        let next = !current.isCameraEnabled
        guard await controls.setCameraEnabled(
            callUUID: current.id,
            enabled: next
        ), state?.id == current.id, state?.phase != .ended else { return }
        receive(
            .controls(
                uuid: current.id,
                muted: nil,
                cameraEnabled: next,
                speakerEnabled: nil
            )
        )
    }

    public func toggleSpeaker() async {
        guard let current = controllableState else { return }
        let next = !current.isSpeakerEnabled
        guard await controls.setSpeakerEnabled(
            callUUID: current.id,
            enabled: next
        ), state?.id == current.id, state?.phase != .ended else { return }
        receive(
            .controls(
                uuid: current.id,
                muted: nil,
                cameraEnabled: nil,
                speakerEnabled: next
            )
        )
    }

    public func end() async {
        guard let current = activeState else { return }
        _ = await controls.end(callUUID: current.id)
    }

    public func dismissEndedCall() {
        guard let state else { return }
        receive(.dismiss(uuid: state.id))
    }

    private var controllableState: NexusActiveCallState? {
        guard let state, state.phase != .ended, state.phase != .ringing else {
            return nil
        }
        return state
    }

    private var activeState: NexusActiveCallState? {
        guard let state, state.phase != .ended else { return nil }
        return state
    }
}
