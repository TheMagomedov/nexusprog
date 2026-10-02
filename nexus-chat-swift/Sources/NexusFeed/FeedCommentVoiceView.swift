import NexusDesignSystem
import SwiftUI

struct FeedCommentVoiceView: View {
    @Environment(\.nexusWillBeginAudioRecording) private var willBeginAudio
    @Environment(\.nexusAudioFocus) private var audioFocus
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var store: NexusFeedStore
    let voice: FeedCommentVoice
    @State private var player = FeedCommentPlayer()
    @State private var url: URL?
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                guard !store.isRevoked, let url else { return }
                if !player.isPlaying { willBeginAudio() }
                player.toggle(url: url, audioFocus: audioFocus)
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    .background(.thinMaterial, in: Circle()).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(url == nil || store.isRevoked)
            .accessibilityLabel(copy.text(player.isPlaying ? "Пауза" : "Слушать голосовой комментарий", player.isPlaying ? "Pause" : "Play voice comment"))
            .accessibilityIdentifier("feed-comment-voice-play")
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(copy.text("Голосовой комментарий", "Voice comment")).font(.caption.weight(.medium))
                    Spacer(minLength: 4)
                    Text(FeedCommentCopy.duration(player.isPlaying || player.position > 0 ? player.position : voice.duration))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { player.position }, set: { player.seek($0) }), in: 0...max(voice.duration, 0.1))
                    .frame(minHeight: 44)
                    .disabled(url == nil)
                    .accessibilityLabel(copy.text("Позиция воспроизведения", "Playback position"))
                    .accessibilityIdentifier("feed-comment-voice-position")
                if player.failed || (url == nil && !store.isRevoked) {
                    Text(copy.text("Запись загружается или недоступна", "Recording is loading or unavailable"))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: voice.id) {
            guard !Task.isCancelled else { return }
            player.stop(); url = nil
            let resolved = await store.mediaURL(voice.media)
            guard !Task.isCancelled, !store.isRevoked else { return }
            url = resolved
            if let resolved { player.prepare(url: resolved) }
        }
        .onChange(of: store.isRevoked) { _, revoked in if revoked { player.stop(); url = nil } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { player.stop() } }
        .onDisappear { player.stop() }
        .accessibilityElement(children: .contain)
    }
}
