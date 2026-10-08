import Foundation
import NexusDesignSystem
import NexusDomain
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// Short, semantic feedback for direct message interactions.
///
/// Generators are created lazily and reused, matching the capture haptic
/// infrastructure without coupling reaction and transport events to the
/// recorder's state machine.
@MainActor
final class MessageInteractionHapticEngine {
#if canImport(UIKit)
    private var selectionGenerator: UISelectionFeedbackGenerator?
    private var softGenerator: UIImpactFeedbackGenerator?
    private var rigidGenerator: UIImpactFeedbackGenerator?
    private var mediumGenerator: UIImpactFeedbackGenerator?
#endif

    func prepare() {
#if canImport(UIKit)
        let selection = selectionGenerator ?? UISelectionFeedbackGenerator()
        let soft = softGenerator ?? UIImpactFeedbackGenerator(style: .soft)
        let rigid = rigidGenerator ?? UIImpactFeedbackGenerator(style: .rigid)
        let medium = mediumGenerator ?? UIImpactFeedbackGenerator(style: .medium)
        selectionGenerator = selection
        softGenerator = soft
        rigidGenerator = rigid
        mediumGenerator = medium
        selection.prepare()
        soft.prepare()
        rigid.prepare()
        medium.prepare()
#endif
    }

    func play(_ event: MessageInteractionHapticEvent) {
#if canImport(UIKit)
        prepare()
        switch event {
        case .reactionAdded:
            softGenerator?.impactOccurred(intensity: 0.72)
        case .reactionRemoved:
            selectionGenerator?.selectionChanged()
        case .contextOpened:
            rigidGenerator?.impactOccurred(intensity: 0.55)
        case .retryRequested:
            mediumGenerator?.impactOccurred(intensity: 0.58)
        case .navigation:
            selectionGenerator?.selectionChanged()
        case .dismissThreshold:
            rigidGenerator?.impactOccurred(intensity: 0.62)
        case .messageSent:
            softGenerator?.impactOccurred(intensity: 0.82)
        case .replyTriggered:
            rigidGenerator?.impactOccurred(intensity: 0.54)
        }
#else
        _ = event
#endif
    }
}

/// Text renderer for message bodies that keeps detection work outside
/// `body` and preserves the system's Dynamic Type and link-opening behavior.
struct MessageRichTextView: View {
    private let text: String
    private let attributedText: AttributedString
    private let textColor: Color
    private let linkColor: Color
    private let font: Font
    private let onOpenURL: ((URL) -> OpenURLAction.Result)?

    init(
        text: String,
        textColor: Color,
        linkColor: Color,
        font: Font = .body,
        onOpenURL: ((URL) -> OpenURLAction.Result)? = nil
    ) {
        self.text = text
        attributedText = MessageDetectedText.attributedString(for: text)
        self.textColor = textColor
        self.linkColor = linkColor
        self.font = font
        self.onOpenURL = onOpenURL
    }

    var body: some View {
        Text(attributedText)
            .font(font)
            .foregroundStyle(textColor)
            .tint(linkColor)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    onOpenURL?(url) ?? .systemAction
                }
            )
            .accessibilityLabel(text)
    }
}

/// A local summary, not scraped metadata. No request is made until the user
/// opens the link, and credentials/query tokens are never repeated in the card.
struct MessageLinkPresentation: Equatable {
    let url: URL
    let domain: String
    let path: String?
    let isStandalone: Bool

    static func first(in text: String) -> Self? {
        for match in MessageDataDetector.shared.matches(in: text) {
            let url = match.url
            guard let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  url.user == nil, url.password == nil,
                  let host = url.host, !host.isEmpty,
                  let range = Range(match.range, in: text)
            else { continue }
            let encodedPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
            let path = encodedPath.removingPercentEncoding ?? encodedPath
            let readablePath = path.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0)
                    && $0.properties.generalCategory != .format
            }.map(String.init).joined()
                .split(separator: "/", omittingEmptySubsequences: true)
                .joined(separator: " / ")
            return Self(
                url: url,
                domain: host.lowercased(),
                path: readablePath.isEmpty ? nil : String(readablePath.prefix(180)),
                isStandalone: text.trimmingCharacters(in: .whitespacesAndNewlines)
                    == String(text[range])
            )
        }
        return nil
    }
}

