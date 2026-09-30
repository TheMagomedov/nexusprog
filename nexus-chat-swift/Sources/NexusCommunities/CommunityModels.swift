import Foundation
import NexusCore

public enum CommunitiesSection: String, CaseIterable, Hashable, Identifiable,
  Sendable
{
  case contacts
  case groups
  case channels

  public var id: Self { self }

  public var title: String {
    switch self {
    case .contacts: "Контакты"
    case .groups: "Группы"
    case .channels: "Каналы"
    }
  }

  public var systemImage: String {
    switch self {
    case .contacts: "person.2.fill"
    case .groups: "person.3.fill"
    case .channels: "megaphone.fill"
    }
  }

}

public enum CommunitiesPhase: Equatable, Sendable {
  case idle
  case loading
  case content
  case empty
  case failed(String)
}

/// A local presentation preference for the contacts directory. It never
/// mutates server contact data and therefore remains safe while offline.
public enum ContactSortOrder: String, CaseIterable, Hashable, Identifiable,
  Sendable
{
  case presence
  case name

  public var id: Self { self }

  public var title: String {
    switch self {
    case .presence: "Сначала в сети"
    case .name: "По имени"
    }
  }

  func ordered(_ values: [CommunityUser]) -> [CommunityUser] {
    switch self {
    case .presence:
      return values.enumerated().sorted { lhs, rhs in
        if lhs.element.isOnline != rhs.element.isOnline {
          return lhs.element.isOnline
        }
        return lhs.offset < rhs.offset
      }.map(\.element)
    case .name:
      return values.sorted { lhs, rhs in
        let comparison = lhs.resolvedName.localizedCaseInsensitiveCompare(
          rhs.resolvedName
        )
        if comparison != .orderedSame {
          return comparison == .orderedAscending
        }
        return lhs.id < rhs.id
      }
    }
  }
}

public struct CommunityUser: Identifiable, Equatable, Sendable {
  public let id: String
  public let email: String
  public let username: String
  public let displayName: String
  public let localName: String?
  public let avatarURL: URL?
  public let isOnline: Bool
  public let lastSeen: String?
  public let bio: String?
  public let status: String?
  public let isBlocked: Bool
  public let blockedMe: Bool

  public init(
    id: String,
    email: String = "",
    username: String = "",
    displayName: String = "",
    localName: String? = nil,
    avatarURL: URL? = nil,
    isOnline: Bool = false,
    lastSeen: String? = nil,
    bio: String? = nil,
    status: String? = nil,
    isBlocked: Bool = false,
    blockedMe: Bool = false
  ) {
    self.id = id
    self.email = email
    self.username = username
    self.displayName = displayName
    self.localName = localName
    self.avatarURL = avatarURL
    self.isOnline = isOnline
    self.lastSeen = lastSeen
    self.bio = bio
    self.status = status
    self.isBlocked = isBlocked
    self.blockedMe = blockedMe
  }

  public var resolvedName: String {
    if let localName = localName?.trimmingCharacters(
      in: .whitespacesAndNewlines
    ), !localName.isEmpty {
      return localName
    }
    let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !display.isEmpty { return display }
    let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
    return username.isEmpty ? "Пользователь" : username
  }

  public var usernameLabel: String? {
    let value = username.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : "@\(value)"
  }

  public func replacingLocalName(_ value: String?) -> Self {
    Self(
      id: id,
      email: email,
      username: username,
      displayName: displayName,
      localName: value,
      avatarURL: avatarURL,
      isOnline: isOnline,
      lastSeen: lastSeen,
      bio: bio,
      status: status,
      isBlocked: isBlocked,
      blockedMe: blockedMe
    )
  }

  public func replacingBlockState(_ value: Bool) -> Self {
    Self(
      id: id,
      email: email,
      username: username,
      displayName: displayName,
      localName: localName,
      avatarURL: avatarURL,
      isOnline: isOnline,
      lastSeen: lastSeen,
      bio: bio,
      status: status,
      isBlocked: value,
      blockedMe: blockedMe
    )
  }
}

/// A photo returned by the authenticated
/// `GET /users/{user_id}/profile-photos` contract. Profile media is never
/// synthesized from a contact avatar: only server-confirmed photos appear in
/// the gallery.
public struct CommunityProfilePhoto: Identifiable, Equatable, Sendable {
  public let id: String
  public let url: URL
  public let isCurrent: Bool
  public let createdAt: Date?

