import Foundation
import ImageIO
import NexusDesignSystem
import SwiftUI

typealias FeedTimestamp = NexusRelativeTimestamp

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
    var identifier = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isSelected {
                    // An opaque selected fill keeps the black/white pairing
                    // legible; placing it inside native glass washes it out.
                    label.background(colorScheme == .dark ? Color.white : .black, in: Capsule())
                } else {
                    NexusLiquidCapsule(isInteractive: true) { label }
                }
            }
            .overlay {
                Capsule().stroke(Color.primary.opacity(isSelected ? 0 : 0.08), lineWidth: 1)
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
        .foregroundStyle(isSelected ? (colorScheme == .dark ? Color.black : .white) : .primary)
        .padding(.horizontal, 15)
        .frame(minHeight: 48)
    }
}

struct FeedAvatarView: View {
    let name: String
    var size: CGFloat = 42
    var accent: Color = NexusColor.electricBlue

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [accent, NexusColor.violet], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Circle()
            )
            .accessibilityHidden(true)
    }

    private var initials: String {
        let words = name.split(separator: " ").prefix(2)
        return words.compactMap(\.first).map(String.init).joined().uppercased()
    }
}

struct FeedLocalLabel: View {
    @Environment(\.locale) private var locale
    var body: some View {
        Label(FeedInterfaceCopy.text("На этом устройстве", locale: locale), systemImage: "iphone")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("feed-local-mode")
    }
}

struct FeedEmptyView: View {
    let title: String
    let message: String
    var symbol = "sparkles"
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        NexusLiquidPanel(cornerRadius: 28) {
            VStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(NexusColor.electricBlue)
                    .accessibilityHidden(true)
                Text(title).font(.title3.bold())
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    FeedPillButton(title: actionTitle, isSelected: true, action: action)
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
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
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
            RoundedRectangle(cornerRadius: 20).fill(NexusColor.electricBlue.opacity(0.07))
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