struct MessageTextAndLinkPreview: View {
    let text: String
    let textColor: Color
    let accent: Color
    let background: Color
    let font: Font
    private let link: MessageLinkPresentation?

    init(text: String, textColor: Color, accent: Color,
         background: Color, font: Font = .body) {
        self.text = text
        self.textColor = textColor
        self.accent = accent
        self.background = background
        self.font = font
        link = MessageLinkPresentation.first(in: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if link?.isStandalone != true {
                MessageRichTextView(text: text, textColor: textColor,
                                    linkColor: accent, font: font)
            }
            if let link {
                Link(destination: link.url) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(link.domain)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            if let path = link.path {
                                Text(path)
                                    .font(.caption)
                                    .foregroundStyle(textColor)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                    }
                    .padding(.leading, 11)
                    .overlay(alignment: .leading) {
                        Capsule().fill(accent).frame(width: 3)
                    }
                    .padding(8)
                    .frame(minHeight: NexusControlMetric.minimumTouch)
                    .background(background, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("message-link-preview")
            }
        }
    }
}

/// Compact in-bubble reference to the message being replied to.
struct ReplyPreviewView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var thumbnailSize: CGFloat = 32
    let author: String
    let preview: String
    let thumbnailURL: URL?
    let accentColor: Color
    let authorColor: Color
    let textColor: Color
    let thumbnailPlaceholderColor: Color
    let thumbnailIconColor: Color
    let backgroundColor: Color?
    let accessibilityHint: String
    let onTap: (() -> Void)?

    init(
        author: String,
        preview: String,
        thumbnailURL: URL? = nil,
        accentColor: Color,
        authorColor: Color,
        textColor: Color,
        thumbnailPlaceholderColor: Color,
        thumbnailIconColor: Color,
        backgroundColor: Color? = nil,
        accessibilityHint: String =
            MessagePresentationCopy.openOriginalMessage,
        onTap: (() -> Void)?
    ) {
        self.author = author
        self.preview = preview
        self.thumbnailURL = thumbnailURL
        self.accentColor = accentColor
        self.authorColor = authorColor
        self.textColor = textColor
        self.thumbnailPlaceholderColor = thumbnailPlaceholderColor
        self.thumbnailIconColor = thumbnailIconColor
        self.backgroundColor = backgroundColor
        self.accessibilityHint = accessibilityHint
        self.onTap = onTap
    }

    @ViewBuilder
    var body: some View {
        if let onTap {
            Button(action: onTap) {
                previewSurface
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(author), \(preview)")
            .accessibilityHint(accessibilityHint)
            .accessibilityIdentifier("message-reply-preview")
        } else {
            previewSurface
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(author), \(preview)")
        }
    }

    private var previewSurface: some View {
        previewContent
            // Keep the whole tinted quote, including its padding, inside the
            // button's label. Static unstyled previews keep their old sizing.
            .padding(.horizontal, backgroundColor == nil ? 0 : 8)
            .padding(.vertical, backgroundColor == nil ? 0 : 7)
            .frame(
                minWidth: onTap == nil ? 0 : NexusControlMetric.minimumTouch,
                minHeight: onTap != nil || backgroundColor != nil
                    ? NexusControlMetric.minimumTouch : 0,
                alignment: .leading
            )
            .background {
                if let backgroundColor {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(backgroundColor)
                }
            }
            .contentShape(Rectangle())
    }

    private var previewContent: some View {
        HStack(alignment: .top, spacing: 6) {
            if let thumbnailURL {
                thumbnail(url: thumbnailURL)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(author)
                    .font(.system(size: textSize, weight: .semibold))
                    .foregroundStyle(authorColor)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                Text(preview)
                    .font(.system(size: textSize))
                    .foregroundStyle(textColor)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.leading, 9)
        .overlay(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(accentColor)
                .frame(width: 3)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 1)
        }
        .contentShape(Rectangle())
    }

    private func thumbnail(url: URL) -> some View {
        NexusRemoteImage(
            url: url,
            targetSize: CGSize(
                width: min(56, thumbnailSize),
                height: min(56, thumbnailSize)
            )
        ) { phase in
            switch phase {
            case let .success(image):
                image
                    .resizable()
                    .scaledToFill()
            case .empty, .failure:
                thumbnailPlaceholderColor
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(thumbnailIconColor)
                    }
            }
        }
        .frame(
            width: min(56, thumbnailSize),
            height: min(56, thumbnailSize)
        )
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Lightweight forwarding attribution that sits above message content.
struct ForwardedMessageHeader: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 14
    let prefix: String
    let sourceName: String?
    let accentColor: Color
    let secondaryColor: Color

    init(
        prefix: String = MessagePresentationCopy.forwardedFrom,
        sourceName: String? = nil,
        accentColor: Color,
        secondaryColor: Color
    ) {
        self.prefix = prefix
        self.sourceName = sourceName
        self.accentColor = accentColor
        self.secondaryColor = secondaryColor
    }

    var body: some View {
        forwardedLabel
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            sourceName.map { "\(prefix) \($0)" } ?? prefix
        )
    }

