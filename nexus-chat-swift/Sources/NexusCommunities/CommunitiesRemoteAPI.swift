import Foundation
import NexusCore
import NexusNetworking

public protocol NexusCommunitiesAPI: Sendable {
  func fetchContacts() async throws -> [CommunityUser]
  func searchUsers(query: String, limit: Int) async throws -> [CommunityUser]
  func fetchUser(id: String) async throws -> CommunityUser
  func fetchProfilePhotos(userID: String) async throws
    -> [CommunityProfilePhoto]
  func addContact(userID: String) async throws -> CommunityUser
  func renameContact(userID: String, localName: String) async throws
    -> CommunityUser?
  func removeContact(userID: String) async throws
  func blockUser(_ userID: String) async throws
  func unblockUser(_ userID: String) async throws
  func reportUser(_ userID: String, reason: String) async throws

  func fetchCommunities() async throws -> [Community]
  func fetchCommunity(id: String) async throws -> Community
  func fetchMembers(communityID: String) async throws -> [CommunityMember]
  func searchCommunities(
    kind: CommunityKind,
    query: String,
    limit: Int
  ) async throws -> [CommunitySearchResult]
  func createCommunity(_ draft: CommunityCreationDraft) async throws
    -> Community
  func updateCommunity(
    id: String,
    draft: CommunityEditDraft
  ) async throws
  func removeCommunity(
    id: String,
    forEveryone: Bool
  ) async throws
  func joinCommunity(id: String) async throws -> CommunityJoinResult
  func joinByInvite(_ value: String) async throws -> CommunityJoinResult

  func fetchInvites(communityID: String) async throws -> [CommunityInvite]
  func createInvite(
    communityID: String,
    expiresHours: Int,
    maximumUses: Int
  ) async throws -> CommunityInvite
  func revokeInvite(communityID: String, code: String) async throws
  func fetchJoinRequests(communityID: String) async throws
    -> [CommunityJoinRequest]
  func decideJoinRequest(
    communityID: String,
    userID: String,
    approve: Bool
  ) async throws

  func addMember(communityID: String, userID: String) async throws
  func updateMember(
    communityID: String,
    userID: String,
    role: CommunityRole,
    customTitle: String?,
    permissions: [String: Bool]?
  ) async throws
  func removeMember(communityID: String, userID: String) async throws
}

/// An optional capability kept separate from `NexusCommunitiesAPI` so preview
/// and test providers cannot accidentally claim that a notification mutation
/// succeeded. The live provider implements the confirmed OpenAPI operation.
public protocol NexusCommunityNotificationsAPI: Sendable {
  func setChatNotifications(chatID: String, enabled: Bool) async throws
}

