import Foundation
import SwiftUI
import Testing
@testable import NexusDesignSystem

@Suite("Chat background selection and storage")
struct NexusChatBackgroundTests {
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