    @ViewBuilder
    private var forwardedLabel: some View {
        if let sourceName, !sourceName.isEmpty {
            (
                Text(prefix + " ")
                    .foregroundColor(secondaryColor)
                + Text(sourceName)
                    .foregroundColor(accentColor)
                    .fontWeight(.semibold)
            )
            .font(.system(size: textSize))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
            .multilineTextAlignment(.leading)
        } else {
            Text(prefix)
                .font(.system(size: textSize, weight: .semibold))
                .foregroundStyle(accentColor)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                .multilineTextAlignment(.leading)
        }
    }
}

/// Timestamp and outgoing transport state kept on one compact baseline.
struct MessageMetaView: View {
    @Environment(\.locale) private var locale
    let timestamp: Date
    let deliveryState: MessageDeliveryState
    let isOutgoing: Bool
    let timestampColor: Color
    let statusColor: Color
    let readStatusColor: Color
    let errorColor: Color
    let labels: MessageDeliveryStatusLabels
    let onRetry: () -> Void

    init(
        timestamp: Date,
        deliveryState: MessageDeliveryState,
        isOutgoing: Bool,
        timestampColor: Color,
        statusColor: Color,
        readStatusColor: Color,
        errorColor: Color,
        labels: MessageDeliveryStatusLabels = .localized,
        onRetry: @escaping () -> Void
    ) {
        self.timestamp = timestamp
        self.deliveryState = deliveryState
        self.isOutgoing = isOutgoing
        self.timestampColor = timestampColor
        self.statusColor = statusColor
        self.readStatusColor = readStatusColor
        self.errorColor = errorColor
        self.labels = labels
        self.onRetry = onRetry
    }

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            Text(timestamp, format: .dateTime.hour().minute().locale(locale))
                .font(.caption2.weight(.regular))
                .foregroundStyle(timestampColor)
                .monospacedDigit()

