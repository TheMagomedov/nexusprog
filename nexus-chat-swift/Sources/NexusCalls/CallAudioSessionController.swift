import Foundation

enum CallMicrophoneAuthorization: Equatable, Sendable {
    case undetermined
    case denied
    case granted
}

protocol CallMicrophonePermissionProviding: Sendable {
    func authorization() async -> CallMicrophoneAuthorization
    func requestAccess() async -> Bool
}

actor CallMicrophonePermissionGate: CallAnswerPreflighting {
    private let provider: any CallMicrophonePermissionProviding

    init(provider: any CallMicrophonePermissionProviding) {
        self.provider = provider
    }

    func prepareForAnswer() async -> Bool {
        switch await provider.authorization() {
        case .granted:
            true
        case .denied:
            false
        case .undetermined:
            await provider.requestAccess()
        }
    }
}

#if os(iOS) && canImport(WebRTC)
import AVFAudio
@preconcurrency import WebRTC

/// Keeps WebRTC's VoIP audio unit dormant until CallKit owns and activates the
/// process audio session. Microphone authorization is resolved before answer
/// setup, peer creation, or REST mutation.
public final class CallAudioSessionController: CallAnswerPreflighting,
    @unchecked Sendable
{
    private let rtcSession: RTCAudioSession
    private let permissionGate: CallMicrophonePermissionGate

    public convenience init() {
        self.init(permissionProvider: SystemCallMicrophonePermissionProvider())
    }

    init(permissionProvider: any CallMicrophonePermissionProviding) {
        rtcSession = RTCAudioSession.sharedInstance()
        permissionGate = CallMicrophonePermissionGate(
            provider: permissionProvider
        )

        let configuration = RTCAudioSessionConfiguration.webRTC()
        configuration.category = AVAudioSession.Category.playAndRecord.rawValue
        configuration.mode = AVAudioSession.Mode.voiceChat.rawValue
        configuration.categoryOptions = [.allowBluetoothHFP]
        RTCAudioSessionConfiguration.setWebRTC(configuration)

        rtcSession.useManualAudio = true
        rtcSession.isAudioEnabled = false
    }

    public func prepareForAnswer() async -> Bool {
        await permissionGate.prepareForAnswer()
    }

    public func didActivate(_ audioSession: AVAudioSession) {
        rtcSession.audioSessionDidActivate(audioSession)
        rtcSession.isAudioEnabled = true
    }

    public func didDeactivate(_ audioSession: AVAudioSession) {
        rtcSession.isAudioEnabled = false
        rtcSession.audioSessionDidDeactivate(audioSession)
    }

    public func setSpeakerEnabled(_ enabled: Bool) async -> Bool {
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(
                enabled ? .speaker : .none
            )
            return true
        } catch {
            return false
        }
    }
}

private struct SystemCallMicrophonePermissionProvider:
    CallMicrophonePermissionProviding
{
    func authorization() async -> CallMicrophoneAuthorization {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        case .undetermined: .undetermined
        @unknown default: .denied
        }
    }

    func requestAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
#endif
