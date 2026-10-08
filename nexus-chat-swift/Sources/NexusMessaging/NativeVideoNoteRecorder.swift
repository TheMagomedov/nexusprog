@preconcurrency import AVFoundation
import Dispatch
import Foundation
import NexusDesignSystem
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
    private(set) var recordingStartedAt: Date?
    private(set) var errorMessage: String?
    private(set) var captureSession: AVCaptureSession?
    private(set) var completedDraft: RecordedVideoNoteDraft?
    private(set) var preferredCameraPosition = VideoNoteCameraPosition.front
    private(set) var activeCameraPosition: VideoNoteCameraPosition?
    private(set) var zoomFactor: CGFloat = 1
    private(set) var supportedZoomRange: ClosedRange<CGFloat> = 1...1

    var availableCameraPositions: [VideoNoteCameraPosition] {
        VideoNoteCameraPosition.allCases.filter { Self.camera(at: $0) != nil }
    }
    var canSelectCamera: Bool { !isPreparing && !isRecording }
    var canAdjustZoom: Bool { isRecording && supportedZoomRange.upperBound > supportedZoomRange.lowerBound }

    @ObservationIgnored private var movieOutput: AVCaptureMovieFileOutput?
    @ObservationIgnored private var rotationCoordinator:
        AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var discardAfterRecording = false
    @ObservationIgnored private var finishContinuation:
        CheckedContinuation<RecordedVideoNoteDraft?, Never>?
    @ObservationIgnored private var startGeneration: UInt64 = 0
    @ObservationIgnored private var activeCamera: AVCaptureDevice?
    @ObservationIgnored private var interruptionTask: Task<Void, Never>?
    @ObservationIgnored private var lastRecordedDuration: TimeInterval = 0
    @ObservationIgnored private var audioFocus: NexusAudioFocusCoordinator?
    @ObservationIgnored private let focusToken = NexusAudioFocusCoordinator.Token()
    @ObservationIgnored private var ownsAudioSession = false
    @ObservationIgnored private let permissionRequest: (@MainActor (AVMediaType) async -> Bool)?

    let maximumDurationSeconds = 60

    init(requestAccess: (@MainActor (AVMediaType) async -> Bool)? = nil) {
        permissionRequest = requestAccess
        super.init()
    }

    isolated deinit {
        cancel()
        // A weak delegate cannot complete cleanup after its owner disappears.
        cleanup(deleteFile: true)
        finishContinuation?.resume(returning: nil)
    }

    /// Changing capture input while MovieFileOutput writes stops its file.
    /// Selection is deliberately limited to the next recording.
    @discardableResult
    func selectCamera(_ position: VideoNoteCameraPosition) -> Bool {
        guard canSelectCamera, availableCameraPositions.contains(position) else { return false }
        preferredCameraPosition = position
        return true
    }

    @discardableResult
    func setZoomFactor(_ proposed: CGFloat) -> Bool {
        #if os(iOS)
        guard isRecording, let camera = activeCamera else { return false }
        do {
            try camera.lockForConfiguration()
            defer { camera.unlockForConfiguration() }
            // Read the current hardware limits under the configuration lock;
            // format/OS camera settings can change them after capture starts.
            guard let range = VideoNoteZoomPolicy.allowedRange(minimum: camera.minAvailableVideoZoomFactor, maximum: camera.maxAvailableVideoZoomFactor),
                  let factor = VideoNoteZoomPolicy.clamped(proposed, to: range) else { return false }
            camera.videoZoomFactor = factor
            supportedZoomRange = range
            zoomFactor = camera.videoZoomFactor
            return true
        } catch { return false }
        #else
        return false
        #endif
    }

    func start(audioFocus: NexusAudioFocusCoordinator? = nil) async {
        guard !isPreparing, !isRecording else { return }
        discardCompletedDraft()
        startGeneration &+= 1
        let generation = startGeneration
        isPreparing = true
        errorMessage = nil
        discardAfterRecording = false
        self.audioFocus = audioFocus
        audioFocus?.activate(focusToken) { [weak self] in self?.preserveInterruptedRecording() }
        defer {
            if generation == startGeneration {
                isPreparing = false
                if !isRecording { releaseAudioOwnership() }
            }
        }

        let hasVideoAccess = await requestAccess(for: .video)
        guard generation == startGeneration, !Task.isCancelled else { return }
        guard hasVideoAccess else {
            errorMessage = "Разрешите доступ к камере в настройках iPhone"
            return
        }
        let hasAudioAccess = await requestAccess(for: .audio)
        guard generation == startGeneration, !Task.isCancelled else { return }
        guard hasAudioAccess else {
            errorMessage = "Разрешите доступ к микрофону в настройках iPhone"
            return
        }

        do {
            try activateAudioSession()
            let configured = try makeSession()
            captureSession = configured.session
            movieOutput = configured.output
            activeCamera = configured.camera
            activeCameraPosition = configured.camera.position == .back ? .back : .front
            #if os(iOS)
            supportedZoomRange = VideoNoteZoomPolicy.allowedRange(minimum: configured.camera.minAvailableVideoZoomFactor, maximum: configured.camera.maxAvailableVideoZoomFactor) ?? 1...1
            zoomFactor = configured.camera.videoZoomFactor
            #endif
            let session = configured.session
            await VideoNoteCaptureSessionExecutor.start(session)
            guard generation == startGeneration, !Task.isCancelled else {
                await VideoNoteCaptureSessionExecutor.stop(session)
                return
            }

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
            recordingStartedAt = .now
            elapsedSeconds = 0
            lastRecordedDuration = 0
            isRecording = true
            startElapsedTimer()
            observeInterruptions(session)
        } catch is CancellationError {
            cleanup(deleteFile: true)
        } catch {
            errorMessage = "Не удалось начать запись видеокружка"
            cleanup(deleteFile: true)
        }
    }

    func finish() async -> RecordedVideoNoteDraft? {
        guard isRecording, finishContinuation == nil, let movieOutput else { return nil }
        return await withCheckedContinuation { continuation in
            finishContinuation = continuation
            movieOutput.stopRecording()
        }
    }

    func cancel() {
        startGeneration &+= 1
        discardAfterRecording = true
        discardCompletedDraft()
        if isRecording, let movieOutput {
            movieOutput.stopRecording()
        } else {
            finishContinuation?.resume(returning: nil)
            finishContinuation = nil
            cleanup(deleteFile: true)
        }
    }

    /// System interruption preserves a successfully finalized file for review;
    /// explicit close/logout still uses cancel() and deletes pending media.
    func preserveInterruptedRecording() {
        if isRecording, let movieOutput {
            errorMessage = "Запись видеокружка была прервана"
            movieOutput.stopRecording()
            if let session = captureSession { VideoNoteCaptureSessionExecutor.scheduleStop(session) }
        } else {
            startGeneration &+= 1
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
        _ = connections
        let successful = Self.recordingFinishedSuccessfully(error)
        let duration = CMTimeGetSeconds(output.recordedDuration)
        Task { @MainActor [weak self] in
            self?.recordingDidFinish(
                url: outputFileURL,
                successful: successful,
                encodedDuration: duration
            )
        }
    }

    private func recordingDidFinish(url: URL, successful: Bool, encodedDuration: TimeInterval) {
        guard url.standardizedFileURL == fileURL?.standardizedFileURL else { return }
        let measuredDuration = encodedDuration.isFinite ? max(encodedDuration, lastRecordedDuration) : lastRecordedDuration
        let duration = VideoNoteRecordingResultPolicy.usableDuration(measuredDuration, bytes: AttachmentDraftStager.fileByteCount(url), maximumBytes: MessagingAttachmentLimits.maximumUploadBytes)
        var shouldKeep = successful
            && !discardAfterRecording
            && duration != nil
            && FileManager.default.fileExists(atPath: url.path)
        if shouldKeep {
            do { try AttachmentDraftStager.applyCompleteFileProtection(toOwnedFile: url) }
            catch { shouldKeep = false }
        }
        let draft = shouldKeep
            ? RecordedVideoNoteDraft(
                fileURL: url,
                durationSeconds: duration ?? 1
            )
            : nil
        if !shouldKeep && !discardAfterRecording {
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
        #if os(iOS)
        session.automaticallyConfiguresApplicationAudioSession = false
        #endif
        session.beginConfiguration()
        session.sessionPreset = .high
        defer { session.commitConfiguration() }

        guard let camera = Self.camera(at: preferredCameraPosition)
            ?? AVCaptureDevice.default(for: .video) else {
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
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, self.isRecording else { return }
                let measured = self.movieOutput.map { CMTimeGetSeconds($0.recordedDuration) } ?? 0
                if measured.isFinite, measured >= 0 { self.lastRecordedDuration = max(self.lastRecordedDuration, measured) }
                let elapsed = min(Double(self.maximumDurationSeconds), self.lastRecordedDuration)
                let seconds = Int(elapsed)
                if seconds != self.elapsedSeconds {
                    self.elapsedSeconds = seconds
                }
            }
        }
    }

    private func requestAccess(for mediaType: AVMediaType) async -> Bool {
        if let permissionRequest { return await permissionRequest(mediaType) }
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
        interruptionTask?.cancel()
        interruptionTask = nil
        meterTask?.cancel()
        meterTask = nil
        let session = captureSession
        captureSession = nil
        movieOutput = nil
        rotationCoordinator = nil
        activeCamera = nil
        activeCameraPosition = nil
        zoomFactor = 1
        supportedZoomRange = 1...1
        isPreparing = false
        isRecording = false
        recordingStartedAt = nil
        elapsedSeconds = 0
        lastRecordedDuration = 0
        discardAfterRecording = false
        if deleteFile, let fileURL {
            AttachmentDraftStager.discardOwnedFile(at: fileURL)
        }
        fileURL = nil
        if let session {
            VideoNoteCaptureSessionExecutor.scheduleStop(session)
        }
        releaseAudioOwnership()
    }

    private func discardCompletedDraft() {
        if let completedDraft { AttachmentDraftStager.discardOwnedFile(at: completedDraft.fileURL) }
        completedDraft = nil
    }

    private func observeInterruptions(_ session: AVCaptureSession) {
        #if os(iOS)
        interruptionTask = Task<Void, Never> { [weak self, weak session] in
            for await _ in NotificationCenter.default.notifications(named: AVCaptureSession.wasInterruptedNotification, object: session) {
                guard !Task.isCancelled, let self, let session,
                      self.captureSession === session, self.isRecording else { return }
                self.preserveInterruptedRecording()
                return
            }
        }
        #endif
    }

    private func activateAudioSession() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        ownsAudioSession = true
        #endif
    }

    private func releaseAudioOwnership() {
        let stillHasFocus = audioFocus == nil || audioFocus?.activeToken == focusToken
        audioFocus?.deactivate(focusToken)
        audioFocus = nil
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if ownsAudioSession, stillHasFocus,
           session.category == .playAndRecord, session.mode == .videoRecording,
           session.categoryOptions == [.defaultToSpeaker, .allowBluetoothHFP] {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        ownsAudioSession = false
    }

    private static func camera(at position: VideoNoteCameraPosition) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position == .front ? .front : .back)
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

private enum VideoNoteCaptureSessionExecutor {
    private final class SessionBox: @unchecked Sendable {
        let value: AVCaptureSession

        init(_ value: AVCaptureSession) {
            self.value = value
        }
    }

    private static let queue = DispatchQueue(
        label: "com.nexuscorp.chat.video-note.capture-session",
        qos: .userInitiated
    )

    static func start(_ session: AVCaptureSession) async {
        let box = SessionBox(session)
        await withCheckedContinuation { continuation in
            queue.async {
                if !box.value.isRunning {
                    box.value.startRunning()
                }
                continuation.resume()
            }
        }
    }

    static func stop(_ session: AVCaptureSession) async {
        let box = SessionBox(session)
        await withCheckedContinuation { continuation in
            queue.async {
                if box.value.isRunning {
                    box.value.stopRunning()
                }
                continuation.resume()
            }
        }
    }

    /// Enqueueing is synchronous, so a subsequent `start` from a new recorder
    /// is ordered after this teardown even though UI cancellation stays fast.
    static func scheduleStop(_ session: AVCaptureSession) {
        let box = SessionBox(session)
        queue.async {
            if box.value.isRunning {
                box.value.stopRunning()
            }
        }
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
