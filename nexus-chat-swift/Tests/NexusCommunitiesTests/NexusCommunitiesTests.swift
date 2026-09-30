import Foundation
import NexusCore
import NexusNetworking
import Testing

@testable import NexusCommunities

@Suite("Contacts, groups and channels contracts", .serialized)
struct NexusCommunitiesTests {
  @Test("Contact sort is deterministic and presence-aware")
  func contactSortOrder() {
    let onlineZed = CommunityUser(
      id: "online-zed",
      displayName: "Яна",
      isOnline: true
    )
    let offlineAlice = CommunityUser(
      id: "offline-alice",
      displayName: "Алиса",
      isOnline: false
    )
    let offlineBoris = CommunityUser(
      id: "offline-boris",
      displayName: "Борис",
      isOnline: false
    )
    let values = [offlineBoris, onlineZed, offlineAlice]

    #expect(ContactSortOrder.presence.ordered(values).map(\.id)
      == ["online-zed", "offline-boris", "offline-alice"])
    #expect(ContactSortOrder.name.ordered(values).map(\.id)
      == ["offline-alice", "offline-boris", "online-zed"])
  }

  @Test("Member directory computes one stable ordered and filtered snapshot")
  func memberDirectorySnapshot() {
    let values = [
      CommunityMember(
        userID: "offline-first",
        username: "vera",
        displayName: "Вера",
        isOnline: false
      ),
      CommunityMember(
        userID: "online-first",
        username: "alice",
        displayName: "Алиса",
        isOnline: true
      ),
      CommunityMember(
        userID: "current",
        username: "me",
        displayName: "Я",
        isOnline: false,
        role: .owner
      ),
      CommunityMember(
        userID: "online-second",
        username: "boris",
        displayName: "Борис",
        isOnline: true
      ),
      CommunityMember(
        userID: "offline-second",
        username: "sergey",
        displayName: "Сергей",
        isOnline: false
      ),
    ]

    let complete = CommunityMemberDirectorySnapshot(
      members: values,
      currentUserID: "current",
      query: "  "
    )
    #expect(complete.orderedMembers.map(\.id) == [
      "current",
      "online-first",
      "online-second",
      "offline-first",
      "offline-second",
    ])
    #expect(complete.visibleMembers == complete.orderedMembers)

    let byName = CommunityMemberDirectorySnapshot(
      members: values,
      currentUserID: "current",
      query: "  ЛИС  "
    )
    #expect(byName.visibleMembers.map(\.id) == ["online-first"])

    let byUsername = CommunityMemberDirectorySnapshot(
      members: values,
      currentUserID: "current",
      query: "SER"
    )
    #expect(byUsername.visibleMembers.map(\.id) == ["offline-second"])

    let byID = CommunityMemberDirectorySnapshot(
      members: values,
      currentUserID: "current",
      query: "SECOND"
    )
    #expect(byID.visibleMembers.map(\.id) == [
      "online-second",
      "offline-second",
    ])
  }

  @Test("Contact decoder accepts every confirmed legacy alias")
  func contactAliases() throws {
    let decoder = CommunitiesWireDecoder(
      mediaBaseURL: URL(string: "https://media.nexus.test/api")
    )
    let users = try decoder.decodeUsers(
      Data(
        """
        {"data":{"results":[{
          "user_id":"peer-1",
          "username":"alice",
          "displayName":"Алиса",
          "local_name":"Коллега",
          "avatarUrl":"/avatars/a.jpg",
          "online":"1",
          "peer_last_seen":"2026-07-15T10:00:00Z",
          "isBlocked":true,
          "blocked_me":false
        }]}}
        """.utf8
      ),
      listKeys: ["users", "results", "items"]
    )

    #expect(users.count == 1)
    #expect(users[0].id == "peer-1")
    #expect(users[0].resolvedName == "Коллега")
    #expect(users[0].usernameLabel == "@alice")
    #expect(users[0].avatarURL?.absoluteString == "https://media.nexus.test/avatars/a.jpg")
    #expect(users[0].isOnline)
    #expect(users[0].isBlocked)
    #expect(!users[0].blockedMe)
  }

  @Test("Other-user profile photos use the confirmed route and aliases")
  func contactProfilePhotos() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response(
        """
        {"photos":[
          {"photo_id":"old","photo_url":"/profiles/old.jpg","created_at":"2026-07-14T09:00:00Z"},
          {"id":"current","avatarUrl":"/profiles/current.jpg","isCurrent":true,"createdAt":"2026-07-15T09:00:00.123Z"}
        ]}
        """
      )
    ])
    let api = LiveNexusCommunitiesAPI(
      client: client,
      mediaBaseURL: URL(string: "https://media.nexus.test/api")
    )

    let photos = try await api.fetchProfilePhotos(userID: "peer/id")
    let requests = await client.requests()

    #expect(requests.count == 1)
    #expect(requests[0].method == .get)
    #expect(requests[0].path == "/users/peer%2Fid/profile-photos")
    #expect(photos.map(\.id) == ["current", "old"])
    #expect(photos[0].isCurrent)
    #expect(
      photos[0].url.absoluteString
        == "https://media.nexus.test/profiles/current.jpg"
    )
    #expect(photos.allSatisfy { $0.createdAt != nil })
  }

  @Test("Contact profile exposes only confirmed fields and backed tabs")
  func confirmedContactProfileSections() {
    let user = CommunityUser(
      id: "peer",
      email: "  ",
      username: "alice",
      displayName: "Alice",
      bio: "  Дизайнер  "
    )
    let fields = ContactProfileField.confirmedFields(for: user)

    #expect(fields.map(\.title) == ["Username", "О себе"])
    #expect(fields.map(\.value) == ["@alice", "Дизайнер"])
    #expect(!fields.contains(where: { $0.value == user.id }))
    #expect(
      ContactProfileSection.available(photoCount: 0, mutualGroupCount: 0)
        == []
    )
    #expect(
      ContactProfileSection.available(photoCount: 2, mutualGroupCount: 1)
        == [.photos, .groups]
    )
    #expect(
      CommunityProfileSection.available(for: .unknown) == [.overview]
    )
    #expect(
      CommunityProfileSection.available(for: .pending) == [.overview]
    )

    #expect(NexusContactProfileMetric.headerHeight(safeAreaTop: 62) == 353)
    #expect(NexusContactProfileMetric.headerHeight(safeAreaTop: -4) == 291)
    #expect(
      CommunityProfileSection.available(for: .notMember) == [.overview]
    )
    #expect(
      CommunityProfileSection.available(for: .member(role: .member))
        == [.overview, .members]
    )
  }

  @Test("Channel preview access fails closed without authoritative membership")
  func channelPreviewAccessState() {
    let unknown = Community(
      id: "channel",
      kind: .channel,
      title: "Nexus News"
    )
    #expect(CommunityChannelAccessState.resolve(unknown) == .unavailable)

    let joinable = Community(
      id: "channel",
      kind: .channel,
      title: "Nexus News",
      requiresApproval: true,
      membership: .notMember
    )
    #expect(
      CommunityChannelAccessState.resolve(joinable)
        == .canJoin(requiresApproval: true)
    )

    let pending = joinable.replacingMembership(.pending)
    #expect(CommunityChannelAccessState.resolve(pending) == .pending)

    let member = Community(
      id: "channel",
      kind: .channel,
      title: "Nexus News",
      membership: .member(role: .member),
      isMuted: true
    )
    #expect(
      CommunityChannelAccessState.resolve(member)
        == .subscribed(chatID: "channel", isMuted: true)
    )

    let group = Community(
      id: "group",
      kind: .group,
      title: "Nexus Group",
      membership: .notMember
    )
    #expect(CommunityChannelAccessState.resolve(group) == .unavailable)
  }

  @Test("Mutual groups require explicit participant and membership evidence")
  @MainActor
  func confirmedMutualGroups() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(
        """
        [
          {"id":"shared","type":"group","title":"Общая","participant_ids":["me","peer"],"my_role":"member"},
          {"id":"without-peer","type":"group","title":"Другая","participant_ids":["me"],"my_role":"member"},
          {"id":"not-member","type":"group","title":"Поиск","participant_ids":["peer"],"is_member":false},
          {"id":"shared-channel","type":"channel","title":"Канал","participant_ids":["me","peer"],"my_role":"member"}
        ]
        """
      ),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client)
    )

    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })
    #expect(store.mutualGroups(with: "peer").map(\.id) == ["shared"])
  }

  @Test("Realtime reconciliation rejects a partial community refresh")
  @MainActor
  func authoritativeRefreshRequiresBothProjections() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(#"{"detail":"offline"}"#, statusCode: 500),
      response("[]"),
      response("[]"),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client)
    )

    #expect(!(await store.reconcileAuthoritatively()))
    #expect(store.errorMessage != nil)
    #expect(await store.reconcileAuthoritatively())
    #expect(store.errorMessage == nil)
  }

  @Test("A full load failure has one redacted blocking notice source")
  @MainActor
  func fullLoadFailureIsSingleAndSafe() async {
    let leakedDiagnostic =
      "https://internal.nexus.test/communities?access_token=secret"
    let client = RecordingCommunitiesHTTPClient(responses: [
      response(
        #"{"detail":"https://internal.nexus.test/communities?access_token=secret"}"#,
        statusCode: 500
      ),
      response(
        #"{"detail":"https://internal.nexus.test/communities?access_token=secret"}"#,
        statusCode: 500
      ),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client)
    )

    store.start()
    #expect(await eventually {
      store.phase != .idle && !store.isRefreshing
    })

    let blockingMessage: String?
    if case .failed(let message) = store.phase {
      blockingMessage = message
    } else {
      blockingMessage = nil
    }
    #expect(
      blockingMessage
        == "Сервис временно недоступен. Попробуйте позже."
    )
    #expect(blockingMessage?.contains(leakedDiagnostic) == false)
    #expect(
      store.errorMessage == nil,
      "phase.failed exclusively owns the full-load error notice"
    )
  }

  @Test("Chat decoder accepts nested list and confirmed aliases")
  func communityAliases() throws {
    let values = try CommunitiesWireDecoder().decodeCommunities(
      Data(
        """
        {"data":{"chats":[{
          "id":"group-1",
          "type":"group",
          "name":"Команда",
          "participantIds":["me","peer"],
          "membersCount":"12",
          "myRole":"admin",
          "myPermissions":{"can_invite_users":1},
          "lastMessage":{"text":"Готово","createdAt":"2026-07-15T10:15:30.123Z"},
          "unread":"4",
          "isMuted":true,
          "is_pinned":true
        }]}}
        """.utf8
      ),
      assumeMember: true
    )

    #expect(values.count == 1)
    let value = try #require(values.first)
    #expect(value.id == "group-1")
    #expect(value.kind == .group)
    #expect(value.title == "Команда")
    #expect(value.participantIDs == ["me", "peer"])
    #expect(value.memberCount == 12)
    #expect(value.membership == .member(role: .admin))
    #expect(value.myPermissions["can_invite_users"] == true)
    #expect(value.lastMessage == "Готово")
    #expect(value.lastMessageAt != nil)
    #expect(value.unreadCount == 4)
    #expect(value.isMuted)
    #expect(value.isPinned)
    #expect(value.isPublic == nil)
    #expect(value.requiresApproval == nil)
  }

  @Test("Discovery remains fail-closed when membership is absent")
  func discoveryMembershipAliases() throws {
    let values = try CommunitiesWireDecoder().decodeSearchResults(
      Data(
        """
        {"items":[
          {"id":"channel-1","name":"Новости","subscribers":"90","isMember":false,"requiresApproval":true},
          {"id":"channel-2","title":"Закрытый","members":3}
        ]}
        """.utf8
      ),
      kind: .channel
    )

    #expect(values.count == 2)
    #expect(values[0].memberCount == 90)
    #expect(values[0].membership == .notMember)
    #expect(values[0].requiresApproval == true)
    #expect(values[1].membership == .unknown)
    #expect(values[1].requiresApproval == nil)
  }

  @Test("Community policy aliases preserve confirmed false and missing stays unknown")
  func communityPolicyAliasesRemainAuthoritative() throws {
    let values = try CommunitiesWireDecoder().decodeCommunities(
      Data(
        #"[{"id":"snake","type":"group","title":"Snake","is_public":false,"requiresApproval":true},{"id":"camel","type":"channel","title":"Camel","isPublic":true,"requires_approval":false},{"id":"missing","type":"group","title":"Missing"}]"#.utf8
      ),
      assumeMember: true
    )

    #expect(values.count == 3)
    #expect(values[0].isPublic == false)
    #expect(values[0].requiresApproval == true)
    #expect(values[1].isPublic == true)
    #expect(values[1].requiresApproval == false)
    #expect(values[2].isPublic == nil)
    #expect(values[2].requiresApproval == nil)
  }

  @Test("Member aliases decode and owner/admin/member ordering is stable")
  func memberAliasesAndOrdering() throws {
    let values = try CommunitiesWireDecoder().decodeMembers(
      Data(
        """
        {"results":[
                  {"userId":"member","displayName":"Яна","role":"member"},
                  {"user_id":"owner","display_name":"Борис","role":"owner"},
                  {"id":"admin","username":"alex","role":"admin","customTitle":"Модератор","permissions":{"can_ban_members":"true"}}
        ]}
        """.utf8
      )
    )

    #expect(values.map(\.userID) == ["owner", "admin", "member"])
    #expect(values.map(\.role) == [.owner, .admin, .member])
    #expect(values[1].customTitle == "Модератор")
    #expect(values[1].permissions["can_ban_members"] == true)
  }

  @Test("Contacts and user search use exact legacy routes and query")
  func contactRequests() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(#"{"users":[]}"#),
      response(
        #"{"id":"exact","username":"alice","display_name":"Alice"}"#
      ),
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    _ = try await api.fetchContacts()
    let found = try await api.searchUsers(
      query: "  @Alice\u{200B}  ",
      limit: 500
    )

    let requests = await client.requests()
    #expect(requests.count == 3)
    #expect(found.map(\.id) == ["exact"])
    #expect(requests[0].method == .get)
    #expect(requests[0].path == "/contacts/")
    #expect(requests[1].path == "/users/search")
    #expect(requests[1].query.first(where: { $0.name == "q" })?.value == "alice")
    #expect(requests[1].query.first(where: { $0.name == "limit" })?.value == "50")
    #expect(requests[2].path == "/users/find")
    #expect(
      requests[2].query.first(where: { $0.name == "identifier" })?.value
        == "alice"
    )
  }

  @Test("Block, unblock and report use the confirmed privacy contracts")
  func privacyMutationRequests() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    try await api.blockUser("peer-1")
    try await api.unblockUser("peer-1")
    try await api.reportUser("peer-1", reason: "  Спам и угрозы  ")

    let requests = await client.requests()
    #expect(requests.map(\.method) == [.post, .delete, .post])
    #expect(
      requests.map(\.path) == [
        "/users/peer-1/block",
        "/users/peer-1/block",
        "/users/peer-1/report",
      ])
    #expect(try bodyObject(requests[2])["reason"] as? String == "Спам и угрозы")
  }

  @Test("Chat notifications use the confirmed PATCH contract")
  func notificationMutationRequest() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("{}")
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    try await api.setChatNotifications(chatID: "chat/id", enabled: false)

    let requests = await client.requests()
    #expect(requests.count == 1)
    #expect(requests[0].method == .patch)
    #expect(requests[0].path == "/chats/chat%2Fid/notifications")
    #expect(try bodyObject(requests[0])["enabled"] as? Bool == false)
  }

  @Test("Notification state is optimistic and rolls back on server failure")
  @MainActor
  func notificationStoreRollback() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(
        #"[{"id":"channel","type":"channel","title":"News","my_role":"member","is_muted":false}]"#
      ),
      response("{}"),
      response(#"{"detail":"denied"}"#, statusCode: 500),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client)
    )

    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })
    #expect(store.supportsNotificationMutations)
    #expect(await store.setCommunityNotifications(id: "channel", enabled: false))
    #expect(store.knownCommunity(id: "channel")?.isMuted == true)
    #expect(
      await store.setCommunityNotifications(id: "channel", enabled: true)
        == false
    )
    #expect(store.knownCommunity(id: "channel")?.isMuted == true)
    #expect(store.errorMessage != nil)
  }

  @Test("Privacy mutations reject path-like IDs and invalid report reasons")
  func privacyMutationValidation() async {
    let client = RecordingCommunitiesHTTPClient(responses: [])
    let api = LiveNexusCommunitiesAPI(client: client)

    await #expect(throws: CommunityContractError.invalidIdentifier) {
      try await api.blockUser("peer/escape")
    }
    await #expect(throws: CommunityContractError.invalidReportReason) {
      try await api.reportUser("peer", reason: "  ")
    }
    await #expect(throws: CommunityContractError.invalidReportReason) {
      try await api.reportUser(
        "peer",
        reason: String(repeating: "x", count: 1_001)
      )
    }
    #expect(await client.requests().isEmpty)
  }

  @Test("Store changes block state only after server success")
  @MainActor
  func privacyStoreState() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response(#"[{"id":"peer-1","display_name":"Алиса"}]"#),
      response("[]"),
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client)
    )

    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })
    #expect(store.knownContact(id: "peer-1")?.isBlocked == false)

    #expect(await store.blockUser("peer-1"))
    #expect(store.knownContact(id: "peer-1")?.isBlocked == true)
    #expect(await store.unblockUser("peer-1"))
    #expect(store.knownContact(id: "peer-1")?.isBlocked == false)
    #expect(await store.reportUser("peer-1", reason: "Спам"))
    #expect(store.noticeMessage == "Жалоба отправлена модераторам")

    let requests = await client.requests()
    #expect(requests.suffix(3).map(\.path) == [
      "/users/peer-1/block",
      "/users/peer-1/block",
      "/users/peer-1/report",
    ])
  }

  @Test("Failed block request leaves the authoritative contact state unchanged")
  @MainActor
  func failedBlockDoesNotMutateStore() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response(#"[{"id":"peer-1","display_name":"Алиса"}]"#),
      response("[]"),
      response(#"{"detail":"denied"}"#, statusCode: 500),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client)
    )

    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })
    #expect(await store.blockUser("peer-1") == false)
    #expect(store.knownContact(id: "peer-1")?.isBlocked == false)
    #expect(store.errorMessage != nil)
  }

  @Test("Create group and channel encode only confirmed request fields")
  func createRequests() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response(#"{"id":"g","type":"group","title":"Команда"}"#),
      response(#"{"id":"c","type":"channel","title":"Новости"}"#),
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    _ = try await api.createCommunity(
      CommunityCreationDraft(
        kind: .group,
        title: "Команда",
        participantIDs: ["u1"],
        avatarURL: "https://cdn.test/group.jpg",
        description: "Работа",
        isPublic: true,
        requiresApproval: true
      ))
    _ = try await api.createCommunity(
      CommunityCreationDraft(
        kind: .channel,
        title: "Новости",
        participantIDs: [],
        avatarURL: "https://cdn.test/must-not-be-sent.jpg",
        isPublic: false,
        requiresApproval: false
      ))

    let requests = await client.requests()
    #expect(requests.map(\.path) == ["/chats/", "/chats/"])
    let group = try bodyObject(requests[0])
    #expect(group["type"] as? String == "group")
    #expect(group["participant_ids"] as? [String] == ["u1"])
    #expect(group["avatar_url"] == nil)
    #expect(group["is_public"] as? Bool == true)
    #expect(group["requires_approval"] as? Bool == true)

    let channel = try bodyObject(requests[1])
    #expect(channel["type"] as? String == "channel")
    #expect(channel["avatar_url"] == nil)
  }

  @Test("User and contact inputs enforce published OpenAPI maxima")
  func publishedInputLimits() async {
    let client = RecordingCommunitiesHTTPClient(responses: [])
    let api = LiveNexusCommunitiesAPI(client: client)

    await #expect(throws: CommunityContractError.invalidQuery) {
      _ = try await api.searchUsers(
        query: String(repeating: "a", count: 129),
        limit: 20
      )
    }
    await #expect(throws: CommunityContractError.invalidLocalName) {
      _ = try await api.renameContact(
        userID: "peer",
        localName: String(repeating: "а", count: 101)
      )
    }
    #expect(await client.requests().isEmpty)
  }

  @Test("Join routes decode immediate and approval-pending responses")
  func joinContracts() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response(#"{"id":"g","type":"group","title":"Команда"}"#),
      response(#"{"status":"pending","detail":"Ожидает модератора"}"#),
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    let direct = try await api.joinCommunity(id: "group/id")
    let invite = try await api.joinByInvite(
      "https://nexus.test/join/code-42"
    )

    guard case .joined(let community) = direct else {
      Issue.record("Expected immediate membership")
      return
    }
    #expect(community.membership == .member(role: .member))
    #expect(invite == .pending(message: "Ожидает модератора"))

    let requests = await client.requests()
    #expect(requests[0].path == "/chats/group%2Fid/join")
    #expect(requests[1].path == "/chats/join-by-code")
    #expect(try bodyObject(requests[1])["code"] as? String == "code-42")
  }

  @Test("Confirmed member mutations preserve exact paths and bodies")
  func memberMutationRequests() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    try await api.addMember(communityID: "g", userID: "u")
    let selectedPermissions = [
      "can_delete_messages": true,
      "can_invite_users": false,
    ]
    try await api.updateMember(
      communityID: "g",
      userID: "u",
      role: .admin,
      customTitle: "Модератор",
      permissions: selectedPermissions
    )
    try await api.removeMember(communityID: "g", userID: "u")

    let requests = await client.requests()
    #expect(requests.map(\.method) == [.post, .patch, .delete])
    #expect(
      requests.map(\.path) == [
        "/chats/g/members",
        "/chats/g/members/u",
        "/chats/g/members/u",
      ])
    #expect(try bodyObject(requests[0])["user_id"] as? String == "u")
    let update = try bodyObject(requests[1])
    #expect(update["role"] as? String == "admin")
    #expect(update["custom_title"] as? String == "Модератор")
    let permissions = update["permissions"] as? [String: Bool]
    #expect(permissions == selectedPermissions)
  }

  @Test("Community edit and removal preserve exact legacy contracts")
  func communityEditAndRemovalRequests() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
      response("{}", statusCode: 403),
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    try await api.updateCommunity(
      id: "group/id",
      draft: CommunityEditDraft(
        title: "  Новое имя  ",
        description: "  ",
        isPublic: true,
        requiresApproval: true
      )
    )
    try await api.removeCommunity(id: "group/id", forEveryone: false)
    try await api.removeCommunity(id: "group/id", forEveryone: true)

    let requests = await client.requests()
    #expect(requests.map(\.method) == [.patch, .delete, .delete])
    #expect(requests.map(\.path) == [
      "/chats/group%2Fid",
      "/chats/group%2Fid",
      "/chats/group%2Fid",
    ])
    let edit = try bodyObject(requests[0])
    #expect(edit["title"] as? String == "Новое имя")
    #expect(edit["description"] as? String == "")
    #expect(edit["is_public"] as? Bool == true)
    #expect(edit["requires_approval"] as? Bool == true)
    #expect(
      requests[1].query.first(where: { $0.name == "for_everyone" })?.value
        == "false"
    )
    #expect(
      requests[2].query.first(where: { $0.name == "for_everyone" })?.value
        == "true"
    )
  }

  @Test("Invite and join-request management use confirmed routes and DTOs")
  func managementRequests() async throws {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response(
        #"[{"code":"old","link":"https://nexus.test/join/old","expires_at":"2026-07-22T10:00:00Z","max_uses":5,"uses":1}]"#
      ),
      response(
        #"{"code":"new","deep_link":"nexus://join/new","expires_at":"2026-07-22T10:00:00Z","revoked":false}"#
      ),
      response("{}", statusCode: 204),
      response(
        #"[{"user_id":"peer","username":"alice","display_name":"Алиса","avatar_url":"https://cdn.test/a.jpg","invite_code":"old"}]"#
      ),
      response("{}", statusCode: 204),
      response("{}", statusCode: 204),
    ])
    let api = LiveNexusCommunitiesAPI(client: client)

    let invites = try await api.fetchInvites(communityID: "g")
    let created = try await api.createInvite(
      communityID: "g",
      expiresHours: 168,
      maximumUses: 0
    )
    try await api.revokeInvite(communityID: "g", code: "new/code")
    let requests = try await api.fetchJoinRequests(communityID: "g")
    try await api.decideJoinRequest(
      communityID: "g",
      userID: "peer/id",
      approve: true
    )
    try await api.decideJoinRequest(
      communityID: "g",
      userID: "peer/id",
      approve: false
    )

    #expect(invites.map(\.code) == ["old"])
    #expect(invites[0].maximumUses == 5)
    #expect(invites[0].uses == 1)
    #expect(created.code == "new")
    #expect(created.link == "nexus://join/new")
    #expect(requests.map(\.userID) == ["peer"])
    #expect(requests[0].inviteCode == "old")

    let recorded = await client.requests()
    #expect(recorded.map(\.method) == [
      .get, .post, .delete, .get, .post, .post,
    ])
    #expect(recorded.map(\.path) == [
      "/chats/g/invites",
      "/chats/g/invites",
      "/chats/g/invites/new%2Fcode",
      "/chats/g/join-requests",
      "/chats/g/join-requests/peer%2Fid",
      "/chats/g/join-requests/peer%2Fid",
    ])
    let create = try bodyObject(recorded[1])
    #expect(create["expires_hours"] as? Int == 168)
    #expect(create["max_uses"] as? Int == 0)
    #expect(try bodyObject(recorded[4])["action"] as? String == "approve")
    #expect(try bodyObject(recorded[5])["action"] as? String == "reject")
  }

  @Test("Management decoders reject partially malformed non-empty lists")
  func strictManagementDecoding() {
    let decoder = CommunitiesWireDecoder()
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeInvites(
        Data(#"[{"code":"ok"},{"link":"missing-code"}]"#.utf8)
      )
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeInvites(
        Data(#"[{"code":"ok","expires_at":"not-a-date"}]"#.utf8)
      )
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeJoinRequests(
        Data(#"[{"user_id":"ok"},{"username":"missing-id"}]"#.utf8)
      )
    }
  }

  @Test("Wire decoding rejects response, depth and list amplification")
  func decoderResourceBounds() throws {
    let decoder = CommunitiesWireDecoder()
    let oversized = Data(
      repeating: 0x20,
      count: CommunitiesWireLimits.maximumResponseBytes + 1
    )
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeMembers(oversized)
    }

    let excessiveDepth =
      String(
        repeating: #"{"data":"#,
        count: CommunitiesWireLimits.maximumJSONDepth + 1
      )
      + "[]"
      + String(
        repeating: "}",
        count: CommunitiesWireLimits.maximumJSONDepth + 1
      )
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeMembers(Data(excessiveDepth.utf8))
    }

    let count = CommunitiesWireLimits.maximumListItems + 1
    let users = try JSONSerialization.data(
      withJSONObject: [
        "users": (0..<count).map { ["id": "user-\($0)"] }
      ]
    )
    let communities = try JSONSerialization.data(
      withJSONObject: [
        "chats": (0..<count).map {
          ["id": "group-\($0)", "type": "group"]
        }
      ]
    )
    let members = try JSONSerialization.data(
      withJSONObject: [
        "members": (0..<count).map { ["user_id": "user-\($0)"] }
      ]
    )
    let invites = try JSONSerialization.data(
      withJSONObject: [
        "items": (0..<count).map { ["code": "invite-\($0)"] }
      ]
    )
    let joinRequests = try JSONSerialization.data(
      withJSONObject: [
        "items": (0..<count).map { ["user_id": "user-\($0)"] }
      ]
    )

    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeUsers(users, listKeys: ["users"])
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeCommunities(communities, assumeMember: true)
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeMembers(members)
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeInvites(invites)
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeJoinRequests(joinRequests)
    }
  }

  @Test("List decoders reject mixed valid and malformed account records")
  func strictListDecoding() {
    let decoder = CommunitiesWireDecoder()
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeUsers(
        Data(#"{"users":[{"id":"ok"},{"username":"missing-id"}]}"#.utf8),
        listKeys: ["users"]
      )
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeCommunities(
        Data(
          #"{"chats":[{"id":"ok","type":"group"},{"id":"missing-kind"}]}"#.utf8
        ),
        assumeMember: true
      )
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeSearchResults(
        Data(#"{"items":[{"id":"ok"},{"title":"missing-id"}]}"#.utf8),
        kind: .channel
      )
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeMembers(
        Data(#"{"members":[{"user_id":"ok"},{"role":"member"}]}"#.utf8)
      )
    }
    #expect(throws: CommunityContractError.malformedResponse) {
      try decoder.decodeMembers(
        Data(
          #"{"members":[{"user_id":"ok"},{"user_id":"bad\u0000id"}]}"#.utf8
        )
      )
    }
  }

  @Test("Admin management permissions fail closed when flags are absent")
  func managementPolicy() {
    let absent = CommunityAccessPolicy(
      currentUserID: "admin",
      actorRole: .admin
    )
    #expect(!absent.canEditCommunity)
    #expect(!absent.canCreateInvites)
    #expect(!absent.canReviewJoinRequests)
    #expect(absent.canLeaveCommunity)
    #expect(!absent.canDeleteForEveryone)

    let explicit = CommunityAccessPolicy(
      currentUserID: "admin",
      actorRole: .admin,
      actorPermissions: [
        "can_change_info": true,
        "can_invite_users": true,
      ]
    )
    #expect(explicit.canEditCommunity)
    #expect(explicit.canCreateInvites)
    #expect(explicit.canReviewJoinRequests)

    let owner = CommunityAccessPolicy(
      currentUserID: "owner",
      actorRole: .owner
    )
    #expect(owner.canEditCommunity)
    #expect(owner.canCreateInvites)
    #expect(owner.canDeleteForEveryone)
  }

  @Test("Failed edit rolls back optimistic state and exposes server error")
  @MainActor
  func failedEditRollsBack() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(
        #"[{"id":"g","type":"group","title":"Старое","my_role":"admin","my_permissions":{"can_change_info":true}}]"#
      ),
      response(#"{"detail":"denied"}"#, statusCode: 500),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client),
      selectedSection: .groups
    )
    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })

    let changed = await store.editCommunity(
      id: "g",
      draft: CommunityEditDraft(
        title: "Новое",
        description: "Описание",
        isPublic: true,
        requiresApproval: true
      )
    )
    #expect(!changed)
    #expect(store.knownCommunity(id: "g")?.title == "Старое")
    #expect(store.knownCommunity(id: "g")?.isPublic == nil)
    #expect(store.errorMessage != nil)
    #expect(!store.busyCommunityIDs.contains("g"))
  }

  @Test("Failed join-request decision restores the request")
  @MainActor
  func failedJoinDecisionRollsBack() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(
        #"[{"id":"g","type":"channel","title":"Новости","my_role":"owner"}]"#
      ),
      response(#"[{"user_id":"peer","display_name":"Алиса"}]"#),
      response(#"{"detail":"denied"}"#, statusCode: 500),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client),
      selectedSection: .channels
    )
    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })
    await store.loadJoinRequests(communityID: "g")
    guard let request = store.joinRequestsByCommunity["g"]?.first else {
      Issue.record("Expected decoded join request")
      return
    }

    #expect(
      await store.decideJoinRequest(
        communityID: "g",
        request: request,
        approve: true
      ) == false
    )
    #expect(store.joinRequestsByCommunity["g"] == [request])
    #expect(store.errorMessage != nil)
    #expect(
      !store.isJoinRequestBusy(
        communityID: "g",
        userID: "peer"
      )
    )
  }

  @Test("Invite loading remains visible and surfaces a server error")
  @MainActor
  func inviteLoadingAndErrorState() async {
    let client = GateCommunitiesHTTPClient(immediateResponses: [
      response("[]"),
      response(
        #"[{"id":"g","type":"group","title":"Команда","my_role":"owner"}]"#
      ),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client),
      selectedSection: .groups
    )
    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })

    let load = Task { @MainActor in
      await store.loadInvites(communityID: "g")
    }
    await client.waitUntilSuspended()
    #expect(store.loadingInviteIDs.contains("g"))
    #expect(store.inviteManagementError(communityID: "g") == nil)

    await client.release(
      response(#"{"detail":"temporarily unavailable"}"#, statusCode: 503)
    )
    await load.value
    #expect(!store.loadingInviteIDs.contains("g"))
    #expect(store.inviteManagementError(communityID: "g") != nil)
    #expect(store.invitesByCommunity["g"] == nil)
  }

  @Test("Failed removal keeps community while successful leave purges it")
  @MainActor
  func removalStateIsServerAuthoritative() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(
        #"[{"id":"g","type":"group","title":"Команда","my_role":"owner"}]"#
      ),
      response(#"{"detail":"denied"}"#, statusCode: 500),
      response("{}", statusCode: 204),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client),
      selectedSection: .groups
    )
    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })

    #expect(
      await store.removeCommunity(
        id: "g",
        mode: .deleteForEveryone
      ) == false
    )
    #expect(store.knownCommunity(id: "g")?.title == "Команда")
    #expect(store.errorMessage != nil)

    #expect(await store.removeCommunity(id: "g", mode: .leave))
    #expect(store.knownCommunity(id: "g") == nil)
    #expect(store.joinedCommunities(kind: .group).isEmpty)
    #expect(store.noticeMessage == "Вы покинули сообщество")
  }

  @Test("Legacy role matrix cannot mutate self or owner")
  func rolePolicy() {
    let owner = member("owner", role: .owner)
    let admin = member("admin", role: .admin)
    let member = member("member", role: .member)

    let ownerPolicy = CommunityAccessPolicy(
      currentUserID: "owner",
      actorRole: .owner
    )
    #expect(ownerPolicy.canAddMembers)
    #expect(
      !ownerPolicy.allows(
        .promoteToAdmin(
          customTitle: nil,
          permissions: ["can_delete_messages": true]
        ),
        target: member
      ))
    #expect(ownerPolicy.allows(.demoteToMember, target: admin))
    #expect(ownerPolicy.allows(.remove, target: admin))
    #expect(!ownerPolicy.allows(.remove, target: owner))

    let adminPolicy = CommunityAccessPolicy(
      currentUserID: "admin",
      actorRole: .admin
    )
    #expect(adminPolicy.allows(.remove, target: member))
    #expect(!adminPolicy.allows(.remove, target: admin))
    #expect(!adminPolicy.allows(.remove, target: owner))
    #expect(!adminPolicy.allows(.demoteToMember, target: admin))

    let memberPolicy = CommunityAccessPolicy(
      currentUserID: "member",
      actorRole: .member
    )
    #expect(!memberPolicy.canManageCommunity)
    #expect(!memberPolicy.allows(.remove, target: admin))
  }

  @Test("Admin promotion fails closed without sending invented permissions")
  @MainActor
  func promotionRequiresAuthoritativePermissionContract() async {
    let client = RecordingCommunitiesHTTPClient(responses: [
      response("[]"),
      response(
        #"[{"id":"g","type":"group","title":"Команда","my_role":"owner","is_public":false,"requires_approval":true}]"#
      ),
    ])
    let store = NexusCommunitiesStore(
      currentUserID: "owner",
      api: LiveNexusCommunitiesAPI(client: client),
      selectedSection: .groups
    )
    store.start()
    #expect(await eventually { store.phase != .idle && !store.isRefreshing })

    let requestCount = await client.requests().count
    let changed = await store.mutateMember(
      member("member", role: .member),
      communityID: "g",
      mutation: .promoteToAdmin(
        customTitle: nil,
        permissions: ["can_delete_messages": true]
      )
    )

    #expect(!changed)
    #expect(await client.requests().count == requestCount)
    #expect(
      store.errorMessage
        == NexusUserFacingError.message(
          for: CommunityContractError.adminPermissionContractUnavailable
        )
    )
  }

  @Test("Invite extraction supports every confirmed legacy shape")
  func inviteExtraction() {
    #expect(
      CommunityInviteCode.extract(
        from: "https://nexus.test/invite/web-code?utm=x"
      ) == "web-code")
    #expect(
      CommunityInviteCode.extract(
        from: "nexus://join/deep-code"
      ) == "deep-code")
    #expect(
      CommunityInviteCode.extract(
        from: "https://nexus.test/path?token=query-code"
      ) == "query-code")
    #expect(CommunityInviteCode.extract(from: "plain-code") == "plain-code")
    #expect(CommunityInviteCode.extract(from: "   ") == nil)
  }

  @Test("User search normalization matches legacy decorated links")
  func userSearchNormalization() {
    #expect(UserSearchNormalizer.normalize("  «@@Alice,»  ") == "alice")
    #expect(
      UserSearchNormalizer.normalize("nexus://profile/Bob") == "bob"
    )
    #expect(
      UserSearchNormalizer.normalize("nexus.chat/profile/Carol") == "carol"
    )
    #expect(
      UserSearchNormalizer.normalize(
        "https://nexus.chat/path?user_id=Peer%2042"
      ) == "peer 42"
    )
    #expect(
      UserSearchNormalizer.normalize("https://nexus.chat/static")
        == "https://nexus.chat/static"
    )
  }

  @Test("Add-contact resolver keeps feedback states truthful")
  func addContactSearchPresentation() {
    #expect(
      AddContactSearchPresentation.resolve(
        query: "",
        isSearching: false,
        hasResults: false,
        hasError: false,
        hasCompletionNotice: false
      ) == .guidance(remaining: 2)
    )
    #expect(
      AddContactSearchPresentation.resolve(
        query: "Я",
        isSearching: false,
        hasResults: false,
        hasError: false,
        hasCompletionNotice: false
      ) == .guidance(remaining: 1)
    )
    #expect(
      AddContactSearchPresentation.resolve(
        query: "Ян",
        isSearching: true,
        hasResults: false,
        hasError: false,
        hasCompletionNotice: false
      ) == .loading
    )
    #expect(
      AddContactSearchPresentation.resolve(
        query: "@alice",
        isSearching: false,
        hasResults: true,
        hasError: true,
        hasCompletionNotice: true
      ) == .results
    )
    #expect(
      AddContactSearchPresentation.resolve(
        query: "peer-42",
        isSearching: false,
        hasResults: false,
        hasError: false,
        hasCompletionNotice: true
      ) == .success
    )
    #expect(
      AddContactSearchPresentation.resolve(
        query: "missing",
        isSearching: false,
        hasResults: false,
        hasError: true,
        hasCompletionNotice: false
      ) == .failure
    )
    #expect(
      AddContactSearchPresentation.resolve(
        query: "loading",
        isSearching: true,
        hasResults: false,
        hasError: true,
        hasCompletionNotice: true
      ) == .loading
    )
    #expect(
      AddContactSearchPresentation.resolve(
        query: "failure",
        isSearching: false,
        hasResults: false,
        hasError: true,
        hasCompletionNotice: true
      ) == .failure
    )
  }

  @Test("Latest user search and clear reject late stale responses")
  @MainActor
  func latestUserSearchGenerationWins() async {
    let client = SuspendedUserSearchHTTPClient()
    let store = NexusCommunitiesStore(
      currentUserID: "me",
      api: LiveNexusCommunitiesAPI(client: client)
    )

    store.searchUsers("старый")
    #expect(store.isSearchingUsers)
    #expect(store.userSearchResults.isEmpty)
    await client.waitForRequest(query: "старый")

    store.searchUsers("новый")
    #expect(store.isSearchingUsers)
    #expect(store.userSearchResults.isEmpty)
    await client.waitForRequest(query: "новый")

    await client.resolve(
      query: "новый",
      response: response(
        #"{"users":[{"id":"new","display_name":"Новый"}]}"#
      )
    )
    #expect(await eventually {
      !store.isSearchingUsers
        && store.userSearchResults.map(\.id) == ["new"]
    })

    await client.resolve(
      query: "старый",
      response: response(
        #"{"users":[{"id":"old","display_name":"Старый"}]}"#
      )
    )
    try? await Task.sleep(for: .milliseconds(20))
    #expect(store.userSearchResults.map(\.id) == ["new"])

    store.searchUsers("очистить")
    #expect(store.isSearchingUsers)
    await client.waitForRequest(query: "очистить")

    store.clearUserSearch()
    await client.resolve(
      query: "очистить",
      response: response(
        #"{"users":[{"id":"late","display_name":"Запоздалый"}]}"#
      )
    )
    try? await Task.sleep(for: .milliseconds(20))
    #expect(!store.isSearchingUsers)
    #expect(store.userSearchResults.isEmpty)
  }

  @Test("Creation validation trims, de-duplicates and excludes self")
  func creationValidation() throws {
    let value = try CommunityCreationDraft(
      kind: .group,
      title: "  Команда  ",
      participantIDs: ["me", "u1", "u1", "  u2  ", ""],
      avatarURL: "  ",
      description: "  Работа  "
    ).validated(currentUserID: "me")

    #expect(value.title == "Команда")
    #expect(value.participantIDs == ["u1", "u2"])
    #expect(value.avatarURL == nil)
    #expect(value.description == "Работа")
  }

  @Test("Creation validation enforces edit, participant and avatar limits")
  func creationSafetyLimits() throws {
    #expect(throws: CommunityContractError.invalidTitle) {
      try CommunityCreationDraft(
        kind: .group,
        title: String(repeating: "x", count: 65)
      ).validated(currentUserID: "me")
    }
    #expect(throws: CommunityContractError.invalidDescription) {
      try CommunityCreationDraft(
        kind: .group,
        title: "Команда",
        description: String(repeating: "x", count: 301)
      ).validated(currentUserID: "me")
    }
    #expect(throws: CommunityContractError.invalidParticipants) {
      try CommunityCreationDraft(
        kind: .group,
        title: "Команда",
        participantIDs: Array(
          repeating: "peer",
          count: CommunityCreationDraft.maximumParticipantCount + 1
        )
      ).validated(currentUserID: "me")
    }
    #expect(throws: CommunityContractError.invalidIdentifier) {
      try CommunityCreationDraft(
        kind: .group,
        title: "Команда",
        participantIDs: [String(repeating: "x", count: 513)]
      ).validated(currentUserID: "me")
    }
    #expect(throws: CommunityContractError.invalidIdentifier) {
      try CommunityCreationDraft(
        kind: .group,
        title: "Команда",
        participantIDs: ["peer\u{0000}"]
      ).validated(currentUserID: "me")
    }
    #expect(throws: CommunityContractError.invalidIdentifier) {
      try CommunityCreationDraft(
        kind: .group,
        title: "Команда"
      ).validated(currentUserID: "  ")
    }

    for unsafeAvatar in [
      "http://nexus-corp.ru/avatar.jpg",
      "https://cdn.example.com/avatar.jpg",
      "//nexus-corp.ru/avatar.jpg",
      "../private/avatar.jpg",
      "/media/%2Fprivate.jpg",
    ] {
      #expect(throws: CommunityContractError.invalidAvatarURL) {
        try CommunityCreationDraft(
          kind: .group,
          title: "Команда",
          avatarURL: unsafeAvatar
        ).validated(currentUserID: "me")
      }
    }

    let absolute = try CommunityCreationDraft(
      kind: .group,
      title: "Команда",
      avatarURL: "https://media.nexus-corp.ru/avatars/group.jpg"
    ).validated(currentUserID: "me")
    #expect(
      absolute.avatarURL
        == "https://media.nexus-corp.ru/avatars/group.jpg"
    )

    let relative = try CommunityCreationDraft(
      kind: .group,
      title: "Команда",
      avatarURL: "/media/groups/avatar.jpg"
    ).validated(currentUserID: "me")
    #expect(relative.avatarURL == "/media/groups/avatar.jpg")

    let channel = try CommunityCreationDraft(
      kind: .channel,
      title: "Новости",
      avatarURL: "http://unsafe.example/avatar.jpg"
    ).validated(currentUserID: "me")
    #expect(channel.avatarURL == nil)
  }

  @Test("Community chat routing uses only a confirmed member server ID")
  func authoritativeCommunityChatRouting() {
    let member = Community(
      id: "chat-42",
      kind: .channel,
      title: "Новости",
      membership: .member(role: .member)
    )
    #expect(member.authoritativeChatID == "chat-42")
    #expect(
      Community(
        id: "chat-42",
        kind: .channel,
        title: "Новости",
        membership: .unknown
      ).authoritativeChatID == nil
    )
    #expect(
      Community(
        id: "bad\u{0000}id",
        kind: .group,
        title: "Группа",
        membership: .member(role: .member)
      ).authoritativeChatID == nil
    )
    #expect(
      Community(
        id: String(repeating: "x", count: 513),
        kind: .group,
        title: "Группа",
        membership: .member(role: .member)
      ).authoritativeChatID == nil
    )
  }

  @Test("Malformed non-empty payload never becomes a silent empty list")
  func malformedPayload() {
    #expect(throws: CommunityContractError.malformedResponse) {
      try CommunitiesWireDecoder().decodeMembers(
        Data(#"{"members":[{"unexpected":true}]}"#.utf8)
      )
    }
  }

  private func member(
    _ id: String,
    role: CommunityRole
  ) -> CommunityMember {
    CommunityMember(userID: id, displayName: id, role: role)
  }

  @MainActor
  private func eventually(
    attempts: Int = 200,
    _ condition: @escaping @MainActor () -> Bool
  ) async -> Bool {
    for _ in 0..<attempts {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
  }
}