public actor LiveNexusCommunitiesAPI: NexusCommunitiesAPI,
  NexusCommunityNotificationsAPI
{
  private let client: any NexusHTTPClient
  private let decoder: CommunitiesWireDecoder

  public init(
    client: any NexusHTTPClient,
    mediaBaseURL: URL? = nil
  ) {
    self.client = client
    decoder = CommunitiesWireDecoder(mediaBaseURL: mediaBaseURL)
  }

  public func fetchContacts() async throws -> [CommunityUser] {
    let response = try await client.send(
      APIRequest(method: .get, path: "/contacts/")
    )
    try response.requireSuccess()
    return try decoder.decodeUsers(response.body, listKeys: ["contacts"])
  }

  public func searchUsers(
    query: String,
    limit: Int = 20
  ) async throws -> [CommunityUser] {
    let clean = UserSearchNormalizer.normalize(query)
    guard clean.count >= 2, clean.unicodeScalars.count <= 128,
      !clean.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      })
    else { throw CommunityContractError.invalidQuery }
    let response = try await client.send(
      APIRequest(
        method: .get,
        path: "/users/search",
        query: [
          URLQueryItem(name: "q", value: clean),
          URLQueryItem(
            name: "limit",
            value: String(max(1, min(limit, 50)))
          ),
        ]
      )
    )
    try response.requireSuccess()
    let users = try decoder.decodeUsers(
      response.body,
      listKeys: ["users", "results", "items"]
    ).sorted { UserSearchNormalizer.precedes($0, $1, query: clean) }
    if !users.isEmpty { return users }
    return await findExactUser(identifier: clean).map { [$0] } ?? []
  }

  public func fetchUser(id: String) async throws -> CommunityUser {
    let id = try Self.pathComponent(id)
    let response = try await client.send(
      APIRequest(method: .get, path: "/users/\(id)")
    )
    try response.requireSuccess()
    return try decoder.decodeUser(response.body)
  }

  public func fetchProfilePhotos(userID: String) async throws
    -> [CommunityProfilePhoto]
  {
    let id = try Self.pathComponent(userID)
    let response = try await client.send(
      APIRequest(
        method: .get,
        path: "/users/\(id)/profile-photos"
      )
    )
    try response.requireSuccess()
    return try decoder.decodeProfilePhotos(response.body)
  }

  public func addContact(userID: String) async throws -> CommunityUser {
    struct Body: Encodable, Sendable {
      let userID: String

      enum CodingKeys: String, CodingKey {
        case userID = "user_id"
      }
    }
    let id = try Self.cleanIdentifier(userID)
    let response = try await client.send(
      APIRequest.json(
        method: .post,
        path: "/contacts/",
        body: Body(userID: id)
      )
    )
    try response.requireSuccess()
    return try decoder.decodeUser(response.body)
  }

  public func renameContact(
    userID: String,
    localName: String
  ) async throws -> CommunityUser? {
    struct Body: Encodable, Sendable {
      let localName: String

      enum CodingKeys: String, CodingKey {
        case localName = "local_name"
      }
    }
    let id = try Self.pathComponent(userID)
    let name = localName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name.unicodeScalars.count <= 100 else {
      throw CommunityContractError.invalidLocalName
    }
    let response = try await client.send(
      APIRequest.json(
        method: .patch,
        path: "/contacts/\(id)",
        body: Body(localName: name)
      )
    )
    try response.requireSuccess()
    guard response.statusCode != 204, !response.body.isEmpty else {
      return nil
    }
    return try decoder.decodeUser(response.body)
  }

  public func removeContact(userID: String) async throws {
    let id = try Self.pathComponent(userID)
    let response = try await client.send(
      APIRequest(method: .delete, path: "/contacts/\(id)")
    )
    try response.requireSuccess()
  }

  public func blockUser(_ userID: String) async throws {
    let id = try Self.safeUserPathSegment(userID)
    let response = try await client.send(
      APIRequest(method: .post, path: "/users/\(id)/block")
    )
    try response.requireSuccess()
  }

  public func unblockUser(_ userID: String) async throws {
    let id = try Self.safeUserPathSegment(userID)
    let response = try await client.send(
      APIRequest(method: .delete, path: "/users/\(id)/block")
    )
    try response.requireSuccess()
  }

  public func reportUser(_ userID: String, reason: String) async throws {
    struct Body: Encodable, Sendable { let reason: String }

    let id = try Self.safeUserPathSegment(userID)
    let reason = try CommunityReportReason.validated(reason)
    let response = try await client.send(
      APIRequest.json(
        method: .post,
        path: "/users/\(id)/report",
        body: Body(reason: reason)
      )
    )
    try response.requireSuccess()
  }

  public func fetchCommunities() async throws -> [Community] {
    let response = try await client.send(
      APIRequest(method: .get, path: "/chats/")
    )
    try response.requireSuccess()
    return try decoder.decodeCommunities(
      response.body,
      assumeMember: true
    ).filter { $0.kind == .group || $0.kind == .channel }
  }

  public func fetchCommunity(id: String) async throws -> Community {
    let id = try Self.pathComponent(id)
    let response = try await client.send(
      APIRequest(method: .get, path: "/chats/\(id)")
    )
    try response.requireSuccess()
    return try decoder.decodeCommunity(response.body)
  }

  public func setChatNotifications(
    chatID: String,
    enabled: Bool
  ) async throws {
    struct Body: Encodable, Sendable {
      let enabled: Bool
    }

    let id = try Self.pathComponent(chatID)
    let response = try await client.send(
      APIRequest.json(
        method: .patch,
        path: "/chats/\(id)/notifications",
        body: Body(enabled: enabled)
      )
    )
    try response.requireSuccess()
  }

  public func fetchMembers(communityID: String) async throws
    -> [CommunityMember]
  {
    let id = try Self.pathComponent(communityID)
    let response = try await client.send(
      APIRequest(method: .get, path: "/chats/\(id)/members")
    )
    try response.requireSuccess()
    return try decoder.decodeMembers(response.body)
  }

  public func searchCommunities(
    kind: CommunityKind,
    query: String,
    limit: Int = 20
  ) async throws -> [CommunitySearchResult] {
    let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty else { throw CommunityContractError.invalidQuery }
    let path =
      kind == .group
      ? "/chats/search/groups" : "/chats/search/channels"
    let response = try await client.send(
      APIRequest(
        method: .get,
        path: path,
        query: [
          URLQueryItem(name: "q", value: clean),
          URLQueryItem(
            name: "limit",
            value: String(max(1, min(limit, 100)))
          ),
        ]
      )
    )
    try response.requireSuccess()
    return try decoder.decodeSearchResults(response.body, kind: kind)
  }

  public func createCommunity(_ draft: CommunityCreationDraft) async throws
    -> Community
  {
    struct Body: Encodable, Sendable {
      let type: String
      let title: String
      let participantIDs: [String]
      let description: String?
      let isPublic: Bool
      let requiresApproval: Bool

      enum CodingKeys: String, CodingKey {
        case type
        case title
        case participantIDs = "participant_ids"
        case description
        case isPublic = "is_public"
        case requiresApproval = "requires_approval"
      }
    }
    let body = Body(
      type: draft.kind.rawValue,
      title: draft.title,
      participantIDs: draft.participantIDs,
      description: draft.description,
      isPublic: draft.isPublic,
      requiresApproval: draft.requiresApproval
    )
    let response = try await client.send(
      APIRequest.json(method: .post, path: "/chats/", body: body)
    )
    try response.requireSuccess()
    let community = try decoder.decodeCommunity(response.body)
    guard community.kind == draft.kind else {
      throw CommunityContractError.malformedResponse
    }
    return community.replacingMembership(
      community.membership.isMember
        ? community.membership : .member(role: .owner)
    )
  }

  public func updateCommunity(
    id: String,
    draft: CommunityEditDraft
  ) async throws {
    struct Body: Encodable, Sendable {
      let title: String
      let description: String
      let isPublic: Bool
      let requiresApproval: Bool

      enum CodingKeys: String, CodingKey {
        case title
        case description
        case isPublic = "is_public"
        case requiresApproval = "requires_approval"
      }
    }
    let community = try Self.pathComponent(id)
    let draft = try draft.validated()
    let response = try await client.send(
      APIRequest.json(
        method: .patch,
        path: "/chats/\(community)",
        body: Body(
          title: draft.title,
          description: draft.description ?? "",
          isPublic: draft.isPublic,
          requiresApproval: draft.requiresApproval
        )
      )
    )
    try response.requireSuccess()
  }

  public func removeCommunity(
    id: String,
    forEveryone: Bool
  ) async throws {
    let community = try Self.pathComponent(id)
    let response = try await client.send(
      APIRequest(
        method: .delete,
        path: "/chats/\(community)",
        query: [
          URLQueryItem(
            name: "for_everyone",
            value: forEveryone ? "true" : "false"
          )
        ]
      )
    )
    // This mirrors the shipped client contract: after 403/404 the account is
    // already not a participant, so local membership must still be removed.
    guard response.statusCode != 403, response.statusCode != 404 else {
      return
    }
    try response.requireSuccess()
  }

  public func joinCommunity(id: String) async throws -> CommunityJoinResult {
    let id = try Self.pathComponent(id)
    let response = try await client.send(
      APIRequest(method: .post, path: "/chats/\(id)/join")
    )
    try response.requireSuccess()
    return try decoder.decodeJoin(response.body)
  }

  public func joinByInvite(_ value: String) async throws
    -> CommunityJoinResult
  {
    struct Body: Encodable, Sendable { let code: String }
    guard let code = CommunityInviteCode.extract(from: value) else {
      throw CommunityContractError.invalidInviteCode
    }
    let response = try await client.send(
      APIRequest.json(
        method: .post,
        path: "/chats/join-by-code",
        body: Body(code: code)
      )
    )
    try response.requireSuccess()
    return try decoder.decodeJoin(response.body)
  }

  public func fetchInvites(communityID: String) async throws
    -> [CommunityInvite]
  {
    let community = try Self.pathComponent(communityID)
    let response = try await client.send(
      APIRequest(method: .get, path: "/chats/\(community)/invites")
    )
    try response.requireSuccess()
    return try decoder.decodeInvites(response.body)
  }

  public func createInvite(
    communityID: String,
    expiresHours: Int = 24 * 7,
    maximumUses: Int = 0
  ) async throws -> CommunityInvite {
    struct Body: Encodable, Sendable {
      let expiresHours: Int
      let maxUses: Int

      enum CodingKeys: String, CodingKey {
        case expiresHours = "expires_hours"
        case maxUses = "max_uses"
      }
    }
    let community = try Self.pathComponent(communityID)
    guard (1...8_760).contains(expiresHours), maximumUses >= 0 else {
      throw CommunityContractError.invalidInviteParameters
    }
    let response = try await client.send(
      APIRequest.json(
        method: .post,
        path: "/chats/\(community)/invites",
        body: Body(
          expiresHours: expiresHours,
          maxUses: maximumUses
        )
      )
    )
    try response.requireSuccess()
    return try decoder.decodeInvite(response.body)
  }

  public func revokeInvite(
    communityID: String,
    code: String
  ) async throws {
    let community = try Self.pathComponent(communityID)
    let code = try Self.pathComponent(code)
    let response = try await client.send(
      APIRequest(
        method: .delete,
        path: "/chats/\(community)/invites/\(code)"
      )
    )
    try response.requireSuccess()
  }

  public func fetchJoinRequests(communityID: String) async throws
    -> [CommunityJoinRequest]
  {
    let community = try Self.pathComponent(communityID)
    let response = try await client.send(
      APIRequest(
        method: .get,
        path: "/chats/\(community)/join-requests"
      )
    )
    try response.requireSuccess()
    return try decoder.decodeJoinRequests(response.body)
  }

  public func decideJoinRequest(
    communityID: String,
    userID: String,
    approve: Bool
  ) async throws {
    struct Body: Encodable, Sendable { let action: String }
    let community = try Self.pathComponent(communityID)
    let user = try Self.pathComponent(userID)
    let response = try await client.send(
      APIRequest.json(
        method: .post,
        path: "/chats/\(community)/join-requests/\(user)",
        body: Body(action: approve ? "approve" : "reject")
      )
    )
    try response.requireSuccess()
  }

  public func addMember(
    communityID: String,
    userID: String
  ) async throws {
    struct Body: Encodable, Sendable {
      let userID: String

      enum CodingKeys: String, CodingKey {
        case userID = "user_id"
      }
    }
    let community = try Self.pathComponent(communityID)
    let user = try Self.cleanIdentifier(userID)
    let response = try await client.send(
      APIRequest.json(
        method: .post,
        path: "/chats/\(community)/members",
        body: Body(userID: user)
      )
    )
    try response.requireSuccess()
  }

  public func updateMember(
    communityID: String,
    userID: String,
    role: CommunityRole,
    customTitle: String?,
    permissions: [String: Bool]?
  ) async throws {
    struct Body: Encodable, Sendable {
      let role: String
      let customTitle: String?
      let permissions: [String: Bool]?

      enum CodingKeys: String, CodingKey {
        case role
        case customTitle = "custom_title"
        case permissions
      }
    }
    guard role == .admin || role == .member else {
      throw CommunityContractError.actionNotAllowed
    }
    let community = try Self.pathComponent(communityID)
    let user = try Self.pathComponent(userID)
    let response = try await client.send(
      APIRequest.json(
        method: .patch,
        path: "/chats/\(community)/members/\(user)",
        body: Body(
          role: role.wireValue,
          customTitle: customTitle,
          permissions: permissions
        )
      )
    )
    try response.requireSuccess()
  }

  public func removeMember(
    communityID: String,
    userID: String
  ) async throws {
    let community = try Self.pathComponent(communityID)
    let user = try Self.pathComponent(userID)
    let response = try await client.send(
      APIRequest(
        method: .delete,
        path: "/chats/\(community)/members/\(user)"
      )
    )
    try response.requireSuccess()
  }

  private static func cleanIdentifier(_ value: String) throws -> String {
    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty,
      clean.utf8.count <= 512,
      !clean.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      })
    else { throw CommunityContractError.invalidIdentifier }
    return clean
  }

  /// Mirrors the already-shipped profile privacy contract: privacy mutations
  /// accept an unreserved server user ID and reject path-like input outright.
  private static func safeUserPathSegment(_ value: String) throws -> String {
    let clean = try cleanIdentifier(value)
    let isSafe = clean.unicodeScalars.allSatisfy { scalar in
      switch scalar.value {
      case 45, 46, 48...57, 65...90, 95, 97...122, 126: true
      default: false
      }
    }
    guard isSafe else { throw CommunityContractError.invalidIdentifier }
    return clean
  }

  private static func pathComponent(_ value: String) throws -> String {
    let clean = try cleanIdentifier(value)
    let allowed = CharacterSet.alphanumerics.union(
      CharacterSet(charactersIn: "-._~")
    )
    guard
      let encoded = clean.addingPercentEncoding(
        withAllowedCharacters: allowed
      ), !encoded.isEmpty
    else {
      throw CommunityContractError.invalidIdentifier
    }
    return encoded
  }

  private func findExactUser(identifier: String) async -> CommunityUser? {
    do {
      let response = try await client.send(
        APIRequest(
          method: .get,
          path: "/users/find",
          query: [URLQueryItem(name: "identifier", value: identifier)]
        )
      )
      guard response.isSuccess else { return nil }
      return try? decoder.decodeUser(response.body)
    } catch {
      return nil
    }
  }
}

