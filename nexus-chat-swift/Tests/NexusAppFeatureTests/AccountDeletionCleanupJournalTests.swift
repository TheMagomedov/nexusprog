import Foundation
import Testing
@testable import NexusAppFeature

@Suite("Account deletion cleanup journal")
struct AccountDeletionCleanupJournalTests {
    @Test("Confirmed cleanup marker survives a new journal instance")
    func roundTripAndClear() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = try AccountDeletionCleanupMarker(
            userID: "user-42",
            confirmedAt: Date(timeIntervalSince1970: 123_456)
        )

        try AccountDeletionCleanupJournal(root: root).record(marker)
        #expect(
            try AccountDeletionCleanupJournal(root: root).pendingMarker()
                == marker
        )
        try AccountDeletionCleanupJournal(root: root).clear()
        #expect(
            try AccountDeletionCleanupJournal(root: root).pendingMarker()
                == nil
        )
    }

    @Test("Logout cleanup intent survives relaunch and remains reversible")
    func logoutRoundTripAndClear() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = try AccountLogoutCleanupMarker(
            userID: "logout-user-42",
            requestedAt: Date(timeIntervalSince1970: 234_567)
        )

        try AccountLogoutCleanupJournal(root: root).record(marker)
        #expect(
            try AccountLogoutCleanupJournal(root: root).pendingMarker()
                == marker
        )
        try AccountLogoutCleanupJournal(root: root).clear()
        #expect(
            try AccountLogoutCleanupJournal(root: root).pendingMarker()
                == nil
        )
    }

    @Test("Marker refuses unsafe user identifiers")
    func validation() throws {
        #expect(throws: AccountDeletionCleanupJournalError.invalidMarker) {
            try AccountDeletionCleanupMarker(
                userID: "bad\nuser",
                confirmedAt: .now
            )
        }
        #expect(throws: AccountDeletionCleanupJournalError.invalidMarker) {
            try AccountDeletionCleanupMarker(
                userID: " padded-deletion ",
                confirmedAt: .now
            )
        }
        #expect(throws: AccountDeletionCleanupJournalError.invalidMarker) {
            try AccountLogoutCleanupMarker(
                userID: " bad-user ",
                requestedAt: .now
            )
        }
        let boundary = String(repeating: "a", count: 160)
        _ = try AccountDeletionCleanupMarker(
            userID: boundary,
            confirmedAt: .now
        )
        _ = try AccountLogoutCleanupMarker(
            userID: boundary,
            requestedAt: .now
        )
        #expect(throws: AccountDeletionCleanupJournalError.invalidMarker) {
            try AccountDeletionCleanupMarker(
                userID: boundary + "a",
                confirmedAt: .now
            )
        }
    }

    @Test("Corrupt marker is removed from the replay path")
    func corruptMarkerQuarantine() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let markerURL = root.appendingPathComponent(
            "account-deletion-cleanup-v1.json"
        )
        try Data("not-json".utf8).write(to: markerURL)
        let journal = AccountDeletionCleanupJournal(root: root)

        #expect(throws: (any Error).self) {
            _ = try journal.pendingMarker()
        }
        try journal.recordEmergencyPurgePending()
        #expect(journal.hasEmergencyPurgePending())
        try journal.finalizeEmergencyPurge()
        #expect(!journal.hasEmergencyPurgePending())
        #expect(try journal.pendingMarker() == nil)
        #expect(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(
                    "account-deletion-cleanup-v1.invalid"
                ).path
            )
        )
    }
}