  public init(
    id: String,
    url: URL,
    isCurrent: Bool = false,
    createdAt: Date? = nil
  ) {
    self.id = id
    self.url = url
    self.isCurrent = isCurrent
    self.createdAt = createdAt
  }
}

enum ContactProfileSection: String, CaseIterable, Hashable, Identifiable,
  Sendable
{
  case photos
  case groups

  var id: Self { self }

  var title: String {
    switch self {
    case .photos: "Фото"
    case .groups: "Группы"
    }
  }

  var systemImage: String {
    switch self {
    case .photos: "photo.on.rectangle.angled"
    case .groups: "person.3.fill"
    }
  }

  /// Production exposes only categories backed by server-confirmed data.
  /// Unsupported messaging categories are deliberately absent rather than
  /// looking interactive and ending in an unavailable placeholder.
  static func available(photoCount: Int, mutualGroupCount: Int) -> [Self] {
    var result: [Self] = []
    if photoCount > 0 { result.append(.photos) }
    if mutualGroupCount > 0 { result.append(.groups) }
    return result
  }
}

enum CommunityProfileSection: String, CaseIterable, Hashable, Identifiable,
  Sendable
{
  case overview
  case members

  var id: Self { self }

  var title: String {
    switch self {
    case .overview: "Обзор"
    case .members: "Участники"
    }
  }

  var systemImage: String {
    switch self {
    case .overview: "info.circle.fill"
    case .members: "person.3.fill"
    }
  }

  /// The member directory is privacy-sensitive and appears only after the
  /// server has explicitly confirmed membership. Unknown/pending states never
  /// inherit a Telegram-like tab that the current account cannot authorize.
  static func available(for membership: CommunityMembership) -> [Self] {
    membership.isMember ? [.overview, .members] : [.overview]
  }
}

struct ContactProfileField: Equatable, Sendable {
  let title: String
  let systemImage: String
  let value: String

  /// Privacy-sensitive fields are rendered only when the backend returned a
  /// non-empty value. "Not specified" rows would incorrectly imply access to
  /// data that the other user's privacy settings may have hidden. Internal
  /// backend identifiers are routing keys, not profile copy, and must never be
  /// exposed in this user-facing collection.
  static func confirmedFields(for user: CommunityUser) -> [Self] {
    var result: [Self] = []
    append(
      user.usernameLabel,
      title: "Username",
      systemImage: "at",
      to: &result
    )
    append(user.email, title: "Email", systemImage: "envelope", to: &result)
    append(
      user.status,
      title: "Статус",
      systemImage: "quote.bubble",
      to: &result
    )
    append(
      user.bio,
      title: "О себе",
      systemImage: "text.alignleft",
      to: &result
    )
    return result
  }

  private static func append(
    _ rawValue: String?,
    title: String,
    systemImage: String,
    to result: inout [Self]
  ) {
    guard let value = rawValue?.trimmingCharacters(
      in: .whitespacesAndNewlines
    ), !value.isEmpty else { return }
    result.append(Self(title: title, systemImage: systemImage, value: value))
  }
}

public enum CommunityKind: String, CaseIterable, Equatable, Sendable {
  case group
  case channel

  public var title: String {
    switch self {
    case .group: "Группа"
    case .channel: "Канал"
    }
  }

  public var pluralTitle: String {
    switch self {
    case .group: "Группы"
    case .channel: "Каналы"
    }
  }

  public var systemImage: String {
    switch self {
    case .group: "person.3.fill"
    case .channel: "megaphone.fill"
    }
  }
}

public enum CommunityRole: Equatable, Sendable {
  case owner
  case admin
  case member
  case unknown(String)

  public init(wireValue: String?) {
    let value =
      wireValue?.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? ""
    switch value {
    case "owner": self = .owner
    case "admin": self = .admin
    case "member": self = .member
    default: self = .unknown(value)
    }
  }

  public var wireValue: String {
    switch self {
    case .owner: "owner"
    case .admin: "admin"
    case .member: "member"
    case .unknown(let value): value
    }
  }

  public var title: String {
    switch self {
    case .owner: "Владелец"
    case .admin: "Администратор"
    case .member: "Участник"
    case .unknown: "Роль не определена"
    }
  }

