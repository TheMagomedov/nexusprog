import NexusCore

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