enum UserSearchNormalizer {
  static func normalize(_ value: String) -> String {
    var clean =
      value
      .replacingOccurrences(
        of: "[\\u{200B}-\\u{200D}\\u{FEFF}]",
        with: "",
        options: .regularExpression
      )
      .trimmingCharacters(in: .whitespacesAndNewlines)
    clean = clean.split(whereSeparator: { $0.isWhitespace })
      .joined(separator: " ")
    clean = stripDecoration(clean)
    clean = extractTermFromLink(clean)
    clean = stripDecoration(clean)
    if clean.lowercased().hasPrefix("mailto:") {
      clean.removeFirst("mailto:".count)
    }
    clean = stripLeadingAt(stripDecoration(clean))
    clean = stripLeadingAt(stripDecoration(clean))
    return clean.lowercased()
  }

  static func precedes(
    _ lhs: CommunityUser,
    _ rhs: CommunityUser,
    query: String
  ) -> Bool {
    let normalizedQuery = normalize(query)
    let leftRank = rank(lhs, query: normalizedQuery)
    let rightRank = rank(rhs, query: normalizedQuery)
    if leftRank != rightRank { return leftRank < rightRank }
    let leftName = primarySortName(lhs)
    let rightName = primarySortName(rhs)
    if leftName.count != rightName.count {
      return leftName.count < rightName.count
    }
    if leftName != rightName { return leftName < rightName }
    return lhs.id < rhs.id
  }

