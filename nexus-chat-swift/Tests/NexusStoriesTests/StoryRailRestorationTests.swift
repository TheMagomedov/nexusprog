import Testing
@testable import NexusStories

@Suite("Story rail reading-position restoration")
struct StoryRailRestorationTests {
    @Test("Closing a composer preserves the peer being read, including after reordering")
    func preservesPeer() {
        let peer = StoryRailPresentationPolicy.peerTileID("peer-b")
        #expect(StoryRailPresentationPolicy.restoredPosition(peer, availableGroupIDs: ["peer-a", "peer-b"]) == peer)
        #expect(StoryRailPresentationPolicy.restoredPosition(peer, availableGroupIDs: ["peer-b", "peer-a"]) == peer)
        // A collapsed/covered ScrollView may temporarily publish a nil anchor.
        #expect(StoryRailPresentationPolicy.restoredPosition(nil, lastVisiblePositionID: peer,
            availableGroupIDs: ["peer-b", "peer-a"]) == peer)
    }

    @Test("A removed peer and the add-story tile return to an existing own position")
    func removedOrCreatePosition() {
        let own = StoryRailPresentationPolicy.ownTileID
        #expect(StoryRailPresentationPolicy.restoredPosition(StoryRailPresentationPolicy.peerTileID("removed"),
            availableGroupIDs: ["peer-a"]) == own)
        #expect(StoryRailPresentationPolicy.restoredPosition(StoryRailPresentationPolicy.createTileID,
            availableGroupIDs: ["peer-a"]) == own)
        #expect(StoryRailPresentationPolicy.restoredPosition(nil, availableGroupIDs: []) == own)
        #expect(StoryRailPresentationPolicy.restoredPosition(own, availableGroupIDs: []) == own)
    }
}
