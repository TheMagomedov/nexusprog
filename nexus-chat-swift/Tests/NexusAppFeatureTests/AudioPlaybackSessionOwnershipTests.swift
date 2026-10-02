import Foundation
import NexusDomain
import Testing
@testable import NexusAppFeature

@MainActor
@Suite("Coordinator audio ownership", .serialized)
struct AudioPlaybackSessionOwnershipTests {
    @Test func accountSwitchRevokesThePreviousPlayerBeforeReturningANewOwner() throws {
        let (coordinator, root) = try makeCoordinator()
        defer { coordinator.cancel(); try? FileManager.default.removeItem(at: root) }
        let first = coordinator.audioPlaybackSession(for: UserID("audio-owner-a"))
        #expect(coordinator.audioPlaybackSession(for: UserID("audio-owner-a")) === first)
        let second = coordinator.audioPlaybackSession(for: UserID("audio-owner-b"))
        #expect(first.isRevoked)
        #expect(!second.isRevoked)
        #expect(second.accountID == AccountID("audio-owner-b"))
        #expect(coordinator.audioPlaybackSession(for: UserID("audio-owner-b")) === second)

        let returned = coordinator.audioPlaybackSession(for: UserID("audio-owner-a"))
        #expect(second.isRevoked)
        #expect(returned !== first)
        #expect(!returned.isRevoked)
        #expect(returned.accountID == first.accountID)
    }

    @Test func coordinatorCancellationPermanentlyRevokesReferencesRetainedByViews() throws {
        let (coordinator, root) = try makeCoordinator()
        defer { coordinator.cancel(); try? FileManager.default.removeItem(at: root) }
        let retained = coordinator.audioPlaybackSession(for: UserID("audio-owner"))
        coordinator.cancel()
        #expect(retained.isRevoked)
        retained.resume()
        #expect(!retained.isPlaying)
        #expect(retained.current == nil)
    }

    private func makeCoordinator() throws -> (NexusAppCoordinator, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexus-audio-owner-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let coordinator = try NexusAppComposition.production(
            databaseURL: root.appendingPathComponent("nexus.sqlite"),
            accountDeletionEndpoints: nil, rollout: .bundledProduction
        )
        return (coordinator, root)
    }
}