  private static func extractTermFromLink(_ value: String) -> String {
    guard !value.isEmpty else { return value }
    let candidate =
      looksLikeBareProfileLink(value)
      ? "https://\(value)" : value
    guard let components = URLComponents(string: candidate),
      components.scheme != nil
    else { return value }

    for key in ["username", "user", "user_id", "uid", "q", "id"] {
      if let term = components.queryItems?.first(where: {
        $0.name == key
      })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
        !term.isEmpty
      {
        return term
      }
    }

    let parts = pathParts(components.path)
    if components.scheme?.lowercased() == "nexus",
      ["user", "profile"].contains(
        components.host?.lowercased() ?? ""
      ), let last = parts.last
    {
      return last
    }
    if let term = searchTerm(in: parts) { return term }

    if let fragment = components.fragment?
      .split(separator: "?", maxSplits: 1).first?
      .split(separator: "#", maxSplits: 1).first,
      let term = searchTerm(in: pathParts(String(fragment)))
    {
      return term
    }
    if isKnownNexusHost(components.host ?? ""),
      let term = searchTerm(in: parts, allowSinglePart: true)
    {
      return term
    }
    return value
  }

  private static func searchTerm(
    in parts: [String],
    allowSinglePart: Bool = false
  ) -> String? {
    guard !parts.isEmpty else { return nil }
    let markers = ["u", "user", "users", "profile", "profiles"]
    if let index = parts.firstIndex(where: {
      markers.contains($0.lowercased())
    }), parts.indices.contains(index + 1) {
      return parts[index + 1]
    }
    guard let last = parts.last else { return nil }
    if last.hasPrefix("@") { return last }
    if allowSinglePart, parts.count == 1, !isReservedSegment(last) {
      return last
    }
    return nil
  }

  private static func pathParts(_ value: String) -> [String] {
    value.split(separator: "/").compactMap { part in
      let decoded = String(part).removingPercentEncoding ?? String(part)
      let clean = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
      return clean.isEmpty ? nil : clean
    }
  }

  private static func looksLikeBareProfileLink(_ value: String) -> Bool {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.contains("://"), !text.contains(where: { $0.isWhitespace }),
      let slash = text.firstIndex(of: "/")
    else { return false }
    let host = text[..<slash].lowercased()
    guard host.contains(".") else { return false }
    return host.range(
      of: #"^[a-z0-9.-]+(?::[0-9]{2,5})?$"#,
      options: .regularExpression
    ) != nil
  }

  private static func isKnownNexusHost(_ value: String) -> Bool {
    let host = value.lowercased()
    return host == "nexus-corp.ru" || host.hasSuffix(".nexus-corp.ru")
      || host == "nexus.chat" || host.hasSuffix(".nexus.chat")
  }

  private static func isReservedSegment(_ value: String) -> Bool {
    ["web", "api", "app", "static", "media"]
      .contains(
        value.trimmingCharacters(in: .whitespacesAndNewlines)
          .lowercased()
      )
  }

  private static func stripDecoration(_ value: String) -> String {
    let punctuation = CharacterSet(
      charactersIn: "<>\"'«»‹›‘’“”([{.,;:!?)]}"
    ).union(.whitespacesAndNewlines)
    return value.trimmingCharacters(in: punctuation)
  }

