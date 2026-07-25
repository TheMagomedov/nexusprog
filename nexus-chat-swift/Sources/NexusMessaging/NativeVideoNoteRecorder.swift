@preconcurrency import AVFoundation
import Foundation
import Observation

struct RecordedVideoNoteDraft: Sendable {
    let fileURL: URL
    let durationSeconds: Int
}

@MainActor
@Observable
final class NativeVideoNoteRecorder: NSObject, AVCaptureFileOutputRecordingDelegate
{
    private(set) var isPreparing = false
    private(set) var isRecording = false
    private(set) var elapsedSeconds = 0
    private(set) var errorMessage: String?
    private(set) var captureSession: AVCaptureSession?
    private(set) var completedDraft: RecordedVideoNoteDraft?

    @ObservationIgnored private var movieOutput: AVCaptureMovieFileOutput?
    @ObservationIgnored private var rotationCoordinator:
        AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var discardAfterRecording = false
    @ObservationIgnored private var finishContinuation:
        CheckedContinuation<RecordedVideoNoteDraft?, Never>?

    let maximumDurationSeconds = 60

    func start() async {
        guard !isPreparing, !isRecording else { return }
        isPreparing = true
        errorMessage = nil
        completedDraft = nil
        discardAfterRecording = false
        defer { isPreparing = false }

        guard await requestAccess(for: .video) else {
            errorMessage = "Разрешите доступ к камере в настройках iPhone"
            return
        }
        guard await requestAccess(for: .audio) else {
            errorMessage = "Разрешите доступ к микрофону в настройках iPhone"
            return
        }

        do {
            let configured = try makeSession()
            captureSession = configured.session
            movieOutput = configured.output
            let session = configured.session
            await Task.detached(priority: .userInitiated) {
                session.startRunning()
            }.value
            try Task.checkCancellation()

            let target = try Self.makeTargetURL()
            fileURL = target
            configureCaptureConnection(
                output: configured.output,
                camera: configured.camera
            )
            configured.output.maxRecordedDuration = CMTime(
                seconds: Double(maximumDurationSeconds),
                preferredTimescale: 600
            )
            configured.output.maxRecordedFileSize =
                MessagingAttachmentLimits.maximumUploadBytes
            configured.output.startRecording(to: target, recordingDelegate: self)
            startedAt = .now
            elapsedSeconds = 0
            isRecording = true
            startElapsedTimer()
        } catch is CancellationError {
            cleanup(deleteFile: true)
        } catch {
            errorMessage = "Не удалось начать запись видеокружка"
            cleanup(deleteFile: true)
        }
    }

    func finish() async -> RecordedVideoNoteDraft? {
        guard isRecording, let movieOutput else { return nil }
        return await withCheckedContinuation { continuation in
            finishContinuation = continuation
            movieOutput.stopRecording()
        }
    }

    func cancel() {
        discardAfterRecording = true
        if isRecording, let movieOutput {
            movieOutput.stopRecording()
        } else {
            finishContinuation?.resume(returning: nil)
            finishContinuation = nil
            cleanup(deleteFile: true)
        }
    }

