import Foundation
import SwiftUI

/// Publication age deliberately excludes seconds and updates at minute cadence.
/// Media playback and recording durations use their own precise clocks.
public enum NexusTimestampPresentation {
    public static func text(
        for date: Date,
        relativeTo now: Date = .now,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let russian = locale.language.languageCode?.identifier == "ru"
        let age = max(0, now.timeIntervalSince(date))
        if age < 60 { return russian ? "Сейчас" : "Now" }
        if age < 3_600 {
            return russian ? "\(Int(age / 60)) мин" : "\(Int(age / 60))m"
        }
        if calendar.isDate(date, inSameDayAs: now) {
            return russian ? "\(Int(age / 3_600)) ч" : "\(Int(age / 3_600))h"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return russian ? "Вчера" : "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "dMMM" : "dMMMy")
        return formatter.string(from: date)
    }
}

public struct NexusRelativeTimestamp: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    private let date: Date

    public init(date: Date) { self.date = date }

    public var body: some View {
        TimelineView(.periodic(from: date, by: 60)) { context in
            Text(NexusTimestampPresentation.text(
                for: date, relativeTo: context.date, calendar: calendar, locale: locale
            ))
            .accessibilityLabel(date.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(locale)))
        }
    }
}
