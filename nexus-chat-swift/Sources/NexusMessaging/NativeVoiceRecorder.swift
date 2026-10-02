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
@Observable
final class NativeVoiceRecorder: NSObject, AVAudioRecorderDelegate {
    private(set) var isPreparing = false
    private(set) var isRecording = false
    private(set) var elapsedSeconds = 0
    private(set) var waveformSamples: [Double] = []
    private(set) var errorMessage: String?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var interruptionTask: Task<Void, Never>?
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var startGeneration: UInt64 = 0
    @ObservationIgnored private var isStoppingIntentionally = false
    @ObservationIgnored private var ownsAudioSession = false
    @ObservationIgnored private var audioFocus: NexusAudioFocusCoordinator?
    @ObservationIgnored private let focusToken = NexusAudioFocusCoordinator.Token()
    @ObservationIgnored private let permissionRequest: (@MainActor () async -> Bool)?

    init(requestPermission: (@MainActor () async -> Bool)? = nil) {
        self.permissionRequest = requestPermission
        super.init()
    }

    func start(audioFocus: NexusAudioFocusCoordinator? = nil) async {
        guard !isPreparing, !isRecording else { return }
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

        self.audioFocus = audioFocus
        // A call/lock may take focus while permission is suspended. Register
        // before that suspension so cancellation invalidates this generation.
        audioFocus?.activate(focusToken) { [weak self] in
            self?.cancel()
            self?.errorMessage = "Запись была прервана"
        }
        let permissionGranted = await requestPermission()
        guard generation == startGeneration, !Task.isCancelled else { return }
        guard permissionGranted else {
            errorMessage = "Разрешите доступ к микрофону в настройках iPhone"
            return
        }

        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .spokenAudio,
                options: [.defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true)
            ownsAudioSession = true
            #endif

            let target = try AttachmentDraftStager.makeVoiceDraftURL()
            fileURL = target
            let value = try AVAudioRecorder(
                url: target,
                settings: [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                    AVEncoderBitRateKey: 96_000,
                ]
            )
            value.delegate = self
            value.isMeteringEnabled = true
            guard value.prepareToRecord() else {
                throw VoiceRecorderError.couldNotStart
            }
            try AttachmentDraftStager.applyCompleteFileProtection(
                toOwnedFile: target
            )
            guard value.record() else { throw VoiceRecorderError.couldNotStart }
            recorder = value
            startedAt = .now
            elapsedSeconds = 0
            waveformSamples = []
            isRecording = true
            startMetering()
            observeAudioInterruptions()
        } catch {
            errorMessage = "Не удалось начать запись голоса"
            cleanup(deleteFile: true)
        }
    }

    func finish() -> RecordedVoiceDraft? {
        guard isRecording, let recorder, let fileURL else { return nil }
        startGeneration &+= 1
        let duration = max(
            1,
            Int(ceil(max(
                recorder.currentTime,
                startedAt.map { Date.now.timeIntervalSince($0) } ?? 0
            )))
        )
        isStoppingIntentionally = true
        recorder.stop()
        try? AttachmentDraftStager.applyCompleteFileProtection(
            toOwnedFile: fileURL
        )
        let samples = normalizedWaveform(waveformSamples)
        cleanup(deleteFile: false)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            errorMessage = "Запись не сохранилась"
            return nil
        }
        return RecordedVoiceDraft(
            fileURL: fileURL,
            durationSeconds: duration,
            waveformSamples: samples
        )
    }

    func cancel() {
        startGeneration &+= 1
        isStoppingIntentionally = true
        recorder?.stop()
        cleanup(deleteFile: true)
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(
        _ recorder: AVAudioRecorder,
        error: (any Error)?
    ) {
        _ = error
        let recorderID = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            self?.handleEncodeError(recorderID: recorderID)
        }
    }

    nonisolated func audioRecorderDidFinishRecording(
        _ recorder: AVAudioRecorder,
        successfully flag: Bool
    ) {
        let recorderID = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            self?.handleUnexpectedFinish(
                recorderID: recorderID,
                successfully: flag
            )
        }
    }

    private func handleEncodeError(recorderID: ObjectIdentifier) {
        guard self.recorder.map(ObjectIdentifier.init) == recorderID else {
            return
        }
        startGeneration &+= 1
        errorMessage = "Запись была прервана"
        cleanup(deleteFile: true)
    }

    private func handleUnexpectedFinish(
        recorderID: ObjectIdentifier,
        successfully: Bool
    ) {
        guard recorder.map(ObjectIdentifier.init) == recorderID,
              isRecording,
              !isStoppingIntentionally
        else { return }
        startGeneration &+= 1
        errorMessage = successfully
            ? "Запись неожиданно завершилась"
            : "Запись была прервана"
        cleanup(deleteFile: true)
    }

    private func startMetering() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                guard let self, self.isRecording, let recorder = self.recorder
                else { return }
                recorder.updateMeters()
                let decibels = recorder.averagePower(forChannel: 0)
                let normalized = min(1, max(0.03, pow(10, Double(decibels) / 28)))
                if self.waveformSamples.count
                    >= MessagingAttachmentLimits.maximumWaveformSamples
                {
                    self.waveformSamples.removeFirst()
                }
                self.waveformSamples.append(normalized)
                self.elapsedSeconds = max(
                    0,
                    Int(Date.now.timeIntervalSince(self.startedAt ?? .now))
                )
            }
        }
    }

    private func requestPermission() async -> Bool {
        if let permissionRequest { return await permissionRequest() }
        #if os(iOS)
        return await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        #else
        return await AVCaptureDevice.requestAccess(for: .audio)
        #endif
    }

    private func observeAudioInterruptions() {
        #if os(iOS)
        interruptionTask?.cancel()
        interruptionTask = Task { [weak self] in
            for await notification in NotificationCenter.default.notifications(
                named: AVAudioSession.interruptionNotification
            ) {
                guard !Task.isCancelled,
                      let typeValue = (notification.userInfo?[
                          AVAudioSessionInterruptionTypeKey
                      ] as? NSNumber)?.uintValue,
                      AVAudioSession.InterruptionType(rawValue: typeValue)
                          == .began,
                      let self,
                      self.isRecording
                else { continue }
                self.startGeneration &+= 1
                self.errorMessage = "Запись была прервана"
                self.isStoppingIntentionally = true
                self.recorder?.stop()
                self.cleanup(deleteFile: true)
                return
            }
        }
        #endif
    }

    private func cleanup(deleteFile: Bool) {
        meterTask?.cancel()
        meterTask = nil
        interruptionTask?.cancel()
        interruptionTask = nil
        recorder = nil
        isPreparing = false
        isRecording = false
        startedAt = nil
        elapsedSeconds = 0
        isStoppingIntentionally = false
        if deleteFile, let fileURL {
            AttachmentDraftStager.discardOwnedFile(at: fileURL)
        }
        fileURL = nil
        releaseAudioOwnership()
    }

    private func releaseAudioOwnership() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        // The system call may already own playAndRecord with another mode.
        // Cleanup must not deactivate that newer session after interruption.
        if ownsAudioSession, session.category == .playAndRecord,
           session.mode == .spokenAudio,
           session.categoryOptions == [.defaultToSpeaker, .allowBluetoothHFP] {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        ownsAudioSession = false
        audioFocus?.deactivate(focusToken)
        audioFocus = nil
    }

    private func normalizedWaveform(_ values: [Double]) -> [Double] {
        guard !values.isEmpty else { return [0.08] }
        let peak = max(values.max() ?? 1, 0.01)
        return values.map { min(1, max(0, $0 / peak)) }
    }
}

private enum VoiceRecorderError: Error {
    case couldNotStart
}
