import AVFoundation
import AVKit
import NexusDesignSystem
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct FeedAdaptiveMediaGrid: View {
    @Environment(\.locale) private var locale
    let store: NexusFeedStore
    let media: [FeedMedia]
    let title: String
    let caption: String
    var onDoubleTap: (() -> Void)? = nil
    @State private var selected: FeedMedia?

    private var visualMedia: [FeedMedia] { media.filter { $0.kind != .audio } }
    private var ratio: CGFloat {
        guard let first = visualMedia.first, first.height > 0 else { return 1.4 }
        return min(1.8, max(0.85, CGFloat(first.width) / CGFloat(first.height)))
    }

    var body: some View {
        VStack(spacing: 8) {
            if !visualMedia.isEmpty {
                GeometryReader { geometry in
                    let items = Array(visualMedia.prefix(6))
                    let gap: CGFloat = 4
                    if items.count == 1 {
                        tile(items[0]).frame(width: geometry.size.width, height: geometry.size.height)
                    } else if items.count == 3 {
                        HStack(spacing: gap) {
                            tile(items[0]).frame(width: (geometry.size.width - gap) / 2)
                            VStack(spacing: gap) {
                                tile(items[1]); tile(items[2])
                            }
                        }
                    } else if items.count == 5 {
                        VStack(spacing: gap) {
                            HStack(spacing: gap) { tile(items[0]); tile(items[1]); tile(items[2]) }
                            HStack(spacing: gap) { tile(items[3]); tile(items[4]) }
                        }
                    } else {
                        let columns = items.count <= 4 ? 2 : 3
                        let rows = Int(ceil(Double(items.count) / Double(columns)))
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap) {
                            ForEach(items) { item in
                                tile(item).frame(height: (geometry.size.height - CGFloat(rows - 1) * gap) / CGFloat(rows))
                            }
                        }
                    }
                }
                .aspectRatio(visualMedia.count == 1 ? ratio : visualMedia.count == 2 ? 1.6 : 1.25, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            ForEach(media.filter { $0.kind == .audio }) { item in
                FeedPostAudioView(store: store, media: item)
            }
        }
        .sheet(item: $selected) { item in
            FeedMediaViewerView(store: store, media: visualMedia, initialMediaID: item.id, title: title, caption: caption)
        }
    }

    private func tile(_ item: FeedMedia) -> some View {
        FeedMediaPreviewTile(store: store, media: item)
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            .contentShape(Rectangle())
            .gesture(TapGesture(count: 2).exclusively(before: TapGesture(count: 1)).onEnded { result in
                switch result {
                case .first: if let onDoubleTap { onDoubleTap() } else { selected = item }
                case .second: selected = item
                }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(locale.language.languageCode?.identifier == "ru" ? "Открыть вложение" : "Open attachment")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { selected = item }
            .accessibilityIdentifier("feed-photo-open-\(item.id)")
    }
}

struct FeedMediaPreviewTile: View {
    let store: NexusFeedStore
    let media: FeedMedia
    var body: some View {
        switch media.kind {
        case .photo, .sticker: FeedMediaTileView(store: store, media: media)
        case .video: FeedVideoThumbnail(store: store, media: media)
        case .audio:
            ZStack {
                Color.primary.opacity(0.05)
                VStack(spacing: 8) {
                    Image(systemName: "waveform").font(.title)
                    Text(FeedCommentCopy.duration(media.durationSeconds ?? 0)).font(.caption.monospacedDigit())
                }.foregroundStyle(.secondary)
            }
        }
    }
}

private struct FeedVideoThumbnail: View {
    let store: NexusFeedStore
    let media: FeedMedia
    @State private var image: Image?
    var body: some View {
        ZStack {
            Color.primary.opacity(0.06)
            if let image { image.resizable().scaledToFill() }
            Image(systemName: "play.fill").font(.title3).foregroundStyle(.white)
                .frame(width: 46, height: 46).background(.black.opacity(0.35), in: Circle())
        }
        .overlay(alignment: .bottomTrailing) {
            Text(FeedCommentCopy.duration(media.durationSeconds ?? 0))
                .font(.caption.monospacedDigit()).foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(.black.opacity(0.55), in: Capsule()).padding(8)
        }
        .task(id: media.id) {
            image = nil
            guard let url = await store.mediaURL(media), !Task.isCancelled, !store.isRevoked else { return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 960, height: 960)
            guard let result = try? await generator.image(at: .zero), !Task.isCancelled, !store.isRevoked else { return }
            image = Image(decorative: result.image, scale: 1)
        }
        .onChange(of: store.isRevoked) { _, revoked in if revoked { image = nil } }
    }
}

struct FeedPostAudioView: View {
    let store: NexusFeedStore
    let media: FeedMedia
    @Environment(\.locale) private var locale
    var body: some View {
        FeedCommentVoiceView(store: store,
            voice: FeedCommentVoice(media: media, duration: media.durationSeconds ?? 0, waveform: media.waveform ?? []),
            label: locale.language.languageCode?.identifier == "ru" ? "Аудиозапись" : "Audio")
    }
}

struct FeedLocalVideoView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.nexusAudioFocus) private var audioFocus
    @Environment(\.nexusWillBeginAudioRecording) private var willBeginAudio
    let store: NexusFeedStore
    let media: FeedMedia
    var isActive = true
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var isMuted = true
    @State private var position = 0.0
    @State private var failed = false
    @State private var focusToken = NexusAudioFocusCoordinator.Token()
    @State private var ownsSession = false
    private var russian: Bool { locale.language.languageCode?.identifier == "ru" }
    private var duration: Double { max(0.1, media.durationSeconds ?? 0.1) }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Color.black
                if let player { FeedVideoSurface(player: player) }
                if player == nil {
                    if failed { Image(systemName: "video.slash").foregroundStyle(.white) }
                    else { ProgressView().tint(.white) }
                }
            }
            .aspectRatio(media.height > 0 ? CGFloat(media.width) / CGFloat(media.height) : 16 / 9, contentMode: .fit)
            HStack(spacing: 10) {
                Button {
                    guard let player else { return }
                    if isPlaying { stop() }
                    else {
                        if position >= duration - 0.1 { player.seek(to: .zero); position = 0 }
                        guard acquireFocus() else { return }
                        player.play(); isPlaying = true
                    }
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                }.disabled(player == nil || !isActive || store.isRevoked)
                    .accessibilityLabel(russian ? (isPlaying ? "Пауза" : "Воспроизвести видео") : (isPlaying ? "Pause" : "Play video"))
                Slider(value: Binding(get: { position }, set: { position = $0; player?.seek(to: CMTime(seconds: $0, preferredTimescale: 600)) }), in: 0...duration)
                    .accessibilityLabel(russian ? "Позиция видео" : "Video position")
                    .disabled(player == nil || store.isRevoked)
                Text(FeedCommentCopy.duration(max(0, duration - position))).font(.caption.monospacedDigit())
                Button {
                    isMuted.toggle(); player?.isMuted = isMuted
                    if !isMuted && isPlaying {
                        if !acquireFocus() { isMuted = true; player?.isMuted = true }
                    } else if isMuted { releaseSession() }
                } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 44, height: 44)
                }.accessibilityLabel(russian ? (isMuted ? "Включить звук" : "Выключить звук") : (isMuted ? "Unmute" : "Mute"))
            }.buttonStyle(.plain)
            if failed {
                Text(russian ? "Не удалось воспроизвести видео." : "Couldn’t play this video.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: media.id) {
            stop(); player = nil; position = 0; failed = false
            guard let url = await store.mediaURL(media), !Task.isCancelled, !store.isRevoked else { failed = true; return }
            let value = AVPlayer(url: url); value.isMuted = true
            player = value; isMuted = true
        }
        .task(id: isPlaying) {
            guard isPlaying else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let player, isPlaying else { return }
                let value = player.currentTime().seconds
                if value.isFinite { position = min(duration, max(0, value)) }
                if player.currentItem?.status == .failed { failed = true; stop(); return }
                if position >= duration - 0.05 { stop(); return }
            }
        }
        .onChange(of: isActive) { _, active in if !active { stop() } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { stop() } }
        .onChange(of: store.isRevoked) { _, revoked in if revoked { stop(); player = nil } }
        .onDisappear { stop(); player = nil }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue == AVAudioSession.InterruptionType.began.rawValue { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
            if (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { stop() }
        }
        #endif
        .accessibilityIdentifier("feed-video-player")
    }

    private func acquireFocus() -> Bool {
        guard !isMuted else { return true }
        willBeginAudio()
        FeedCommentPlayer.stopCurrent()
        audioFocus?.activate(focusToken) { stop() }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true); ownsSession = true
            #endif
            return true
        } catch { releaseSession(); failed = true; return false }
    }
    private func stop() {
        player?.pause(); isPlaying = false
        releaseSession()
    }
    private func releaseSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if ownsSession, session.category == .playback, session.mode == .moviePlayback {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        ownsSession = false
        audioFocus?.deactivate(focusToken)
    }
}

