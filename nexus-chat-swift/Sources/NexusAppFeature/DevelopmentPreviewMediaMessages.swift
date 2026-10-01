#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import NexusCore
import NexusDomain
import NexusMessaging

/// Two small, generated local assets exercise the real media renderer. This
/// fixture has no server URLs, contacts, user imports or production cache writes.
actor DevelopmentPreviewMediaMessages {
    static let shared = DevelopmentPreviewMediaMessages()
    private var preparation: (UUID, Task<Files, Error>)?
    private static let voiceID = "preview-local-voice"
    private static let videoID = "preview-local-video-note"

    private struct Files: Sendable {
        let voice: URL
        let video: URL
        let waveform: [Double]
    }

    private static var requestedRun: UUID? {
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("--nexus-ui-preview-media-messages"),
              process.arguments.contains("--nexus-ui-preview"),
              process.arguments.contains("--nexus-ui-auth-signed-out"),
              process.environment["NEXUS_UI_TEST_PREVIEW"] == "1",
              process.environment["NEXUS_UI_TEST_AUTH_MODE"] == "signed-out",
              let run = process.environment["NEXUS_UI_TEST_AUTH_RUN_ID"]
        else { return nil }
        return UUID(uuidString: run)
    }

    func pageIfRequested(context: MessagingContext, before: PageCursor?,
                         limit: Int) async throws -> Page<Message>? {
        guard let run = Self.requestedRun else { return nil }
        let files = try await files(for: run)
        let attachments = [
            MediaAttachment(assetID: AssetID(Self.voiceID), kind: .voice,
                fileName: "Локальный тестовый звук.wav", mimeType: "audio/wav",
                duration: .seconds(30), waveformSamples: files.waveform),
            MediaAttachment(assetID: AssetID(Self.videoID), kind: .videoNote,
                fileName: "Локальные тестовые кадры.mp4", mimeType: "video/mp4",
                duration: .seconds(30)),
        ]
        let start = Date(timeIntervalSince1970: 1_784_356_860)
        let beforeSequence = before.flatMap { Int($0.value) } ?? 3
        let messages = attachments.enumerated().compactMap { index, attachment -> Message? in
            let number = index + 1
            guard number < beforeSequence else { return nil }
            let outgoing = number == 2
            return Message(
                accountID: context.accountID, chatID: context.chatID,
                messageID: MessageID(attachment.assetID.rawValue),
                clientMessageID: ClientMessageID(attachment.assetID.rawValue),
                senderID: outgoing ? context.currentUserID : UserID("preview-peer"),
                senderDisplayName: outgoing ? nil : "Локальное медиа",
                content: .media(caption: nil, attachments: [attachment]),
                createdAt: start.addingTimeInterval(Double(number)),
                sequence: Int64(number), version: 1, deliveryState: .read,
                isOutgoing: outgoing
            )
        }.suffix(max(0, limit))
        let next = messages.first?.sequence.flatMap { $0 > 1 ? PageCursor(String($0)) : nil }
        return Page(items: Array(messages), next: next)
    }

    func resolve(_ attachment: MediaAttachment, forceRefresh: Bool) async throws -> URL {
        guard let run = Self.requestedRun else {
            throw NexusError.invariantViolation("Медиа недоступно")
        }
        let files = try await files(for: run)
        let url: URL
        switch (attachment.assetID.rawValue, attachment.kind) {
        case (Self.voiceID, .voice): url = files.voice
        case (Self.videoID, .videoNote):
            if !forceRefresh, ProcessInfo.processInfo.arguments.contains("--nexus-ui-preview-media-unavailable") {
                throw NexusError.invariantViolation("Тестовый отказ загрузки")
            }
            url = files.video
        default:
            throw NexusError.invariantViolation("Медиа недоступно")
        }
        // Never resolve caller-provided file URLs. Only the two exact files
        // generated in this run's directory can enter the player.
        guard url.resolvingSymlinksInPath() == url.standardizedFileURL,
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw NexusError.invariantViolation("Локальное медиа недоступно") }
        return url
    }

    private func files(for run: UUID) async throws -> Files {
        if let preparation, preparation.0 == run { return try await preparation.1.value }
        let task = Task.detached(priority: .userInitiated) {
            try await Self.generateFiles(run: run)
        }
        preparation = (run, task)
        do { return try await task.value }
        catch { preparation = nil; throw error }
    }

    private static func generateFiles(run: UUID) async throws -> Files {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("NexusPreviewMediaMessages", isDirectory: true)
            .appendingPathComponent(run.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard directory.resolvingSymlinksInPath() == directory.standardizedFileURL else {
            throw NexusError.invariantViolation("Unsafe fixture directory")
        }
        let voice = directory.appendingPathComponent("voice.wav")
        let video = directory.appendingPathComponent("video.mp4")
        let waveform = try writeTone(to: voice)
        do {
            if !FileManager.default.fileExists(atPath: video.path) {
                try await writeVideo(to: video)
            }
            let properties = try video.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard properties.isRegularFile == true, properties.isSymbolicLink != true,
                  let size = properties.fileSize, size > 0, size <= 512 * 1_024
            else { throw NexusError.invariantViolation("Video fixture is invalid or too large") }
            return Files(voice: voice, video: video, waveform: waveform)
        } catch {
            try? FileManager.default.removeItem(at: video)
            try? FileManager.default.removeItem(at: voice)
            throw error
        }
    }

    private static func writeTone(to url: URL) throws -> [Double] {
        let sampleRate = 8_000
        let count = sampleRate * 30
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8); append(UInt32(36 + count * 2))
        data.append(contentsOf: "WAVEfmt ".utf8); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1)); append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: "data".utf8); append(UInt32(count * 2))
        var peaks = Array(repeating: 0.0, count: 120)
        for index in 0..<count {
            let time = Double(index) / Double(sampleRate)
            let envelope = 0.25 + 0.75 * pow(sin(time * .pi / 2), 2)
            let sample = sin(2 * .pi * 220 * time) * envelope * 0.04
            append(Int16(sample * Double(Int16.max)))
            peaks[index * peaks.count / count] = max(peaks[index * peaks.count / count], abs(sample) / 0.04)
        }
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return peaks
    }

    private static func writeVideo(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 128, AVVideoHeightKey: 128,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 64_000],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 128,
                kCVPixelBufferHeightKey as String: 128,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ])
        guard writer.canAdd(input) else { throw NexusError.invariantViolation("Video fixture unavailable") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? NexusError.invariantViolation("Video fixture unavailable") }
        writer.startSession(atSourceTime: .zero)
        let deadline = Date().addingTimeInterval(12)
        do {
            for index in 0..<120 {
                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    guard writer.status == .writing, Date() < deadline else {
                        throw writer.error ?? NexusError.invariantViolation("Video fixture timed out")
                    }
                    try await Task.sleep(for: .milliseconds(5))
                }
                var buffer: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                      let buffer
                else { throw NexusError.invariantViolation("Video fixture buffer unavailable") }
                CVPixelBufferLockBaseAddress(buffer, [])
                if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                    width: 128, height: 128, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
                    context.setFillColor(CGColor(red: 0.06, green: 0.24, blue: 0.55, alpha: 1))
                    context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
                    context.setFillColor(CGColor(red: 1, green: 0.72, blue: 0.14, alpha: 1))
                    context.fillEllipse(in: CGRect(x: 40 + 24 * sin(Double(index) / 8),
                                                  y: 40, width: 48, height: 48))
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 4)) else {
                    throw writer.error ?? NexusError.invariantViolation("Video fixture frame failed")
                }
            }
            writer.endSession(atSourceTime: CMTime(seconds: 30, preferredTimescale: 4))
            input.markAsFinished()
            await withCheckedContinuation { continuation in
                writer.finishWriting { continuation.resume() }
            }
            guard writer.status == .completed else {
                throw writer.error ?? NexusError.invariantViolation("Video fixture failed")
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
    }
}

extension DevelopmentPreviewMessagingAPI {
    func resolveOrdinaryMediaURL(context: MessagingContext, attachment: MediaAttachment,
                                 preferThumbnail: Bool, forceRefresh: Bool) async throws -> URL {
        try await DevelopmentPreviewMediaMessages.shared.resolve(attachment, forceRefresh: forceRefresh)
    }
}
#endif