  private static func stripLeadingAt(_ value: String) -> String {
    var clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
    while clean.hasPrefix("@") {
      clean.removeFirst()
      clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return clean
  }

  private static func rank(_ user: CommunityUser, query: String) -> Int {
    let username = user.username.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let displayName = user.displayName.trimmingCharacters(
      in: .whitespacesAndNewlines
    ).lowercased()
    let email = user.email.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    if username == query { return 0 }
    if displayName == query { return 1 }
    if username.hasPrefix(query) { return 2 }
    if displayName.hasPrefix(query) { return 3 }
    if email == query { return 4 }
    if email.hasPrefix(query) { return 5 }
    if username.contains(query) { return 6 }
    if displayName.contains(query) { return 7 }
    if email.contains(query) { return 8 }
    return 20
  }

  private static func primarySortName(_ user: CommunityUser) -> String {
    let username = user.username.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    if !username.isEmpty { return username }
    let displayName = user.displayName.trimmingCharacters(
      in: .whitespacesAndNewlines
    ).lowercased()
    if !displayName.isEmpty { return displayName }
    return user.email.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
  }
}

enum CommunitiesWireLimits {
  static let maximumResponseBytes = 2 * 1_024 * 1_024
  static let maximumListItems = 1_000
  static let maximumCollectionItems = 5_000
  static let maximumJSONDepth = 12
  static let maximumJSONNodes = 25_000
}

struct CommunitiesWireDecoder: Sendable {
  let mediaBaseURL: URL?

  init(mediaBaseURL: URL? = nil) {
    self.mediaBaseURL = mediaBaseURL
  }

  func decodeUsers(
    _ data: Data,
    listKeys: [String]
  ) throws -> [CommunityUser] {
    let root = try json(data)
    let items = try boundedList(
      root,
      keys: listKeys + ["users", "items", "results", "data"]
    )
    var users: [CommunityUser] = []
    users.reserveCapacity(items.count)
    for raw in items {
      guard let object = object(raw), let value = user(object) else {
        throw CommunityContractError.malformedResponse
      }
      users.append(value)
    }
    var seen = Set<String>()
    return users.filter { seen.insert($0.id).inserted }
  }

  func decodeUser(_ data: Data) throws -> CommunityUser {
    let root = try json(data)
    guard let object = object(root), let user = user(object) else {
      throw CommunityContractError.malformedResponse
    }
    return user
  }

  func decodeProfilePhotos(_ data: Data) throws -> [CommunityProfilePhoto] {
    let root = try json(data)
    let items = try boundedList(
      root,
      keys: ["photos", "items", "results", "data"]
    )
    var photos: [CommunityProfilePhoto] = []
    photos.reserveCapacity(items.count)
    var seen = Set<String>()
    for raw in items {
      guard let object = object(raw),
        let rawID = firstString(object, keys: ["id", "photo_id"]),
        let id = boundedWireString(rawID, maximumBytes: 512),
        seen.insert(id).inserted,
        let photoURL = url(
          firstString(
            object,
            keys: [
              "avatarUrl", "url", "photo_url", "avatar_url",
              "image_url", "file_url",
            ]
          )
        )
      else { throw CommunityContractError.malformedResponse }
      photos.append(
        CommunityProfilePhoto(
          id: id,
          url: photoURL,
          isCurrent: boolean(
            firstValue(
              object,
              keys: ["is_current", "current", "isCurrent"]
            )
          ),
          createdAt: date(
            firstValue(object, keys: ["created_at", "createdAt"])
          )
        )
      )
    }
    return photos.sorted {
      if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
      return ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
    }
  }

  func decodeCommunities(
    _ data: Data,
    assumeMember: Bool
  ) throws -> [Community] {
    let root = try json(data)
    let items = try boundedList(
      root,
      keys: ["chats", "items", "results", "data"]
    )
    var values: [Community] = []
    values.reserveCapacity(items.count)
    for raw in items {
      guard let object = object(raw),
        let value = community(
          object,
          fallbackKind: nil,
          assumeMember: assumeMember
        )
      else { throw CommunityContractError.malformedResponse }
      values.append(value)
    }
    return values
  }

  func decodeCommunity(_ data: Data) throws -> Community {
    let root = try json(data)
    guard let object = object(root),
      let value = community(
        object,
        fallbackKind: nil,
        assumeMember: false
      )
    else { throw CommunityContractError.malformedResponse }
    return value
  }

  func decodeSearchResults(
    _ data: Data,
    kind: CommunityKind
  ) throws -> [CommunitySearchResult] {
    let root = try json(data)
    let kindKey = kind == .group ? "groups" : "channels"
    let items = try boundedList(
      root,
      keys: [kindKey, "items", "results", "data", "chats"]
    )
    var results: [CommunitySearchResult] = []
    results.reserveCapacity(items.count)
    for raw in items {
      guard let object = object(raw),
        let value = searchResult(object, fallbackKind: kind)
      else { throw CommunityContractError.malformedResponse }
      results.append(value)
    }
    return results
  }

  func decodeMembers(_ data: Data) throws -> [CommunityMember] {
    let root = try json(data)
    let items = try boundedList(
      root,
      keys: ["members", "items", "results", "data"]
    )
    var members: [CommunityMember] = []
    members.reserveCapacity(items.count)
    for raw in items {
      guard let object = object(raw), let value = member(object) else {
        throw CommunityContractError.malformedResponse
      }
      members.append(value)
    }
    return members.sorted {
      if $0.role.rank != $1.role.rank { return $0.role.rank < $1.role.rank }
      return $0.resolvedName.localizedCaseInsensitiveCompare(
        $1.resolvedName
      ) == .orderedAscending
    }
  }

  func decodeJoin(_ data: Data) throws -> CommunityJoinResult {
    let root = try json(data)
    guard let object = object(root) else {
      throw CommunityContractError.malformedResponse
    }
    if string(object["status"])?.lowercased() == "pending" {
      return .pending(
        message: firstString(object, keys: ["detail", "message"])
      )
    }
    guard
      let value = community(
        object,
        fallbackKind: nil,
        assumeMember: true
      )
    else { throw CommunityContractError.malformedResponse }
    return .joined(value)
  }