private actor RecordingCommunitiesHTTPClient: NexusHTTPClient {
  private var queuedResponses: [HTTPResponse]
  private var recordedRequests: [APIRequest] = []

  init(responses: [HTTPResponse]) {
    queuedResponses = responses
  }

  func send(_ request: APIRequest) async throws -> HTTPResponse {
    recordedRequests.append(request)
    guard !queuedResponses.isEmpty else { throw NexusError.transport }
    return queuedResponses.removeFirst()
  }

  func requests() -> [APIRequest] { recordedRequests }
}

private actor GateCommunitiesHTTPClient: NexusHTTPClient {
  private var immediateResponses: [HTTPResponse]
  private var pendingResponse: CheckedContinuation<HTTPResponse, Never>?
  private var arrivalWaiters: [CheckedContinuation<Void, Never>] = []
  private var isSuspended = false

  init(immediateResponses: [HTTPResponse]) {
    self.immediateResponses = immediateResponses
  }

  func send(_ request: APIRequest) async throws -> HTTPResponse {
    if !immediateResponses.isEmpty {
      return immediateResponses.removeFirst()
    }
    isSuspended = true
    let waiters = arrivalWaiters
    arrivalWaiters.removeAll()
    for waiter in waiters { waiter.resume() }
    return await withCheckedContinuation { continuation in
      pendingResponse = continuation
    }
  }

  func waitUntilSuspended() async {
    if isSuspended { return }
    await withCheckedContinuation { continuation in
      arrivalWaiters.append(continuation)
    }
  }

  func release(_ response: HTTPResponse) {
    isSuspended = false
    let continuation = pendingResponse
    pendingResponse = nil
    continuation?.resume(returning: response)
  }
}