    func consumeCompletedDraft() -> RecordedVideoNoteDraft? {
        defer { completedDraft = nil }
        return completedDraft
    }

    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: (any Error)?
    ) {
        _ = output
        _ = connections
        let successful = Self.recordingFinishedSuccessfully(error)
        Task { @MainActor [weak self] in
            self?.recordingDidFinish(
                url: outputFileURL,
                successful: successful
            )
        }
    }

    private func recordingDidFinish(url: URL, successful: Bool) {
        let duration = max(
            1,
            min(
                maximumDurationSeconds,
                Int(ceil(startedAt.map { Date.now.timeIntervalSince($0) } ?? 0))
            )
        )
        let shouldKeep = successful
            && !discardAfterRecording
            && FileManager.default.fileExists(atPath: url.path)
            && AttachmentDraftStager.fileByteCount(url) > 0
        if shouldKeep {
            try? AttachmentDraftStager.applyCompleteFileProtection(
                toOwnedFile: url
            )
        }
        let draft = shouldKeep
            ? RecordedVideoNoteDraft(
                fileURL: url,
                durationSeconds: duration
            )
            : nil
        if !successful && !discardAfterRecording {
            errorMessage = "Запись видеокружка была прервана"
        }
        cleanup(deleteFile: !shouldKeep)
        if let finishContinuation {
            finishContinuation.resume(returning: draft)
            self.finishContinuation = nil
        } else {
            completedDraft = draft
        }
    }

    private func makeSession() throws -> (
        session: AVCaptureSession,
        output: AVCaptureMovieFileOutput,
        camera: AVCaptureDevice
    ) {
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .high
        defer { session.commitConfiguration() }

        guard let camera = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .front
        ) ?? AVCaptureDevice.default(for: .video) else {
            throw VideoNoteRecorderError.cameraUnavailable
        }
        let cameraInput = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(cameraInput) else {
            throw VideoNoteRecorderError.cameraUnavailable
        }
        session.addInput(cameraInput)

        guard let microphone = AVCaptureDevice.default(for: .audio) else {
            throw VideoNoteRecorderError.microphoneUnavailable
        }
        let microphoneInput = try AVCaptureDeviceInput(device: microphone)
        guard session.canAddInput(microphoneInput) else {
            throw VideoNoteRecorderError.microphoneUnavailable
        }
        session.addInput(microphoneInput)

        let output = AVCaptureMovieFileOutput()
        guard session.canAddOutput(output) else {
            throw VideoNoteRecorderError.outputUnavailable
        }
        session.addOutput(output)
        return (session, output, camera)
    }

    private func configureCaptureConnection(
        output: AVCaptureMovieFileOutput,
        camera: AVCaptureDevice
    ) {
        guard let connection = output.connection(with: .video) else { return }

        let coordinator = AVCaptureDevice.RotationCoordinator(
            device: camera,
            previewLayer: nil
        )
        rotationCoordinator = coordinator
        if let angle = VideoNoteCaptureConnectionPolicy.supportedRotationAngle(
            coordinator.videoRotationAngleForHorizonLevelCapture,
            supports: { connection.isVideoRotationAngleSupported($0) }
        ) {
            connection.videoRotationAngle = angle
        }

        // `automaticallyAdjustsVideoMirroring` is unavailable on macOS. On
        // iPhone, set it only after confirming the connection supports manual
        // mirroring; otherwise AVFoundation raises an exception.
        #if os(iOS)
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored =
                VideoNoteCaptureConnectionPolicy.shouldMirror(
                    isFrontCamera: camera.position == .front
                )
        }
        #endif
    }

    private func startElapsedTimer() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.isRecording else { return }
                self.elapsedSeconds = min(
                    self.maximumDurationSeconds,
                    max(0, Int(Date.now.timeIntervalSince(self.startedAt ?? .now)))
                )
            }
        }
    }

    private func requestAccess(for mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: mediaType)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    private func cleanup(deleteFile: Bool) {
        meterTask?.cancel()
        meterTask = nil
        let session = captureSession
        captureSession = nil
        movieOutput = nil
        rotationCoordinator = nil
        isRecording = false
        startedAt = nil
        elapsedSeconds = 0
        discardAfterRecording = false
        if deleteFile, let fileURL {
            AttachmentDraftStager.discardOwnedFile(at: fileURL)
        }
        fileURL = nil
        if let session {
            Task.detached(priority: .utility) { session.stopRunning() }
        }
    }

    nonisolated private static func recordingFinishedSuccessfully(
        _ error: (any Error)?
    ) -> Bool {
        guard let error else { return true }
        let value = error as NSError
        return (value.userInfo[AVErrorRecordingSuccessfullyFinishedKey]
            as? NSNumber)?.boolValue == true
    }

    nonisolated private static func makeTargetURL() throws -> URL {
        try AttachmentDraftStager.makeVideoNoteDraftURL()
    }
}

enum VideoNoteCaptureConnectionPolicy {
    static func supportedRotationAngle(
        _ proposedAngle: CGFloat,
        supports: (CGFloat) -> Bool
    ) -> CGFloat? {
        guard proposedAngle.isFinite else { return nil }
        var normalized = proposedAngle.truncatingRemainder(dividingBy: 360)
        if normalized < 0 { normalized += 360 }
        // Avoid negative zero and tiny floating-point drift before asking
        // AVCaptureConnection about its discrete supported angles.
        if abs(normalized) < 0.000_1 { normalized = 0 }
        guard supports(normalized) else { return nil }
        return normalized
    }

    static func shouldMirror(isFrontCamera: Bool) -> Bool {
        isFrontCamera
    }
}

private enum VideoNoteRecorderError: Error {
    case cameraUnavailable
    case microphoneUnavailable
    case outputUnavailable
}
