import Foundation

enum CallHistorySearchPolicy {
    static func filter(_ records: [CallHistoryRecord], query: String, locale: Locale) -> [CallHistoryRecord] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return records }
        return records.filter { record in
            tokens.allSatisfy {
                record.peerName.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
            }
        }
    }
}
