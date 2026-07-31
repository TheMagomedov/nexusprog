import Testing
@testable import NexusProfile

@Suite("Alternate app icon selection")
struct NexusAppIconSelectionTests {
    @Test("Catalog keeps the primary icon and every bundled alternate")
    func catalogIsCompleteAndUnique() {
        let choices = NexusAppIconCatalog.choices
        let expectedAlternateNames = [
            "NexusBlue",
            "NexusCyan",
            "NexusNexi",
            "NexusTeal",
            "NexusViolet",
            "NexusAurora",
            "NexusMidnight",
            "NexusGraphite",
            "NexusEmerald",
            "NexusSunset",
            "NexusArctic",
            "NexusCosmos",
            "NexusMono",
        ]

        #expect(choices.count == 14)
        #expect(choices.first == .primary)
        #expect(NexusAppIconCatalog.alternateIconNames == expectedAlternateNames)
        #expect(Set(choices.map(\.id)).count == choices.count)
        #expect(Set(choices.map(\.previewAssetName)).count == choices.count)
        #expect(
            Set(NexusAppIconCatalog.alternateIconNames).count
                == expectedAlternateNames.count
        )
    }

    @Test("Unknown system icon fails closed to the primary presentation")
    func unknownSystemNameUsesPrimaryPresentation() {
        #expect(NexusAppIconCatalog.choice(for: nil) == .primary)
        #expect(
            NexusAppIconCatalog.choice(for: "not-configured") == .primary
        )
    }

    @MainActor
    @Test("Successful selection follows the operating system result")
    func successfulSelectionUpdatesCurrentChoice() async throws {
        let client = FakeNexusAppIconClient(
            supportsAlternateIcons: true,
            alternateIconName: nil
        )
        let store = NexusAppIconStore(client: client)
        let cyan = NexusAppIconCatalog.choices.first {
            $0.alternateIconName == "NexusCyan"
        }

        await store.select(try #require(cyan))

        #expect(client.requests == ["NexusCyan"])
        #expect(store.currentAlternateIconName == "NexusCyan")
        #expect(store.currentChoice.alternateIconName == "NexusCyan")
        #expect(store.errorMessage == nil)
        #expect(!store.isChanging)
    }

    @MainActor
    @Test("Primary selection passes nil and restores the default icon")
    func primarySelectionRestoresDefault() async {
        let client = FakeNexusAppIconClient(
            supportsAlternateIcons: true,
            alternateIconName: "NexusViolet"
        )
        let store = NexusAppIconStore(client: client)

        await store.select(.primary)

        #expect(client.requestCount == 1)
        #expect(client.requests == [nil])
        #expect(store.currentAlternateIconName == nil)
        #expect(store.currentChoice == .primary)
    }

    @MainActor
    @Test("A system failure keeps the authoritative previous selection")
    func failureKeepsPreviousSelection() async throws {
        let client = FakeNexusAppIconClient(
            supportsAlternateIcons: true,
            alternateIconName: "NexusGraphite",
            failure: FakeNexusAppIconError.rejected
        )
        let store = NexusAppIconStore(client: client)
        let mono = NexusAppIconCatalog.choices.first {
            $0.alternateIconName == "NexusMono"
        }

        await store.select(try #require(mono))

        #expect(store.currentAlternateIconName == "NexusGraphite")
        #expect(store.errorMessage != nil)
        #expect(!store.isChanging)
    }

    @MainActor
    @Test("Unsupported platforms never issue a mutation")
    func unsupportedPlatformFailsBeforeMutation() async throws {
        let client = FakeNexusAppIconClient(
            supportsAlternateIcons: false,
            alternateIconName: nil
        )
        let store = NexusAppIconStore(client: client)
        let blue = NexusAppIconCatalog.choices.first {
            $0.alternateIconName == "NexusBlue"
        }

        await store.select(try #require(blue))

        #expect(client.requestCount == 0)
        #expect(store.currentChoice == .primary)
        #expect(store.errorMessage != nil)
    }
}

private enum FakeNexusAppIconError: Error {
    case rejected
}

@MainActor
private final class FakeNexusAppIconClient: NexusAppIconClient {
    let supportsAlternateIcons: Bool
    private(set) var alternateIconName: String?
    private(set) var requests: [String?] = []
    let failure: (any Error)?

    init(
        supportsAlternateIcons: Bool,
        alternateIconName: String?,
        failure: (any Error)? = nil
    ) {
        self.supportsAlternateIcons = supportsAlternateIcons
        self.alternateIconName = alternateIconName
        self.failure = failure
    }

    var requestCount: Int {
        requests.count
    }

    func setAlternateIconName(_ name: String?) async throws {
        requests.append(name)
        if let failure {
            throw failure
        }
        alternateIconName = name
    }
}
