import Foundation
import AVFoundation
import ImageIO

/// Only platform codecs and private staging live in Swift. Rust copies verified
/// bytes into its owned media store and commits the catalogue transactionally.
struct RustFeedMediaInspection: Sendable {
    let url: URL
    let media: FeedMedia
    func removeStagingFile() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    static func photo(data: Data, width: Int, height: Int) throws -> Self {
        guard !data.isEmpty, data.count <= 12 * 1024 * 1024,
              (1...16_384).contains(width), (1...16_384).contains(height) else {
            throw FeedError.invalidInput("Фото должно быть не больше 12 МБ и 16384 пикселей по стороне.")
        }
        let ext: String
        if data.starts(with: [0xff, 0xd8, 0xff]) { ext = "jpg" }
        else if data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { ext = "png" }
        else { throw FeedError.invalidInput("Поддерживаются подготовленные фото JPEG и PNG.") }
        let id = UUID().uuidString
        let value = FeedMedia(id: id, relativePath: id + "." + ext, width: width, height: height, byteCount: data.count)
        return Self(url: try stage(data, filename: value.relativePath), media: value)
    }

    static func voice(data: Data, waveform: [Double]) throws -> Self {
        guard !data.isEmpty, data.count <= FeedCommentLimits.maximumVoiceBytes,
              waveform.count <= FeedCommentLimits.maximumWaveformSamples,
              waveform.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else {
            throw FeedError.invalidInput("Голосовая запись превышает ограничения локального хранилища.")
        }
        let id = UUID().uuidString
        let path = id + ".m4a"
        let url = try stage(data, filename: path)
        do {
            let audio = try AVAudioFile(forReading: url)
            let duration = Double(audio.length) / audio.processingFormat.sampleRate
            guard duration.isFinite, duration > 0,
                  duration <= FeedCommentLimits.maximumVoiceSeconds + 0.25,
                  audio.fileFormat.channelCount == 1,
                  audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC else {
                throw FeedError.invalidInput("Запишите до 2 минут звука в формате моно AAC.")
            }
            let value = FeedMedia(id: id, relativePath: path, width: 0, height: 0, byteCount: data.count,
                                  kind: .audio, durationSeconds: duration, mimeType: "audio/mp4", waveform: waveform)
            return Self(url: url, media: value)
        } catch {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            if let value = error as? FeedError { throw value }
            if error is CancellationError { throw error }
            throw FeedError.invalidInput("Не удалось прочитать голосовую запись.")
        }
    }

    static func media(data: Data, kind: FeedMediaKind, mimeType: String) async throws -> Self {
        if kind == .photo {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int else {
                throw FeedError.invalidInput("Не удалось прочитать фотографию.")
            }
            return try photo(data: data, width: width, height: height)
        }
        let formats = ["video/mp4": "mp4", "video/quicktime": "mov", "audio/mp4": "m4a", "audio/mpeg": "mp3", "audio/wav": "wav", "audio/x-wav": "wav"]
        guard let ext = formats[mimeType], mimeType.hasPrefix(kind == .video ? "video/" : "audio/"),
              !data.isEmpty, data.count <= 64 * 1024 * 1024 else {
            throw FeedError.invalidInput("Поддерживаются видео MP4/MOV и аудио M4A/MP3/WAV до 64 МБ.")
        }
        let id = UUID().uuidString
        let path = id + "." + ext
        let url = try stage(data, filename: path)
        do {
            let duration: Double
            var width = 0
            var height = 0
            var waveform: [Double]?
            if kind == .audio {
                let audio = try AVAudioFile(forReading: url)
                duration = Double(audio.length) / audio.processingFormat.sampleRate
                guard (1...2).contains(audio.fileFormat.channelCount) else { throw FeedError.invalidInput("Поддерживается моно или стерео аудио.") }
                waveform = try sample(audio)
            } else {
                let asset = AVURLAsset(url: url)
                duration = try await asset.load(.duration).seconds
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw FeedError.invalidInput("В файле нет видео.") }
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let rect = CGRect(origin: .zero, size: size).applying(transform)
                guard rect.width.isFinite, rect.height.isFinite,
                      abs(rect.width) <= 8192, abs(rect.height) <= 8192 else { throw FeedError.invalidInput("Некорректный размер видео.") }
                width = Int(abs(rect.width)); height = Int(abs(rect.height))
                guard width > 0, height > 0 else { throw FeedError.invalidInput("Некорректный размер видео.") }
            }
            guard duration.isFinite, duration > 0, duration <= 600 else { throw FeedError.invalidInput("Добавьте запись длительностью до 10 минут.") }
            try Task.checkCancellation()
            let value = FeedMedia(id: id, relativePath: path, width: width, height: height, byteCount: data.count,
                                  kind: kind, durationSeconds: duration, mimeType: mimeType, waveform: waveform)
            return Self(url: url, media: value)
        } catch {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            if let value = error as? FeedError { throw value }
            if error is CancellationError { throw error }
            throw FeedError.invalidInput("Не удалось прочитать медиафайл.")
        }
    }

    private static func stage(_ data: Data, filename: String) throws -> URL {
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-feed-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let url = directory.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw FeedError.storage
        }
    }

    private static func sample(_ audio: AVAudioFile) throws -> [Double] {
        guard audio.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1_024) else { return [] }
        var samples: [Double] = []
        for index in 0..<64 {
            try Task.checkCancellation()
            audio.framePosition = min(audio.length - 1, AVAudioFramePosition(Double(audio.length - 1) * Double(index) / 63))
            try audio.read(into: buffer, frameCount: min(1_024, AVAudioFrameCount(audio.length - audio.framePosition)))
            guard let channels = buffer.floatChannelData else { return [] }
            var peak: Float = 0
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channels[channel][frame])) }
            }
            samples.append(peak.isFinite ? min(1, Double(peak)) : 0)
        }
        return samples
    }
}
