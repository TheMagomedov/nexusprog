import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

public enum NexusChatBackgroundAssets {
    public static let darkDefault = "ChatWallpaperDarkDefault"
    public static let lightDefault = "ChatWallpaperLightDefault"
    public static let wallpaper01 = "ChatWallpaper01"
    public static let wallpaper02 = "ChatWallpaper02"
    public static let wallpaper03 = "ChatWallpaper03"
    public static let wallpaper04 = "ChatWallpaper04"
}

public enum NexusChatBackgroundSelection:
    String,
    CaseIterable,
    Identifiable,
    Sendable
{
    case automatic
    case darkDefault
    case lightDefault
    case wallpaper01
    case wallpaper02
    case wallpaper03
    case wallpaper04
    case custom

    public var id: String { rawValue }

    public static var bundledChoices: [Self] {
        [
            .darkDefault,
            .lightDefault,
            .wallpaper01,
            .wallpaper02,
            .wallpaper03,
            .wallpaper04,
        ]
    }

    public var title: String {
        switch self {
        case .automatic:
            "По теме"
        case .darkDefault:
            "Nexus Ночь"
        case .lightDefault:
            "Nexus Свет"
        case .wallpaper01:
            "Фон 1"
        case .wallpaper02:
            "Фон 2"
        case .wallpaper03:
            "Фон 3"
        case .wallpaper04:
            "Фон 4"
        case .custom:
            "Из галереи"
        }
    }

    public var assetName: String? {
        switch self {
        case .automatic, .custom:
            nil
        case .darkDefault:
            NexusChatBackgroundAssets.darkDefault
        case .lightDefault:
            NexusChatBackgroundAssets.lightDefault
        case .wallpaper01:
            NexusChatBackgroundAssets.wallpaper01
        case .wallpaper02:
            NexusChatBackgroundAssets.wallpaper02
        case .wallpaper03:
            NexusChatBackgroundAssets.wallpaper03
        case .wallpaper04:
            NexusChatBackgroundAssets.wallpaper04
        }
    }

    public func resolvedAssetName(for colorScheme: ColorScheme) -> String {
        if let assetName {
            return assetName
        }
        return colorScheme == .dark
            ? NexusChatBackgroundAssets.darkDefault
            : NexusChatBackgroundAssets.lightDefault
    }
}

public enum NexusChatBackgroundPreferences {
    public static let selectionKeyPrefix =
        "nexus.chatBackground.selection.v1."
    public static let customRevisionKeyPrefix =
        "nexus.chatBackground.customRevision.v1."

    public static func selectionKey(accountID: String?) -> String {
        selectionKeyPrefix + accountKey(accountID)
    }

    public static func customRevisionKey(accountID: String?) -> String {
        customRevisionKeyPrefix + accountKey(accountID)
    }

    public static func decode(_ rawValue: String) -> NexusChatBackgroundSelection {
        NexusChatBackgroundSelection(rawValue: rawValue) ?? .automatic
    }

    public static func accountKey(_ accountID: String?) -> String {
        let value = accountID?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ) ?? ""
        return value.isEmpty ? "guest" : value
    }

    public static func fileScope(_ accountID: String?) -> String {
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-_.")
        )
        return accountKey(accountID)
            .addingPercentEncoding(withAllowedCharacters: allowed)
            ?? "guest"
    }
}

public enum NexusChatBackgroundImageError:
    LocalizedError,
    Equatable,
    Sendable
{
    case empty
    case tooLarge
    case invalidImage
    case excessiveDimensions

    public var errorDescription: String? {
        switch self {
        case .empty:
            "Выбранное изображение пустое."
        case .tooLarge:
            "Изображение слишком большое. Выберите файл до 25 МБ."
        case .invalidImage:
            "Не удалось распознать выбранное изображение."
        case .excessiveDimensions:
            "Разрешение изображения слишком большое."
        }
    }
}