            if isOutgoing {
                MessageDeliveryStatusView(
                    state: deliveryState,
                    tintColor: statusColor,
                    readTintColor: readStatusColor,
                    errorColor: errorColor,
                    labels: labels,
                    onRetry: onRetry
                )
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

/// Compact delivery state with an interactive retry failure state.
struct MessageDeliveryStatusView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var statusScale: CGFloat = 1
    @State private var haptics = MessageInteractionHapticEngine()

    let state: MessageDeliveryState
    let tintColor: Color
    let readTintColor: Color
    let errorColor: Color
    let labels: MessageDeliveryStatusLabels
    let onRetry: () -> Void

    init(
        state: MessageDeliveryState,
        tintColor: Color,
        readTintColor: Color,
        errorColor: Color,
        labels: MessageDeliveryStatusLabels = .localized,
        onRetry: @escaping () -> Void
    ) {
        self.state = state
        self.tintColor = tintColor
        self.readTintColor = readTintColor
        self.errorColor = errorColor
        self.labels = labels
        self.onRetry = onRetry
    }

    var body: some View {
        let presentation = ConversationPresentation.deliveryIndicator(
            for: state
        )

        ZStack {
            switch presentation.kind {
            case .pending:
                Image(systemName: "clock")
                    .font(.system(size: 10 * statusScale, weight: .medium))
                    .foregroundStyle(tintColor)
                    .frame(width: 13 * statusScale, height: 11 * statusScale)
                    .accessibilityLabel(labels.pending)
            case .submitting:
                Image(systemName: "arrow.up.circle")
                    .font(.system(size: 11 * statusScale, weight: .semibold))
                    .foregroundStyle(tintColor)
                    .frame(width: 13 * statusScale, height: 11 * statusScale)
                    .accessibilityLabel(labels.sending)
            case .accepted, .delivered, .read:
                MessageDeliveryCheckmarks(
                    count: presentation.checkmarkCount,
                    color: presentation.isReadTinted
                        ? readTintColor
                        : tintColor
                )
                .accessibilityLabel(
                    labels.label(for: presentation.kind)
                )
            case .retry:
                Button {
                    haptics.play(.retryRequested)
                    onRetry()
                } label: {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(errorColor)
                        .frame(width: 18, height: 18)
                        .frame(
                            width: NexusControlMetric.minimumTouch,
                            height: NexusControlMetric.minimumTouch
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(!presentation.isRetryInteractive)
                .accessibilityLabel(labels.retry)
                .accessibilityIdentifier("message-retry-button")
            case .hidden:
                EmptyView()
            }
        }
        // Passive indicators remain compact. A failed message reserves its
        // actual touch footprint in the footer instead of overlapping the
        // timestamp, message text, or another action with negative padding.
        .frame(
            width: presentation.kind == .retry
                ? NexusControlMetric.minimumTouch : 17 * statusScale,
            height: presentation.kind == .retry
                ? NexusControlMetric.minimumTouch : 12 * statusScale
        )
        // Keep all checkmark states in the same identity so accepted →
        // delivered → read can morph in place. Other transport states still
        // replace one compact glyph with another.
        .id(motionIdentity(for: presentation.kind))
        .transition(
            reduceMotion
                ? .opacity
                : NexusMotion.popTransition(reduceMotion: false)
        )
        .animation(
            reduceMotion
                ? nil
                : .spring(response: 0.24, dampingFraction: 0.86),
            value: state.rawValue
        )
    }

    private func motionIdentity(
        for kind: ConversationDeliveryIndicatorKind
    ) -> String {
        switch kind {
        case .accepted, .delivered, .read:
            "checkmarks"
        case .pending:
            "pending"
        case .submitting:
            "submitting"
        case .retry:
            "retry"
        case .hidden:
            "hidden"
        }
    }
}

struct MessageDeliveryStatusLabels: Equatable, Sendable {
    let pending: String
    let sending: String
    let sent: String
    let delivered: String
    let read: String
    let retry: String

    static var localized: MessageDeliveryStatusLabels {
        if MessagePresentationCopy.usesRussian {
            MessageDeliveryStatusLabels(
                pending: "В очереди",
                sending: "Отправляется",
                sent: "Отправлено",
                delivered: "Доставлено",
                read: "Прочитано",
                retry: "Повторить отправку"
            )
        } else {
            MessageDeliveryStatusLabels(
                pending: "Queued",
                sending: "Sending",
                sent: "Sent",
                delivered: "Delivered",
                read: "Read",
                retry: "Retry send"
            )
        }
    }

    func label(
        for kind: ConversationDeliveryIndicatorKind
    ) -> String {
        switch kind {
        case .pending:
            pending
        case .submitting:
            sending
        case .accepted:
            sent
        case .delivered:
            delivered
        case .read:
            read
        case .retry:
            retry
        case .hidden:
            ""
        }
    }
}

struct ReactionBarPalette {
    let foreground: Color
    let selectedForeground: Color
    let background: Color
    let selectedBackground: Color
    let border: Color
    let selectedBorder: Color
}

/// Compact reaction chips that wrap without per-row geometry readers.
struct ReactionBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption) private var scaledChipHeight =
        NexusMessageMetrics.reactionHeight
    @ScaledMetric(relativeTo: .caption) private var scaledHorizontalPadding = 8
    @ScaledMetric(relativeTo: .body) private var emojiSize: CGFloat = 16
    @ScaledMetric(relativeTo: .body) private var countSize: CGFloat = 13
    @State private var haptics = MessageInteractionHapticEngine()

    let reactions: [MessageReaction]
    let isOutgoing: Bool
    let isToggleEnabled: Bool
    let palette: ReactionBarPalette
    let onToggle: (MessageReaction) -> Void
    let onLongPress: (MessageReaction) -> Void
    let burstEmoji: String?
    let burstGeneration: UInt64

    init(
        reactions: [MessageReaction],
        isOutgoing: Bool,
        isToggleEnabled: Bool,
        palette: ReactionBarPalette,
        onToggle: @escaping (MessageReaction) -> Void,
        onLongPress: @escaping (MessageReaction) -> Void,
        burstEmoji: String? = nil,
        burstGeneration: UInt64 = 0
    ) {
        self.reactions = reactions
        self.isOutgoing = isOutgoing
        self.isToggleEnabled = isToggleEnabled
        self.palette = palette
        self.onToggle = onToggle
        self.onLongPress = onLongPress
        self.burstEmoji = burstEmoji
        self.burstGeneration = burstGeneration
    }

    private var visibleReactions: [MessageReaction] {
        reactions.filter { $0.count > 0 }
    }

    var body: some View {
        MessageReactionWrappingLayout(
            horizontalSpacing: 4,
            verticalSpacing: 4,
            alignment: isOutgoing ? .trailing : .leading
        ) {
            ForEach(visibleReactions) { reaction in
                reactionChip(reaction)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : NexusMotion.popTransition(
                                reduceMotion: false,
                                anchor: isOutgoing
                                    ? .bottomTrailing : .bottomLeading
                            )
                    )
            }
        }
        .animation(reactionAnimation, value: visibleReactions)
        .frame(
            maxWidth: .infinity,
            alignment: isOutgoing ? .trailing : .leading
        )
        .accessibilityElement(children: .contain)
    }

