import AVFoundation
import Foundation

/// AVFoundation resources belong to the account session, never a bubble's
/// State. Every callback is stamped to reject events from a replaced item.
@MainActor
final class AVFoundationAudioPlaybackDriver: AudioPlaybackDriver {
    var onUpdate: (@MainActor (AudioPlaybackUpdate) -> Void)?
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var generation: UInt64 = 0
    private var isVoice = true
    private let audioSession: any AudioPlaybackAudioSessionManaging

    init(audioSession: any AudioPlaybackAudioSessionManaging = SystemAudioPlaybackAudioSession()) {
        self.audioSession = audioSession
    }

    isolated deinit { clear() }

    func load(_ url: URL, isVoice: Bool) {
        clear()
        self.isVoice = isVoice
        let expectedGeneration = generation
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.generation == expectedGeneration else { return }
                self.onUpdate?(.time(
                    position: time.seconds,
                    duration: self.player.currentItem?.duration.seconds ?? 0
                ))
            }
        }
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == expectedGeneration else { return }
                self.onUpdate?(.failed)
            }
        }
        playbackObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let isWaiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            Task { @MainActor [weak self] in
                guard let self, self.generation == expectedGeneration else { return }
                self.onUpdate?(.buffering(isWaiting))
            }
        }
        observe(.AVPlayerItemDidPlayToEndTime, object: item,
                generation: expectedGeneration, event: .ended)
        observe(.AVPlayerItemFailedToPlayToEndTime, object: item,
                generation: expectedGeneration, event: .failed)
#if os(iOS)
        notifications.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == expectedGeneration else { return }
                self.onUpdate?(.interrupted)
            }
        })
        notifications.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
            else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == expectedGeneration else { return }
                self.onUpdate?(.interrupted)
            }
        })
#endif
    }

    func play(rate: Float) {
        do {
            try audioSession.activate(isVoice: isVoice)
            player.playImmediately(atRate: rate)
        } catch {
            player.pause()
            audioSession.deactivate()
            onUpdate?(.failed)
        }
    }

    func pause() {
        player.pause()
        audioSession.deactivate()
    }

    func seek(to seconds: Double) async -> Bool {
        await player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero
        )
    }

    func clear() {
        generation &+= 1
        pause()
        player.currentItem?.cancelPendingSeeks()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        itemObservation = nil
        playbackObservation = nil
        for notification in notifications { NotificationCenter.default.removeObserver(notification) }
        notifications.removeAll()
        player.replaceCurrentItem(with: nil)
    }

    private func observe(
        _ name: Notification.Name, object: AVPlayerItem,
        generation expectedGeneration: UInt64, event: AudioPlaybackUpdate
    ) {
        notifications.append(NotificationCenter.default.addObserver(
            forName: name, object: object, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == expectedGeneration else { return }
                self.onUpdate?(event)
            }
        })
    }
}

@MainActor
protocol AudioPlaybackAudioSessionManaging: AnyObject {
    func activate(isVoice: Bool) throws
    func deactivate()
}

/// A recorder/call may have changed the shared session category. Claim it only
/// for an explicit play, and release our own activation before handing it off.
@MainActor
final class SystemAudioPlaybackAudioSession: AudioPlaybackAudioSessionManaging {
    private var ownsActivation = false
#if os(iOS)
    private var isVoice = false
    private var configuredCategory: AVAudioSession.Category?
    private var configuredMode: AVAudioSession.Mode?
    private var configuredOptions: AVAudioSession.CategoryOptions = []
    private var activationGeneration: UInt64 = 0
    private var routeObserver: NSObjectProtocol?
    private lazy var proximity = VoicePlaybackProximityController(
        monitor: DeviceVoicePlaybackProximityMonitor()
    ) { [weak self] near in self?.applyProximity(near: near) ?? false }
#endif

    isolated deinit { deactivate() }

    func activate(isVoice: Bool) throws {
#if os(iOS)
        guard !ownsActivation else { return }
        let session = AVAudioSession.sharedInstance()
        try configure(session, category: .playback, mode: isVoice ? .spokenAudio : .default)
        try session.setActive(true)
        ownsActivation = true
        self.isVoice = isVoice
        activationGeneration &+= 1
        let expectedGeneration = activationGeneration
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activationGeneration == expectedGeneration else { return }
                self.updateProximity()
            }
        }
        updateProximity()
#endif
    }

    func deactivate() {
#if os(iOS)
        guard ownsActivation else { return }
        ownsActivation = false
        activationGeneration &+= 1
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        proximity.stop()
        let session = AVAudioSession.sharedInstance()
        // An interruption can already have handed ownership to a call or
        // recorder. Do not deactivate their playAndRecord session afterwards.
        guard ownsConfiguration(session) else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        configuredCategory = nil
        configuredMode = nil
#endif
    }

#if os(iOS)
    private func configure(
        _ session: AVAudioSession, category: AVAudioSession.Category,
        mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions = []
    ) throws {
        try session.setCategory(category, mode: mode, options: options)
        configuredCategory = category
        configuredMode = mode
        configuredOptions = options
    }

    private func ownsConfiguration(_ session: AVAudioSession) -> Bool {
        session.category == configuredCategory && session.mode == configuredMode
            && session.categoryOptions == configuredOptions
    }

    private func output(_ session: AVAudioSession) -> VoicePlaybackProximityController.Output {
        let ports = session.currentRoute.outputs.map(\.portType)
        guard !ports.isEmpty else { return .unavailable }
        if ports.allSatisfy({ $0 == .builtInSpeaker }) { return .speaker }
        if ports.allSatisfy({ $0 == .builtInReceiver }) { return .receiver }
        return .external
    }

    private func updateProximity() {
        let session = AVAudioSession.sharedInstance()
        proximity.update(isVoice: isVoice,
                         isPlaying: ownsActivation && ownsConfiguration(session),
                         output: output(session))
    }

    private func applyProximity(near: Bool) -> Bool {
        let session = AVAudioSession.sharedInstance()
        guard ownsActivation, isVoice, ownsConfiguration(session),
              output(session) == .speaker || output(session) == .receiver else { return false }
        do {
            if near {
                // Receiver routing does not start an input or request access
                // to the microphone. Permit headsets if one connects while
                // the phone is near; never override an external route.
                try configure(session, category: .playAndRecord, mode: .default,
                              options: [.allowBluetoothHFP, .allowBluetoothA2DP])
            } else {
                try configure(session, category: .playback, mode: .spokenAudio)
            }
            return true
        } catch {
            return false
        }
    }
#endif
}
