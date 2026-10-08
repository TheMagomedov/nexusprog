import Foundation

enum NotificationSettingsCopy {
    static func text(_ ru: String, _ en: String, locale: Locale) -> String {
        locale.language.languageCode?.identifier == "ru" ? ru : en
    }

    static func title(_ category: NotificationCategory, locale: Locale) -> String {
        let english: String
        switch category {
        case .messages: english = "Private messages"
        case .calls: english = "Calls"
        case .channels: english = "Channels"
        case .mentions: english = "Mentions"
        }
        return text(category.title, english, locale: locale)
    }

    static func subtitle(_ category: NotificationCategory, locale: Locale) -> String {
        let english: String
        switch category {
        case .messages: english = "New messages in private chats"
        case .calls: english = "Incoming voice and video calls"
        case .channels: english = "New channel posts"
        case .mentions: english = "When someone mentions you in a conversation"
        }
        return text(category.subtitle, english, locale: locale)
    }

    static func notice(_ value: String, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return value }
        return englishNotices[value] ?? value
    }

    // Exact client-owned notices only: never translate or expose arbitrary
    // response diagnostics, nor change the repository's cache/edit policy.
    private static let englishNotices: [String: String] = [
        "Не удалось обновить настройки с сервера. Показаны значения по умолчанию.": "Couldn't refresh settings. Default values are shown.",
        "Не удалось обновить настройки с сервера. Показаны сохранённые значения.": "Couldn't refresh settings. Saved values are shown.",
        "Не удалось сохранить настройки уведомлений": "Couldn't save notification settings",
        "Настройки уведомлений сохранены": "Notification settings saved",
        "Нет подключения. Проверьте интернет и повторите.": "No connection. Check your internet and try again.",
        "Сервер не ответил. Попробуйте ещё раз.": "The server did not respond. Try again.",
        "Сессия завершена. Войдите снова.": "Your session has ended. Sign in again.",
        "Это действие сейчас недоступно.": "This action is currently unavailable.",
        "Данные больше недоступны.": "This information is no longer available.",
        "Данные изменились. Обновите и повторите.": "The information has changed. Refresh and try again.",
        "Слишком много попыток. Попробуйте позже.": "Too many attempts. Try again later.",
        "Сервис временно недоступен. Попробуйте позже.": "The service is temporarily unavailable. Try again later.",
        "Проверьте введённые данные и повторите.": "Check your input and try again.",
        "Не удалось обработать ответ сервера.": "Could not process the server response.",
        "Файл или данные слишком большие.": "The file or data is too large.",
        "Обновите Nexus, чтобы продолжить.": "Update Nexus to continue.",
        "Не удалось сохранить данные на устройстве.": "Could not save data on this device.",
        "Не удалось выполнить действие. Попробуйте ещё раз.": "Could not complete the action. Try again.",
    ]
}
