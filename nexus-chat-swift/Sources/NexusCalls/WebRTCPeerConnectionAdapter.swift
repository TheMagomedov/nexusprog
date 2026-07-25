#if os(iOS) && canImport(WebRTC)
import AVFoundation
import Foundation
@preconcurrency import WebRTC

public enum WebRTCPeerError: Error, Equatable, Sendable {
    case initializationFailed
    case invalidICEServer
    case localTrackFailed
    case cameraPermissionDenied
    case cameraUnavailable
    case sessionDescriptionFailed
    case invalidOffer
    case invalidAnswer
    case iceCandidateFailed
}

public typealias WebRTCLocalICEHandler =
    @Sendable (CallID, CallICECandidate) async -> Void
public typealias WebRTCConnectionStateHandler =
    @Sendable (CallID, CallPeerConnectionState) async -> Void

/// Owns one native factory while each returned handle owns exactly one peer
/// connection and its weak WebRTC delegate bridge.
public actor WebRTCPeerConnectionFactory: CallPeerConnectionFactory {
    private let factory: RTCPeerConnectionFactory
    private let localICEHandler: WebRTCLocalICEHandler
    private let stateHandler: WebRTCConnectionStateHandler
    private let videoBridge: NexusCallVideoTrackBridge

    public init(
        localICEHandler: @escaping WebRTCLocalICEHandler,
        stateHandler: @escaping WebRTCConnectionStateHandler,
        videoBridge: NexusCallVideoTrackBridge
    ) throws {
        guard RTCInitializeSSL() else {
            throw WebRTCPeerError.initializationFailed
        }
        let encoder = RTCDefaultVideoEncoderFactory()
        let simulcast = RTCVideoEncoderFactorySimulcast(
            primary: encoder,
            fallback: encoder
        )
        factory = RTCPeerConnectionFactory(
            encoderFactory: simulcast,
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        self.localICEHandler = localICEHandler
        self.stateHandler = stateHandler
        self.videoBridge = videoBridge
    }

    public func makePeerConnection(
        callID: CallID,
        iceServers: [RTCICEServerConfiguration]
    ) throws -> any CallPeerConnection {
        Task { @MainActor [videoBridge] in
            videoBridge.begin(peerRoute: callID)
        }
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.continualGatheringPolicy = .gatherContinually
        configuration.iceServers = try iceServers.map(Self.makeICEServer)
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
        )
        let delegate = WebRTCPeerDelegateBridge(
            callID: callID,
            localICEHandler: localICEHandler,
            stateHandler: stateHandler,
            videoBridge: videoBridge
        )
        guard let peer = factory.peerConnection(
            with: configuration,
            constraints: constraints,
            delegate: delegate
        ) else { throw WebRTCPeerError.initializationFailed }
        return WebRTCPeerConnectionHandle(
            peer: peer,
            factory: factory,
            delegateBridge: delegate,
            constraints: constraints,
            peerRoute: callID,
            videoBridge: videoBridge
        )
    }

    private static func makeICEServer(
        _ value: RTCICEServerConfiguration
    ) throws -> RTCIceServer {
        guard !value.urls.isEmpty, value.urls.count <= 16,
              value.urls.allSatisfy({ raw in
                  guard let scheme = URLComponents(string: raw)?.scheme?
                      .lowercased()
                  else { return false }
                  return ["stun", "stuns", "turn", "turns"].contains(scheme)
              })
        else { throw WebRTCPeerError.invalidICEServer }
        let credential = value.credential?.withUnsafeValue { $0 }
        return RTCIceServer(
            urlStrings: value.urls,
            username: value.username,
            credential: credential
        )
    }
}

