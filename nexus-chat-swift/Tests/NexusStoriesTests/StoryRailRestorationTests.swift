import Testing
@testable import NexusStories

@Suite("Story rail reading-position restoration")
struct StoryRailRestorationTests {
    @Test("Preparing a mounted rail does not re-align a valid partial-tile reading position")
    func preparationKeepsTheNativeOffset() {
        let own = StoryRailPresentationPolicy.ownTileID
        let peer = StoryRailPresentationPolicy.peerTileID("peer-b")
        #expect(StoryRailPresentationPolicy.preparationTarget(own,
            availableGroupIDs: [], hasPrepared: false) == own)
        #expect(StoryRailPresentationPolicy.preparationTarget(own,
            availableGroupIDs: ["peer-b"], hasPrepared: true) == nil)
        #expect(StoryRailPresentationPolicy.preparationTarget(peer,
            availableGroupIDs: ["peer-a", "peer-b"], hasPrepared: true) == nil)
        // Data reordering and composer dismissal are not new scroll requests.
        #expect(StoryRailPresentationPolicy.preparationTarget(peer,
            availableGroupIDs: ["peer-b", "peer-a"], hasPrepared: true) == nil)
    }

    @Test("Preparing after a missing or removed anchor restores only an available story")
    func preparationRecoversInvalidPosition() {
        let peer = StoryRailPresentationPolicy.peerTileID("peer-b")
        #expect(StoryRailPresentationPolicy.preparationTarget(nil,
            lastVisiblePositionID: peer, availableGroupIDs: ["peer-b"], hasPrepared: true) == peer)
        #expect(StoryRailPresentationPolicy.preparationTarget(peer,
            availableGroupIDs: [], hasPrepared: true) == StoryRailPresentationPolicy.ownTileID)
    }

    @Test("Closing a composer preserves the peer being read, including after reordering")
    func preservesPeer() {
        let peer = StoryRailPresentationPolicy.peerTileID("peer-b")
        #expect(StoryRailPresentationPolicy.restoredPosition(peer, availableGroupIDs: ["peer-a", "peer-b"]) == peer)
        #expect(StoryRailPresentationPolicy.restoredPosition(peer, availableGroupIDs: ["peer-b", "peer-a"]) == peer)
        // A collapsed/covered ScrollView may temporarily publish a nil anchor.
        #expect(StoryRailPresentationPolicy.restoredPosition(nil, lastVisiblePositionID: peer,
            availableGroupIDs: ["peer-b", "peer-a"]) == peer)
    }

    @Test("Removed peers fall back while the deliberately revealed create tile stays visible")
    func removedOrCreatePosition() {
        let own = StoryRailPresentationPolicy.ownTileID
        #expect(StoryRailPresentationPolicy.restoredPosition(StoryRailPresentationPolicy.peerTileID("removed"),
            availableGroupIDs: ["peer-a"]) == own)
        #expect(StoryRailPresentationPolicy.restoredPosition(StoryRailPresentationPolicy.createTileID,
            availableGroupIDs: ["peer-a"]) == StoryRailPresentationPolicy.createTileID)
        #expect(StoryRailPresentationPolicy.preparationTarget(StoryRailPresentationPolicy.createTileID,
            availableGroupIDs: ["peer-a"], hasPrepared: true) == nil)
        #expect(StoryRailPresentationPolicy.restoredPosition(nil, lastVisiblePositionID: StoryRailPresentationPolicy.createTileID,
            availableGroupIDs: ["peer-a"]) == StoryRailPresentationPolicy.createTileID)
        #expect(StoryRailPresentationPolicy.restoredPosition(nil, availableGroupIDs: []) == own)
        #expect(StoryRailPresentationPolicy.restoredPosition(own, availableGroupIDs: []) == own)
    }
}
