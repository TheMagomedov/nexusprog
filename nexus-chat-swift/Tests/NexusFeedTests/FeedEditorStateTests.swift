import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed editor draft transitions")
struct FeedEditorStateTests {
    @Test("Preparing a note never creates a poll or changes its authored text")
    func notePreparation() {
        var draft = FeedDraft(title: "Title", body: "Body")
        let original = draft
        for _ in 0..<3 { FeedDraftEditing.prepare(&draft) }
        #expect(draft == original)
        #expect(draft.poll == nil)
    }

    @Test("Only selecting Poll creates two options, and repeated preparation preserves their identities")
    func explicitSelection() throws {
        var draft = FeedDraft()
        FeedDraftEditing.selectKind(.poll, in: &draft)
        let poll = try #require(draft.poll)
        #expect(poll.options.count == 2)
        #expect(Set(poll.options.map(\.id)).count == 2)
        FeedDraftEditing.prepare(&draft)
        #expect(draft.poll == poll)
    }

    @Test("A late hidden poll binding cannot attach a poll to a text draft")
    func ignoresInactiveProjection() {
        var draft = FeedDraft(title: "Note", body: "Entered body")
        let hidden = FeedPoll(options: [FeedPollOption(text: ""), FeedPollOption(text: "")])
        FeedDraftEditing.updatePoll(hidden, expectedID: hidden.id, in: &draft)
        #expect(draft.kind == .text)
        #expect(draft.poll == nil)
        #expect(draft.title == "Note")
        #expect(draft.body == "Entered body")
    }

    @Test("Returning to Note drops only a never-edited placeholder and rejects its late callback")
    func leavingUntouchedPoll() throws {
        var draft = FeedDraft(title: "Note")
        FeedDraftEditing.selectKind(.poll, in: &draft)
        let old = try #require(draft.poll)
        FeedDraftEditing.selectKind(.text, in: &draft)
        FeedDraftEditing.updatePoll(old, expectedID: old.id, in: &draft)
        #expect(draft.poll == nil)
        #expect(draft.kind == .text)
    }

    @Test("Entered poll data survives changing formats and cannot be overwritten by an obsolete editor")
    func preservesEnteredPoll() throws {
        var draft = FeedDraft()
        FeedDraftEditing.selectKind(.poll, in: &draft)
        var entered = try #require(draft.poll)
        entered.question = "Choose?"; entered.options[0].text = "One"
        FeedDraftEditing.updatePoll(entered, expectedID: entered.id, in: &draft)
        FeedDraftEditing.selectKind(.text, in: &draft)
        #expect(draft.poll == entered)
        FeedDraftEditing.selectKind(.poll, in: &draft)
        let obsolete = FeedPoll(question: "Obsolete", options: [])
        FeedDraftEditing.updatePoll(obsolete, expectedID: obsolete.id, in: &draft)
        #expect(draft.poll == entered)
    }

    @Test("Opening a persisted text draft repairs a blank poll without removing typed text")
    func repairsBlankLegacyPlaceholder() {
        var draft = FeedDraft(title: "Nexus composer QA", body: "Typed body",
                              poll: FeedPoll(options: [FeedPollOption(text: ""), FeedPollOption(text: "")]))
        FeedDraftEditing.prepare(&draft)
        #expect(draft.poll == nil)
        #expect(draft.title == "Nexus composer QA")
        #expect(draft.body == "Typed body")
    }
}
