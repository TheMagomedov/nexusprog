import Foundation
import Testing
@testable import NexusCalls

@Suite("Call terminal status presentation")
struct CallStatusPresentationTests {
    @Test("Distinct final call dispositions retain their meaning in both interface languages")
    func localizedTerminalReasons() {
        let cases: [(CallTerminalDisposition?, String, String)] = [
            (nil, "Звонок завершён", "Call ended"),
            (.remoteEnded, "Звонок завершён", "Call ended"),
            (.unanswered, "Нет ответа", "No answer"),
            (.declinedElsewhere, "Отклонён на другом устройстве", "Declined on another device"),
            (.answeredElsewhere, "Принят на другом устройстве", "Answered on another device"),
            (.failed, "Не удалось соединиться", "Could not connect"),
        ]
        for (disposition, russian, english) in cases {
            #expect(CallStatusPresentation.ended(disposition, locale: Locale(identifier: "ru_RU")) == russian)
            #expect(CallStatusPresentation.ended(disposition, locale: Locale(identifier: "en_US")) == english)
        }
    }
}