  public var rank: Int {
    switch self {
    case .owner: 0
    case .admin: 1
    case .member: 2
    case .unknown: 3
    }
  }
}

public enum CommunityMembership: Equatable, Sendable {
  case member(role: CommunityRole)
  case notMember
  case pending
  case unknown

  public var role: CommunityRole? {
    guard case .member(let role) = self else { return nil }
    return role
  }

  public var isMember: Bool {
    if case .member = self { return true }
    return false
  }
}

public struct Community: Identifiable, Equatable, Sendable {
  public let id: String
  public let kind: CommunityKind
  public let title: String
  public let avatarURL: URL?
  public let description: String?
  /// Server-authoritative visibility. `nil` means the response did not carry
  /// either confirmed wire alias and must never be presented as private.
  public let isPublic: Bool?
  /// Server-authoritative join policy. `nil` means the response omitted it;
  /// callers must not infer that approval is disabled.
  public let requiresApproval: Bool?
  public let participantIDs: [String]
  public let memberCount: Int?
  public let membership: CommunityMembership
  public let myPermissions: [String: Bool]
  public let lastMessage: String?
  public let lastMessageAt: Date?
  public let unreadCount: Int
  public let isMuted: Bool
  public let isArchived: Bool
  public let isPinned: Bool

  public init(
    id: String,
    kind: CommunityKind,
    title: String,
    avatarURL: URL? = nil,
    description: String? = nil,
    isPublic: Bool? = nil,
    requiresApproval: Bool? = nil,
    participantIDs: [String] = [],
    memberCount: Int? = nil,
    membership: CommunityMembership = .unknown,
    myPermissions: [String: Bool] = [:],
    lastMessage: String? = nil,
    lastMessageAt: Date? = nil,
    unreadCount: Int = 0,
    isMuted: Bool = false,
    isArchived: Bool = false,
    isPinned: Bool = false
  ) {
    self.id = id
    self.kind = kind
    self.title = title
    self.avatarURL = avatarURL
    self.description = description
    self.isPublic = isPublic
    self.requiresApproval = requiresApproval
    self.participantIDs = participantIDs
    self.memberCount = memberCount
    self.membership = membership
    self.myPermissions = myPermissions
    self.lastMessage = lastMessage
    self.lastMessageAt = lastMessageAt
    self.unreadCount = max(0, unreadCount)
    self.isMuted = isMuted
    self.isArchived = isArchived
    self.isPinned = isPinned
  }

  public func replacingMembership(_ value: CommunityMembership) -> Self {
    Self(
      id: id,
      kind: kind,
      title: title,
      avatarURL: avatarURL,
      description: description,
      isPublic: isPublic,
      requiresApproval: requiresApproval,
      participantIDs: participantIDs,
      memberCount: memberCount,
      membership: value,
      myPermissions: myPermissions,
      lastMessage: lastMessage,
      lastMessageAt: lastMessageAt,
      unreadCount: unreadCount,
      isMuted: isMuted,
      isArchived: isArchived,
      isPinned: isPinned
    )
  }

  public func replacingDetails(
    title: String,
    description: String?,
    isPublic: Bool,
    requiresApproval: Bool
  ) -> Self {
    Self(
      id: id,
      kind: kind,
      title: title,
      avatarURL: avatarURL,
      description: description,
      isPublic: isPublic,
      requiresApproval: requiresApproval,
      participantIDs: participantIDs,
      memberCount: memberCount,
      membership: membership,
      myPermissions: myPermissions,
      lastMessage: lastMessage,
      lastMessageAt: lastMessageAt,
      unreadCount: unreadCount,
      isMuted: isMuted,
      isArchived: isArchived,
      isPinned: isPinned
    )
  }

  public func replacingAuthorization(
    membership: CommunityMembership,
    permissions: [String: Bool]
  ) -> Self {
    Self(
      id: id,
      kind: kind,
      title: title,
      avatarURL: avatarURL,
      description: description,
      isPublic: isPublic,
      requiresApproval: requiresApproval,
      participantIDs: participantIDs,
      memberCount: memberCount,
      membership: membership,
      myPermissions: permissions,
      lastMessage: lastMessage,
      lastMessageAt: lastMessageAt,
      unreadCount: unreadCount,
      isMuted: isMuted,
      isArchived: isArchived,
      isPinned: isPinned
    )
  }

