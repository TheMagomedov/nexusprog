import AVFoundation
import Foundation
import Observation

struct RecordedVoiceDraft: Sendable {
    let fileURL: URL
    let durationSeconds: Int
    let waveformSamples: [Double]
}

@MainActor
@Observable
final class NativeVoiceRecorder: NSObject, @preconcurrency AVAudioRecorderDelegate {
    private(set) var isRecording = false
    private(set) var elapsedSeconds = 0
    private(set) var waveformSamples: [Double] = []
    private(set) var errorMessage: String?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var fileURL: URL?

    func start() async {
        guard !isRecording else { return }
        errorMessage = nil
        guard await requestPermission() else {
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
            #endif

            let target = try AttachmentDraftStager.makeVoiceDraftURL()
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
            fileURL = target
            startedAt = .now
            elapsedSeconds = 0
            waveformSamples = []
            isRecording = true
            startMetering()
        } catch {
            errorMessage = "Не удалось начать запись голоса"
            cleanup(deleteFile: true)
        }
    }

    func finish() -> RecordedVoiceDraft? {
        guard isRecording, let recorder, let fileURL else { return nil }
        let duration = max(
            1,
            Int(ceil(max(
                recorder.currentTime,
                startedAt.map { Date.now.timeIntervalSince($0) } ?? 0
            )))
        )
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
        recorder?.stop()
        cleanup(deleteFile: true)
    }

    func audioRecorderEncodeErrorDidOccur(
        _ recorder: AVAudioRecorder,
        error: (any Error)?
    ) {
        _ = recorder
        _ = error
        errorMessage = "Запись была прервана"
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

    private func cleanup(deleteFile: Bool) {
        meterTask?.cancel()
        meterTask = nil
        recorder = nil
        isRecording = false
        startedAt = nil
        elapsedSeconds = 0
        if deleteFile, let fileURL {
            AttachmentDraftStager.discardOwnedFile(at: fileURL)
        }
        fileURL = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        #endif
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
