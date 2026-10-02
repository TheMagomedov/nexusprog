import Foundation
import NexusCore
import Testing
@testable import NexusProfile

@Suite("Profile storage presentation and account language")
struct ProfileSettingsPresentationTests {
    @Test("Real store failures retain sanitization and follow the current account language")
    func storeErrorNotices() {
        let english = Locale(identifier: "en_US")
        let russian = Locale(identifier: "ru_RU")
        let errors: [(NexusError, String)] = [
            (.transport, "No connection. Check your internet and try again."),
            (.timeout, "The server did not respond. Try again."),
            (.unauthenticated, "Your session has ended. Sign in again."),
            (.forbidden, "This action is currently unavailable."),
            (.notFound, "This information is no longer available."),
            (.conflict(code: "private-code"), "The information has changed. Refresh and try again."),
            (.rateLimited(retryAfter: .seconds(30)), "Too many attempts. Try again later."),
            (.invalidInput(field: "pin", message: "sensitive validation payload"), "Check your input and try again."),
            (.decoding, "Could not process the server response."),
            (.storage, "Could not save data on this device."),
            (.server(status: 503, code: "private-code", message: "private server payload"), "The service is temporarily unavailable. Try again later."),
            (.server(status: 413, code: nil, message: nil), "The file or data is too large."),
            (.server(status: 426, code: nil, message: nil), "Update Nexus to continue."),
            (.invariantViolation("private diagnostic"), "Could not complete the action. Try again."),
        ]
        for (error, expected) in errors {
            let storedMessage = ProfileStore.userFacingMessage(for: error)
            #expect(ProfileSettingsCopy.notice(storedMessage, locale: english) == expected)
            #expect(ProfileSettingsCopy.notice(storedMessage, locale: russian) == storedMessage)
        }
        let timeout = ProfileStore.userFacingMessage(for: URLError(.timedOut))
        #expect(ProfileSettingsCopy.notice("Не удалось обновить профиль: \(timeout)", locale: english)
            == "Could not refresh profile: The server did not respond. Try again.")
    }

    @Test("Profile domain errors and known capability copy are translated without changing availability")
    func domainNotices() {
        let english = Locale(identifier: "en")
        let errors: [(ProfileRemoteError, String)] = [
            (.usernameTaken, "This username is already taken"),
            (.displayNameContractUnverified, "Name editing is currently unavailable"),
            (.animatedAvatarRequiresSubscription, "Animated avatars require Nexus Plus"),
            (.malformedResponse, "Could not process the server response."),
            (.invalidIdentifier, "Could not validate this item. Refresh and try again."),
            (.currentSessionCannotBeRevoked, "You cannot end your current session from this screen"),
            (.dataOwnershipNotConfigured, "Storage cleanup is currently unavailable"),
        ]
        for (error, expected) in errors {
            #expect(ProfileSettingsCopy.notice(ProfileStore.userFacingMessage(for: error), locale: english) == expected)
        }
        let capability = ProfileRemoteCapabilities.legacyObserved.displayNameEditing
        #expect(!capability.isAvailable)
        #expect(ProfileSettingsCopy.notice(capability.unavailableReason ?? "", locale: english)
            == "Name editing is currently unavailable")
        #expect(ProfileSettingsCopy.notice("Код-пароль включён", locale: english) == "Passcode enabled")
        #expect(ProfileSettingsCopy.notice("Сначала создайте ключ настройки", locale: english) == "Create a setup key first")
    }

    @Test("Unknown text is preserved exactly, including a known phrase embedded in user or remote content")
    func unknownNoticesRemainUnchanged() {
        let english = Locale(identifier: "en")
        for message in [
            "Неизвестное сообщение сервера", "  Профиль сохранён  ",
            "Мой статус: Профиль сохранён", "Не удалось обновить профиль: неизвестная причина",
            "Мой авторский текст с English и русским", "", "Already in English",
        ] {
            #expect(ProfileSettingsCopy.notice(message, locale: english) == message)
        }
    }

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

    @Test("Privacy presentation follows the account language without changing allowed access values")
    func privacyLocale() {
        let english = Locale(identifier: "en_US")
        let russian = Locale(identifier: "ru_RU")
        for category in PrivacyCategory.allCases {
            #expect(ProfileSettingsCopy.privacyCategory(category, locale: russian) == category.title)
            #expect(ProfileSettingsCopy.privacyCategory(category, locale: english) != category.title)
        }
        #expect(PrivacyCategory.groups.allowedValues.map {
            ProfileSettingsCopy.visibility($0, locale: english)
        } == ["Everyone", "My contacts"])
        #expect(ProfileSettingsCopy.visibility(.nobody, locale: english) == "Nobody")
        #expect(ProfileSettingsCopy.background(.automatic, locale: english) == "Match theme")
        #expect(ProfileSettingsCopy.notice("remote explanation", locale: english) == "remote explanation")
    }
}
