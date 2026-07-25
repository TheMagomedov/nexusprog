import Foundation

public protocol CallAnswerActionCompleting: Sendable {
    func fulfill() async
    func fail() async
}

/// Completes every local prerequisite before any answer REST mutation or peer
/// creation. The live implementation owns microphone authorization.
public protocol CallAnswerPreflighting: Sendable {
    func prepareForAnswer() async -> Bool
}

public typealias CallExpirySleep =
    @Sendable (_ duration: Duration) async throws -> Void

public enum CallTerminalDisposition: Equatable, Sendable {
    case remoteEnded
    case unanswered
    case declinedElsewhere
    case answeredElsewhere
    case failed
}

public struct CallKitIncomingCall: Equatable, Sendable {
    public let callID: CallID
    public let uuid: UUID
    public let callerID: CallUserID
    public let hasVideo: Bool

    public init(
        callID: CallID,
        uuid: UUID,
        callerID: CallUserID,
        hasVideo: Bool
    ) {
        self.callID = callID
        self.uuid = uuid
        self.callerID = callerID
        self.hasVideo = hasVideo
    }
}

public protocol CallKitReporting: Sendable {
    func reportIncoming(_ call: CallKitIncomingCall) async throws
    func reportOutgoingStartedConnecting(uuid: UUID, at date: Date) async
    func reportOutgoingConnected(
        callID: CallID,
        uuid: UUID,
        at date: Date
    ) async
    func reportEnded(
        callID: CallID,
        uuid: UUID,
        at date: Date,
        disposition: CallTerminalDisposition
    ) async
}

public extension CallKitReporting {
    func reportOutgoingStartedConnecting(uuid _: UUID, at _: Date) async {}

    func reportOutgoingConnected(
        callID _: CallID,
        uuid _: UUID,
        at _: Date
    ) async {}
}

public protocol CallPeerConnection: Sendable {
    func addLocalTracks(video: Bool) async throws
    func setRemoteDescription(_ description: CallSessionDescription) async throws
    func createOffer() async throws -> CallSessionDescription
    func createAnswer() async throws -> CallSessionDescription
    func setLocalDescription(_ description: CallSessionDescription) async throws
    func addRemoteICECandidate(_ candidate: CallICECandidate) async throws
    func setAudioEnabled(_ enabled: Bool) async -> Bool
    func setVideoEnabled(_ enabled: Bool) async -> Bool
    func close() async
}

public extension CallPeerConnection {
    func createOffer() async throws -> CallSessionDescription {
        throw CallCoordinatorError.peerConnectionFailed
    }

    func setAudioEnabled(_: Bool) async -> Bool { false }
    func setVideoEnabled(_: Bool) async -> Bool { false }
}

public protocol CallPeerConnectionFactory: Sendable {
    func makePeerConnection(
        callID: CallID,
        iceServers: [RTCICEServerConfiguration]
    ) async throws -> any CallPeerConnection
}

public enum CallDeliveryAuthorization: Equatable, Sendable {
    case accessTokenAvailable
    case nativeSecret
}

public enum LocalCallEndKind: Equatable, Sendable {
    case hangup
    case reject(authorization: CallDeliveryAuthorization)
}

public enum CallCoordinatorError: Error, Equatable, Sendable {
    case callNotFound
    case callAlreadyActive
    case expired
    case duplicateAnswer
    case duplicateOutgoingStart
    case invalidChatID
    case missingDeliverySecret
    case invalidOffer
    case invalidAnswer
    case serverDidNotActivate(status: String)
    case peerConnectionFailed
    case signalingFailed
    case microphonePermissionDenied
    case outgoingCancelled
    case outgoingTimedOut
    case outgoingStartFailed
}

public enum IncomingCallResult: Equatable, Sendable {
    case shown(uuid: UUID, deliveryAcknowledged: Bool)
    case duplicate(uuid: UUID)
    case expired
}

public enum CallAnswerResult: Equatable, Sendable {
    case acceptedAwaitingPeerConnection
    case rejected(CallCoordinatorError)
}

public enum CallRecoveryResult: Equatable, Sendable {
    case recovered
    case terminal
    case unavailable
}