private actor SuspendedUserSearchHTTPClient: NexusHTTPClient {
  private var arrivedQueries = Set<String>()
  private var pendingResponses:
    [String: CheckedContinuation<HTTPResponse, Never>] = [:]
  private var arrivalWaiters:
    [String: [CheckedContinuation<Void, Never>]] = [:]

  func send(_ request: APIRequest) async throws -> HTTPResponse {
    let query = request.query.first(where: { $0.name == "q" })?.value ?? ""
    arrivedQueries.insert(query)
    let waiters = arrivalWaiters.removeValue(forKey: query) ?? []
    for waiter in waiters { waiter.resume() }
    return await withCheckedContinuation { continuation in
      pendingResponses[query] = continuation
    }
  }

  func waitForRequest(query: String) async {
    if arrivedQueries.contains(query) { return }
    await withCheckedContinuation { continuation in
      arrivalWaiters[query, default: []].append(continuation)
    }
  }

  func resolve(query: String, response: HTTPResponse) {
    let continuation = pendingResponses.removeValue(forKey: query)
    continuation?.resume(returning: response)
  }
}

private func response(
  _ body: String,
  statusCode: Int = 200
) -> HTTPResponse {
  HTTPResponse(
    statusCode: statusCode,
    headers: [:],
    body: Data(body.utf8)
  )
}

private func bodyObject(_ request: APIRequest) throws -> [String: Any] {
  guard let body = request.body,
    let value = try JSONSerialization.jsonObject(with: body)
      as? [String: Any]
  else { throw CommunityContractError.malformedResponse }
  return value
}
