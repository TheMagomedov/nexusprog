import Foundation
import NexusDesignSystem

enum ProfileSettingsCopy {
    static func text(_ russian: String, _ english: String, locale: Locale) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }

    static func appearance(_ appearance: ProfileAppearance, locale: Locale) -> String {
        appearance == .dark
            ? text("Тёмная", "Dark", locale: locale)
            : text("Светлая", "Light", locale: locale)
    }

    static func privacyCategory(_ category: PrivacyCategory, locale: Locale) -> String {
        switch category {
        case .lastSeen: text("Время посещения", "Last seen", locale: locale)
        case .profilePhoto: text("Фото профиля", "Profile photo", locale: locale)
        case .bio: text("О себе", "About", locale: locale)
        case .status: text("Статус", "Status", locale: locale)
        case .calls: text("Звонки", "Calls", locale: locale)
        case .groups: text("Группы и чаты", "Groups and chats", locale: locale)
        case .readReceipts: text("Отчёты о прочтении", "Read receipts", locale: locale)
        }
    }

    static func visibility(_ visibility: PrivacyVisibility, locale: Locale) -> String {
        switch visibility {
        case .everyone: text("Все", "Everyone", locale: locale)
        case .contacts: text("Мои контакты", "My contacts", locale: locale)
        case .nobody: text("Никто", "Nobody", locale: locale)
        }
    }

    static func category(_ category: ProfileDataCategory, locale: Locale) -> String {
        switch category {
        case .messageCache: text("Кэш сообщений", "Message cache", locale: locale)
        case .chatCache: text("Кэш чатов", "Chat cache", locale: locale)
        case .temporaryFiles: text("Временные файлы", "Temporary files", locale: locale)
        case .documentsAndMedia: text("Документы и медиа", "Documents and media", locale: locale)
        }
    }

    static func background(_ selection: NexusChatBackgroundSelection, locale: Locale) -> String {
        switch selection {
        case .automatic: text("По теме", "Match theme", locale: locale)
        case .darkDefault: text("Nexus Ночь", "Nexus Night", locale: locale)
        case .lightDefault: text("Nexus Свет", "Nexus Light", locale: locale)
        case .wallpaper01: text("Фон 1", "Wallpaper 1", locale: locale)
        case .wallpaper02: text("Фон 2", "Wallpaper 2", locale: locale)
        case .wallpaper03: text("Фон 3", "Wallpaper 3", locale: locale)
        case .wallpaper04: text("Фон 4", "Wallpaper 4", locale: locale)
        case .custom: text("Из галереи", "From Photos", locale: locale)
        }
    }

    static func notice(_ message: String, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return message }
        if let translated = englishNotices[message] { return translated }
        // ProfileStore may wrap one of its sanitized failures after a refresh.
        // Translate that wrapper only when its entire payload is also known.
        let refreshPrefix = "Не удалось обновить профиль: "
        if message.hasPrefix(refreshPrefix),
           let detail = englishNotices[String(message.dropFirst(refreshPrefix.count))] {
            return "Could not refresh profile: \(detail)"
        }
        return message
    }

    /// Exact client-owned copy only. Never inspect or translate profile content,
    /// arbitrary backend messages, URL diagnostics or validation payloads.
    private static let englishNotices: [String: String] = [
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
        "Не удалось выполнить операцию. Попробуйте ещё раз.": "Could not complete the action. Try again.",
        "Этот username уже занят": "This username is already taken",
        "Изменение имени отключено до подтверждения серверного контракта": "Name editing is currently unavailable",
        "Анимированный аватар доступен с подпиской Nexus Plus": "Animated avatars require Nexus Plus",
        "Серверный идентификатор имеет небезопасный формат": "Could not validate this item. Refresh and try again.",
        "Нельзя отозвать текущую сессию с этого экрана": "You cannot end your current session from this screen",
        "Очистка отключена: владелец хранилища не подключён": "Storage cleanup is currently unavailable",
        "Серверный контракт изменения имени пока не подтверждён": "Name editing is currently unavailable",
        "Серверный контракт изменения имени пока не подтверждён. Предыдущий клиент менял его только локально.": "Name editing is currently unavailable",
        "Внешнее оформление подписки не подтверждено для этой сборки": "External subscription checkout is unavailable in this version",
        "Аккаунт не поддерживает двухэтапную проверку": "Two-step verification is unavailable for this account",
        "Сначала создайте ключ настройки": "Create a setup key first",
        "Сначала загрузите профиль": "Load your profile first",
        "Не удалось открыть страницу оплаты": "Could not open the payment page",
        "Username сохранён": "Username saved",
        "Имя сохранено": "Name saved",
        "Описание сохранено": "About information saved",
        "Статус сохранён": "Status saved",
        "Профиль сохранён": "Profile saved",
        "Фото профиля обновлено": "Profile photo updated",
        "Основное фото изменено": "Main photo changed",
        "Фото удалено": "Photo deleted",
        "Двухэтапная проверка включена": "Two-step verification enabled",
        "Код-пароль включён": "Passcode enabled",
        "Код-пароль отключён": "Passcode disabled",
        "Сессия отозвана": "Session ended",
        "Другие сессии отозваны": "Other sessions ended",
        "Настройки приватности сброшены": "Privacy settings reset",
        "Настройка сохранена": "Setting saved",
        "Пользователь разблокирован": "Person unblocked",
        "Данные очищены": "Data cleared",
        "Все очищаемые данные удалены": "All available data cleared",
    ]

    static func byteCount(_ count: Int64, locale: Locale) -> String {
        ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: locale)
            .format(max(0, count))
    }
}

enum ProfileStoragePresentation {
    /// Count only categories the data manager actually measured. Normalizing
    /// as Double also preserves proportions if their Int64 sum saturates.
    static func fraction(_ item: ProfileDataItem, in snapshot: ProfileDataSnapshot) -> Double {
        let total = snapshot.items.reduce(0.0) { $0 + Double($1.byteCount) }
        guard total > 0, total.isFinite else { return 0 }
        return min(1, max(0, Double(item.byteCount) / total))
    }

    static func clearableBytes(in snapshot: ProfileDataSnapshot) -> Int64 {
        snapshot.items.filter(\.canClear).reduce(0) { total, item in
            let (sum, overflow) = total.addingReportingOverflow(item.byteCount)
            return overflow ? Int64.max : sum
        }
    }
}