  func decodeInvite(_ data: Data) throws -> CommunityInvite {
    let root = try json(data)
    guard let object = object(root) else {
      throw CommunityContractError.malformedResponse
    }
    return try invite(object)
  }

  func decodeInvites(_ data: Data) throws -> [CommunityInvite] {
    let root = try json(data)
    let items = try boundedList(
      root,
      keys: ["items", "results", "data"]
    )
    var seen = Set<String>()
    return try items.map { raw in
      guard let object = object(raw) else {
        throw CommunityContractError.malformedResponse
      }
      let value = try invite(object)
      guard seen.insert(value.code).inserted else {
        throw CommunityContractError.malformedResponse
      }
      return value
    }
  }

  func decodeJoinRequests(_ data: Data) throws
    -> [CommunityJoinRequest]
  {
    let root = try json(data)
    let items = try boundedList(
      root,
      keys: ["items", "results", "data"]
    )
    var seen = Set<String>()
    return try items.map { raw in
      guard let object = object(raw),
        let userID = firstString(object, keys: ["user_id"]),
        let userID = boundedWireString(userID, maximumBytes: 512),
        seen.insert(userID).inserted
      else { throw CommunityContractError.malformedResponse }
      return CommunityJoinRequest(
        userID: userID,
        username: firstString(object, keys: ["username"]) ?? "",
        displayName: firstString(object, keys: ["display_name"]) ?? "",
        avatarURL: url(firstString(object, keys: ["avatar_url"])),
        inviteCode: firstString(object, keys: ["invite_code"])
          .flatMap { boundedWireString($0, maximumBytes: 512) }
      )
    }
  }

  private func invite(_ value: [String: Any]) throws -> CommunityInvite {
    guard let rawCode = firstString(value, keys: ["code"]),
      let code = boundedWireString(rawCode, maximumBytes: 512)
    else { throw CommunityContractError.malformedResponse }

    let rawLink = firstString(
      value,
      keys: ["link", "url", "deep_link", "custom_url"]
    )
    let link: String?
    if let rawLink {
      guard
        let bounded = boundedWireString(
          rawLink,
          maximumBytes: 2_048
        )
      else { throw CommunityContractError.malformedResponse }
      link = bounded
    } else {
      link = nil
    }

    let expiresAt: Date?
    if let rawExpiry = value["expires_at"], !(rawExpiry is NSNull) {
      guard let parsed = date(rawExpiry) else {
        throw CommunityContractError.malformedResponse
      }
      expiresAt = parsed
    } else {
      expiresAt = nil
    }

    return CommunityInvite(
      code: code,
      link: link,
      expiresAt: expiresAt,
      isRevoked: boolean(value["revoked"]),
      isExpired: boolean(value["expired"]),
      maximumUses: try nonnegativeInteger(value["max_uses"]),
      uses: try nonnegativeInteger(value["uses"])
    )
  }

