import Foundation
import ImageIO
import NexusDesignSystem
import SwiftUI

typealias FeedTimestamp = NexusRelativeTimestamp

/// Feed sheets use the same quiet grouped surfaces as native settings.
/// Glass is reserved for navigation and floating controls above content.
enum FeedSurface {
    static func canvas(_ scheme: ColorScheme) -> Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(white: scheme == .dark ? 0.04 : 0.95)
        #endif
    }

    static func group(_ scheme: ColorScheme) -> Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(white: scheme == .dark ? 0.11 : 1)
        #endif
    }
}

struct FeedFormBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        FeedSurface.canvas(colorScheme).ignoresSafeArea().accessibilityHidden(true)
    }
}

/// Register the real Feed controls with the same system scroll-edge treatment
/// used by the conversation timeline. The scroll view keeps one identity while
/// its controls and their measured safe-area space change.
struct FeedTimelineChrome<Top: View, Bottom: View>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let top: Top
    let bottom: Bottom

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content
                .scrollEdgeEffectStyle(reduceTransparency || contrast == .increased ? .hard : .soft,
                                       for: [.top, .bottom])
                .safeAreaBar(edge: .top, spacing: 0) { top }
                .safeAreaBar(edge: .bottom, spacing: 0) { bottom }
        } else {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    top.background { FeedScrollEdgeMaterial(edge: .top) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottom.background { FeedScrollEdgeMaterial(edge: .bottom) }
                }
        }
    }
}

/// Older systems use a feathered material under the controls. The material is
/// masked instead of blurring every scrolling row, keeping text and photos sharp
/// in the reading area and avoiding an offscreen render of the entire timeline.
private struct FeedScrollEdgeMaterial: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let edge: VerticalEdge

    var body: some View {
        Rectangle()
            .fill(.regularMaterial)
            .mask {
                if reduceTransparency || contrast == .increased {
                    Rectangle()
                } else {
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.72),
                        .init(color: .clear, location: 1)
                    ], startPoint: edge == .top ? .top : .bottom,
                       endPoint: edge == .top ? .bottom : .top)
                }
            }
            .padding(edge == .top ? .bottom : .top, -24)
            .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct FeedGroupedPanel<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .background(FeedSurface.group(colorScheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct FeedFormStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background { FeedFormBackground() }
            .scrollDismissesKeyboard(.interactively)
    }
}

extension View {
    func feedFormStyle() -> some View { modifier(FeedFormStyle()) }
}

struct FeedIconButton: View {
    let title: String
    let symbol: String
    var accent: Color = .primary
    var identifier = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            NexusLiquidOrb {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 48, height: 48)
            }
            .contentShape(Circle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityIdentifier(identifier)
    }
}

struct FeedPillButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    var symbol: String?
    var isSelected = false
    var isProminent = false
    var identifier = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isProminent {
                    label.background(colorScheme == .dark ? Color.white : .black, in: Capsule())
                } else if isSelected {
                    label.background(Color.primary.opacity(0.09), in: Capsule())
                } else {
                    NexusLiquidCapsule(isInteractive: true) { label }
                }
            }
            .overlay {
                Capsule().stroke(Color.primary.opacity(isProminent ? 0 : 0.06), lineWidth: 1)
            }
            .contentShape(Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var label: some View {
        HStack(spacing: 7) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).accessibilityHidden(true)
            }
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(isProminent ? (colorScheme == .dark ? Color.black : .white) : .primary)
        .padding(.horizontal, 15)
        .frame(minHeight: 48)
    }
}

public struct FeedAvatarView: View {
    private let name: String
    private let identity: String
    private let size: CGFloat
    private let isSavedMessages: Bool

