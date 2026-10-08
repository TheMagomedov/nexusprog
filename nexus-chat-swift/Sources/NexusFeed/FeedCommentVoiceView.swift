import NexusDesignSystem
import SwiftUI

struct FeedCommentVoiceView: View {
    @Environment(\.nexusWillBeginAudioRecording) private var willBeginAudio
    @Environment(\.nexusAudioFocus) private var audioFocus
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Bindable var store: NexusFeedStore
    let voice: FeedCommentVoice
    var label: String? = nil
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
                    .background(reduceTransparency ? AnyShapeStyle(Color.primary.opacity(0.08)) : AnyShapeStyle(.thinMaterial), in: Circle()).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(url == nil || store.isRevoked)
            .accessibilityLabel(copy.text(player.isPlaying ? "Пауза" : (label == nil ? "Слушать голосовой комментарий" : "Слушать аудио"), player.isPlaying ? "Pause" : (label == nil ? "Play voice comment" : "Play audio")))
            .accessibilityIdentifier("feed-comment-voice-play")
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(label ?? copy.text("Голосовой комментарий", "Voice comment")).font(.caption.weight(.medium))
                    Spacer(minLength: 4)
                    Text(FeedCommentCopy.duration(player.isPlaying || player.position > 0 ? player.position : voice.duration))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if voice.waveform.isEmpty {
                    Slider(value: Binding(get: { player.position }, set: { player.seek($0) }), in: 0...max(voice.duration, 0.1))
                        .frame(minHeight: 44).disabled(url == nil)
                        .accessibilityLabel(copy.text("Позиция воспроизведения", "Playback position"))
                        .accessibilityIdentifier("feed-comment-voice-position")
                } else {
                    FeedAudioWaveform(values: voice.waveform, position: player.position, duration: voice.duration,
                        enabled: url != nil && !store.isRevoked, seek: { player.seek($0) })
                }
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


private struct FeedAudioWaveform: View {
    @Environment(\.locale) private var locale
    let values: [Double]
    let position: Double
    let duration: Double
    let enabled: Bool
    let seek: (Double) -> Void
    private var progress: Double { min(1, max(0, position / max(duration, 0.1))) }
    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let count = min(56, max(1, Int(size.width / 5)))
                let spacing = size.width / CGFloat(count)
                for index in 0..<count {
                    let start = index * values.count / count
                    let end = max(start + 1, (index + 1) * values.count / count)
                    let amplitude = values[start..<min(end, values.count)].max() ?? 0
                    let height = max(3, min(1, max(0, amplitude.isFinite ? amplitude : 0)) * 28)
                    let rect = CGRect(x: CGFloat(index) * spacing, y: (size.height - height) / 2,
                                      width: max(2, spacing - 2), height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Double(index) / Double(count) <= progress ? .accentColor : .secondary.opacity(0.35)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard enabled, geometry.size.width > 0 else { return }
                seek(min(1, max(0, value.location.x / geometry.size.width)) * max(duration, 0))
            })
        }
        .frame(height: 44).opacity(enabled ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.language.languageCode?.identifier == "ru" ? "Позиция воспроизведения" : "Playback position")
        .accessibilityValue(FeedCommentCopy.duration(position))
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            switch direction {
            case .increment: seek(min(duration, position + 5))
            case .decrement: seek(max(0, position - 5))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("feed-comment-voice-position")
    }
}
