import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Forward confirmation recipient validation")
struct ForwardMessageReviewTests {
    private let account = AccountID("forward-account")
    private let source = ClientMessageID("forward-source")

    @Test("A reviewed recipient cannot be reused by another source or account")
    func replacementSourceAndAccountInvalidateReview() {
        let target = target()
        let review = ForwardMessageReview(sourceID: source, accountID: account, targetID: target.chatID)
        #expect(review.target(sourceID: source, accountID: account, availableTargets: [target]) == target)
        #expect(review.target(sourceID: ClientMessageID("new-source"), accountID: account, availableTargets: [target]) == nil)
        #expect(review.target(sourceID: source, accountID: AccountID("other-account"), availableTargets: [target]) == nil)
    }

    @Test("Removed recipients and lost posting rights invalidate confirmation")
    func refreshedPermissionsMustStillAllowForwarding() {
        let target = target()
        let review = ForwardMessageReview(sourceID: source, accountID: account, targetID: target.chatID)
        #expect(review.target(sourceID: source, accountID: account, availableTargets: []) == nil)
        let readOnly = MessagingForwardTarget(accountID: account, chatID: target.chatID,
                                             title: target.title, kind: .channel, role: .member)
        #expect(review.target(sourceID: source, accountID: account, availableTargets: [readOnly]) == nil)
        let foreign = MessagingForwardTarget(accountID: AccountID("other-account"), chatID: target.chatID,
                                            title: target.title, kind: .personal, role: .member)
        #expect(review.target(sourceID: source, accountID: account, availableTargets: [foreign]) == nil)
    }

    private func target() -> MessagingForwardTarget {
        MessagingForwardTarget(accountID: account, chatID: ChatID("forward-target"),
                               title: "Recipient", kind: .personal, role: .member)
    }
}
