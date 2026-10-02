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
        switch message {
        case "Данные очищены": text(message, "Data cleared", locale: locale)
        case "Все очищаемые данные удалены": text(message, "All available data cleared", locale: locale)
        default: message
        }
    }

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