#if canImport(UIKit)
private struct FeedVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) { view.playerLayer.player = player }
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
#else
private struct FeedVideoSurface: View {
    let player: AVPlayer
    var body: some View { VideoPlayer(player: player).disabled(true) }
}
#endif

struct FeedPollView: View {
    @Environment(\.locale) private var locale
    @FeedReduceMotion private var reduceMotion
    let store: NexusFeedStore
    let post: FeedPost
    @State private var isVoting = false
    @State private var failure = false
    private var russian: Bool { locale.language.languageCode?.identifier == "ru" }

    var body: some View {
        if let poll = post.poll {
            VStack(alignment: .leading, spacing: 10) {
                Text(poll.question).font(.headline)
                ForEach(poll.options) { option in
                    Button {
                        guard !isVoting else { return }
                        isVoting = true; failure = false
                        Task {
                            failure = !(await store.vote(postID: post.id, optionID: option.id))
                            isVoting = false
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: poll.selectedOptionID == option.id ? "checkmark.circle.fill" : "circle")
                            Text(option.text).frame(maxWidth: .infinity, alignment: .leading)
                            if poll.selectedOptionID != nil {
                                Text("\(poll.totalVotes == 0 ? 0 : Int((Double(option.voteCount) / Double(poll.totalVotes) * 100).rounded()))%")
                                    .font(.caption.monospacedDigit())
                            }
                        }
                        .padding(12).frame(minHeight: 48)
                        .background(alignment: .leading) {
                            GeometryReader { geometry in
                                Color.accentColor.opacity(0.10)
                                    .frame(width: poll.selectedOptionID == nil ? 0 : geometry.size.width * (poll.totalVotes == 0 ? 0 : Double(option.voteCount) / Double(poll.totalVotes)))
                            }
                        }
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain).disabled(isVoting || store.isRevoked)
                    .accessibilityIdentifier("feed-poll-option-\(option.id)")
                    .accessibilityAddTraits(poll.selectedOptionID == option.id ? .isSelected : [])
                }
                HStack {
                    Text(russian ? "Голосов: \(poll.totalVotes)" : "Votes: \(poll.totalVotes)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if poll.selectedOptionID != nil {
                        Button(russian ? "Отменить голос" : "Retract vote") {
                            isVoting = true
                            Task { failure = !(await store.vote(postID: post.id, optionID: nil)); isVoting = false }
                        }.font(.caption).disabled(isVoting || store.isRevoked)
                    }
                }
                if failure { Text(russian ? "Не удалось сохранить голос. Повторите попытку." : "Couldn’t save your vote. Try again.").font(.caption).foregroundStyle(.red) }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: poll)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feed-poll-\(post.id)")
        }
    }
}
