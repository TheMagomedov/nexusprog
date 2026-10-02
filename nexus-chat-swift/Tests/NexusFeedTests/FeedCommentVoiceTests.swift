import AVFoundation
import Foundation
import NexusDesignSystem
import Testing
@testable import NexusFeed

/// A real bounded AAC file; avoids accepting a forged extension as audio.
func feedTestVoiceData(seconds: Double = 0.5) throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
    let frames = AVAudioFrameCount(24_000 * seconds)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    let channel = try #require(buffer.floatChannelData?[0])
    for index in 0..<Int(frames) { channel[index] = Float(sin(Double(index) * 2 * .pi * 220 / 24_000) * 0.05) }
    do {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
    return try Data(contentsOf: url)
}

@Suite("Feed voice comment persistence and media boundaries")
struct FeedCommentVoiceTests {
    @Test("Focus takeover during microphone permission cannot start a late recording")
    @MainActor func permissionFocusTakeover() async throws {
        let focus = NexusAudioFocusCoordinator()
        let permission = FeedCommentPermissionGate()
        let recorder = FeedCommentRecorder(requestPermission: { await permission.wait() })
        let start = Task { await recorder.start(audioFocus: focus) }
        await permission.waitUntilRequested()
        #expect(recorder.isPreparing && focus.activeToken != nil)
        let nextOwner = NexusAudioFocusCoordinator.Token()
        focus.activate(nextOwner, stop: {})
        permission.resolve(true)
        await start.value
        #expect(!recorder.isPreparing && !recorder.isRecording && recorder.completed == nil)
        #expect(recorder.failure == .interrupted)
        #expect(focus.activeToken == nextOwner)
        recorder.cancel()
        #expect(focus.activeToken == nextOwner)
    }

    @Test("Denied microphone permission releases its pending audio focus")
    @MainActor func permissionDeniedReleasesFocus() async {
        let focus = NexusAudioFocusCoordinator()
        let recorder = FeedCommentRecorder(requestPermission: { false })
        await recorder.start(audioFocus: focus)
        #expect(recorder.failure == .permission && !recorder.isPreparing && !recorder.isRecording)
        #expect(focus.activeToken == nil)
    }