    private func reactionChip(_ reaction: MessageReaction) -> some View {
        reactionChipSurface(reaction)
            // Keep the capsule itself compact while each wrapping-layout cell
            // exposes a non-overlapping 44 × 44 pt finger target.
            .padding(.vertical, reactionHitPadding)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule(style: .continuous))
            .gesture(reactionGesture(for: reaction))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(reaction.emoji), \(reaction.count.formatted())"
            )
            .accessibilityValue(
                reaction.isMine
                    ? MessagePresentationCopy.selected(locale: locale)
                    : ""
            )
            .accessibilityHint(
                MessagePresentationCopy.reactionToggleHint(
                    isMine: reaction.isMine,
                    locale: locale
                )
            )
            .accessibilityAddTraits(
                reaction.isMine
                    ? [.isButton, .isSelected]
                    : .isButton
            )
            .disabled(!isToggleEnabled)
            .accessibilityAction {
                guard isToggleEnabled else { return }
                toggle(reaction)
            }
            .accessibilityAction(
                named: Text(
                    MessagePresentationCopy.reactionDetails(locale: locale)
                )
            ) {
                guard isToggleEnabled else { return }
                openDetails(for: reaction)
            }
    }

    private var reactionHitPadding: CGFloat {
        max(0, (44 - reactionChipHeight) / 2)
    }

    private func reactionChipSurface(
        _ reaction: MessageReaction
    ) -> some View {
        HStack(spacing: 3) {
            Text(reaction.emoji)
                .font(.system(size: emojiSize))
            Text(reaction.count.formatted())
                .font(.system(size: countSize, weight: .medium).monospacedDigit())
                .contentTransition(
                    reduceMotion ? .identity : .numericText()
                )
        }
        .foregroundStyle(
            reaction.isMine
                ? palette.selectedForeground
                : palette.foreground
        )
        .padding(.horizontal, reactionHorizontalPadding)
        .frame(height: reactionChipHeight)
        .background(
            reaction.isMine
                ? palette.selectedBackground
                : palette.background,
            in: Capsule(style: .continuous)
        )
        .overlay {
            Capsule(style: .continuous)
                .stroke(
                    reaction.isMine
                        ? palette.selectedBorder
                        : palette.border,
                    lineWidth: 0.5
                )
        }
        .overlay {
            if burstEmoji == reaction.emoji, !reduceMotion {
                MessageReactionBurstView(emoji: reaction.emoji)
                    .id(burstGeneration)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func reactionGesture(
        for reaction: MessageReaction
    ) -> some Gesture {
        LongPressGesture(minimumDuration: 0.36)
            .exclusively(before: TapGesture())
            .onEnded { result in
                guard isToggleEnabled else { return }
                switch result {
                case .first(true):
                    openDetails(for: reaction)
                case .second:
                    toggle(reaction)
                case .first(false):
                    break
                }
            }
    }

    private func toggle(_ reaction: MessageReaction) {
        guard isToggleEnabled else { return }
        haptics.play(
            MessageInteractionHapticPolicy.reactionToggle(for: reaction)
        )
        withAnimation(reactionAnimation) {
            onToggle(reaction)
        }
    }

    private func openDetails(for reaction: MessageReaction) {
        guard isToggleEnabled else { return }
        haptics.play(.contextOpened)
        onLongPress(reaction)
    }

    private var reactionAnimation: Animation? {
        reduceMotion
            ? nil
            : .spring(response: 0.24, dampingFraction: 0.84)
    }

    private var reactionChipHeight: CGFloat {
        // Large Text may need a chip taller than the regular 44 pt target.
        // Keeping a fixed ceiling would clip the actual emoji/count glyphs.
        max(NexusMessageMetrics.reactionHeight, scaledChipHeight,
            emojiSize + 8, countSize + 10)
    }

    private var reactionHorizontalPadding: CGFloat {
        min(12, max(8, scaledHorizontalPadding))
    }
}

private struct MessageDeliveryCheckmarks: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var scale: CGFloat = 1

    let count: Int
    let color: Color

    var body: some View {
        let visibleCount = min(max(count, 0), 2)

        MessageDeliveryCheckmarkShape(
            secondCheckmarkProgress: visibleCount == 2 ? 1 : 0
        )
            .stroke(
                color,
                style: StrokeStyle(
                    lineWidth: 1.4 * scale,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: 16 * scale, height: 8.5 * scale)
            .frame(width: 17 * scale, height: 11 * scale)
            .offset(y: 0.5 * scale)
            .fixedSize()
            .animation(
                reduceMotion
                    ? nil
                    : .spring(response: 0.22, dampingFraction: 0.86),
                value: visibleCount
            )
            .accessibilityElement(children: .ignore)
    }
}

/// Two slim, overlapping vector ticks matching the Nexus read-receipt glyph.
/// The drawing stays sharp at every display scale and does not rely on a text
/// glyph whose spacing can change between iOS versions.
private struct MessageDeliveryCheckmarkShape: Shape {
    var secondCheckmarkProgress: CGFloat

    var animatableData: CGFloat {
        get { secondCheckmarkProgress }
        set { secondCheckmarkProgress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else {
            return Path()
        }

        let scaleX = rect.width / 13
        let scaleY = rect.height / 7

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.minX + x * scaleX,
                y: rect.minY + y * scaleY
            )
        }

        var path = Path()

        // The second tick is always part of the path topology. At zero it is
        // collapsed into the primary tick's starting point, allowing SwiftUI
        // to interpolate a true one-to-two checkmark morph.
        let progress = min(1, max(0, secondCheckmarkProgress))
        let collapsed = CGPoint(x: 5.45, y: 3.4)
        func interpolatedPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            point(
                collapsed.x + (x - collapsed.x) * progress,
                collapsed.y + (y - collapsed.y) * progress
            )
        }
        path.move(to: interpolatedPoint(0.6, 3.4))
        path.addLine(to: interpolatedPoint(2.55, 5.4))
        path.addLine(to: interpolatedPoint(7.4, 0.65))

        path.move(to: point(5.45, 3.4))
        path.addLine(to: point(7.4, 5.4))
        path.addLine(to: point(12.35, 0.65))

        return path
    }
}

