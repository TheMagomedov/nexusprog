import Foundation
import Testing
@testable import NexusProfile

@Suite("Profile storage presentation and account language")
struct ProfileSettingsPresentationTests {
    @Test("Storage proportions use only measured categories and do not promise clearing protected bytes")
    func measuredCategories() {
        let messages = ProfileDataItem(category: .messageCache, byteCount: 300, canClear: true)
        let documents = ProfileDataItem(category: .documentsAndMedia, byteCount: 100, canClear: false)
        let snapshot = ProfileDataSnapshot(items: [messages, documents])
        #expect(ProfileStoragePresentation.fraction(messages, in: snapshot) == 0.75)
        #expect(ProfileStoragePresentation.fraction(documents, in: snapshot) == 0.25)
        #expect(ProfileStoragePresentation.clearableBytes(in: snapshot) == 300)
        let empty = ProfileDataSnapshot(items: [])
        #expect(ProfileStoragePresentation.clearableBytes(in: empty) == 0)
        #expect(ProfileStoragePresentation.fraction(messages, in: empty) == 0)
    }

    @Test("Large measured values preserve the chart proportions while byte totals saturate safely")
    func overflowAndZero() {
        let first = ProfileDataItem(category: .messageCache, byteCount: .max, canClear: true)
        let second = ProfileDataItem(category: .chatCache, byteCount: .max, canClear: true)
        let empty = ProfileDataItem(category: .temporaryFiles, byteCount: 0, canClear: true)
        let snapshot = ProfileDataSnapshot(items: [first, second, empty])
        #expect(ProfileStoragePresentation.fraction(first, in: snapshot) == 0.5)
        #expect(ProfileStoragePresentation.fraction(second, in: snapshot) == 0.5)
        #expect(ProfileStoragePresentation.fraction(empty, in: snapshot) == 0)
        #expect(ProfileStoragePresentation.clearableBytes(in: snapshot) == Int64.max)
    }

    @Test("In-app English changes settings labels and byte units without changing system locale")
    func accountLocale() {
        let english = Locale(identifier: "en_US")
        let russian = Locale(identifier: "ru_RU")
        #expect(ProfileSettingsCopy.appearance(.dark, locale: english) == "Dark")
        #expect(ProfileSettingsCopy.appearance(.dark, locale: russian) == "Тёмная")
        #expect(ProfileSettingsCopy.category(.messageCache, locale: english) == "Message cache")
        #expect(ProfileSettingsCopy.notice("Данные очищены", locale: english) == "Data cleared")
        #expect(ProfileSettingsCopy.byteCount(1_000_000, locale: english).contains("MB"))
        #expect(ProfileSettingsCopy.byteCount(1_000_000, locale: russian).contains("МБ"))
    }
}
