import Foundation

/// Standalone policy regression; compile with NexusFeedShareDraftText.swift.
/// Native navigation, persistence and no-send behavior are covered by the UI harness.
@main
struct FeedShareDraftTextTests {
    static func main() {
        let marker = NSAttributedString.Key("existing-draft-marker")
        let original = NSMutableAttributedString(string: "Мой 👨‍👩‍👧‍👦 черновик\n", attributes: [marker: "keep"])
        let snapshot = original.copy() as! NSAttributedString
        let joined = NexusFeedShareDraftText.appending("  Автор · Nexus\n\nПубликация 🧑🏽‍💻\n", to: original)!
        precondition(joined.string == original.string + "\n\nАвтор · Nexus\n\nПубликация 🧑🏽‍💻")
        precondition(joined.attributedSubstring(from: NSRange(location: 0, length: original.length)).isEqual(to: snapshot))
        precondition(joined.attribute(marker, at: original.length + 2, effectiveRange: nil) == nil)
        precondition(original.isEqual(to: snapshot), "Sharing must not mutate the caller's draft")

        let empty = NSAttributedString(string: "")
        precondition(NexusFeedShareDraftText.appending(" Post ", to: empty)?.string == "Post")
        precondition(NexusFeedShareDraftText.appending(" \n\t", to: original) == nil)
        precondition(original.isEqual(to: snapshot), "Rejected sharing must preserve the draft")

        let longDraft = NSAttributedString(string: String(repeating: "a", count: 4_200))
        let longJoined = NexusFeedShareDraftText.appending("Post", to: longDraft)!
        precondition(longJoined.length == 4_206, "The bridge must never silently truncate an existing draft")
        print("PASS: Feed share preserves attributed/Unicode/existing drafts and rejects empty excerpts")
    }
}
