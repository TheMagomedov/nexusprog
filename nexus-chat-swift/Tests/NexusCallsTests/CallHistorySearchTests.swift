import Foundation
import Testing
@testable import NexusCalls

@Suite("Call search scope")
struct CallHistorySearchTests {
    @Test func searchesNamesWithWhitespaceCaseAndDiacritics() throws {
        let records = try [record("José Álvarez", id: "one"), record("Александра", id: "two")]
        #expect(CallHistorySearchPolicy.filter(records, query: " JOSE  alvarez ", locale: Locale(identifier: "en")).map(\.peerName) == ["José Álvarez"])
        #expect(CallHistorySearchPolicy.filter(records, query: "АЛЕКС", locale: Locale(identifier: "ru")).map(\.peerName) == ["Александра"])
        #expect(CallHistorySearchPolicy.filter(records, query: " \n ", locale: .current) == records)
        #expect(CallHistorySearchPolicy.filter(records, query: "not-a-call", locale: .current).isEmpty)
    }

    private func record(_ name: String, id: String) throws -> CallHistoryRecord {
        try CallHistoryRecord(callID: CallID(id), peerID: CallUserID(id), peerName: name,
            peerAvatarURL: nil, direction: .incoming, media: .audio, status: "completed", startedAt: nil, durationSeconds: nil)
    }
}
