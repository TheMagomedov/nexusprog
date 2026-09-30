import Foundation
import SwiftUI
import Testing
@testable import NexusDesignSystem

@Suite("Chat background selection and storage")
struct NexusChatBackgroundTests {
    @Test("Custom artwork resolves unchanged bytes once and hides stale images")
    func customArtworkResolutionRejectsStaleInput() {
        var resolution = NexusChatBackgroundImageResolution()
        let first = Data([1, 2, 3])
        let replacement = Data([4, 5, 6])
        var decodeCount = 0
        let decode: (Data) -> Image? = { _ in
            decodeCount += 1
            return Image(systemName: "photo")
        }

        #expect(resolution.image(matching: first) == nil)
        resolution.resolve(first, using: decode)
        resolution.resolve(first, using: decode)
        #expect(decodeCount == 1)
        #expect(resolution.image(matching: first) != nil)

        // A new account/photo can reach body before onChange resolves it.
        #expect(resolution.image(matching: replacement) == nil)
        resolution.resolve(replacement, using: decode)
        #expect(decodeCount == 2)
        #expect(resolution.image(matching: first) == nil)
        #expect(resolution.image(matching: replacement) != nil)
    }

    @Test("Failed custom artwork resolution clears the image and is cached")
    func failedCustomArtworkResolutionIsCached() {
        var resolution = NexusChatBackgroundImageResolution()
        resolution.resolve(Data([1])) { _ in Image(systemName: "photo") }
        let invalid = Data([0])
        var decodeCount = 0
        let reject: (Data) -> Image? = { _ in
            decodeCount += 1
            return nil
        }

        resolution.resolve(invalid, using: reject)
        resolution.resolve(invalid, using: reject)
        #expect(decodeCount == 1)
        #expect(resolution.image(matching: invalid) == nil)
        #expect(resolution.image(matching: Data([1])) == nil)
    }

    @Test("Automatic selection resolves to the requested theme defaults")
    func automaticThemeDefaults() {
        #expect(
            NexusChatBackgroundSelection.automatic.resolvedAssetName(
                for: .dark
            ) == NexusChatBackgroundAssets.darkDefault
        )
        #expect(
            NexusChatBackgroundSelection.automatic.resolvedAssetName(
                for: .light
            ) == NexusChatBackgroundAssets.lightDefault
        )
        #expect(
            NexusChatBackgroundAssets.darkDefault
                == "ChatWallpaperDarkDefault"
        )
        #expect(
            NexusChatBackgroundAssets.lightDefault
                == "ChatWallpaperLightDefault"
        )
    }

    @Test("Every delivered bundled option has a stable asset")
    func bundledOptionsHaveStableAssets() {
        #expect(NexusChatBackgroundSelection.bundledChoices.count == 6)
        #expect(
            Set(NexusChatBackgroundSelection.bundledChoices.compactMap(
                \.assetName
            )).count == 6
        )
        #expect(
            NexusChatBackgroundPreferences.decode("unknown") == .automatic
        )
        #expect(
            NexusChatBackgroundPreferences.selectionKey(accountID: "a")
                != NexusChatBackgroundPreferences.selectionKey(accountID: "b")
        )
        #expect(
            NexusChatBackgroundPreferences.fileScope("../account")
                .contains("/") == false
        )
    }

    @Test("Custom image storage rejects invalid bytes and round trips an image")
    func customImageRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = NexusChatBackgroundImageStore(
            rootDirectoryURL: directory
        )

        await #expect(throws: NexusChatBackgroundImageError.invalidImage) {
            try await store.save(
                Data("not-an-image".utf8),
                accountID: "account-a"
            )
        }

        let data = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwC"
                + "AAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        let prepared = try await store.save(data, accountID: "account-a")
        #expect(await store.load(accountID: "account-a") == prepared)
        #expect(await store.load(accountID: "account-b") == nil)

        try await store.remove(accountID: "account-a")
        #expect(await store.load(accountID: "account-a") == nil)
    }
}