public actor NexusChatBackgroundImageStore {
    public static let shared = NexusChatBackgroundImageStore()

    public static let maximumByteCount = 25 * 1_024 * 1_024
    public static let maximumPixelCount = 32_000_000
    public static let maximumSourcePixelCount = 120_000_000
    public static let storedMaximumDimension = 2_732

    private let rootDirectoryURL: URL
    private let fileManager: FileManager

    public init(
        rootDirectoryURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        self.rootDirectoryURL =
            rootDirectoryURL
            ?? Self.defaultRootDirectoryURL(fileManager: fileManager)
    }

    public func load(accountID: String?) -> Data? {
        let fileURL = fileURL(accountID: accountID)
        guard let data = try? Data(contentsOf: fileURL),
              (try? Self.validate(data)) != nil
        else {
            return nil
        }
        return data
    }

    @discardableResult
    public func save(_ data: Data, accountID: String?) throws -> Data {
        let prepared = try Self.prepareForStorage(data)
        let fileURL = fileURL(accountID: accountID)
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        #if os(iOS)
        try prepared.write(
            to: fileURL,
            options: [.atomic, .completeFileProtection]
        )
        #else
        try prepared.write(to: fileURL, options: [.atomic])
        #endif
        return prepared
    }

    public func remove(accountID: String?) throws {
        let fileURL = fileURL(accountID: accountID)
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
        let directory = fileURL.deletingLastPathComponent()
        let directoryIsEmpty =
            (try? fileManager.contentsOfDirectory(atPath: directory.path))?
                .isEmpty == true
        if directoryIsEmpty {
            try? fileManager.removeItem(at: directory)
        }
    }

    public func removeAllAccounts() throws {
        guard fileManager.fileExists(atPath: rootDirectoryURL.path) else {
            return
        }
        try fileManager.removeItem(at: rootDirectoryURL)
    }

    public static func validate(_ data: Data) throws {
        let dimensions = try dimensions(
            of: data,
            maximumPixelCount: maximumPixelCount
        )
        guard dimensions.width > 0, dimensions.height > 0 else {
            throw NexusChatBackgroundImageError.invalidImage
        }
    }

    public static func prepareForStorage(_ data: Data) throws -> Data {
        let dimensions = try dimensions(
            of: data,
            maximumPixelCount: maximumSourcePixelCount
        )
        guard max(dimensions.width, dimensions.height)
            > storedMaximumDimension
        else {
            try validate(data)
            return data
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize:
                        storedMaximumDimension,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary
              )
        else {
            throw NexusChatBackgroundImageError.invalidImage
        }

        let destinationData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            destinationData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw NexusChatBackgroundImageError.invalidImage
        }
        CGImageDestinationAddImage(
            destination,
            thumbnail,
            [
                kCGImageDestinationLossyCompressionQuality: 0.90,
            ] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            throw NexusChatBackgroundImageError.invalidImage
        }
        let prepared = destinationData as Data
        try validate(prepared)
        return prepared
    }

    private static func dimensions(
        of data: Data,
        maximumPixelCount: Int
    ) throws -> (width: Int, height: Int) {
        guard !data.isEmpty else {
            throw NexusChatBackgroundImageError.empty
        }
        guard data.count <= maximumByteCount else {
            throw NexusChatBackgroundImageError.tooLarge
        }
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            nil
        ),
        CGImageSourceGetCount(source) > 0,
        let properties = CGImageSourceCopyPropertiesAtIndex(
            source,
            0,
            nil
        ) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
        let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
        width.intValue > 0,
        height.intValue > 0
        else {
            throw NexusChatBackgroundImageError.invalidImage
        }

        let pixelCount = width.int64Value * height.int64Value
        guard pixelCount <= Int64(maximumPixelCount) else {
            throw NexusChatBackgroundImageError.excessiveDimensions
        }
        return (width.intValue, height.intValue)
    }

    private func fileURL(accountID: String?) -> URL {
        rootDirectoryURL
            .appendingPathComponent(
                NexusChatBackgroundPreferences.fileScope(accountID),
                isDirectory: true
            )
            .appendingPathComponent("custom-image", isDirectory: false)
    }

    private static func defaultRootDirectoryURL(
        fileManager: FileManager
    ) -> URL {
        let baseURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        return baseURL
            .appendingPathComponent("Nexus", isDirectory: true)
            .appendingPathComponent("ChatBackgrounds", isDirectory: true)
    }
}

