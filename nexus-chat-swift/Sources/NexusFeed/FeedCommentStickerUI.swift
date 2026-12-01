import NexusDesignSystem
import SwiftUI

/// Original, bundled-in-code Nexus artwork. Persist only its stable catalogue
/// identity; neither a remote URL nor a large Unicode glyph stands in for it.
struct FeedCommentStickerView: View {
    @Environment(\.locale) private var locale
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    let sticker: FeedCommentSticker
    var size: CGFloat = 112

    private var color: Color {
        switch sticker {
        case .hello, .idea: NexusColor.electricBlue
        case .love, .support: .pink
        case .thanks, .coffee: .orange
        case .wow: NexusColor.violet
        case .celebrate: .teal
        }
    }
    private var badge: String {
        switch sticker {
        case .hello: "hand.wave.fill"
        case .love: "heart.fill"
        case .thanks: "sparkles"
        case .wow: "exclamationmark"
        case .celebrate: "party.popper.fill"
        case .idea: "lightbulb.fill"
        case .coffee: "cup.and.saucer.fill"
        case .support: "heart.circle.fill"
        }
    }
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(color.opacity(0.16))
                .rotationEffect(.degrees(-8))
                .padding(size * 0.06)
            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .fill(color.gradient)
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                        .stroke(.white, lineWidth: max(2, size * 0.035))
                }
                .frame(width: size * 0.71, height: size * 0.65)
                .rotationEffect(.degrees(sticker == .wow ? 8 : -5))
                .shadow(color: color.opacity(0.16), radius: 4, y: 3)
            VStack(spacing: size * 0.1) {
                HStack(spacing: size * 0.18) {
                    eye
                    eye
                }
                if sticker == .wow {
                    Ellipse().fill(.white).frame(width: size * 0.1, height: size * 0.15)
                } else if sticker == .coffee || sticker == .idea {
                    Capsule().fill(.white).frame(width: size * 0.16, height: size * 0.035)
                } else {
                    UnevenRoundedRectangle(bottomLeadingRadius: size * 0.14, bottomTrailingRadius: size * 0.14)
                        .fill(.white).frame(width: size * 0.27, height: size * 0.13)
                }
            }
            .offset(x: -size * 0.035, y: -size * 0.025)
            Image(systemName: badge)
                .font(.system(size: size * 0.22, weight: .bold))
                .foregroundStyle(color)
                .padding(size * 0.08)
                .background(.white, in: Circle())
                .overlay { Circle().stroke(color.opacity(0.12), lineWidth: 1) }
                .rotationEffect(.degrees(12))
                .offset(x: size * 0.29, y: size * 0.27)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(copy.text("Стикер: \(copy.sticker(sticker))", "Sticker: \(copy.sticker(sticker))"))
        .accessibilityAddTraits(.isImage)
    }
    @ViewBuilder private var eye: some View {
        if sticker == .love {
            Image(systemName: "heart.fill").font(.system(size: size * 0.13)).foregroundStyle(.white)
        } else {
            Capsule().fill(.white)
                .frame(width: size * 0.055, height: size * (sticker == .thanks ? 0.055 : 0.12))
                .rotationEffect(.degrees(sticker == .celebrate ? -12 : 0))
        }
    }
}

struct FeedCommentExpressionPicker: View {
    @Environment(\.locale) private var locale
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    var allowsStickers = true
    let onEmoji: (String) -> Void
    let onSticker: (FeedCommentSticker) -> Void
    private let emoji = ["😀", "😊", "😍", "🥰", "😂", "🥹", "😮", "🤔", "😎", "👏", "🙌", "👍", "❤️", "🔥", "✨", "🎉", "🙏", "💪", "☕️", "🌱"]

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text(copy.text("Добавить настроение", "Add an expression")).font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(allowsStickers ? copy.text("Закрыть выбор эмодзи и стикеров", "Close emoji and stickers")
                                   : copy.text("Закрыть выбор эмодзи", "Close emoji picker"))
                .accessibilityIdentifier("feed-comment-expressions-close")
            }
            if allowsStickers {
                Picker(copy.text("Тип вложения", "Attachment type"), selection: $mode) {
                    Text(copy.text("Эмодзи", "Emoji")).tag(0)
                    Text(copy.text("Стикеры", "Stickers")).tag(1)
                }.pickerStyle(.segmented).accessibilityIdentifier("feed-comment-expression-mode")
            }
            ScrollView {
                if !allowsStickers || mode == 0 {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
                        ForEach(Array(emoji.enumerated()), id: \.offset) { index, value in
                            Button { onEmoji(value); dismiss() } label: {
                                Text(value).font(.system(size: 30)).frame(minWidth: 48, minHeight: 48)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(copy.text("Добавить \(value)", "Insert \(value)"))
                            .accessibilityIdentifier("feed-comment-emoji-\(index)")
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 14) {
                        ForEach(FeedCommentSticker.allCases) { sticker in
                            Button { onSticker(sticker); dismiss() } label: {
                                VStack(spacing: 4) {
                                    FeedCommentStickerView(sticker: sticker, size: 82)
                                    Text(copy.sticker(sticker)).font(.caption).foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(copy.text("Выбрать стикер: \(copy.sticker(sticker))", "Choose sticker: \(copy.sticker(sticker))"))
                            .accessibilityIdentifier("feed-comment-sticker-\(sticker.id)")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 26).padding(.bottom, 16)
        .background { FeedFormBackground() }
        .presentationDetents([.height(360), .large])
        .presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-comment-expression-picker")
    }
}
