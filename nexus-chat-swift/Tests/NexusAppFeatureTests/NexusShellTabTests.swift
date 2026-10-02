import Foundation
import Testing
@testable import NexusAppFeature

@Suite("Authenticated shell navigation")
struct NexusShellTabTests {
    @Test("The bottom bar exposes exactly the four product destinations")
    func fourTabOrderAndLabels() {
        #expect(
            NexusShellTab.allCases
                == [.feed, .calls, .chats, .settings]
        )
        #expect(
            NexusShellTab.allCases.map(\.title)
                == ["Лента", "Звонки", "Чаты", "Настройки"]
        )
    }

    @Test("Every tab has a nonempty accessibility-visible icon label")
    func tabMetadataIsComplete() {
        for tab in NexusShellTab.allCases {
            #expect(!tab.title.isEmpty)
            #expect(!tab.systemImage.isEmpty)
            #expect(!tab.selectedSystemImage.isEmpty)
        }
    }

    @Test("Detached search toggles without stacking a second route")
    func detachedSearchToggle() {
        let opened = NexusShellTabSelectionPolicy.resolve(
            current: .chats,
            lastContent: .chats,
            requested: .search
        )
        #expect(opened.selection == .search)
        #expect(opened.lastContent == .chats)

        let closed = NexusShellTabSelectionPolicy.resolve(
            current: opened.selection,
            lastContent: opened.lastContent,
            requested: .search
        )
        #expect(closed.selection == .chats)
        #expect(closed.lastContent == .chats)
    }

    @Test("Detached search derives its scope from the visible content tab")
    func searchUsesTheCurrentTab() {
        for tab in NexusShellTab.allCases {
            #expect(NexusShellTabSelectionPolicy.searchScope(lastContent: tab) == tab)
            #expect(!tab.title(locale: Locale(identifier: "en")).isEmpty)
        }
        #expect(NexusShellTabSelectionPolicy.searchScope(lastContent: .search) == .chats)
    }

    @Test("Search returns to the exact previously selected content tab")
    func searchReturnsToPreviousTab() {
        let opened = NexusShellTabSelectionPolicy.resolve(
            current: .settings,
            lastContent: .settings,
            requested: .search
        )
        let closed = NexusShellTabSelectionPolicy.resolve(
            current: opened.selection,
            lastContent: opened.lastContent,
            requested: .search
        )
        #expect(opened.selection == .search)
        #expect(closed.selection == .settings)
    }
}
