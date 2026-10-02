import AVFoundation
import Foundation
import NexusDesignSystem
import Observation

struct FeedCommentRecording: Equatable, Sendable, Identifiable {
    let id = UUID()
    let fileURL: URL
    let waveform: [Double]
}

/// Only owns temporary recordings. The repository imports the validated result
/// into the account's catalogue before the composer replaces its durable draft.
@MainActor @Observable
final class FeedCommentRecorder: NSObject, AVAudioRecorderDelegate {
    private(set) var isPreparing = false
    private(set) var isRecording = false
    private(set) var elapsed: Double = 0
    private(set) var level: Double = 0
    private(set) var completed: FeedCommentRecording?
    private(set) var failure: Failure?
    enum Failure: Equatable, Sendable { case permission, start, interrupted, tooShort }
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var ownedDirectory: URL?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var interruption: Task<Void, Never>?
    @ObservationIgnored private var routeChange: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var waveform: [Double] = []
    @ObservationIgnored private var ownsSession = false
    @ObservationIgnored private var audioFocus: NexusAudioFocusCoordinator?
    @ObservationIgnored private let focusToken = NexusAudioFocusCoordinator.Token()
    @ObservationIgnored private let requestPermission: (@MainActor () async -> Bool)?

    init(requestPermission: (@MainActor () async -> Bool)? = nil) {
        self.requestPermission = requestPermission
        super.init()
    }

    func start(audioFocus: NexusAudioFocusCoordinator? = nil) async {
        guard !isPreparing, !isRecording else { return }
        cancel(); failure = nil
        let token = UUID(); generation = token; isPreparing = true
        defer {
            if generation == token {
                isPreparing = false
                if !isRecording { stopSession() }
            }
        }
        FeedCommentPlayer.stopCurrent()
        self.audioFocus = audioFocus
        // Permission can remain suspended while a call, lock or another player
        // takes focus. Register now so that takeover invalidates this request.
        audioFocus?.activate(focusToken) { [weak self] in
            self?.cancel(); self?.failure = .interrupted
        }
        let allowed: Bool
        if let requestPermission {
            allowed = await requestPermission()
        } else {
        #if os(iOS)
            allowed = await AVAudioApplication.requestRecordPermission()
        #else
            allowed = await AVCaptureDevice.requestAccess(for: .audio)
        #endif
        }
        guard generation == token, !Task.isCancelled else { return }
        guard allowed else { failure = .permission; return }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true); ownsSession = true
            #endif
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-feed-voice-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            ownedDirectory = directory
            let url = directory.appendingPathComponent("recording.m4a")
            let value = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ])
            value.delegate = self; value.isMeteringEnabled = true
            guard value.prepareToRecord() else { throw FeedError.storage }
            #if os(iOS)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            #endif
            guard value.record(forDuration: FeedCommentLimits.maximumVoiceSeconds) else { throw FeedError.storage }
            recorder = value; elapsed = 0; waveform = []; isRecording = true
            meter = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard let self, let recorder = self.recorder, self.isRecording else { return }
                    recorder.updateMeters(); self.elapsed = recorder.currentTime
                    self.level = min(1, max(0.04, pow(10, Double(recorder.averagePower(forChannel: 0)) / 30)))
                    // Keep a bounded representation of the entire recording.
                    if self.waveform.count >= FeedCommentLimits.maximumWaveformSamples {
                        self.waveform = stride(from: 0, to: self.waveform.count, by: 2).map { self.waveform[$0] }
                    }
                    self.waveform.append(self.level)
                }
            }
            #if os(iOS)
            interruption = Task { [weak self] in
                for await notification in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                    guard !Task.isCancelled else { return }
                    guard (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue == AVAudioSession.InterruptionType.began.rawValue else { continue }
                    self?.cancel(); self?.failure = .interrupted; return
                }
            }
            routeChange = Task { [weak self] in
                for await notification in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                    guard !Task.isCancelled else { return }
                    guard (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { continue }
                    self?.cancel(); self?.failure = .interrupted; return
                }
            }
            #endif
        } catch { cancel(); failure = .start }
    }

    func finish() {
        guard isRecording, let value = recorder else { return }
        let duration = max(elapsed, value.currentTime)
        let url = value.url
        isRecording = false; recorder = nil; value.stop()
        stopSession()
        guard duration >= 0.3 else { cancel(); failure = .tooShort; return }
        completed = FeedCommentRecording(fileURL: url, waveform: waveform)
    }

    func cancel() {
        generation = UUID(); isPreparing = false; isRecording = false
        let value = recorder; recorder = nil; value?.stop(); stopSession()
        completed = nil; elapsed = 0; level = 0
        if let directory = ownedDirectory { try? FileManager.default.removeItem(at: directory) }
        ownedDirectory = nil
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let id = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, self.recorder.map(ObjectIdentifier.init) == id else { return }
            if flag { self.finish() } else { self.cancel(); self.failure = .interrupted }
        }
    }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        let id = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, self.recorder.map(ObjectIdentifier.init) == id else { return }
            self.cancel(); self.failure = .interrupted
        }
    }
    private func stopSession() {
        meter?.cancel(); meter = nil; interruption?.cancel(); interruption = nil
        routeChange?.cancel(); routeChange = nil
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        // A call can take the shared AV session before this recorder receives
        // its interruption callback. Never deactivate that newer call session.
        if ownsSession, session.category == .playAndRecord, session.mode == .spokenAudio,
           session.categoryOptions == [.defaultToSpeaker, .allowBluetoothHFP] {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        ownsSession = false
        audioFocus?.deactivate(focusToken); audioFocus = nil
    }
}

