import Foundation

public extension GIFSearchItem {
    /// A canonical MediaDocument is authoritative over its legacy snapshot
    /// URL. Falling back within the same revision can resurrect an expired
    /// signed capability, so a present but non-ready document yields no URL.
    var pickerPreviewURL: URL? {
        guard let document else { return previewURL }
        guard document.isReady else { return nil }
        let file = document.variant(role: "poster") ?? document.primary
        guard let url = file?.url else { return nil }
        return try? OrdinaryMediaURLPolicy.validate(url)
    }
}

public extension StickerItem {
    /// Stickers use the ready document primary when supplied by handoff 0035.
    /// `image_url` remains a compatibility path only when no document exists.
    var pickerImageURL: URL? {
        guard let document else { return imageURL }
        guard document.isReady, let url = document.primary?.url else {
            return nil
        }
        return try? OrdinaryMediaURLPolicy.validate(url)
    }
}

/// A bounded presentation contract for GIF search and durable library rows.
/// Library sections are intentionally provider-neutral: even a malformed
/// in-memory snapshot cannot surface KLIPY content or its attribution there.
public enum GIFPickerSection: Hashable, Sendable, Identifiable {
    case online
    case favorites
    case recent

    public var id: String {
        switch self {
        case .online: "online"
        case .favorites: "favorites"
        case .recent: "recent"
        }
    }
}

public struct GIFPickerSectionOption: Equatable, Sendable, Identifiable {
    public let section: GIFPickerSection
    public let itemCount: Int

    public init(section: GIFPickerSection, itemCount: Int) {
        self.section = section
        self.itemCount = max(0, itemCount)
    }

    public var id: GIFPickerSection { section }
}

public struct GIFPickerProjection: Equatable, Sendable {
    public let sections: [GIFPickerSectionOption]
    public let activeSection: GIFPickerSection
    public let items: [GIFSearchItem]
    public let usesServerResults: Bool
    public let allowsPagination: Bool

    public init(
        sections: [GIFPickerSectionOption],
        activeSection: GIFPickerSection,
        items: [GIFSearchItem],
        usesServerResults: Bool,
        allowsPagination: Bool
    ) {
        self.sections = sections
        self.activeSection = activeSection
        self.items = items
        self.usesServerResults = usesServerResults
        self.allowsPagination = allowsPagination
    }
}

public enum StickerPickerSection: Hashable, Sendable, Identifiable {
    case online
    case favorites
    case recent
    case installedPack(String)

    public var id: String {
        switch self {
        case .online: "online"
        case .favorites: "favorites"
        case .recent: "recent"
        case let .installedPack(packID): "installed-pack:\(packID)"
        }
    }
}

public struct StickerPickerSectionOption:
    Equatable, Sendable, Identifiable
{
    public let section: StickerPickerSection
    /// Present only for an installed pack. This is server-owned display copy,
    /// not a provider attribution.
    public let packTitle: String?
    public let itemCount: Int

    public init(
        section: StickerPickerSection,
        packTitle: String? = nil,
        itemCount: Int
    ) {
        self.section = section
        self.packTitle = packTitle
        self.itemCount = max(0, itemCount)
    }

    public var id: StickerPickerSection { section }
}

public struct StickerPickerProjection: Equatable, Sendable {
    public let sections: [StickerPickerSectionOption]
    public let activeSection: StickerPickerSection
    public let items: [StickerItem]
    public let usesServerResults: Bool
    public let allowsPagination: Bool

    public init(
        sections: [StickerPickerSectionOption],
        activeSection: StickerPickerSection,
        items: [StickerItem],
        usesServerResults: Bool,
        allowsPagination: Bool
    ) {
        self.sections = sections
        self.activeSection = activeSection
        self.items = items
        self.usesServerResults = usesServerResults
        self.allowsPagination = allowsPagination
    }
}

/// Pure picker policy shared by SwiftUI and tests. It never mutates a library:
/// search, favorites, installation, and ordering remain server-authoritative.
public enum SpecialMediaPickerPolicy {
    public static let maximumPresentedGIFItems = 200
    public static let maximumPresentedStickerItems = 400

    public static func gifProjection(
        query: String,
        selectedSection: GIFPickerSection,
        serverResults: [GIFSearchItem],
        snapshot: GIFLibrarySnapshot?,
        excludedLibraryIDs: Set<String> = []
    ) -> GIFPickerProjection {
        let online = unique(
            serverResults,
            maximum: maximumPresentedGIFItems,
            id: \.id
        )
        let isSearching = !query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        if isSearching {
            return GIFPickerProjection(
                sections: [
                    GIFPickerSectionOption(
                        section: .online,
                        itemCount: online.count
                    ),
                ],
                activeSection: .online,
                items: online,
                usesServerResults: true,
                allowsPagination: online.count < maximumPresentedGIFItems
            )
        }

        let favorites = libraryGIFs(
            snapshot?.favorites ?? [],
            maximum: SpecialMediaLimits.maximumPersistedGIFFavorites,
            excludedLibraryIDs: excludedLibraryIDs
        )
        let recent = libraryGIFs(
            snapshot?.recent ?? [],
            maximum: SpecialMediaLimits.maximumPersistedGIFRecent,
            excludedLibraryIDs: excludedLibraryIDs
        )
        var sections = [
            GIFPickerSectionOption(
                section: .online,
                itemCount: online.count
            ),
        ]
        if !favorites.isEmpty {
            sections.append(GIFPickerSectionOption(
                section: .favorites,
                itemCount: favorites.count
            ))
        }
        if !recent.isEmpty {
            sections.append(GIFPickerSectionOption(
                section: .recent,
                itemCount: recent.count
            ))
        }
        let active = sections.contains(where: {
            $0.section == selectedSection
        }) ? selectedSection : .online

        switch active {
        case .online:
            return GIFPickerProjection(
                sections: sections,
                activeSection: active,
                items: online,
                usesServerResults: true,
                allowsPagination: online.count < maximumPresentedGIFItems
            )
        case .favorites:
            return GIFPickerProjection(
                sections: sections,
                activeSection: active,
                items: favorites,
                usesServerResults: false,
                allowsPagination: false
            )
        case .recent:
            return GIFPickerProjection(
                sections: sections,
                activeSection: active,
                items: recent,
                usesServerResults: false,
                allowsPagination: false
            )
        }
    }

