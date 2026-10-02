import Foundation
import Testing
@testable import NexusProfile

@Suite("Settings search scope")
struct ProfileSearchTests {
    @Test func findsLocalizedTitlesAndSynonyms() {
        let ru = Locale(identifier: "ru")
        let en = Locale(identifier: "en")
        #expect(ProfileSearchDestination.matches(query: "  ПАМЯТЬ  ", hasNotifications: true, locale: ru) == [.storage])
        #expect(ProfileSearchDestination.matches(query: "cache", hasNotifications: true, locale: en) == [.storage])
        #expect(ProfileSearchDestination.matches(query: "dark theme", hasNotifications: true, locale: en) == [.appearance])
        #expect(ProfileSearchDestination.matches(query: "тёмная", hasNotifications: true, locale: ru) == [.appearance])
        #expect(ProfileSearchDestination.matches(query: "Александра", hasNotifications: true, locale: ru).isEmpty)
    }

    @Test func unavailableDestinationsAreNotListed() {
        #expect(!ProfileSearchDestination.matches(query: "", hasNotifications: false, locale: Locale(identifier: "en")).contains(.notifications))
        #expect(ProfileSearchDestination.matches(query: "glitch xyz", hasNotifications: true, locale: Locale(identifier: "en")).isEmpty)
        for destination in ProfileSearchDestination.allCases {
            #expect(!destination.title(locale: Locale(identifier: "en")).isEmpty)
            #expect(!destination.title(locale: Locale(identifier: "ru")).isEmpty)
        }
    }
}