public struct NexusChatBackgroundArtwork: View {
    @Environment(\.colorScheme) private var environmentColorScheme

    private let selection: NexusChatBackgroundSelection
    private let forcedColorScheme: ColorScheme?
    private let customImageData: Data?

    public init(
        selection: NexusChatBackgroundSelection,
        forcedColorScheme: ColorScheme? = nil,
        customImageData: Data? = nil
    ) {
        self.selection = selection
        self.forcedColorScheme = forcedColorScheme
        self.customImageData = customImageData
    }

    public var body: some View {
        sourceImage
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var sourceImage: some View {
        if selection == .custom, let customImageData {
            NexusCustomChatBackgroundArtwork(
                data: customImageData,
                fallbackAssetName: selection.resolvedAssetName(
                    for: effectiveColorScheme
                )
            )
        } else {
            Image(selection.resolvedAssetName(for: effectiveColorScheme))
                .resizable()
                .scaledToFill()
                .clipped()
        }
    }

    private var effectiveColorScheme: ColorScheme {
        forcedColorScheme ?? environmentColorScheme
    }
}

/// One resolution per input, including failed resolutions. A changed input
/// must fall back until it has been resolved, never display the previous image.
struct NexusChatBackgroundImageResolution {
    private var sourceData: Data?
    private var resolvedImage: Image?

    mutating func resolve(_ data: Data, using decode: (Data) -> Image?) {
        guard sourceData != data else { return }
        sourceData = data
        resolvedImage = decode(data)
    }

    func image(matching data: Data) -> Image? {
        sourceData == data ? resolvedImage : nil
    }
}

private struct NexusCustomChatBackgroundArtwork: View {
    let data: Data
    let fallbackAssetName: String
    @State private var resolution = NexusChatBackgroundImageResolution()

    var body: some View {
        (resolution.image(matching: data) ?? Image(fallbackAssetName))
            .resizable()
            .scaledToFill()
            .clipped()
            .onChange(of: data, initial: true) { _, data in
                resolution.resolve(data, using: Self.decode)
            }
    }

    private static func decode(_ data: Data) -> Image? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        return Image(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NSImage(data: data) else { return nil }
        return Image(nsImage: image)
        #else
        return nil
        #endif
    }
}

public struct NexusLiveChatBackground: View {
    @AppStorage private var selectionRawValue: String
    @AppStorage private var customRevision: Int
    @State private var customImageData: Data?
    @State private var loadedTaskID: LoadIdentity?
    private let accountID: String?

    private struct LoadIdentity: Equatable {
        let accountID: String?
        let selectionRawValue: String
        let customRevision: Int
    }

    public init(accountID: String? = nil) {
        self.accountID = accountID
        _selectionRawValue = AppStorage(
            wrappedValue: NexusChatBackgroundSelection.automatic.rawValue,
            NexusChatBackgroundPreferences.selectionKey(accountID: accountID)
        )
        _customRevision = AppStorage(
            wrappedValue: 0,
            NexusChatBackgroundPreferences.customRevisionKey(
                accountID: accountID
            )
        )
    }

    public var body: some View {
        NexusChatBackgroundArtwork(
            selection: selection,
            customImageData: loadedTaskID == loadTaskID ? customImageData : nil
        )
        .task(id: loadTaskID) {
            let requestedIdentity = loadTaskID
            guard selection == .custom else {
                customImageData = nil
                loadedTaskID = nil
                return
            }
            let loaded = await NexusChatBackgroundImageStore.shared.load(
                accountID: accountID
            )
            guard !Task.isCancelled, requestedIdentity == loadTaskID
            else { return }
            customImageData = loaded
            loadedTaskID = requestedIdentity
            if loaded == nil {
                selectionRawValue =
                    NexusChatBackgroundSelection.automatic.rawValue
            }
        }
    }

    private var selection: NexusChatBackgroundSelection {
        NexusChatBackgroundPreferences.decode(selectionRawValue)
    }

    private var loadTaskID: LoadIdentity {
        LoadIdentity(
            accountID: accountID,
            selectionRawValue: selectionRawValue,
            customRevision: customRevision
        )
    }
}