  public func replacingMuted(_ value: Bool) -> Self {
    Self(
      id: id,
      kind: kind,
      title: title,
      avatarURL: avatarURL,
      description: description,
      isPublic: isPublic,
      requiresApproval: requiresApproval,
      participantIDs: participantIDs,
      memberCount: memberCount,
      membership: membership,
      myPermissions: myPermissions,
      lastMessage: lastMessage,
      lastMessageAt: lastMessageAt,
      unreadCount: unreadCount,
      isMuted: value,
      isArchived: isArchived,
      isPinned: isPinned
    )
  }

  /// The server community identifier is also the chat identifier. Routing is
  /// available only for a confirmed member and a bounded, non-control value;
  /// callers must never synthesize a conversation from a title or list index.
  public var authoritativeChatID: String? {
    guard membership.isMember else { return nil }
    let value = id.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.utf8.count <= 512,
      !value.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      })
    else { return nil }
    return value
  }
}

/// A fail-closed presentation state for the channel conversation previews in
/// Figma frames `6972:31153` (join) and `6972:31561` (subscribed). It is
/// derived exclusively from server-authoritative membership data.
public enum CommunityChannelAccessState: Equatable, Sendable {
  case canJoin(requiresApproval: Bool?)
  case pending
  case subscribed(chatID: String, isMuted: Bool)
  case unavailable

  public static func resolve(_ community: Community) -> Self {
    guard community.kind == .channel else { return .unavailable }
    switch community.membership {
    case .notMember:
      return .canJoin(requiresApproval: community.requiresApproval)
    case .pending:
      return .pending
    case .member:
      guard let chatID = community.authoritativeChatID else {
        return .unavailable
      }
      return .subscribed(chatID: chatID, isMuted: community.isMuted)
    case .unknown:
      return .unavailable
    }
  }
}

public struct CommunitySearchResult: Identifiable, Equatable, Sendable {
  public let id: String
  public let kind: CommunityKind
  public let title: String
  public let avatarURL: URL?
  public let memberCount: Int
  public let membership: CommunityMembership
  public let requiresApproval: Bool?

  public init(
    id: String,
    kind: CommunityKind,
    title: String,
    avatarURL: URL? = nil,
    memberCount: Int = 0,
    membership: CommunityMembership = .unknown,
    requiresApproval: Bool? = nil
  ) {
    self.id = id
    self.kind = kind
    self.title = title
    self.avatarURL = avatarURL
    self.memberCount = max(0, memberCount)
    self.membership = membership
    self.requiresApproval = requiresApproval
  }
}

public struct CommunityMember: Identifiable, Equatable, Sendable {
  public let userID: String
  public let username: String
  public let displayName: String
  public let avatarURL: URL?
  public let isOnline: Bool
  public let role: CommunityRole
  public let customTitle: String?
  public let permissions: [String: Bool]

  public var id: String { userID }

  public init(
    userID: String,
    username: String = "",
    displayName: String = "",
    avatarURL: URL? = nil,
    isOnline: Bool = false,
    role: CommunityRole = .member,
    customTitle: String? = nil,
    permissions: [String: Bool] = [:]
  ) {
    self.userID = userID
    self.username = username
    self.displayName = displayName
    self.avatarURL = avatarURL
    self.isOnline = isOnline
    self.role = role
    self.customTitle = customTitle
    self.permissions = permissions
  }

  public var resolvedName: String {
    let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !display.isEmpty { return display }
    let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
    return username.isEmpty ? "Пользователь" : username
  }

}

public struct CommunityCreationDraft: Equatable, Sendable {
  public static let maximumTitleLength =
    CommunityEditDraft.maximumTitleLength
  public static let maximumDescriptionLength =
    CommunityEditDraft.maximumDescriptionLength
  public static let maximumParticipantCount = 1_000
  public static let maximumParticipantIDBytes = 512
  public static let maximumAvatarURLBytes = 2_048

  public var kind: CommunityKind
  public var title: String
  public var participantIDs: [String]
  public var avatarURL: String?
  public var description: String?
  public var isPublic: Bool
  public var requiresApproval: Bool

