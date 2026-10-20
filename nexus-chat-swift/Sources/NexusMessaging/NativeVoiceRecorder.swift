import AVFoundation
import Foundation
import NexusDesignSystem
import Observation

struct RecordedVoiceDraft: Sendable {
    let fileURL: URL
    let durationSeconds: Int
    let waveformSamples: [Double]
}

@MainActor
protocol NativeVoiceRecording: AnyObject {
    var currentTime: TimeInterval { get }
    var delegate: (any AVAudioRecorderDelegate)? { get set }
    func prepareToRecord() -> Bool
    func record() -> Bool
    func pause()
    func stop()
    func updateMeters()
    func averagePower(forChannel channel: Int) -> Float
}

extension AVAudioRecorder: NativeVoiceRecording {}

@MainActor
@Observable
final class NativeVoiceRecorder: NSObject, AVAudioRecorderDelegate {
    private(set) var isPreparing = false
    /// Includes a paused, resumable recording, preserving capture ownership.
    private(set) var isRecording = false
    private(set) var isPaused = false
    private(set) var elapsedSeconds = 0
    private(set) var waveformSamples: [Double] = []
    private(set) var errorMessage: String?
    private(set) var completedDraft: RecordedVoiceDraft?

    @ObservationIgnored private var recorder: (any NativeVoiceRecording)?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var interruptionTask: Task<Void, Never>?
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var envelope = VoiceWaveformAccumulator()
    @ObservationIgnored private var startGeneration: UInt64 = 0
    @ObservationIgnored private var isStoppingIntentionally = false
    @ObservationIgnored private var ownsAudioSession = false
    @ObservationIgnored private var audioFocus: NexusAudioFocusCoordinator?
    @ObservationIgnored private let focusToken = NexusAudioFocusCoordinator.Token()
    @ObservationIgnored private let permissionRequest: (@MainActor () async -> Bool)?
    @ObservationIgnored private let makeRecorder: @MainActor (URL) throws -> any NativeVoiceRecording

    init(
        requestPermission: (@MainActor () async -> Bool)? = nil,
        makeRecorder: (@MainActor (URL) throws -> any NativeVoiceRecording)? = nil
    ) {
        self.permissionRequest = requestPermission
        self.makeRecorder = makeRecorder ?? Self.makeSystemRecorder
        super.init()
    }

    isolated deinit { cancel() }

    func start(audioFocus: NexusAudioFocusCoordinator? = nil) async {
        guard !isPreparing, !isRecording else { return }
        discardCompletedDraft()
        startGeneration &+= 1
        let generation = startGeneration
        isPreparing = true
        errorMessage = nil
        defer {
            if generation == startGeneration {
                isPreparing = false
                if !isRecording { releaseAudioOwnership() }
            }
        }
        claimFocus(audioFocus)
        let permissionGranted = await requestPermission()
        guard generation == startGeneration, !Task.isCancelled else { return }
        guard permissionGranted else {
            errorMessage = "Разрешите доступ к микрофону в настройках iPhone"
            return
        }
        do {
            try activateAudioSession()
            let target = try AttachmentDraftStager.makeVoiceDraftURL()
            fileURL = target
            let value = try makeRecorder(target)
            value.delegate = self
            guard value.prepareToRecord() else { throw VoiceRecorderError.couldNotStart }
            try AttachmentDraftStager.applyCompleteFileProtection(toOwnedFile: target)
            guard value.record() else { throw VoiceRecorderError.couldNotStart }
            recorder = value
            elapsedSeconds = 0
            envelope = VoiceWaveformAccumulator()
            waveformSamples = []
            isPaused = false
            isRecording = true
            startMetering()
            observeAudioInterruptions()
        } catch {
            errorMessage = "Не удалось начать запись голоса"
            cleanup(deleteFile: true)
        }
    }

    func pause() {
        guard isRecording, !isPaused, let recorder else { return }
        sampleMeters()
        recorder.pause()
        isPaused = true
        meterTask?.cancel()
        meterTask = nil
        releaseAudioOwnership()
    }

    @discardableResult
    func resume(audioFocus: NexusAudioFocusCoordinator? = nil) -> Bool {
        guard isRecording, isPaused, let recorder else { return false }
        claimFocus(audioFocus)
        do {
            try activateAudioSession()
            guard recorder.record() else { throw VoiceRecorderError.couldNotStart }
            isPaused = false
            errorMessage = nil
            startMetering()
            return true
        } catch {
            preserveInterruptedRecording()
            return false
        }
    }

    func finish() -> RecordedVoiceDraft? {
        guard isRecording, let recorder, let fileURL else { return nil }
        startGeneration &+= 1
        sampleMeters()
        let recordedDuration = envelope.duration
        let samples = envelope.normalizedSamples
        isStoppingIntentionally = true
        recorder.stop()
        let byteCount = AttachmentDraftStager.fileByteCount(fileURL)
        // Encoder time excludes pauses. Failed/header-only output isn't a draft.
        guard recordedDuration >= 0.25, byteCount > 0,
              byteCount <= MessagingAttachmentLimits.maximumUploadBytes else {
            errorMessage = "Запись слишком короткая или не сохранилась"
            cleanup(deleteFile: true)
            return nil
        }
        do {
            try AttachmentDraftStager.applyCompleteFileProtection(toOwnedFile: fileURL)
        } catch {
            errorMessage = "Запись не сохранилась"
            cleanup(deleteFile: true)
            return nil
        }
        cleanup(deleteFile: false)
        return RecordedVoiceDraft(
            fileURL: fileURL, durationSeconds: max(1, Int(ceil(recordedDuration))),
            waveformSamples: samples
        )
    }

