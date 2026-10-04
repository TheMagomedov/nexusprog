import Testing
@testable import NexusMessaging

@Suite("Embedded attachment gallery capability boundary")
struct ConversationAttachmentPickerTests {
    @Test("Gallery filters never offer a transport disabled for the chat")
    func restrictedGalleryUsesOnlyItsAllowedMediaKind() {
        let photos = MessagingCapabilityPolicy(enabled: [.photo, .document])
        let videos = MessagingCapabilityPolicy(enabled: [.video, .voice])
        #expect(ConversationAttachmentGalleryScope.available(in: photos) == [.photos])
        #expect(ConversationAttachmentGalleryScope.available(in: videos) == [.videos])
        #expect(ConversationAttachmentGalleryScope.recents.resolved(in: photos) == .photos)
        #expect(ConversationAttachmentGalleryScope.recents.resolved(in: videos) == .videos)
    }

    @Test("A stale gallery filter cannot survive capability revocation")
    func staleFilterFallsBackOrDisappearsWhenCapabilitiesChange() {
        let noMedia = MessagingCapabilityPolicy(enabled: [.text, .document])
        let videoOnly = MessagingCapabilityPolicy(enabled: [.video])
        for scope in ConversationAttachmentGalleryScope.allCases {
            #expect(scope.resolved(in: noMedia) == nil)
        }
        #expect(ConversationAttachmentGalleryScope.photos.resolved(in: videoOnly) == .videos)
        #expect(ConversationAttachmentGalleryScope.photos.resolved(in: .verifiedFoundation) == .photos)
        #expect(ConversationAttachmentGalleryScope.recents.resolved(in: .verifiedFoundation) == .recents)
    }
}