  public init(
    kind: CommunityKind,
    title: String = "",
    participantIDs: [String] = [],
    avatarURL: String? = nil,
    description: String? = nil,
    isPublic: Bool = false,
    requiresApproval: Bool = false
  ) {
    self.kind = kind
    self.title = title
    self.participantIDs = participantIDs
    self.avatarURL = avatarURL
    self.description = description
    self.isPublic = isPublic
    self.requiresApproval = requiresApproval
  }

  public func validated(currentUserID: String) throws -> Self {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title.count <= Self.maximumTitleLength else {
      throw CommunityContractError.invalidTitle
    }

    let owner = currentUserID.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !owner.isEmpty,
      owner.utf8.count <= Self.maximumParticipantIDBytes,
      !owner.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      })
    else { throw CommunityContractError.invalidIdentifier }

    guard participantIDs.count <= Self.maximumParticipantCount else {
      throw CommunityContractError.invalidParticipants
    }
    var seen = Set<String>()
    var participants: [String] = []
    participants.reserveCapacity(participantIDs.count)
    for value in participantIDs {
      let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
      if clean.isEmpty || clean == owner { continue }
      guard clean.utf8.count <= Self.maximumParticipantIDBytes,
        !clean.unicodeScalars.contains(where: {
          CharacterSet.controlCharacters.contains($0)
        })
      else { throw CommunityContractError.invalidIdentifier }
      if seen.insert(clean).inserted { participants.append(clean) }
    }

    let description = description?.trimmingCharacters(
      in: .whitespacesAndNewlines
    ) ?? ""
    guard description.count <= Self.maximumDescriptionLength else {
      throw CommunityContractError.invalidDescription
    }

    let avatar = try Self.validatedAvatarURL(avatarURL, kind: kind)
    return Self(
      kind: kind,
      title: title,
      participantIDs: participants,
      avatarURL: avatar,
      description: description.isEmpty ? nil : description,
      isPublic: isPublic,
      requiresApproval: requiresApproval
    )
  }

  private static func validatedAvatarURL(
    _ value: String?,
    kind: CommunityKind
  ) throws -> String? {
    // The audited create-channel request never sends avatar_url.
    guard kind == .group, let value else { return nil }
    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty else { return nil }
    guard clean.utf8.count <= maximumAvatarURLBytes,
      !clean.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      }),
      !clean.hasPrefix("//"),
      let components = URLComponents(string: clean),
      components.user == nil,
      components.password == nil,
      components.fragment == nil
    else { throw CommunityContractError.invalidAvatarURL }

    if components.scheme != nil || components.host != nil {
      let host = components.host?.lowercased() ?? ""
      let isNexus = host == "nexus-corp.ru"
        || host.hasSuffix(".nexus-corp.ru")
        || host == "nexus.chat"
        || host.hasSuffix(".nexus.chat")
      guard components.scheme?.lowercased() == "https",
        isNexus,
        components.port == nil || components.port == 443,
        !components.path.isEmpty
      else { throw CommunityContractError.invalidAvatarURL }
      return clean
    }

    // Legacy uploads may return an app-relative media path. Keep that shape,
    // but reject path traversal, scheme-like input and encoded separators.
    let path = components.percentEncodedPath
    let lowerPath = path.lowercased()
    let segments = components.path.split(separator: "/", omittingEmptySubsequences: true)
    guard !path.isEmpty,
      !clean.contains("\\"),
      !lowerPath.contains("%2f"),
      !lowerPath.contains("%5c"),
      !segments.contains(where: { $0 == "." || $0 == ".." })
    else { throw CommunityContractError.invalidAvatarURL }
    return clean
  }
}

public struct CommunityEditDraft: Equatable, Sendable {
  public static let maximumTitleLength = 64
  public static let maximumDescriptionLength = 300

  public var title: String
  public var description: String?
  public var isPublic: Bool
  public var requiresApproval: Bool

  public init(
    title: String,
    description: String?,
    isPublic: Bool,
    requiresApproval: Bool
  ) {
    self.title = title
    self.description = description
    self.isPublic = isPublic
    self.requiresApproval = requiresApproval
  }

  public func validated() throws -> Self {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title.count <= Self.maximumTitleLength else {
      throw CommunityContractError.invalidTitle
    }
    let description =
      description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard description.count <= Self.maximumDescriptionLength else {
      throw CommunityContractError.invalidDescription
    }
    return Self(
      title: title,
      description: description.isEmpty ? nil : description,
      isPublic: isPublic,
      requiresApproval: requiresApproval
    )
  }
}