    // Top and bottom sRGB stops used by the circular placeholders in the chat list.
    private static let savedMessagesColors: (UInt32, UInt32) = (0x72d5fd, 0x2a9ef1)
    private static let palette: [(UInt32, UInt32)] = [
        (0xff885e, 0xff516a), (0xffcd6a, 0xffa85c), (0x82b1ff, 0x665fff),
        (0xa0de7e, 0x54cb68), (0x00fcfd, 0x4acccd), savedMessagesColors,
        (0xe0a2f3, 0xd669ed)
    ]

    public init(name: String, identity: String, size: CGFloat = 42, isSavedMessages: Bool = false) {
        self.isSavedMessages = isSavedMessages
        self.name = name
        self.identity = identity
        self.size = size
    }

    init(post: FeedPost, authorOnly: Bool = false, size: CGFloat = 42) {
        if !authorOnly, let community = post.community, !community.name.isEmpty {
            self.init(name: community.name, identity: community.id, size: size)
        } else {
            self.init(name: post.author.name, identity: post.author.id, size: size)
        }
    }

    public var body: some View {
        let stops = isSavedMessages ? Self.savedMessagesColors : Self.palette[paletteIndex]
        Circle()
            .fill(LinearGradient(colors: [Self.color(stops.0), Self.color(stops.1)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay {
                if isSavedMessages {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: size * 0.45, weight: .bold))
                } else {
                    Text(initial)
                        .font(.system(size: floor(size * 26 / 60), weight: .bold, design: .rounded))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .accessibilityHidden(true)
    }

    private var initial: String {
        guard let first = name.first(where: { !$0.isWhitespace }) else { return "N" }
        return String(first.uppercased().prefix(1))
    }

    private var paletteIndex: Int {
        // Swift's Hasher is randomized on each launch. Keep an account or channel's
        // color stable across relaunches, title changes and posts in different topics.
        let hash = identity.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        return Int(hash % UInt32(Self.palette.count))
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255, opacity: 1)
    }
}

struct FeedEmptyView: View {
    let title: String
    let message: String
    var symbol = "sparkles"
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        FeedGroupedPanel {
            VStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 32, weight: .regular))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title).font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    FeedPillButton(title: actionTitle, isProminent: true, action: action)
                }
            }
            .multilineTextAlignment(.center)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }
}

struct FeedSectionHeading: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FeedLocalImageView: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var maximumPixelSize = 960
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.08))
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed || url == nil {
                Image(systemName: "photo")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().tint(NexusColor.loadingIndicator)
            }
        }
        .clipped()
        .task(id: ImageRequest(url: url, maximumPixelSize: maximumPixelSize)) {
            image = nil
            failed = false
            guard let url else { return }
            do {
                let result = try await FeedUIThumbnailCache.shared.image(at: url, maximumPixelSize: maximumPixelSize)
                guard !Task.isCancelled else { return }
                image = result
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
        .onDisappear { image = nil }
    }

    private struct ImageRequest: Equatable {
        let url: URL?
        let maximumPixelSize: Int
    }
}

/// Decoding and file reads are isolated from the main actor. Every image has
/// a fixed pixel budget and the cache has a total decoded-memory limit.
private actor FeedUIThumbnailCache {
    static let shared = FeedUIThumbnailCache()
    private let cache: NSCache<NSString, ImageBox> = {
        let result = NSCache<NSString, ImageBox>()
        result.countLimit = 20
        result.totalCostLimit = 40 * 1_024 * 1_024
        return result
    }()

    func image(at url: URL, maximumPixelSize: Int) throws -> CGImage {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        // The full-photo sheet gets a larger bounded thumbnail without making
        // every scrolling card decode at that resolution or bypassing the cache.
        let pixelSize = max(1, min(maximumPixelSize, 1_600))
        let key = "\(pixelSize):\(url.absoluteString)" as NSString
        if let image = cache.object(forKey: key) { return image.value }
        try Task.checkCancellation()
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= 12 * 1_024 * 1_024,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixelSize,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        cache.setObject(ImageBox(image), forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    private final class ImageBox: NSObject {
        let value: CGImage
        init(_ value: CGImage) { self.value = value }
    }
}