  private func boundedWireString(
    _ value: String,
    maximumBytes: Int
  ) -> String? {
    let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty, clean.utf8.count <= maximumBytes,
      !clean.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      })
    else { return nil }
    return clean
  }

  private func nonnegativeInteger(_ value: Any?) throws -> Int {
    guard let value, !(value is NSNull) else { return 0 }
    let parsed: Int?
    switch value {
    case let value as Int: parsed = value
    case let value as NSNumber: parsed = value.intValue
    case let value as String: parsed = Int(value)
    default: parsed = nil
    }
    guard let parsed, parsed >= 0 else {
      throw CommunityContractError.malformedResponse
    }
    return parsed
  }

  private func user(_ value: [String: Any]) -> CommunityUser? {
    guard
      let rawID = firstString(value, keys: ["id", "user_id", "userId"]),
      let id = boundedWireString(rawID, maximumBytes: 512)
    else { return nil }
    let username = firstString(value, keys: ["username"]) ?? ""
    let displayName =
      firstString(
        value,
        keys: ["display_name", "displayName", "name"]
      ) ?? username
    return CommunityUser(
      id: id,
      email: firstString(value, keys: ["email"]) ?? "",
      username: username,
      displayName: displayName,
      localName: firstString(
        value,
        keys: ["local_name", "localName"]
      ),
      avatarURL: url(
        firstString(
          value,
          keys: ["avatar_url", "avatarUrl", "photo_url", "photoUrl"]
        )),
      isOnline: boolean(
        firstValue(
          value,
          keys: ["is_online", "isOnline", "online"]
        )),
      lastSeen: firstString(
        value,
        keys: ["last_seen", "lastSeen", "peer_last_seen"]
      ),
      bio: firstString(value, keys: ["bio"]),
      status: firstString(value, keys: ["status"]),
      isBlocked: boolean(
        firstValue(
          value,
          keys: ["is_blocked", "isBlocked"]
        )),
      blockedMe: boolean(
        firstValue(
          value,
          keys: ["blocked_me", "blockedMe"]
        ))
    )
  }

  private func community(
    _ value: [String: Any],
    fallbackKind: CommunityKind?,
    assumeMember: Bool
  ) -> Community? {
    guard let rawID = firstString(value, keys: ["id"]),
      let id = boundedWireString(rawID, maximumBytes: 512)
    else {
      return nil
    }
    let kind =
      communityKind(
        firstString(value, keys: ["type", "kind"])
      ) ?? fallbackKind
    guard let kind else { return nil }
    let title =
      firstString(value, keys: ["title", "name"])
      ?? kind.title
    let roleValue = firstString(value, keys: ["my_role", "myRole", "role"])
    let membership: CommunityMembership
    if booleanOptional(firstValue(value, keys: ["is_member", "isMember"]))
      == false
    {
      membership = .notMember
    } else if assumeMember || roleValue != nil
      || boolean(firstValue(value, keys: ["is_member", "isMember"]))
    {
      membership = .member(
        role: roleValue.map(CommunityRole.init(wireValue:)) ?? .member
      )
    } else if string(value["status"])?.lowercased() == "pending" {
      membership = .pending
    } else {
      membership = .unknown
    }
    return Community(
      id: id,
      kind: kind,
      title: title,
      avatarURL: url(
        firstString(
          value,
          keys: ["avatar_url", "avatarUrl"]
        )),
      description: firstString(value, keys: ["description"]),
      isPublic: booleanOptional(
        firstValue(
          value,
          keys: ["is_public", "isPublic"]
        )),
      requiresApproval: booleanOptional(
        firstValue(
          value,
          keys: ["requires_approval", "requiresApproval"]
        )),
      participantIDs: participantIDs(value),
      memberCount: memberCount(value),
      membership: membership,
      myPermissions: booleanMap(
        firstValue(
          value,
          keys: ["my_permissions", "myPermissions", "permissions"]
        )),
      lastMessage: messagePreview(
        firstValue(
          value,
          keys: ["last_message", "lastMessage"]
        ))
        ?? firstString(
          value,
          keys: ["last_message_text", "lastMessageText", "last_text"]
        ),
      lastMessageAt: date(
        firstValue(
          object(
            firstValue(
              value,
              keys: ["last_message", "lastMessage"]
            )) ?? [:],
          keys: ["created_at", "createdAt", "timestamp", "sent_at"]
        )
          ?? firstValue(
            value,
            keys: ["last_message_at", "last_message_time", "lastMessageTime"]
          )
      ),
      unreadCount: integer(
        firstValue(
          value,
          keys: ["unread_count", "unread"]
        )),
      isMuted: boolean(
        firstValue(
          value,
          keys: ["is_muted", "isMuted"]
        )),
      isArchived: boolean(
        firstValue(
          value,
          keys: ["is_archived", "isArchived"]
        )),
      isPinned: boolean(
        firstValue(
          value,
          keys: ["is_pinned", "isPinned"]
        ))
    )
  }

  private func searchResult(
    _ value: [String: Any],
    fallbackKind: CommunityKind
  ) -> CommunitySearchResult? {
    guard let rawID = firstString(value, keys: ["id"]),
      let id = boundedWireString(rawID, maximumBytes: 512)
    else {
      return nil
    }
    let kind =
      communityKind(
        firstString(value, keys: ["type", "kind"])
      ) ?? fallbackKind
    let explicitMember = booleanOptional(
      firstValue(value, keys: ["is_member", "isMember"])
    )
    let membership: CommunityMembership =
      switch explicitMember {
      case true:
        .member(
          role: CommunityRole(
            wireValue: firstString(
              value,
              keys: ["my_role", "myRole", "role"]
            )))
      case false: .notMember
      case nil: .unknown
      }
    return CommunitySearchResult(
      id: id,
      kind: kind,
      title: firstString(value, keys: ["title", "name"]) ?? kind.title,
      avatarURL: url(
        firstString(
          value,
          keys: ["avatar_url", "avatarUrl"]
        )),
      memberCount: memberCount(value) ?? 0,
      membership: membership,
      requiresApproval: booleanOptional(
        firstValue(
          value,
          keys: ["requires_approval", "requiresApproval"]
        ))
    )
  }

  private func member(_ value: [String: Any]) -> CommunityMember? {
    guard
      let rawID = firstString(
        value,
        keys: ["user_id", "userId", "id"]
      ),
      let id = boundedWireString(rawID, maximumBytes: 512)
    else { return nil }
    return CommunityMember(
      userID: id,
      username: firstString(value, keys: ["username"]) ?? "",
      displayName: firstString(
        value,
        keys: ["display_name", "displayName", "name"]
      ) ?? "",
      avatarURL: url(
        firstString(
          value,
          keys: ["avatar_url", "avatarUrl"]
        )),
      isOnline: boolean(
        firstValue(
          value,
          keys: ["is_online", "isOnline", "online"]
        )),
      role: CommunityRole(wireValue: firstString(value, keys: ["role"])),
      customTitle: firstString(
        value,
        keys: ["custom_title", "customTitle"]
      ),
      permissions: booleanMap(value["permissions"])
    )
  }

  private func participantIDs(_ value: [String: Any]) -> [String] {
    var result: [String] = []
    var seen = Set<String>()
    if let values = firstValue(
      value,
      keys: ["participant_ids", "participantIds"]
    ) as? [Any] {
      for raw in values {
        if let id = string(raw), !id.isEmpty, seen.insert(id).inserted {
          result.append(id)
        }
      }
    }
    if let participants = value["participants"] as? [Any] {
      for raw in participants {
        guard let participant = object(raw) else { continue }
        let nested = object(participant["user"])
        let id =
          firstString(
            participant,
            keys: ["id", "user_id", "userId"]
          )
          ?? nested.flatMap {
            firstString($0, keys: ["id", "user_id", "userId"])
          }
        if let id, !id.isEmpty, seen.insert(id).inserted {
          result.append(id)
        }
      }
    }
    return result
  }

  private func memberCount(_ value: [String: Any]) -> Int? {
    for key in [
      "member_count", "memberCount", "members_count", "membersCount",
      "participant_count", "participantCount", "participants_count",
      "participantsCount", "members", "subscribers",
    ] {
      if let raw = value[key], !(raw is [Any]), !(raw is [String: Any]) {
        return max(0, integer(raw))
      }
    }
    return nil
  }

  private func messagePreview(_ value: Any?) -> String? {
    if let text = string(value), !text.isEmpty { return text }
    guard let value = object(value) else { return nil }
    return firstString(
      value,
      keys: ["text", "content", "body", "message", "caption"]
    )
  }

  private func extractList(
    _ root: Any,
    keys: [String],
    depth: Int = 0
  ) -> [Any]? {
    guard depth < 5 else { return nil }
    if let values = root as? [Any] { return values }
    guard let object = object(root) else { return nil }
    for key in keys {
      if let values = object[key] as? [Any] { return values }
    }
    if let nested = object["data"] {
      return extractList(nested, keys: keys, depth: depth + 1)
    }
    return nil
  }

  private func boundedList(
    _ root: Any,
    keys: [String]
  ) throws -> [Any] {
    guard let values = extractList(root, keys: keys),
      values.count <= CommunitiesWireLimits.maximumListItems
    else { throw CommunityContractError.malformedResponse }
    return values
  }

  private func json(_ data: Data) throws -> Any {
    guard !data.isEmpty,
      data.count <= CommunitiesWireLimits.maximumResponseBytes
    else { throw CommunityContractError.malformedResponse }
    do {
      try validateRawJSONDepth(data)
      let value = try JSONSerialization.jsonObject(with: data)
      var nodeCount = 0
      try validateJSONStructure(
        value,
        depth: 0,
        nodeCount: &nodeCount
      )
      return value
    } catch {
      throw CommunityContractError.malformedResponse
    }
  }

  private func validateRawJSONDepth(_ data: Data) throws {
    var depth = 0
    var isInsideString = false
    var isEscaped = false

    for byte in data {
      if isInsideString {
        if isEscaped {
          isEscaped = false
        } else if byte == 0x5C {
          isEscaped = true
        } else if byte == 0x22 {
          isInsideString = false
        }
        continue
      }

      switch byte {
      case 0x22:
        isInsideString = true
      case 0x5B, 0x7B:
        depth += 1
        guard depth <= CommunitiesWireLimits.maximumJSONDepth else {
          throw CommunityContractError.malformedResponse
        }
      case 0x5D, 0x7D:
        depth -= 1
        guard depth >= 0 else {
          throw CommunityContractError.malformedResponse
        }
      default:
        break
      }
    }

    guard depth == 0, !isInsideString, !isEscaped else {
      throw CommunityContractError.malformedResponse
    }
  }

  private func validateJSONStructure(
    _ value: Any,
    depth: Int,
    nodeCount: inout Int
  ) throws {
    nodeCount += 1
    guard nodeCount <= CommunitiesWireLimits.maximumJSONNodes else {
      throw CommunityContractError.malformedResponse
    }

    if let values = value as? [Any] {
      guard depth < CommunitiesWireLimits.maximumJSONDepth,
        values.count <= CommunitiesWireLimits.maximumCollectionItems
      else { throw CommunityContractError.malformedResponse }
      for child in values {
        try validateJSONStructure(
          child,
          depth: depth + 1,
          nodeCount: &nodeCount
        )
      }
      return
    }

    if let object = value as? [String: Any] {
      guard depth < CommunitiesWireLimits.maximumJSONDepth,
        object.count <= CommunitiesWireLimits.maximumCollectionItems
      else { throw CommunityContractError.malformedResponse }
      for child in object.values {
        try validateJSONStructure(
          child,
          depth: depth + 1,
          nodeCount: &nodeCount
        )
      }
    }
  }

  private func object(_ value: Any?) -> [String: Any]? {
    value as? [String: Any]
  }

  private func firstValue(
    _ value: [String: Any],
    keys: [String]
  ) -> Any? {
    for key in keys where value[key] != nil { return value[key] }
    return nil
  }

  private func firstString(
    _ value: [String: Any],
    keys: [String]
  ) -> String? {
    for key in keys {
      if let result = string(value[key]), !result.isEmpty { return result }
    }
    return nil
  }

  private func string(_ value: Any?) -> String? {
    switch value {
    case let value as String:
      let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
      return clean.isEmpty ? nil : clean
    case let value as NSNumber:
      return value.stringValue
    default:
      return nil
    }
  }

  private func integer(_ value: Any?) -> Int {
    switch value {
    case let value as Int: value
    case let value as NSNumber: value.intValue
    case let value as String: Int(value) ?? 0
    default: 0
    }
  }

  private func boolean(_ value: Any?) -> Bool {
    booleanOptional(value) ?? false
  }

  private func booleanOptional(_ value: Any?) -> Bool? {
    switch value {
    case let value as Bool: value
    case let value as NSNumber: value.boolValue
    case let value as String:
      switch value.lowercased() {
      case "true", "1", "yes": true
      case "false", "0", "no": false
      default: nil
      }
    default: nil
    }
  }

  private func booleanMap(_ value: Any?) -> [String: Bool] {
    guard let value = object(value) else { return [:] }
    return value.reduce(into: [:]) { result, item in
      if let parsed = booleanOptional(item.value) {
        result[item.key] = parsed
      }
    }
  }

  private func communityKind(_ value: String?) -> CommunityKind? {
    switch value?.lowercased() {
    case "group": .group
    case "channel": .channel
    default: nil
    }
  }

  private func date(_ value: Any?) -> Date? {
    guard let value = string(value) else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [
      .withInternetDateTime, .withFractionalSeconds,
    ]
    return fractional.date(from: value)
      ?? ISO8601DateFormatter().date(
        from: value
      )
  }

  private func url(_ value: String?) -> URL? {
    guard let value else { return nil }
    if value.hasPrefix("//") { return URL(string: "https:\(value)") }
    if var components = URLComponents(string: value),
      let scheme = components.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    {
      if scheme == "http" { components.scheme = "https" }
      return components.url
    }
    guard let mediaBaseURL else { return nil }
    guard var origin = URLComponents(
      url: mediaBaseURL,
      resolvingAgainstBaseURL: false
    ), origin.scheme != nil, origin.host != nil else { return nil }
    origin.path = ""
    origin.query = nil
    origin.fragment = nil
    guard let originURL = origin.url else { return nil }
    let path = value.hasPrefix("/") ? value : "/\(value)"
    return URL(string: path, relativeTo: originURL)?.absoluteURL
  }
}