public enum CommunityRemovalMode: Equatable, Sendable {
  case leave
  case deleteForEveryone

  public var forEveryone: Bool { self == .deleteForEveryone }
}

public struct CommunityInvite: Identifiable, Equatable, Sendable {
  public let code: String
  public let link: String?
  public let expiresAt: Date?
  public let isRevoked: Bool
  public let isExpired: Bool
  public let maximumUses: Int
  public let uses: Int

  public var id: String { code }

  public init(
    code: String,
    link: String? = nil,
    expiresAt: Date? = nil,
    isRevoked: Bool = false,
    isExpired: Bool = false,
    maximumUses: Int = 0,
    uses: Int = 0
  ) {
    self.code = code
    self.link = link
    self.expiresAt = expiresAt
    self.isRevoked = isRevoked
    self.isExpired = isExpired
    self.maximumUses = max(0, maximumUses)
    self.uses = max(0, uses)
  }

  public var isActive: Bool {
    guard !isRevoked, !isExpired else { return false }
    if let expiresAt, expiresAt <= Date() { return false }
    return maximumUses == 0 || uses < maximumUses
  }

  public func replacingRevoked(_ value: Bool) -> Self {
    Self(
      code: code,
      link: link,
      expiresAt: expiresAt,
      isRevoked: value,
      isExpired: isExpired,
      maximumUses: maximumUses,
      uses: uses
    )
  }
}

public struct CommunityJoinRequest: Identifiable, Equatable, Sendable {
  public let userID: String
  public let username: String
  public let displayName: String
  public let avatarURL: URL?
  public let inviteCode: String?

  public var id: String { userID }

  public init(
    userID: String,
    username: String = "",
    displayName: String = "",
    avatarURL: URL? = nil,
    inviteCode: String? = nil
  ) {
    self.userID = userID
    self.username = username
    self.displayName = displayName
    self.avatarURL = avatarURL
    self.inviteCode = inviteCode
  }

  public var resolvedName: String {
    let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    if !display.isEmpty { return display }
    let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
    return username.isEmpty ? "Пользователь" : username
  }
}

public enum CommunityJoinResult: Equatable, Sendable {
  case joined(Community)
  case pending(message: String?)
}

public enum CommunityMemberMutation: Equatable, Sendable {
  case promoteToAdmin(
    customTitle: String?,
    permissions: [String: Bool]
  )
  case demoteToMember
  case remove
}

public struct CommunityAccessPolicy: Equatable, Sendable {
  public let currentUserID: String
  public let actorRole: CommunityRole
  public let actorPermissions: [String: Bool]

  public init(
    currentUserID: String,
    actorRole: CommunityRole,
    actorPermissions: [String: Bool] = [:]
  ) {
    self.currentUserID = currentUserID
    self.actorRole = actorRole
    self.actorPermissions = actorPermissions
  }

  public var canManageCommunity: Bool {
    actorRole == .owner || actorRole == .admin
  }

  public var canEditCommunity: Bool {
    actorRole == .owner
      || (actorRole == .admin
        && actorPermissions["can_change_info"] == true)
  }

  public var canAddMembers: Bool {
    actorRole == .owner
      || (actorRole == .admin
        && actorPermissions["can_invite_users"] == true)
  }

  public var canCreateInvites: Bool { canAddMembers }
  public var canReviewJoinRequests: Bool { canAddMembers }

  public var canLeaveCommunity: Bool {
    actorRole == .owner || actorRole == .admin || actorRole == .member
  }

  public var canDeleteForEveryone: Bool { actorRole == .owner }

  public func allows(
    _ mutation: CommunityMemberMutation,
    target: CommunityMember
  ) -> Bool {
    guard !currentUserID.isEmpty, target.userID != currentUserID else {
      return false
    }
    switch mutation {
    case .promoteToAdmin:
      // The current backend contract does not expose the authoritative list
      // of assignable administrator permissions. Never manufacture a set of
      // privileges client-side, even for an owner.
      return false
    case .demoteToMember:
      return actorRole == .owner && target.role == .admin
    case .remove:
      guard target.role != .owner else { return false }
      if actorRole == .owner { return true }
      return actorRole == .admin && target.role == .member
    }
  }
}