    /// Calls, route loss and app interruption stop capture but keep a usable
    /// draft for explicit review. Never sends or automatically resumes audio.
    func preserveInterruptedRecording() {
        if isRecording {
            completedDraft = finish()
        } else {
            startGeneration &+= 1
            cleanup(deleteFile: true)
        }
        errorMessage = "Запись была прервана"
    }

    func consumeCompletedDraft() -> RecordedVoiceDraft? {
        defer { completedDraft = nil }
        return completedDraft
    }

    /// Explicit cancellation/navigation/account teardown delete unconsumed data.
    func cancel() {
        startGeneration &+= 1
        isStoppingIntentionally = true
        recorder?.stop()
        cleanup(deleteFile: true)
        discardCompletedDraft()
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        let recorderID = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, self.recorder.map(ObjectIdentifier.init) == recorderID else { return }
            // An encoder error doesn't establish that the file is playable.
            self.cancel()
            self.errorMessage = "Запись была прервана"
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let recorderID = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, self.recorder.map(ObjectIdentifier.init) == recorderID,
                  self.isRecording, !self.isStoppingIntentionally else { return }
            if flag {
                self.preserveInterruptedRecording()
            } else {
                self.cancel()
                self.errorMessage = "Запись была прервана"
            }
        }
    }

    private func startMetering() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled, let self, self.isRecording, !self.isPaused else { return }
                self.sampleMeters()
                if let fileURL = self.fileURL,
                   AttachmentDraftStager.fileByteCount(fileURL) >= MessagingAttachmentLimits.maximumUploadBytes {
                    self.preserveInterruptedRecording()
                    return
                }
            }
        }
    }

    private func sampleMeters() {
        guard let recorder else { return }
        recorder.updateMeters()
        envelope.append(
            amplitude: pow(10, Double(recorder.averagePower(forChannel: 0)) / 28),
            at: recorder.currentTime
        )
        waveformSamples = envelope.samples
        elapsedSeconds = max(0, Int(envelope.duration))
    }

    private func requestPermission() async -> Bool {
        if let permissionRequest { return await permissionRequest() }
        #if os(iOS)
        return await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    private func claimFocus(_ coordinator: NexusAudioFocusCoordinator?) {
        audioFocus = coordinator
        // Claim before permission suspension. Stop before the next owner starts.
        coordinator?.activate(focusToken) { [weak self] in self?.preserveInterruptedRecording() }
    }

    private func activateAudioSession() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        ownsAudioSession = true
        #endif
    }

    private static func makeSystemRecorder(_ target: URL) throws -> any NativeVoiceRecording {
        let recorder = try AVAudioRecorder(url: target, settings: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            AVEncoderBitRateKey: 96_000,
        ])
        recorder.isMeteringEnabled = true
        return recorder
    }

    private func observeAudioInterruptions() {
        #if os(iOS)
        interruptionTask?.cancel()
        interruptionTask = Task { [weak self] in
            for await notification in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                guard !Task.isCancelled, let self else { return }
                guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began,
                      self.isRecording, !self.isPaused else { continue }
                self.preserveInterruptedRecording()
                return
            }
        }
        routeTask?.cancel()
        routeTask = Task { [weak self] in
            for await notification in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                guard !Task.isCancelled, let self else { return }
                guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable,
                      self.isRecording, !self.isPaused else { continue }
                self.preserveInterruptedRecording()
                return
            }
        }
        #endif
    }

    private func cleanup(deleteFile: Bool) {
        meterTask?.cancel(); meterTask = nil
        interruptionTask?.cancel(); interruptionTask = nil
        routeTask?.cancel(); routeTask = nil
        recorder = nil
        isPreparing = false
        isRecording = false
        isPaused = false
        elapsedSeconds = 0
        isStoppingIntentionally = false
        if deleteFile, let fileURL { AttachmentDraftStager.discardOwnedFile(at: fileURL) }
        fileURL = nil
        releaseAudioOwnership()
    }

    private func discardCompletedDraft() {
        if let completedDraft { AttachmentDraftStager.discardOwnedFile(at: completedDraft.fileURL) }
        completedDraft = nil
    }

    private func releaseAudioOwnership() {
        #if os(iOS)
        if ownsAudioSession {
            ownsAudioSession = false
            let session = AVAudioSession.sharedInstance()
            if session.category == .playAndRecord, session.mode == .spokenAudio,
               session.categoryOptions == [.defaultToSpeaker, .allowBluetoothHFP] {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        #endif
        audioFocus?.deactivate(focusToken)
        audioFocus = nil
    }
}

private enum VoiceRecorderError: Error { case couldNotStart }
