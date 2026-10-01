import Foundation
import Testing
@testable import NexusDesignSystem

@Suite("Publication time without seconds")
struct NexusTimestampPresentationTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 12))!
    }
    private func text(age: TimeInterval, locale: String = "ru_RU") -> String {
        NexusTimestampPresentation.text(for: now.addingTimeInterval(-age), relativeTo: now,
                                       calendar: calendar, locale: Locale(identifier: locale))
    }

    @Test func minuteAndHourBoundariesNeverExposeSeconds() {
        #expect(text(age: -120) == "Сейчас")
        #expect(text(age: 0) == "Сейчас")
        #expect(text(age: 59.99) == "Сейчас")
        #expect(text(age: 60) == "1 мин")
        #expect(text(age: 475) == "7 мин")
        #expect(text(age: 3_599) == "59 мин")
        #expect(text(age: 3_600) == "1 ч")
        #expect(text(age: 7_199) == "1 ч")
    }

    @Test func calendarDaysAndYearsUseDates() {
        #expect(text(age: 86_400) == "Вчера")
        let older = text(age: 3 * 86_400)
        #expect(older.contains("28"))
        #expect(!older.contains("2026"))
        let previousYear = calendar.date(from: DateComponents(year: 2025, month: 12, day: 31))!
        #expect(NexusTimestampPresentation.text(for: previousYear, relativeTo: now, calendar: calendar,
                                               locale: Locale(identifier: "ru_RU")).contains("2025"))
    }

    @Test func englishUsesTheSameCoarseGranularity() {
        #expect(text(age: 12, locale: "en_US") == "Now")
        #expect(text(age: 475, locale: "en_US") == "7m")
        #expect(text(age: 7_200, locale: "en_US") == "2h")
        #expect(text(age: 86_400, locale: "en_US") == "Yesterday")
    }
}
