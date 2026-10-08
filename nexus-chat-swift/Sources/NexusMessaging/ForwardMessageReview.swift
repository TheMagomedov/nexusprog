import NexusDomain

/// A review belongs to one source message and one account. Resolve the
/// recipient again at confirmation so a refreshed permission list, account
/// change or replacement source cannot reuse an earlier selection.
struct ForwardMessageReview: Equatable {
    let sourceID: ClientMessageID
    let accountID: AccountID
    let targetID: ChatID

    func target(
        sourceID: ClientMessageID,
        accountID: AccountID,
        availableTargets: [MessagingForwardTarget]
    ) -> MessagingForwardTarget? {
        guard self.sourceID == sourceID, self.accountID == accountID else { return nil }
        return availableTargets.first {
            $0.chatID == targetID && $0.accountID == accountID && $0.isWritable
        }
    }
}
