import Foundation

enum CallStatusPresentation {
    static func ended(_ disposition: CallTerminalDisposition?, locale: Locale) -> String {
        let names: (String, String)
        switch disposition {
        case .remoteEnded, nil: names = ("Звонок завершён", "Call ended")
        case .unanswered: names = ("Нет ответа", "No answer")
        case .declinedElsewhere: names = ("Отклонён на другом устройстве", "Declined on another device")
        case .answeredElsewhere: names = ("Принят на другом устройстве", "Answered on another device")
        case .failed: names = ("Не удалось соединиться", "Could not connect")
        }
        return locale.language.languageCode?.identifier == "ru" ? names.0 : names.1
    }
}