    public static func stickerProjection(
        query: String,
        selectedSection: StickerPickerSection,
        serverResults: [StickerItem],
        snapshot: StickerLibrarySnapshot?
    ) -> StickerPickerProjection {
        let online = unique(
            serverResults,
            maximum: maximumPresentedStickerItems,
            id: \.id
        )
        let isSearching = !query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        if isSearching {
            return StickerPickerProjection(
                sections: [
                    StickerPickerSectionOption(
                        section: .online,
                        itemCount: online.count
                    ),
                ],
                activeSection: .online,
                items: online,
                usesServerResults: true,
                allowsPagination: online.count
                    < maximumPresentedStickerItems
            )
        }

        let favorites = unique(
            snapshot?.favorites ?? [],
            maximum: SpecialMediaLimits.maximumPersistedStickerFavorites,
            id: \.id
        )
        let recent = unique(
            snapshot?.recent ?? [],
            maximum: SpecialMediaLimits.maximumPersistedStickerRecent,
            id: \.id
        )
        let installedPacks = installedPackRows(snapshot?.packs ?? [])
        var sections = [
            StickerPickerSectionOption(
                section: .online,
                itemCount: online.count
            ),
        ]
        if !favorites.isEmpty {
            sections.append(StickerPickerSectionOption(
                section: .favorites,
                itemCount: favorites.count
            ))
        }
        if !recent.isEmpty {
            sections.append(StickerPickerSectionOption(
                section: .recent,
                itemCount: recent.count
            ))
        }
        sections.append(contentsOf: installedPacks.map {
            StickerPickerSectionOption(
                section: .installedPack($0.id),
                packTitle: $0.title,
                itemCount: $0.items.count
            )
        })

        let active = sections.contains(where: {
            $0.section == selectedSection
        }) ? selectedSection : .online
        let items: [StickerItem]
        switch active {
        case .online:
            items = online
        case .favorites:
            items = favorites
        case .recent:
            items = recent
        case let .installedPack(packID):
            items = installedPacks.first(where: {
                $0.id == packID
            })?.items ?? []
        }
        let usesServerResults = active == .online
        return StickerPickerProjection(
            sections: sections,
            activeSection: active,
            items: items,
            usesServerResults: usesServerResults,
            allowsPagination: usesServerResults
                && online.count < maximumPresentedStickerItems
        )
    }

    private struct InstalledPackRows {
        let id: String
        let title: String
        let items: [StickerItem]
    }

    private static func installedPackRows(
        _ packs: [StickerPack]
    ) -> [InstalledPackRows] {
        var packIDs = Set<String>()
        return packs
            .filter(\.isInstalled)
            .sorted {
                if $0.position != $1.position {
                    return $0.position < $1.position
                }
                return $0.id < $1.id
            }
            .prefix(SpecialMediaLimits.maximumPersistedStickerPacks)
            .compactMap { pack in
                guard packIDs.insert(pack.id).inserted else { return nil }
                let items = unique(
                    pack.stickers.filter { $0.packID == pack.id },
                    maximum:
                        SpecialMediaLimits.maximumPersistedStickersPerPack,
                    id: \.id
                )
                guard !items.isEmpty else { return nil }
                return InstalledPackRows(
                    id: pack.id,
                    title: pack.title,
                    items: items
                )
            }
    }

    private static func libraryGIFs(
        _ items: [GIFSearchItem],
        maximum: Int,
        excludedLibraryIDs: Set<String>
    ) -> [GIFSearchItem] {
        unique(
            items.filter {
                !$0.isKlipy
                    && $0.canBeStoredInLibrary
                    && $0.libraryID.map {
                        !excludedLibraryIDs.contains($0)
                    } != false
            },
            maximum: maximum,
            id: \.id
        )
    }

    private static func unique<Value, ID: Hashable>(
        _ values: [Value],
        maximum: Int,
        id: KeyPath<Value, ID>
    ) -> [Value] {
        guard maximum > 0 else { return [] }
        var result: [Value] = []
        result.reserveCapacity(min(values.count, maximum))
        var ids = Set<ID>()
        for value in values where ids.insert(value[keyPath: id]).inserted {
            result.append(value)
            if result.count == maximum { break }
        }
        return result
    }
}
