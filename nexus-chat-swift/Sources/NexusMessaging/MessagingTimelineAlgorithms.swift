import Foundation
import NexusDomain

/// The ordering strategy is internal test evidence, not observable store
/// state. It lets deterministic tests prove that large, already ordered pages
/// do not silently regress to an `O(n log n)` comparison path.
enum MessagingTimelineOrderingStrategy: Equatable {
    case alreadyOrdered
    case twoRunLinearMerge
    case comparatorSortFallback
}

struct MessagingTimelineOrderingDiagnostics: Equatable {
    var inputCount = 0
    var visibleCount = 0
    var duplicateCount = 0
    var comparisonCount = 0
    var strategy: MessagingTimelineOrderingStrategy = .alreadyOrdered
}

enum MessagingTimelineOrdering {
    static func ordered(_ values: [Message]) -> [Message] {
        var diagnostics = MessagingTimelineOrderingDiagnostics()
        return ordered(values, diagnostics: &diagnostics)
    }

    static func ordered(
        _ values: [Message],
        diagnostics: inout MessagingTimelineOrderingDiagnostics
    ) -> [Message] {
        diagnostics = MessagingTimelineOrderingDiagnostics(
            inputCount: values.count
        )

        // Preserve the legacy rule exactly: invisible values never enter the
        // duplicate race; a higher version wins, and an equal-version value
        // appearing later replaces the earlier value.
        var uniqueIndexes: [ClientMessageID: Int] = [:]
        uniqueIndexes.reserveCapacity(values.count)
        var unique: [Message] = []
        unique.reserveCapacity(values.count)
        for value in values {
            guard isTimelineVisible(value) else { continue }
            if let index = uniqueIndexes[value.clientMessageID] {
                diagnostics.duplicateCount += 1
                guard unique[index].version <= value.version else { continue }
                unique[index] = value
            } else {
                uniqueIndexes[value.clientMessageID] = unique.count
                unique.append(value)
            }
        }
        diagnostics.visibleCount = unique.count
        guard unique.count > 1 else { return unique }

        // The legacy comparator is not transitive when sequenced and local
        // (nil-sequence) messages are mixed. Never infer runs in that case:
        // defer to the exact comparator sort used before this optimization.
        let firstHasSequence = unique[0].sequence != nil
        guard unique.dropFirst().allSatisfy({
            ($0.sequence != nil) == firstHasSequence
        }) else {
            diagnostics.strategy = .comparatorSortFallback
            return comparatorSorted(unique, diagnostics: &diagnostics)
        }

        var firstRunEnd: Int?
        for index in 1..<unique.count {
            if orderedBefore(
                unique[index],
                unique[index - 1],
                diagnostics: &diagnostics
            ) {
                if firstRunEnd != nil {
                    diagnostics.strategy = .comparatorSortFallback
                    return comparatorSorted(unique, diagnostics: &diagnostics)
                }
                firstRunEnd = index
            }
        }

        guard let split = firstRunEnd else {
            diagnostics.strategy = .alreadyOrdered
            return unique
        }

        diagnostics.strategy = .twoRunLinearMerge
        var result: [Message] = []
        result.reserveCapacity(unique.count)
        var left = 0
        var right = split
        while left < split, right < unique.count {
            if orderedBefore(
                unique[right],
                unique[left],
                diagnostics: &diagnostics
            ) {
                result.append(unique[right])
                right += 1
            } else {
                result.append(unique[left])
                left += 1
            }
        }
        if left < split { result.append(contentsOf: unique[left..<split]) }
        if right < unique.count {
            result.append(contentsOf: unique[right..<unique.count])
        }
        return result
    }

    static func isOrderedBefore(_ lhs: Message, _ rhs: Message) -> Bool {
        if let left = lhs.sequence, let right = rhs.sequence, left != right {
            return left < right
        }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id < rhs.id
    }

    static func isTimelineVisible(_ message: Message) -> Bool {
        guard message.deliveryState != .deleted else { return false }
        if case .deleted = message.content { return false }
        return true
    }

    private static func orderedBefore(
        _ lhs: Message,
        _ rhs: Message,
        diagnostics: inout MessagingTimelineOrderingDiagnostics
    ) -> Bool {
        diagnostics.comparisonCount += 1
        return isOrderedBefore(lhs, rhs)
    }

    private static func comparatorSorted(
        _ values: [Message],
        diagnostics: inout MessagingTimelineOrderingDiagnostics
    ) -> [Message] {
        var comparisons = 0
        let result = values.sorted { lhs, rhs in
            comparisons += 1
            return isOrderedBefore(lhs, rhs)
        }
        diagnostics.comparisonCount += comparisons
        return result
    }
}

struct MessagingMediaLookupKey: Hashable {
    let assetID: AssetID
    let documentID: String?
}

/// A stable asset may occur in more than one row. Keeping membership sets
/// preserves the legacy fail-closed ambiguity rule while making the ordinary
/// unique lookup constant-time in the timeline size.
struct MessagingTimelineAssetIndex {
    private var clientIDsByKey:
        [MessagingMediaLookupKey: Set<ClientMessageID>] = [:]

    mutating func insert(
        clientMessageID: ClientMessageID,
        attachment: MediaAttachment
    ) {
        for key in Self.keys(for: attachment) {
            clientIDsByKey[key, default: []].insert(clientMessageID)
        }
    }

    mutating func remove(
        clientMessageID: ClientMessageID,
        attachment: MediaAttachment
    ) {
        for key in Self.keys(for: attachment) {
            guard var clientIDs = clientIDsByKey[key] else { continue }
            clientIDs.remove(clientMessageID)
            if clientIDs.isEmpty {
                clientIDsByKey.removeValue(forKey: key)
            } else {
                clientIDsByKey[key] = clientIDs
            }
        }
    }

    func uniqueClientMessageID(
        for attachment: MediaAttachment
    ) -> ClientMessageID? {
        let documentID = attachment.documentID ?? attachment.document?.id
        let key = MessagingMediaLookupKey(
            assetID: attachment.assetID,
            documentID: documentID
        )
        guard let clientIDs = clientIDsByKey[key], clientIDs.count == 1
        else { return nil }
        return clientIDs.first
    }

    func clientMessageIDs(
        assetID: AssetID,
        documentID: String? = nil
    ) -> Set<ClientMessageID> {
        clientIDsByKey[MessagingMediaLookupKey(
            assetID: assetID,
            documentID: documentID
        )] ?? []
    }

    private static func keys(
        for attachment: MediaAttachment
    ) -> Set<MessagingMediaLookupKey> {
        var keys: Set<MessagingMediaLookupKey> = [MessagingMediaLookupKey(
            assetID: attachment.assetID,
            documentID: nil
        )]
        if let documentID = attachment.documentID {
            keys.insert(MessagingMediaLookupKey(
                assetID: attachment.assetID,
                documentID: documentID
            ))
        }
        if let documentID = attachment.document?.id {
            keys.insert(MessagingMediaLookupKey(
                assetID: attachment.assetID,
                documentID: documentID
            ))
        }
        return keys
    }
}
