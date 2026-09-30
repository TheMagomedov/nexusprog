import Foundation
import NexusLocalization
import Testing
@testable import NexusAuth

@Suite("Authentication localization")
struct AuthLocalizationTests {
    @Test("Every typed Auth message resolves in RU and EN")
    func everyMessageResolves() {
        let messages: [AuthUserMessage] = [
            .recoveryAccepted,
            .acceptedCodeStorageFailed,
            .profileCreatedRecovery,
            .sessionExpired,
            .profileUnavailable,
            .invalidEmail,
            .invalidCode,
            .invalidUsername,
            .invalidDisplayName,
            .accountNotFound,
            .emailAlreadyRegistered,
            .accountBlocked,
            .invalidOrExpiredCode,
            .usernameTaken,
            .rateLimited(seconds: 7),
            .rateLimited(seconds: 65),
            .authorizationRequired,
            .forbidden,
            .notFound,
            .conflict,
            .transport,
            .timeout,
            .cancelled,
            .rejected,
            .payloadTooLarge,
            .updateRequired,
            .serverUnavailable,
            .unsupportedResponse,
            .storage,
            .requestFailed,
        ]

        for message in messages {
            let russian = message.localized(
                locale: NexusLanguage.russian.locale
            )
            let english = message.localized(
                locale: NexusLanguage.english.locale
            )
            #expect(!russian.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty)
            #expect(!english.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty)
            #expect(!russian.contains("auth."))
            #expect(!english.contains("auth."))
            #expect(!russian.contains("%@"))
            #expect(!english.contains("%@"))
        }
    }

    @Test("Representative Auth messages preserve RU and translate to EN")
    func representativeMessagesAreExact() {
        #expect(
            AuthUserMessage.invalidEmail.localized(
                locale: Locale(identifier: "ru-RU")
            ) == "Введите корректный email"
        )
        #expect(
            AuthUserMessage.invalidEmail.localized(
                locale: Locale(identifier: "en-US")
            ) == "Enter a valid email"
        )
        #expect(
            AuthUserMessage.sessionExpired.localized(
                locale: Locale(identifier: "ru")
            ) == "Сессия истекла. Войдите снова."
        )
        #expect(
            AuthUserMessage.sessionExpired.localized(
                locale: Locale(identifier: "en")
            ) == "Session expired. Sign in again."
        )
    }

    @Test("Rate-limit formatting is bounded and locale-explicit")
    func rateLimitFormattingIsLocaleExplicit() {
        #expect(
            AuthUserMessage.rateLimited(seconds: 7).localized(
                locale: Locale(identifier: "ru")
            ) == "Слишком много запросов. Лимит сервера: 7 сек."
        )
        #expect(
            AuthUserMessage.rateLimited(seconds: 7).localized(
                locale: Locale(identifier: "en")
            ) == "Too many requests. Server limit: 7s."
        )
        #expect(
            AuthUserMessage.rateLimited(seconds: 65).localized(
                locale: Locale(identifier: "ru")
            ) == "Слишком много запросов. Лимит сервера: 1:05."
        )
        #expect(
            AuthUserMessage.rateLimited(seconds: 100_000).localized(
                locale: Locale(identifier: "en")
            ) == "Too many requests. Server limit: 60:00."
        )
    }
}
