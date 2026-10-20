import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Conversation media pager boundaries")
struct ConversationMediaGalleryTests {
    @Test("Protected, view-once and unsupported items never enter the ordinary pager")
    func displayBoundaryAndStableDeduplication() {
        let photo = MediaAttachment(assetID: AssetID("photo"), kind: .photo)
        let protected = MediaAttachment(assetID: AssetID("protected"), kind: .photo, isProtected: true)
        let once = MediaAttachment(assetID: AssetID("once"), kind: .video, isViewOnce: true)
        let audio = MediaAttachment(assetID: AssetID("audio"), kind: .audio)
        let video = MediaAttachment(assetID: AssetID("video"), kind: .video)
        #expect(ConversationMediaGalleryPolicy.visibleAttachments([photo, protected, once, audio, photo, video]) == [photo, video])
    }

    @Test("A large gallery materializes only the selected page and its neighbours")
    func boundedPageWindow() {
        let ids = (0..<1_000).map { AssetID("asset-\($0)") }
        #expect(ConversationMediaGalleryPolicy.loadedIDs(ids, selected: ids[500]) == Set(ids[499...501]))
        #expect(ConversationMediaGalleryPolicy.loadedIDs(ids, selected: ids[0]) == Set(ids[0...1]))
        #expect(ConversationMediaGalleryPolicy.loadedIDs(ids, selected: ids[999]) == Set(ids[998...999]))
        #expect(ConversationMediaGalleryPolicy.loadedIDs([], selected: ids[0]).isEmpty)
        #expect(ConversationMediaGalleryPolicy.loadedIDs(ids, selected: AssetID("removed")).isEmpty)
    }
}
