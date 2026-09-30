import Foundation
import NexusDomain
import NexusLocalization
import Testing
@testable import NexusAppFeature

@Suite("Profile credential cache persistence")
@MainActor
struct ProfileCredentialCachePersistenceTests {
    @Test("Only the latest same-account projection can finish the lane")
    func latestProjectionWinsAndSuccessfulValueDeduplicates() throws {
        let generation = try generation(for: "account-a")
        let accountID = AccountID("account-a")
        let first = try projection(
            accountID: accountID,
            username: "first"
        )
        let latest = try projection(
            accountID: accountID,
            username: "latest"
        )
        var state = ProfileCredentialCachePersistenceState()

        let firstAdmission = state.begin(
            projection: first,
            localeGeneration: generation,
            hasInFlightTask: false
        )
        let firstTicket = try #require(firstAdmission)
        let duplicateAdmission = state.begin(
            projection: first,
            localeGeneration: generation,
            hasInFlightTask: true
        )
        #expect(duplicateAdmission == nil)

        let latestAdmission = state.begin(
            projection: latest,
            localeGeneration: generation,
            hasInFlightTask: true
        )
        let latestTicket = try #require(latestAdmission)
        #expect(!state.isLatest(firstTicket))
        #expect(state.isLatest(latestTicket))

        // A late completion from the predecessor cannot clear or mark the
        // successor as persisted.
        state.finish(firstTicket, didPersist: true)
        #expect(state.isLatest(latestTicket))
        state.finish(latestTicket, didPersist: true)
        #expect(!state.isLatest(latestTicket))
        let persistedDuplicate = state.begin(
            projection: latest,
            localeGeneration: generation,
            hasInFlightTask: false
        )
        #expect(persistedDuplicate == nil)
    }

    @Test("A -> B -> A does not join the stale A activation")
    func sameProjectionFromNewActivationIsNotLost() throws {
        let accountID = AccountID("account-a")
        let profile = try projection(
            accountID: accountID,
            username: "same"
        )
        let session = NexusLocaleSession(
            preferences: NexusLanguagePreferences(),
            systemPreferredLanguages: ["en"]
        )
        let firstGeneration = try #require(
            session.activate(accountID: accountID.rawValue)
        )
        session.deactivateAccount()
        let secondGeneration = try #require(
            session.activate(accountID: accountID.rawValue)
        )
        #expect(firstGeneration != secondGeneration)

        var state = ProfileCredentialCachePersistenceState()
        let staleAdmission = state.begin(
            projection: profile,
            localeGeneration: firstGeneration,
            hasInFlightTask: false
        )
        let staleTicket = try #require(staleAdmission)
        let currentAdmission = state.begin(
            projection: profile,
            localeGeneration: secondGeneration,
            hasInFlightTask: true
        )
        let currentTicket = try #require(currentAdmission)

        #expect(!state.isLatest(staleTicket))
        #expect(state.isLatest(currentTicket))
        state.finish(staleTicket, didPersist: false)
        #expect(state.isLatest(currentTicket))
    }

    @Test("Reset rejects late completion and allows a clean retry")
    func resetPreventsResurrection() throws {
        let generation = try generation(for: "account-a")
        let profile = try projection(
            accountID: AccountID("account-a"),
            username: "profile"
        )
        var state = ProfileCredentialCachePersistenceState()
        let oldAdmission = state.begin(
            projection: profile,
            localeGeneration: generation,
            hasInFlightTask: false
        )
        let oldTicket = try #require(oldAdmission)

        state.reset()
        #expect(!state.isLatest(oldTicket))
        state.finish(oldTicket, didPersist: true)

        // A cancelled task finishing after logout/reset cannot recreate the
        // in-memory persisted marker and suppress a later legitimate write.
        let retryAdmission = state.begin(
            projection: profile,
            localeGeneration: generation,
            hasInFlightTask: false
        )
        #expect(retryAdmission != nil)
    }

    private func generation(
        for accountID: String
    ) throws -> NexusLocaleAccountGeneration {
        let session = NexusLocaleSession(
            preferences: NexusLanguagePreferences(),
            systemPreferredLanguages: ["en"]
        )
        return try #require(session.activate(accountID: accountID))
    }

    private func projection(
        accountID: AccountID,
        username: String
    ) throws -> ProfileCredentialCacheProjection {
        try #require(ProfileCredentialCacheProjection(
            profile: UserProfile(
                userID: UserID(accountID.rawValue),
                email: "\(username)@example.test",
                username: username,
                displayName: username.capitalized
            ),
            accountID: accountID
        ))
    }
}
