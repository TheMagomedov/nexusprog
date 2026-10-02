import Foundation

/// Comment UI follows SwiftUI's selected app locale, including in-app language changes.
struct FeedCommentCopy {
    let locale: Locale
    var isRussian: Bool { locale.language.languageCode?.identifier == "ru" }
    func text(_ russian: String, _ english: String) -> String { isRussian ? russian : english }
    func sticker(_ value: FeedCommentSticker) -> String {
        guard !isRussian else { return value.title }
        return switch value {
        case .hello: "Hello!"
        case .love: "With love"
        case .thanks: "Thank you!"
        case .wow: "Wow!"
        case .celebrate: "Hooray!"
        case .idea: "An idea"
        case .coffee: "Coffee break"
        case .support: "Here for you"
        }
    }
    func recordingFailure(_ failure: FeedCommentRecorder.Failure) -> String {
        switch failure {
        case .permission: text("Разрешите доступ к микрофону в настройках приложения.", "Allow microphone access in the app's settings.")
        case .start: text("Не удалось начать запись. Повторите попытку.", "Couldn't start recording. Try again.")
        case .interrupted: text("Запись прервана. Сохранённый черновик не изменился.", "Recording was interrupted. Your saved draft is unchanged.")
        case .tooShort: text("Запись слишком короткая. Удерживать кнопку не нужно — нажмите её ещё раз, чтобы закончить.", "The recording is too short. Tap again when you're ready to finish.")
        }
    }
    static func duration(_ value: Double) -> String {
        let seconds = max(0, Int(value.isFinite ? value : 0))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
