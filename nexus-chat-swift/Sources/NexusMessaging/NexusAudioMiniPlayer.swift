import NexusDesignSystem
import SwiftUI

/// Compact shell chrome for the same account-owned player used by bubbles.
/// The shell decides when it is visible and owns authorized message routing.
public struct NexusAudioMiniPlayer: View {
    @Bindable private var session: NexusAudioPlaybackSession
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let openMessage: @MainActor (NexusAudioPlaybackDestination) -> Void

    public init(
        session: NexusAudioPlaybackSession,
        openMessage: @escaping @MainActor (NexusAudioPlaybackDestination) -> Void
    ) {
        self.session = session
        self.openMessage = openMessage
    }

    public var body: some View {
        if let item = session.current {
            NexusLiquidPanel(cornerRadius: 21) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        openButton(for: item)
                        Text(timeLabel)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(NexusColor.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("audio-mini-time")
                        playbackProgress
                        HStack(spacing: 12) {
                            playButton
                            if session.hasNext { nextButton }
                            Spacer(minLength: 0)
                            rateButton
                            Spacer(minLength: 0)
                            closeButton
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                } else {
                    HStack(spacing: 2) {
                        playButton
                        openButton(for: item)
                        if session.hasNext { nextButton }
                        rateButton
                        closeButton
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 4)
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("audio-mini-player")
        }
    }

    private var playButton: some View {
        Button { session.togglePlayback() } label: {
            Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                .font(dynamicTypeSize.isAccessibilitySize
                    ? .system(size: 22, weight: .semibold) : .title3.weight(.semibold))
                .foregroundStyle(NexusColor.textPrimary)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(session.hasPlaybackError)
        .accessibilityLabel(session.isPlaying
            ? copy("Пауза", "Pause") : copy("Продолжить воспроизведение", "Resume playback"))
        .accessibilityValue(session.isBuffering ? copy("Загрузка аудио", "Loading audio") : "")
        .accessibilityIdentifier("audio-mini-play")
    }

    private func openButton(for item: NexusAudioPlaybackItem) -> some View {
        Button { openMessage(item.destination) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.destination.chatTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NexusColor.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                Text(subtitle(for: item))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(NexusColor.textSecondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                if !dynamicTypeSize.isAccessibilitySize { playbackProgress }
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(copy("Открыть сообщение в чате", "Open message in")
            + " " + item.destination.chatTitle)
        .accessibilityValue(timeLabel)
        .accessibilityIdentifier("audio-mini-open")
    }

    private var rateButton: some View {
        Button { session.advancePlaybackRate() } label: {
            Text(rateLabel)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(NexusColor.textPrimary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(copy("Скорость воспроизведения", "Playback speed"))
        .accessibilityValue(rateLabel)
        .accessibilityIdentifier("audio-mini-rate")
    }

    private var nextButton: some View {
        Button { session.playNext() } label: {
            Image(systemName: "forward.end.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NexusColor.textPrimary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(copy("Следующее аудио", "Next audio"))
        .accessibilityIdentifier("audio-mini-next")
    }

    private var closeButton: some View {
        Button { session.close() } label: {
            Image(systemName: "xmark")
                .font(dynamicTypeSize.isAccessibilitySize
                    ? .system(size: 20, weight: .semibold) : .body.weight(.semibold))
                .foregroundStyle(NexusColor.textSecondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(copy("Закрыть плеер", "Close player"))
        .accessibilityIdentifier("audio-mini-close")
    }

    private var playbackProgress: some View {
        ProgressView(value: progress)
            .tint(NexusColor.textPrimary)
            .accessibilityHidden(true)
    }

    private var progress: Double {
        guard session.durationSeconds > 0 else { return 0 }
        return min(1, max(0, session.positionSeconds / session.durationSeconds))
    }

    private var timeLabel: String {
        "\(MessageAudioPresentation.format(seconds: session.positionSeconds)) / \(MessageAudioPresentation.format(seconds: session.durationSeconds))"
    }

    private func subtitle(for item: NexusAudioPlaybackItem) -> String {
        if session.hasPlaylistError {
            return copy("Следующее аудио недоступно", "Next audio unavailable")
        }
        if session.hasPlaybackError {
            return copy("Не удалось воспроизвести", "Playback unavailable")
        }
        if session.isBuffering {
            return copy("Загрузка аудио…", "Loading audio…")
        }
        let title = item.isVoice ? copy("Голосовое", "Voice message") : item.title
        return dynamicTypeSize.isAccessibilitySize ? title : "\(title) · \(timeLabel)"
    }

    private var rateLabel: String {
        session.playbackRate.rounded() == session.playbackRate
            ? "\(Int(session.playbackRate))×"
            : String(format: "%.1f×", session.playbackRate)
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}