    @Test("Existing drafts and comments without voice remain readable")
    func legacyJSON() throws {
        let draft = FeedCommentDraft(postID: "post-0", body: "Before voice", sticker: .hello)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        json.removeValue(forKey: "voice")
        #expect(try JSONDecoder().decode(FeedCommentDraft.self, from: JSONSerialization.data(withJSONObject: json)) == draft)
        let comment = FeedComment(postID: "post-0", author: FeedAuthor(id: "a", name: "A"), body: "Before voice")
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(comment)) as? [String: Any])
        old.removeValue(forKey: "voice")
        #expect(try JSONDecoder().decode(FeedComment.self, from: JSONSerialization.data(withJSONObject: old)) == comment)
    }

    @Test("Real AAC draft survives restart and repeated submission keeps one canonical comment")
    func durableVoice() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let voice = try await repository.importVoice(data: feedTestVoiceData(), waveform: [0.1, 0.4, 0.7])
        #expect(voice.duration > 0.3 && voice.duration < 1)
        let draft = FeedCommentDraft(postID: "post-0", body: "Voice caption 😀", voice: voice)
        try await repository.saveCommentDraft(draft)
        let reopened = fixture.repository()
        #expect(try await reopened.loadCommentDraft(postID: "post-0") == draft)
        _ = try await reopened.perform(.submitComment(draft))
        _ = try await reopened.perform(.submitComment(draft))
        try await reopened.saveCommentDraft(draft)
        let comments = try await fixture.repository().post(id: "post-0").comments
        #expect(comments.count == 1 && comments[0].id == draft.id && comments[0].voice == voice)
        #expect(try await reopened.loadCommentDraft(postID: "post-0").isEmpty)
        try await reopened.discardUnreferencedMedia(voice.media)
        #expect(FileManager.default.fileExists(atPath: try await reopened.mediaURL(voice.media).path))
        var changed = draft; changed.voice = FeedCommentVoice(media: voice.media, duration: voice.duration, waveform: [0.9])
        await #expect(throws: FeedError.self) { _ = try await reopened.perform(.submitComment(changed)) }
    }

    @Test("Invalid bytes, excessive duration, waveform and media combinations fail before submission")
    func validation() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        await #expect(throws: FeedError.self) { _ = try await repository.importVoice(data: fixture.jpeg, waveform: []) }
        await #expect(throws: FeedError.self) {
            _ = try await repository.importVoice(data: Data(repeating: 0, count: FeedCommentLimits.maximumVoiceBytes + 1), waveform: [])
        }
        let bytes = try feedTestVoiceData()
        for waveform in [[Double.nan], [-0.1], [1.1], Array(repeating: 0.1, count: 97)] {
            await #expect(throws: FeedError.self) { _ = try await repository.importVoice(data: bytes, waveform: waveform) }
        }
        let tooLong = try feedTestVoiceData(seconds: 121)
        await #expect(throws: FeedError.self) { _ = try await repository.importVoice(data: tooLong, waveform: []) }
        let voice = try await repository.importVoice(data: bytes, waveform: [])
        for draft in [FeedCommentDraft(postID: "post-0", sticker: .hello, voice: voice),
                      FeedCommentDraft(postID: "post-0", media: [voice.media]),
                      FeedCommentDraft(postID: "post-0", media: [voice.media], voice: voice)] {
            await #expect(throws: FeedError.self) { _ = try await repository.perform(.submitComment(draft)) }
        }
        let foreign = fixture.repository(context: FeedContext(accountID: "other", userID: "other", displayName: "Other"))
        await #expect(throws: FeedError.permissionDenied) {
            try await foreign.saveCommentDraft(FeedCommentDraft(postID: "post-0", voice: voice))
        }
        #expect(try await repository.post(id: "post-0").comments.isEmpty)
        let unavailable = FeedUnavailableRepository(context: FeedTestFixture.context)
        await #expect(throws: FeedError.unavailable) { _ = try await unavailable.importVoice(data: bytes, waveform: []) }
    }

    @Test("Attachment removal and permanent deletion reclaim voice while another reference protects it")
    func cleanup() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let post = try await repository.publish(FeedDraft(body: "Own post"))
        let voice = try await repository.importVoice(data: feedTestVoiceData(), waveform: [0.2])
        let file = try await repository.mediaURL(voice.media)
        _ = try await repository.perform(.submitComment(FeedCommentDraft(postID: post.id, voice: voice)))
        var draft = FeedCommentDraft(postID: "post-0", body: "Caption stays", voice: voice)
        try await repository.saveCommentDraft(draft)
        _ = try await repository.perform(.deleteOwnPost(postID: post.id))
        #expect(try await repository.post(id: post.id).comments.first?.voice == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
        draft.voice = nil; draft.sticker = .thanks
        try await repository.saveCommentDraft(draft)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0").body == "Caption stays")
        let orphan = try await repository.importVoice(data: feedTestVoiceData(), waveform: [])
        let orphanFile = try await repository.mediaURL(orphan.media)
        _ = try await fixture.repository().loadSnapshot()
        #expect(!FileManager.default.fileExists(atPath: orphanFile.path))
    }

    @Test("Failed draft replacement retains the last durable recording and file")
    func failedReplacement() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let voice = try await repository.importVoice(data: feedTestVoiceData(), waveform: [])
        let draft = FeedCommentDraft(postID: "post-0", body: "Saved voice", voice: voice)
        try await repository.saveCommentDraft(draft)
        let file = try await repository.mediaURL(voice.media)
        let manifest = file.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("feed-v1.json")
        let original = try Data(contentsOf: manifest)
        try FileManager.default.removeItem(at: manifest)
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
        await #expect(throws: FeedError.storage) {
            try await repository.saveCommentDraft(FeedCommentDraft(postID: "post-0", body: "Replacement", sticker: .wow))
        }
        #expect(try await repository.loadCommentDraft(postID: "post-0") == draft)
        #expect(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.removeItem(at: manifest); try original.write(to: manifest, options: .atomic)
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0") == draft)
    }

    @Test("Replacing a voice draft prepares the new audio rather than replaying the previous file")
    @MainActor func playbackReplacement() throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let first = fixture.root.appendingPathComponent("short.m4a")
        let second = fixture.root.appendingPathComponent("long.m4a")
        try feedTestVoiceData(seconds: 0.5).write(to: first)
        try feedTestVoiceData(seconds: 1.5).write(to: second)
        let player = FeedCommentPlayer(); defer { player.stop() }
        player.prepare(url: first); player.seek(99)
        #expect(!player.failed && player.position > 0.3 && player.position < 1)
        player.prepare(url: second)
        #expect(player.position == 0)
        player.seek(99)
        #expect(!player.failed && player.position > 1 && player.position < 2)
    }

    @Test("Comment strings follow the explicit selected locale")
    func locale() {
        let russian = FeedCommentCopy(locale: Locale(identifier: "ru_RU"))
        let english = FeedCommentCopy(locale: Locale(identifier: "en_US"))
        #expect(russian.sticker(.hello) == "Привет!")
        #expect(english.sticker(.hello) == "Hello!")
        #expect(english.text("Фото", "Photos") == "Photos")
    }
}

@MainActor private final class FeedCommentPermissionGate {
    private var result: CheckedContinuation<Bool, Never>?
    private var request: CheckedContinuation<Void, Never>?

    func wait() async -> Bool {
        await withCheckedContinuation { continuation in
            result = continuation
            request?.resume(); request = nil
        }
    }

    func waitUntilRequested() async {
        guard result == nil else { return }
        await withCheckedContinuation { request = $0 }
    }

    func resolve(_ allowed: Bool) {
        result?.resume(returning: allowed); result = nil
    }
}