private actor WebRTCPeerConnectionHandle: CallPeerConnection {
    private let peer: RTCPeerConnection
    private let factory: RTCPeerConnectionFactory
    private let delegateBridge: WebRTCPeerDelegateBridge
    private let constraints: RTCMediaConstraints
    private let peerRoute: CallID
    private let videoBridge: NexusCallVideoTrackBridge
    private var audioTrack: RTCAudioTrack?
    private var videoTrack: RTCVideoTrack?
    private var videoCapturer: RTCCameraVideoCapturer?
    private var tracksAdded = false
    private var isClosed = false

    init(
        peer: RTCPeerConnection,
        factory: RTCPeerConnectionFactory,
        delegateBridge: WebRTCPeerDelegateBridge,
        constraints: RTCMediaConstraints,
        peerRoute: CallID,
        videoBridge: NexusCallVideoTrackBridge
    ) {
        self.peer = peer
        self.factory = factory
        self.delegateBridge = delegateBridge
        self.constraints = constraints
        self.peerRoute = peerRoute
        self.videoBridge = videoBridge
    }

    func addLocalTracks(video: Bool) async throws {
        guard !isClosed else { throw WebRTCPeerError.localTrackFailed }
        guard !tracksAdded else { return }

        let source = factory.audioSource(with: nil)
        let audio = factory.audioTrack(with: source, trackId: "nexus-audio")
        guard peer.add(audio, streamIds: ["nexus-call"]) != nil else {
            throw WebRTCPeerError.localTrackFailed
        }
        audioTrack = audio

        if video {
            guard await Self.cameraAccessGranted() else {
                throw WebRTCPeerError.cameraPermissionDenied
            }
            let videoSource = factory.videoSource()
            let track = factory.videoTrack(
                with: videoSource,
                trackId: "nexus-video"
            )
            guard peer.add(track, streamIds: ["nexus-call"]) != nil else {
                throw WebRTCPeerError.localTrackFailed
            }
            let capturer = RTCCameraVideoCapturer(delegate: videoSource)
            try await Self.startFrontCamera(capturer)
            videoTrack = track
            videoCapturer = capturer
            let reference = NexusRTCVideoTrackReference(track)
            await MainActor.run { [videoBridge, peerRoute] in
                videoBridge.publishLocal(reference, peerRoute: peerRoute)
            }
        }
        tracksAdded = true
    }

    func setRemoteDescription(
        _ description: CallSessionDescription
    ) async throws {
        guard !isClosed else { throw WebRTCPeerError.sessionDescriptionFailed }
        let sdp = description.sdp.withUnsafeValue {
            RTCSessionDescription(
                type: description.type == .offer ? .offer : .answer,
                sdp: $0
            )
        }
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            peer.setRemoteDescription(sdp) { error in
                if error != nil {
                    continuation.resume(throwing: WebRTCPeerError.sessionDescriptionFailed)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func createAnswer() async throws -> CallSessionDescription {
        guard !isClosed else { throw WebRTCPeerError.sessionDescriptionFailed }
        let answer: RTCSessionDescription = try await withCheckedThrowingContinuation {
            continuation in
            peer.answer(for: constraints) { sdp, error in
                guard error == nil, let sdp, sdp.type == .answer else {
                    continuation.resume(throwing: WebRTCPeerError.invalidAnswer)
                    return
                }
                continuation.resume(returning: sdp)
            }
        }
        return CallSessionDescription(
            type: .answer,
            sdp: try CallSensitiveString(answer.sdp)
        )
    }

    func createOffer() async throws -> CallSessionDescription {
        guard !isClosed else { throw WebRTCPeerError.sessionDescriptionFailed }
        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation {
            continuation in
            peer.offer(for: constraints) { sdp, error in
                guard error == nil, let sdp, sdp.type == .offer else {
                    continuation.resume(throwing: WebRTCPeerError.invalidOffer)
                    return
                }
                continuation.resume(returning: sdp)
            }
        }
        return CallSessionDescription(
            type: .offer,
            sdp: try CallSensitiveString(offer.sdp)
        )
    }

    func setLocalDescription(
        _ description: CallSessionDescription
    ) async throws {
        guard !isClosed else { throw WebRTCPeerError.sessionDescriptionFailed }
        let sdp = description.sdp.withUnsafeValue {
            RTCSessionDescription(
                type: description.type == .offer ? .offer : .answer,
                sdp: $0
            )
        }
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            peer.setLocalDescription(sdp) { error in
                if error != nil {
                    continuation.resume(throwing: WebRTCPeerError.sessionDescriptionFailed)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func addRemoteICECandidate(_ candidate: CallICECandidate) async throws {
        guard !isClosed else { throw WebRTCPeerError.iceCandidateFailed }
        let rtc = candidate.candidate.withUnsafeValue {
            RTCIceCandidate(
                sdp: $0,
                sdpMLineIndex: candidate.sdpMLineIndex,
                sdpMid: candidate.sdpMid
            )
        }
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            peer.add(rtc) { error in
                if error != nil {
                    continuation.resume(throwing: WebRTCPeerError.iceCandidateFailed)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func setAudioEnabled(_ enabled: Bool) async -> Bool {
        guard !isClosed, let audioTrack else { return false }
        audioTrack.isEnabled = enabled
        return audioTrack.isEnabled == enabled
    }

    func setVideoEnabled(_ enabled: Bool) async -> Bool {
        guard !isClosed, let videoTrack else { return false }
        videoTrack.isEnabled = enabled
        return videoTrack.isEnabled == enabled
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        if let videoCapturer {
            await withCheckedContinuation { continuation in
                videoCapturer.stopCapture {
                    continuation.resume()
                }
            }
        }
        peer.close()
        peer.delegate = nil
        audioTrack = nil
        videoTrack = nil
        videoCapturer = nil
        await MainActor.run { [videoBridge, peerRoute] in
            videoBridge.clear(peerRoute: peerRoute)
        }
        _ = delegateBridge
    }

    private static func cameraAccessGranted() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    private static func startFrontCamera(
        _ capturer: RTCCameraVideoCapturer
    ) async throws {
        let devices = RTCCameraVideoCapturer.captureDevices()
        guard let device = devices.first(where: { $0.position == .front })
            ?? devices.first
        else { throw WebRTCPeerError.cameraUnavailable }
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        guard let format = formats.min(by: { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            let leftDistance = abs(Int(left.width) - 1280)
                + abs(Int(left.height) - 720)
            let rightDistance = abs(Int(right.width) - 1280)
                + abs(Int(right.height) - 720)
            return leftDistance < rightDistance
        }) else { throw WebRTCPeerError.cameraUnavailable }
        let maximumFPS = format.videoSupportedFrameRateRanges
            .map(\.maxFrameRate).max() ?? 30
        let fps = Int(min(30, maximumFPS))
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            capturer.startCapture(
                with: device,
                format: format,
                fps: max(1, fps)
            ) { error in
                if error != nil {
                    continuation.resume(throwing: WebRTCPeerError.cameraUnavailable)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

private final class WebRTCPeerDelegateBridge: NSObject,
    RTCPeerConnectionDelegate, @unchecked Sendable
{
    private let callID: CallID
    private let localICEHandler: WebRTCLocalICEHandler
    private let stateHandler: WebRTCConnectionStateHandler
    private let videoBridge: NexusCallVideoTrackBridge

    init(
        callID: CallID,
        localICEHandler: @escaping WebRTCLocalICEHandler,
        stateHandler: @escaping WebRTCConnectionStateHandler,
        videoBridge: NexusCallVideoTrackBridge
    ) {
        self.callID = callID
        self.localICEHandler = localICEHandler
        self.stateHandler = stateHandler
        self.videoBridge = videoBridge
    }

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didGenerate candidate: RTCIceCandidate
    ) {
        guard let secret = try? CallSensitiveString(candidate.sdp) else { return }
        let value = CallICECandidate(
            candidate: secret,
            sdpMid: candidate.sdpMid,
            sdpMLineIndex: candidate.sdpMLineIndex
        )
        guard (try? value.validateSize()) != nil else { return }
        Task { await localICEHandler(callID, value) }
    }

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didChange newState: RTCPeerConnectionState
    ) {
        let state: CallPeerConnectionState = switch newState {
        case .new: .new
        case .connecting: .connecting
        case .connected: .connected
        case .disconnected: .disconnected
        case .failed: .failed
        case .closed: .closed
        @unknown default: .failed
        }
        Task { await stateHandler(callID, state) }
    }

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didChange stateChanged: RTCSignalingState
    ) {}

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didAdd stream: RTCMediaStream
    ) {
        guard let track = stream.videoTracks.first else { return }
        let reference = NexusRTCVideoTrackReference(track)
        Task { @MainActor [videoBridge, callID] in
            videoBridge.publishRemote(reference, peerRoute: callID)
        }
    }

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didRemove stream: RTCMediaStream
    ) {
        let trackIDs = stream.videoTracks.map(\.trackId)
        for trackID in trackIDs {
            Task { @MainActor [videoBridge, callID] in
                videoBridge.removeRemote(trackID: trackID, peerRoute: callID)
            }
        }
    }
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didChange newState: RTCIceConnectionState
    ) {}
    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didChange newState: RTCIceGatheringState
    ) {}
    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didRemove candidates: [RTCIceCandidate]
    ) {}
    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didOpen dataChannel: RTCDataChannel
    ) {}

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didAdd rtpReceiver: RTCRtpReceiver,
        streams mediaStreams: [RTCMediaStream]
    ) {
        guard let track = rtpReceiver.track as? RTCVideoTrack else { return }
        let reference = NexusRTCVideoTrackReference(track)
        Task { @MainActor [videoBridge, callID] in
            videoBridge.publishRemote(reference, peerRoute: callID)
        }
    }

    func peerConnection(
        _ peerConnection: RTCPeerConnection,
        didRemove rtpReceiver: RTCRtpReceiver
    ) {
        guard let track = rtpReceiver.track as? RTCVideoTrack else { return }
        let trackID = track.trackId
        Task { @MainActor [videoBridge, callID] in
            videoBridge.removeRemote(trackID: trackID, peerRoute: callID)
        }
    }
}
#endif
