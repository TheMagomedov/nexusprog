import Foundation
import NexusCore

/// Canonical security boundary for account/user identifiers that cross
/// authentication, protected persistence, and account-cleanup code. It does
/// not normalize: a padded value is a different, untrusted wire value and is
/// rejected instead of being aliased to another account.
public enum NexusAccountIdentifierPolicy {
    public static let maximumUTF8Bytes = 160

    public static func isValid(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= maximumUTF8Bytes
            && value == value.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }
}

public enum AccountIDTag: Sendable {}
public enum UserIDTag: Sendable {}
public enum ChatIDTag: Sendable {}
public enum MessageIDTag: Sendable {}
public enum ClientMessageIDTag: Sendable {}
public enum ThreadIDTag: Sendable {}
public enum StoryIDTag: Sendable {}
public enum AssetIDTag: Sendable {}
public enum TransferIDTag: Sendable {}
public enum EventIDTag: Sendable {}

public typealias AccountID = EntityID<AccountIDTag>
public typealias UserID = EntityID<UserIDTag>
public typealias ChatID = EntityID<ChatIDTag>
public typealias MessageID = EntityID<MessageIDTag>
public typealias ClientMessageID = EntityID<ClientMessageIDTag>
public typealias ThreadID = EntityID<ThreadIDTag>
public typealias StoryID = EntityID<StoryIDTag>
public typealias AssetID = EntityID<AssetIDTag>
public typealias TransferID = EntityID<TransferIDTag>
public typealias EventID = EntityID<EventIDTag>