@MainActor @Observable
final class FeedCommentPlayer {
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var failed = false
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var preparedURL: URL?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var interruption: Task<Void, Never>?
    @ObservationIgnored private var routeChange: Task<Void, Never>?
    @ObservationIgnored private var ownsSession = false
    @ObservationIgnored private var audioFocus: NexusAudioFocusCoordinator?
    @ObservationIgnored private let focusToken = NexusAudioFocusCoordinator.Token()
    private static weak var current: FeedCommentPlayer?

    static func stopCurrent() { current?.stop() }
    func prepare(url: URL) {
        guard preparedURL != url || player == nil else { return }
        stop()
        do { player = try AVAudioPlayer(contentsOf: url); preparedURL = url; failed = false }
        catch { failed = true }
    }
    func toggle(url: URL, audioFocus: NexusAudioFocusCoordinator? = nil) {
        if isPlaying && preparedURL == url { player?.pause(); isPlaying = false; releaseSession(); return }
        if preparedURL != url || player == nil { prepare(url: url) }
        guard player != nil else { return }
        do {
            if Self.current !== self { Self.current?.stop(); Self.current = self }
            self.audioFocus = audioFocus
            audioFocus?.activate(focusToken) { [weak self] in self?.stop() }
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true); ownsSession = true
            #endif
            if player == nil { player = try AVAudioPlayer(contentsOf: url) }
            guard let player else { return }
            if player.currentTime >= player.duration { player.currentTime = 0 }
            guard player.play() else { throw FeedError.storage }
            failed = false; isPlaying = true
            ticker?.cancel()
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard let self, let player = self.player else { return }
                    self.position = player.currentTime
                    if !player.isPlaying { self.isPlaying = false; self.releaseSession(); return }
                }
            }
            #if os(iOS)
            interruption?.cancel()
            interruption = Task { [weak self] in
                for await notification in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                    guard !Task.isCancelled else { return }
                    if (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue == AVAudioSession.InterruptionType.began.rawValue {
                        self?.stop(); return
                    }
                }
            }
            routeChange?.cancel()
            routeChange = Task { [weak self] in
                for await notification in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                    guard !Task.isCancelled else { return }
                    if (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                        self?.stop(); return
                    }
                }
            }
            #endif
        } catch { stop(); failed = true }
    }
    func seek(_ position: Double) {
        guard let player else { return }
        player.currentTime = min(max(0, position), player.duration); self.position = player.currentTime
    }
    func stop() {
        ticker?.cancel(); ticker = nil; interruption?.cancel(); interruption = nil
        routeChange?.cancel(); routeChange = nil
        player?.stop(); player = nil; preparedURL = nil; isPlaying = false; position = 0
        releaseSession()
    }
    private func releaseSession() {
        ticker?.cancel(); ticker = nil; interruption?.cancel(); interruption = nil
        routeChange?.cancel(); routeChange = nil
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if ownsSession, session.category == .playback, session.mode == .spokenAudio {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        ownsSession = false
        audioFocus?.deactivate(focusToken); audioFocus = nil
    }
}
