import Foundation
import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Special-media picker presentation policy")
struct SpecialMediaPickerPolicyTests {
    @Test("GIF library sections are non-KLIPY, deduplicated and explicit")
    func gifLibraryProjection() {
        let favorite = gif(
            id: "favorite",
            provider: .nexus,
            libraryID: "11111111-1111-4111-8111-111111111111"
        )
        let recent = gif(
            id: "recent",
            provider: .nexus,
            libraryID: "22222222-2222-4222-8222-222222222222"
        )
        let forbidden = gif(
            id: "forbidden",
            provider: .klipy,
            libraryID: nil
        )
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "a", count: 64),
            revision: 8,
            recent: [recent],
            favorites: [favorite, favorite, forbidden]
        )

        let projection = SpecialMediaPickerPolicy.gifProjection(
            query: "",
            selectedSection: .favorites,
            serverResults: [forbidden],
            snapshot: snapshot
        )

        #expect(projection.sections.map(\.section) == [
            .online, .favorites, .recent,
        ])
        #expect(projection.activeSection == .favorites)
        #expect(projection.items == [favorite])
        #expect(!projection.items.contains(where: { $0.isKlipy }))
        #expect(!projection.usesServerResults)
        #expect(!projection.allowsPagination)
    }

    @Test("A GIF query always projects the bounded server page")
    func gifSearchOverridesLibrarySelection() {
        let serverItems = (0...SpecialMediaPickerPolicy
            .maximumPresentedGIFItems).map {
                gif(id: "server-\($0)", provider: .klipy, libraryID: nil)
            }
        let favorite = gif(
            id: "favorite",
            provider: .nexus,
            libraryID: "11111111-1111-4111-8111-111111111111"
        )
        let snapshot = GIFLibrarySnapshot(
            hash: String(repeating: "b", count: 64),
            revision: 1,
            recent: [],
            favorites: [favorite]
        )

        let projection = SpecialMediaPickerPolicy.gifProjection(
            query: "   кот   ",
            selectedSection: .favorites,
            serverResults: serverItems + [serverItems[0]],
            snapshot: snapshot
        )

        #expect(projection.sections.map(\.section) == [.online])
        #expect(projection.activeSection == .online)
        #expect(projection.usesServerResults)
        #expect(
            projection.items.count
                == SpecialMediaPickerPolicy.maximumPresentedGIFItems
        )
        #expect(projection.items.allSatisfy { $0.isKlipy })
        #expect(!projection.allowsPagination)
    }

    @Test("Sticker projection exposes only nonempty durable shelves and packs")
    func stickerLibraryProjection() {
        let favorite = sticker(id: "favorite", packID: "favorites")
        let packAItem = sticker(id: "a", packID: "pack-a")
        let packBItem = sticker(id: "b", packID: "pack-b")
        let mismatched = sticker(id: "wrong", packID: "another-pack")
        let snapshot = StickerLibrarySnapshot(
            hash: String(repeating: "c", count: 64),
            revision: 4,
            packs: [
                pack(
                    id: "pack-a",
                    title: "Alpha",
                    installed: true,
                    position: 2,
                    stickers: [packAItem, packAItem, mismatched]
                ),
                pack(
                    id: "pack-b",
                    title: "Beta",
                    installed: true,
                    position: 1,
                    stickers: [packBItem]
                ),
                pack(
                    id: "not-installed",
                    title: "Hidden",
                    installed: false,
                    position: 0,
                    stickers: [sticker(id: "hidden", packID: "not-installed")]
                ),
                pack(
                    id: "empty",
                    title: "Empty",
                    installed: true,
                    position: 3,
                    stickers: []
                ),
            ],
            recent: [],
            favorites: [favorite, favorite]
        )

        let projection = SpecialMediaPickerPolicy.stickerProjection(
            query: "",
            selectedSection: .installedPack("pack-a"),
            serverResults: [],
            snapshot: snapshot
        )

        #expect(projection.sections.map(\.section) == [
            .online,
            .favorites,
            .installedPack("pack-b"),
            .installedPack("pack-a"),
        ])
        #expect(projection.activeSection == .installedPack("pack-a"))
        #expect(projection.items == [packAItem])
        #expect(!projection.usesServerResults)
        #expect(!projection.allowsPagination)
    }

    @Test("A sticker query ignores the selected installed pack")
    func stickerSearchOverridesLibrarySelection() {
        let online = sticker(id: "online", packID: "catalog")
        let snapshot = StickerLibrarySnapshot(
            hash: String(repeating: "d", count: 64),
            revision: 2,
            packs: [
                pack(
                    id: "pack",
                    title: "Pack",
                    installed: true,
                    position: 0,
                    stickers: [sticker(id: "saved", packID: "pack")]
                ),
            ],
            recent: [],
            favorites: []
        )

        let projection = SpecialMediaPickerPolicy.stickerProjection(
            query: "hello",
            selectedSection: .installedPack("pack"),
            serverResults: [online, online],
            snapshot: snapshot
        )

        #expect(projection.sections.map(\.section) == [.online])
        #expect(projection.activeSection == .online)
        #expect(projection.items == [online])
        #expect(projection.usesServerResults)
        #expect(projection.allowsPagination)
    }

    @Test("A removed library section safely falls back to online")
    func removedSectionFallsBack() {
        let projection = SpecialMediaPickerPolicy.stickerProjection(
            query: "",
            selectedSection: .installedPack("removed"),
            serverResults: [],
            snapshot: StickerLibrarySnapshot(
                hash: String(repeating: "e", count: 64),
                revision: 3,
                packs: [],
                recent: [],
                favorites: []
            )
        )

        #expect(projection.sections.map(\.section) == [.online])
        #expect(projection.activeSection == .online)
        #expect(projection.items.isEmpty)
        #expect(projection.usesServerResults)
    }

    @Test("Picker URLs prefer ready canonical documents without stale fallback")
    func canonicalPickerDocumentURLs() {
        let legacyGIF = URL(
            string: "https://api.nexus-corp.ru/static/gifs/legacy.gif"
        )!
        let poster = documentFile(
            role: "poster",
            path: "gif-poster.jpg"
        )
        let readyGIFDocument = MediaDocument(
            id: "gif-document",
            kind: "gif",
            status: "ready",
            revision: 2,
            primary: documentFile(role: "primary", path: "gif.mp4"),
            variants: [poster]
        )
        let readyGIF = GIFSearchItem(
            provider: .nexus,
            providerID: "gif",
            title: "GIF",
            previewURL: legacyGIF,
            playbackURL: legacyGIF,
            selectionToken: "token",
            width: 320,
            height: 240,
            documentID: readyGIFDocument.id,
            document: readyGIFDocument
        )
        let processingGIF = GIFSearchItem(
            provider: .nexus,
            providerID: "processing",
            title: "Processing",
            previewURL: legacyGIF,
            playbackURL: legacyGIF,
            selectionToken: "token",
            width: 320,
            height: 240,
            document: MediaDocument(
                id: "processing-document",
                kind: "gif",
                status: "processing",
                revision: 1,
                primary: documentFile(role: "primary", path: "processing.mp4")
            )
        )
        let legacyOnly = gif(
            id: "legacy",
            provider: .nexus,
            libraryID: nil
        )
        let stickerPrimary = documentFile(
            role: "primary",
            path: "sticker.png"
        )
        let readySticker = StickerItem(
            id: "sticker",
            packID: "pack",
            emoji: "🙂",
            imageURL: URL(
                string: "https://api.nexus-corp.ru/static/stickers/legacy.png"
            )!,
            documentID: "sticker-document",
            document: MediaDocument(
                id: "sticker-document",
                kind: "sticker",
                status: "ready",
                revision: 3,
                primary: stickerPrimary
            )
        )

        #expect(readyGIF.pickerPreviewURL == poster.url)
        #expect(processingGIF.pickerPreviewURL == nil)
        #expect(legacyOnly.pickerPreviewURL == legacyOnly.previewURL)
        #expect(readySticker.pickerImageURL == stickerPrimary.url)
    }

    private func gif(
        id: String,
        provider: GIFProvider,
        libraryID: String?
    ) -> GIFSearchItem {
        let host = provider == .klipy
            ? "https://static.klipy.com"
            : "https://api.nexus-corp.ru/static/gifs"
        return GIFSearchItem(
            provider: provider,
            providerID: id,
            title: id,
            previewURL: URL(string: "\(host)/\(id)-preview.gif")!,
            playbackURL: URL(string: "\(host)/\(id).gif")!,
            selectionToken: "persisted-\(id)",
            width: 320,
            height: 240,
            libraryID: libraryID
        )
    }

    private func sticker(id: String, packID: String) -> StickerItem {
        StickerItem(
            id: id,
            packID: packID,
            emoji: "🙂",
            imageURL: URL(
                string: "https://api.nexus-corp.ru/static/stickers/\(id).png"
            )!
        )
    }

    private func pack(
        id: String,
        title: String,
        installed: Bool,
        position: Int,
        stickers: [StickerItem]
    ) -> StickerPack {
        StickerPack(
            id: id,
            title: title,
            isOfficial: true,
            stickerCount: stickers.count,
            isInstalled: installed,
            position: position,
            stickers: stickers
        )
    }

    private func documentFile(
        role: String,
        path: String
    ) -> MediaDocumentFile {
        MediaDocumentFile(
            role: role,
            mimeType: path.hasSuffix(".mp4") ? "video/mp4" : "image/png",
            byteSize: 1_024,
            sha256: String(repeating: "a", count: 64),
            url: URL(
                string: "https://api.nexus-corp.ru/static/media/\(path)"
            )!
        )
    }
}