/// A short, compositor-only acknowledgement for a newly added reaction.
/// Particles run once per explicit generation and never create an idle loop.
private struct MessageReactionBurstView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false

    let emoji: String

    private let destinations: [CGSize] = [
        CGSize(width: -14, height: -18),
        CGSize(width: 0, height: -23),
        CGSize(width: 15, height: -16),
        CGSize(width: -18, height: -5),
        CGSize(width: 18, height: -2),
    ]

    var body: some View {
        ZStack {
            ForEach(Array(destinations.enumerated()), id: \.offset) {
                index,
                destination in
                Text(emoji)
                    .font(.system(size: index.isMultiple(of: 2) ? 9 : 8))
                    .scaleEffect(isExpanded ? 0.58 : 0.92)
                    .offset(
                        x: isExpanded ? destination.width : 0,
                        y: isExpanded ? destination.height : 0
                    )
                    .opacity(isExpanded ? 0 : 0.88)
            }
        }
        .frame(width: 28, height: 28)
        .onAppear {
            guard !reduceMotion else {
                isExpanded = true
                return
            }
            withAnimation(.easeOut(duration: 0.46)) {
                isExpanded = true
            }
        }
    }
}

private enum MessageReactionLayoutAlignment {
    case leading
    case trailing
}

private struct MessageReactionWrappingLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat
    let alignment: MessageReactionLayoutAlignment

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let availableWidth = finiteWidth(proposal.width)
        let rows = rows(for: subviews, availableWidth: availableWidth)
        let width = rows.map(\.width).max() ?? 0
        let contentHeight = rows.reduce(CGFloat.zero) {
            $0 + $1.height
        }
        let spacingHeight = CGFloat(max(0, rows.count - 1))
            * verticalSpacing

        return CGSize(
            width: availableWidth.isFinite
                ? min(width, availableWidth)
                : width,
            height: contentHeight + spacingHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let rows = rows(
            for: subviews,
            availableWidth: max(0, bounds.width)
        )
        var y = bounds.minY

        for row in rows {
            var x: CGFloat
            switch alignment {
            case .leading:
                x = bounds.minX
            case .trailing:
                x = bounds.maxX - row.width
            }

            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(
                        x: x,
                        y: y + (row.height - item.size.height) / 2
                    ),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private func rows(
        for subviews: Subviews,
        availableWidth: CGFloat
    ) -> [MessageReactionLayoutRow] {
        var result: [MessageReactionLayoutRow] = []
        var current = MessageReactionLayoutRow()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let proposedWidth = current.items.isEmpty
                ? size.width
                : current.width + horizontalSpacing + size.width

            if !current.items.isEmpty,
               availableWidth.isFinite,
               proposedWidth > availableWidth
            {
                result.append(current)
                current = MessageReactionLayoutRow()
            }

            current.append(
                MessageReactionLayoutItem(index: index, size: size),
                horizontalSpacing: horizontalSpacing
            )
        }

        if !current.items.isEmpty {
            result.append(current)
        }
        return result
    }

    private func finiteWidth(_ proposedWidth: CGFloat?) -> CGFloat {
        guard let proposedWidth, proposedWidth.isFinite else {
            return .infinity
        }
        return max(0, proposedWidth)
    }
}

