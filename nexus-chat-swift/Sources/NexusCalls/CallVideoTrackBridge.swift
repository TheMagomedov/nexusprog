#if os(iOS) && canImport(WebRTC)
import Foundation
import Observation
@preconcurrency import WebRTC

/// Explicit Sendable boundary around WebRTC's Objective-C track reference.
/// Renderer registration remains on MainActor; WebRTC owns frame delivery.
public final class NexusRTCVideoTrackReference: Identifiable, @unchecked Sendable {
    public let id: String
    public let trackID: String
    let rtcTrack: RTCVideoTrack

    init(_ track: RTCVideoTrack) {
        rtcTrack = track
        trackID = track.trackId
        id = "\(track.trackId)-\(ObjectIdentifier(track).hashValue)"
    }
}

@MainActor
@Observable
public final class NexusCallVideoTrackBridge {
    public private(set) var remoteTrack: NexusRTCVideoTrackReference?
    public private(set) var localTrack: NexusRTCVideoTrackReference?
    @ObservationIgnored private weak var presentation: NexusCallPresentationModel?
    @ObservationIgnored private var activePeerRoute: CallID?
    @ObservationIgnored private var retiredPeerRoutes: Set<CallID> = []

    public nonisolated init(presentation: NexusCallPresentationModel) {
        self.presentation = presentation
    }

    func begin(peerRoute: CallID) {
        guard !retiredPeerRoutes.contains(peerRoute) else { return }
        guard activePeerRoute != peerRoute else { return }
        if let uuid = presentation?.state?.id, remoteTrack != nil {
            presentation?.receive(.remoteVideo(uuid: uuid, available: false))
        }
        activePeerRoute = peerRoute
        remoteTrack = nil
        localTrack = nil
    }

    func publishLocal(
        _ reference: NexusRTCVideoTrackReference,
        peerRoute: CallID
    ) {
        guard accept(peerRoute: peerRoute) else { return }
        localTrack = reference
    }

    func publishRemote(
        _ reference: NexusRTCVideoTrackReference,
        peerRoute: CallID
    ) {
        guard accept(peerRoute: peerRoute) else { return }
        remoteTrack = reference
        if let uuid = presentation?.state?.id {
            presentation?.receive(.remoteVideo(uuid: uuid, available: true))
        }
    }

    func removeRemote(trackID: String, peerRoute: CallID) {
        guard activePeerRoute == peerRoute,
              remoteTrack?.trackID == trackID
        else { return }
        remoteTrack = nil
        if let uuid = presentation?.state?.id {
            presentation?.receive(.remoteVideo(uuid: uuid, available: false))
        }
    }

    func clear(peerRoute: CallID) {
        guard activePeerRoute == peerRoute else { return }
        clearAll()
    }

    func clearAll() {
        if let uuid = presentation?.state?.id, remoteTrack != nil {
            presentation?.receive(.remoteVideo(uuid: uuid, available: false))
        }
        if let activePeerRoute { retire(activePeerRoute) }
        activePeerRoute = nil
        remoteTrack = nil
        localTrack = nil
    }

    private func accept(peerRoute: CallID) -> Bool {
        guard !retiredPeerRoutes.contains(peerRoute) else { return false }
        if activePeerRoute == nil { activePeerRoute = peerRoute }
        return activePeerRoute == peerRoute
    }

    private func retire(_ peerRoute: CallID) {
        if retiredPeerRoutes.count >= 16 {
            retiredPeerRoutes.removeAll(keepingCapacity: true)
        }
        retiredPeerRoutes.insert(peerRoute)
    }
}
#endif
