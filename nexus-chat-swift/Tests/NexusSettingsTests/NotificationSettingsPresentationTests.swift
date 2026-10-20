import Foundation
import NexusCore
import Testing
@testable import NexusSettings

@Suite("Notification settings language boundaries")
struct NotificationSettingsPresentationTests {
    @Test("Each actual wire category has a localized title and hint")
    func supportedCategories() {
        let en = Locale(identifier: "en_US")
        let expected: [NotificationCategory: String] = [.messages: "Private messages", .calls: "Calls", .channels: "Channels", .mentions: "Mentions"]
        #expect(expected.count == NotificationCategory.allCases.count)
        for category in NotificationCategory.allCases {
            #expect(NotificationSettingsCopy.title(category, locale: en) == expected[category])
            #expect(NotificationSettingsCopy.title(category, locale: Locale(identifier: "ru_RU")) == category.title)
            #expect(!NotificationSettingsCopy.subtitle(category, locale: en).isEmpty)
        }
    }

    @Test("Client cache warnings and sanitized failures preserve their meaning in English")
    func knownNotices() throws {
        let en = Locale(identifier: "en_US")
        #expect(NotificationSettingsCopy.notice("Не удалось обновить настройки с сервера. Показаны значения по умолчанию.", locale: en)
            == "Couldn't refresh settings. Default values are shown.")
        #expect(NotificationSettingsCopy.notice("Не удалось обновить настройки с сервера. Показаны сохранённые значения.", locale: en)
            == "Couldn't refresh settings. Saved values are shown.")
        let unauthorized = try #require(NexusUserFacingError.message(for: NexusError.unauthenticated))
        #expect(NotificationSettingsCopy.notice(unauthorized, locale: en) == "Your session has ended. Sign in again.")
        #expect(NotificationSettingsCopy.notice("Настройки уведомлений сохранены", locale: en) == "Notification settings saved")
    }

    @Test("Unknown remote text is preserved instead of partially translating its contents")
    func unknownNotices() {
        for text in ["Unknown response", "Мой текст: Настройки уведомлений сохранены", ""] {
            #expect(NotificationSettingsCopy.notice(text, locale: Locale(identifier: "en_US")) == text)
        }
    }
}