private struct MessageReactionLayoutItem {
    let index: Int
    let size: CGSize
}

private struct MessageReactionLayoutRow {
    private(set) var items: [MessageReactionLayoutItem] = []
    private(set) var width: CGFloat = 0
    private(set) var height: CGFloat = 0

    mutating func append(
        _ item: MessageReactionLayoutItem,
        horizontalSpacing: CGFloat
    ) {
        if !items.isEmpty {
            width += horizontalSpacing
        }
        items.append(item)
        width += item.size.width
        height = max(height, item.size.height)
    }
}

private enum MessageDetectedText {
    static func attributedString(for text: String) -> AttributedString {
        var attributed = AttributedString(text)

        for match in MessageDataDetector.shared.matches(in: text) {
            guard
                let sourceRange = Range(match.range, in: text),
                let lowerBound = AttributedString.Index(
                    sourceRange.lowerBound,
                    within: attributed
                ),
                let upperBound = AttributedString.Index(
                    sourceRange.upperBound,
                    within: attributed
                )
            else {
                continue
            }
            attributed[lowerBound..<upperBound].link = match.url
        }
        return attributed
    }
}

private struct MessageDetectedLink: Sendable {
    let range: NSRange
    let url: URL
}

/// `NSDataDetector` is serialized behind a lock and its bounded result cache
/// avoids repeating Foundation parsing as SwiftUI recreates visible rows.
private final class MessageDataDetector: @unchecked Sendable {
    static let shared = MessageDataDetector()