public enum CommunityContractError: Error, Equatable, Sendable {
  case invalidIdentifier
  case invalidQuery
  case invalidTitle
  case invalidDescription
  case invalidParticipants
  case invalidAvatarURL
  case invalidLocalName
  case invalidReportReason
  case invalidInviteCode
  case invalidInviteParameters
  case communityPolicyContractUnavailable
  case adminPermissionContractUnavailable
  case actionNotAllowed
  case malformedResponse
}

extension CommunityContractError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .invalidIdentifier: "Некорректный идентификатор"
    case .invalidQuery: "Введите не менее двух символов"
    case .invalidTitle: "Введите название"
    case .invalidDescription: "Описание должно быть не длиннее 300 символов"
    case .invalidParticipants: "Слишком много участников"
    case .invalidAvatarURL: "Некорректная ссылка на аватар"
    case .invalidLocalName: "Локальное имя не может быть пустым"
    case .invalidReportReason: "Укажите причину жалобы длиной до 1000 символов"
    case .invalidInviteCode: "Не удалось распознать код приглашения"
    case .invalidInviteParameters: "Некорректные параметры приглашения"
    case .communityPolicyContractUnavailable:
      "Настройки доступа недоступны: сервер не передал текущую политику"
    case .adminPermissionContractUnavailable:
      "Назначение администратора недоступно: сервер не передал схему прав"
    case .actionNotAllowed: "Недостаточно прав для этого действия"
    case .malformedResponse: "Сервер вернул неподдерживаемый формат данных"
    }
  }
}

extension CommunityContractError: NexusUserPresentableError {
  public var nexusUserFacingErrorCode: NexusUserFacingErrorCode {
    switch self {
    case .actionNotAllowed:
      .permissionDenied
    case .malformedResponse:
      .invalidResponse
    case .communityPolicyContractUnavailable,
      .adminPermissionContractUnavailable:
      .serviceUnavailable
    case .invalidIdentifier, .invalidQuery, .invalidTitle,
      .invalidDescription, .invalidParticipants, .invalidAvatarURL,
      .invalidLocalName, .invalidReportReason, .invalidInviteCode,
      .invalidInviteParameters:
      .invalidInput
    }
  }
}

public enum CommunityReportReason {
  public static let maximumLength = 1_000

  public static func validated(_ value: String) throws -> String {
    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty, clean.count <= maximumLength else {
      throw CommunityContractError.invalidReportReason
    }
    return clean
  }
}

public enum CommunityInviteCode {
  public static func extract(from value: String) -> String? {
    var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }

    if let range = text.range(
      of: #"(?:https?://|nexus://)\S+"#,
      options: [.regularExpression, .caseInsensitive]
    ) {
      text = String(text[range])
    }

    if let components = URLComponents(string: text),
      components.scheme != nil
    {
      for name in ["code", "invite", "token"] {
        if let value = components.queryItems?.first(where: {
          $0.name == name
        })?.value, let clean = clean(value) {
          return clean
        }
      }
      let segments = components.path.split(separator: "/").map(String.init)
      if components.scheme?.lowercased() == "nexus",
        components.host?.lowercased() == "join"
      {
        return segments.first.flatMap(clean)
      }
      if let index = segments.firstIndex(where: {
        $0.lowercased() == "join" || $0.lowercased() == "invite"
      }), segments.indices.contains(index + 1) {
        return clean(segments[index + 1])
      }
      return nil
    }

    let lowercased = text.lowercased()
    for marker in ["/join/", "join/", "/invite/", "invite/"] {
      if let range = lowercased.range(of: marker, options: .backwards) {
        text = String(text[range.upperBound...])
        break
      }
    }
    text = text.components(separatedBy: "?").first ?? text
    text = text.components(separatedBy: "#").first ?? text
    return clean(text)
  }

  private static func clean(_ value: String) -> String? {
    let token =
      value
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .split(whereSeparator: \Character.isWhitespace)
      .first
      .map(String.init)?
      .replacingOccurrences(of: "/", with: "")
      .trimmingCharacters(
        in: CharacterSet(charactersIn: "<>\"'«»()[]{}.,;:!?")
          .union(.whitespacesAndNewlines)
      ) ?? ""
    return token.isEmpty ? nil : token
  }
}