    private static let maximumCacheEntries = 512

    private let detector: NSDataDetector?
    private let lock = NSLock()
    private var cache: [String: [MessageDetectedLink]] = [:]
    private var insertionOrder: [String] = []

    private init() {
        let types = NSTextCheckingResult.CheckingType.link.rawValue
            | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
        detector = try? NSDataDetector(types: types)
    }

    func matches(in text: String) -> [MessageDetectedLink] {
        lock.lock()
        defer { lock.unlock() }

        if let cached = cache[text] {
            return cached
        }

        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = detector?.matches(
            in: text,
            options: [],
            range: fullRange
        ).compactMap { result -> MessageDetectedLink? in
            let url: URL?
            switch result.resultType {
            case .link:
                url = result.url
            case .phoneNumber:
                url = result.phoneNumber.flatMap(Self.phoneURL)
            default:
                url = nil
            }
            guard let url else { return nil }
            return MessageDetectedLink(range: result.range, url: url)
        } ?? []

        cache[text] = matches
        insertionOrder.append(text)
        trimCacheIfNeeded()
        return matches
    }

    private static func phoneURL(_ value: String) -> URL? {
        let canonical = value.filter {
            $0.isWholeNumber || $0 == "+"
        }
        guard canonical.contains(where: \.isWholeNumber) else {
            return nil
        }
        return URL(string: "tel:\(canonical)")
    }

    private func trimCacheIfNeeded() {
        let overflow = insertionOrder.count - Self.maximumCacheEntries
        guard overflow > 0 else { return }

        for key in insertionOrder.prefix(overflow) {
            cache.removeValue(forKey: key)
        }
        insertionOrder.removeFirst(overflow)
    }
}

private enum MessagePresentationCopy {
    static var usesRussian: Bool {
        usesRussian(locale: .current)
    }

    static func usesRussian(locale: Locale) -> Bool {
        locale.language.languageCode?.identifier == "ru"
    }

    static var forwardedFrom: String {
        usesRussian ? "Переслано от" : "Forwarded from"
    }

    static var openOriginalMessage: String {
        usesRussian
            ? "Открыть исходное сообщение"
            : "Open original message"
    }

    static func selected(locale: Locale) -> String {
        usesRussian(locale: locale) ? "Выбрано" : "Selected"
    }

    static func reactionDetails(locale: Locale) -> String {
        usesRussian(locale: locale) ? "Действия с сообщением" : "Message actions"
    }

    static func reactionToggleHint(
        isMine: Bool,
        locale: Locale
    ) -> String {
        if usesRussian(locale: locale) {
            return isMine ? "Убрать реакцию" : "Добавить реакцию"
        }
        return isMine ? "Remove reaction" : "Add reaction"
    }
}
