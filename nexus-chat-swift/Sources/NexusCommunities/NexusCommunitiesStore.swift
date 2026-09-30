import Foundation
import NexusCore
import Observation

@MainActor
@Observable
public final class NexusCommunitiesStore {
  public let currentUserID: String

  public private(set) var selectedSection: CommunitiesSection
  public private(set) var contactSortOrder: ContactSortOrder = .presence
  public var searchQuery = ""
  public private(set) var contacts: [CommunityUser] = []
  public private(set) var communities: [Community] = []
  public private(set) var discoveryResults: [CommunitySearchResult] = []
  public private(set) var userSearchResults: [CommunityUser] = []
  public private(set) var phase: CommunitiesPhase = .idle
  public private(set) var isRefreshing = false
  public private(set) var isSearching = false
  public private(set) var isSearchingUsers = false
  public private(set) var errorMessage: String?
  public private(set) var noticeMessage: String?
  public private(set) var pendingCommunityIDs = Set<String>()
  public private(set) var busyCommunityIDs = Set<String>()
  public private(set) var busyUserIDs = Set<String>()

  public private(set) var contactDetails: [String: CommunityUser] = [:]
  public private(set) var profilePhotosByUser:
    [String: [CommunityProfilePhoto]] = [:]
  public private(set) var communityDetails: [String: Community] = [:]
  public private(set) var membersByCommunity: [String: [CommunityMember]] = [:]
  public private(set) var invitesByCommunity: [String: [CommunityInvite]] = [:]
  public private(set) var joinRequestsByCommunity: [String: [CommunityJoinRequest]] = [:]
  public private(set) var loadingDetailIDs = Set<String>()
  public private(set) var loadingProfilePhotoIDs = Set<String>()
  public private(set) var detailErrors: [String: String] = [:]
  public private(set) var loadingInviteIDs = Set<String>()
  public private(set) var loadingJoinRequestIDs = Set<String>()
  public private(set) var managementErrors: [String: String] = [:]
  public private(set) var creatingInviteIDs = Set<String>()
  public private(set) var busyInviteKeys = Set<String>()
  public private(set) var busyJoinRequestKeys = Set<String>()

  @ObservationIgnored private let api: any NexusCommunitiesAPI
  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var searchTask: Task<Void, Never>?
  @ObservationIgnored private var userSearchTask: Task<Void, Never>?
  @ObservationIgnored private var userSearchGeneration = UUID()
  @ObservationIgnored private var generation = UUID()
  @ObservationIgnored private var authoritativeRefreshGeneration: UUID?

  public init(
    currentUserID: String,
    api: any NexusCommunitiesAPI,
    selectedSection: CommunitiesSection = .contacts
  ) {
    self.currentUserID = currentUserID.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    self.api = api
    self.selectedSection = selectedSection
  }

  deinit {
    loadTask?.cancel()
    searchTask?.cancel()
    userSearchTask?.cancel()
  }

  public var visibleContacts: [CommunityUser] {
    let query = normalized(searchQuery)
    let values =
      query.isEmpty
      ? contacts
      : contacts.filter { contact in
        [
          contact.resolvedName,
          contact.username,
          "@\(contact.username)",
          contact.id,
        ].contains { normalized($0).contains(query) }
      }
    return contactSortOrder.ordered(values)
  }

  public func selectContactSortOrder(_ order: ContactSortOrder) {
    contactSortOrder = order
  }

  public func joinedCommunities(kind: CommunityKind) -> [Community] {
    communities
      .filter { $0.kind == kind && !$0.isArchived }
      .sorted(by: communityPrecedes)
  }

  public var selectedCommunityKind: CommunityKind? {
    switch selectedSection {
    case .contacts: nil
    case .groups: .group
    case .channels: .channel
    }
  }

  public func start() {
    guard phase == .idle, loadTask == nil else { return }
    refresh()
  }

  public func refresh() {
    scheduleRefresh()
  }

  /// Reconciliation is stricter than the presentation refresh: both contacts
  /// and communities must come from this exact remote generation. The regular
  /// UI may retain partial content, but a partial response cannot close a
  /// durable realtime scope.
  public func reconcileAuthoritatively() async -> Bool {
    let requestGeneration = scheduleRefresh()
    let task = loadTask
    await task?.value
    return !Task.isCancelled
      && generation == requestGeneration
      && authoritativeRefreshGeneration == requestGeneration
  }

  @discardableResult
  private func scheduleRefresh() -> UUID {
    loadTask?.cancel()
    let requestGeneration = UUID()
    generation = requestGeneration
    loadTask = Task { [weak self] in
      guard let self else { return }
      await self.performRefresh(generation: requestGeneration)
    }
    return requestGeneration
  }

  public func cancel() {
    generation = UUID()
    loadTask?.cancel()
    loadTask = nil
    searchTask?.cancel()
    searchTask = nil
    userSearchTask?.cancel()
    userSearchTask = nil
    userSearchGeneration = UUID()
    isRefreshing = false
    isSearching = false
    isSearchingUsers = false
  }

  /// Account teardown uses the returned task to join transports which ignore
  /// cooperative cancellation before account-scoped cleanup is released.
  public func beginCancellationBarrier() -> Task<Void, Never> {
    let tasks = [loadTask, searchTask, userSearchTask].compactMap { $0 }
    cancel()
    return Task {
      for task in tasks { await task.value }
    }
  }

  public func select(_ section: CommunitiesSection) {
    guard selectedSection != section else { return }
    searchTask?.cancel()
    selectedSection = section
    searchQuery = ""
    discoveryResults = []
    isSearching = false
    errorMessage = nil
    updatePhase()
  }

  public func setSearchQuery(_ value: String) {
    searchQuery = value
    errorMessage = nil
    guard let kind = selectedCommunityKind else {
      discoveryResults = []
      isSearching = false
      updatePhase()
      return
    }
    scheduleCommunitySearch(kind: kind, query: value)
  }

  public func searchUsers(_ value: String) {
    userSearchTask?.cancel()
    userSearchTask = nil
    let requestGeneration = UUID()
    userSearchGeneration = requestGeneration
    errorMessage = nil
    noticeMessage = nil
    let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard UserSearchNormalizer.normalize(query).count >= 2 else {
      userSearchResults = []
      isSearchingUsers = false
      return
    }
    // Clear the previous query immediately so a slow response can never make
    // unrelated people look like matches for the text currently on screen.
    // The loading flag also starts before the debounce, avoiding a brief
    // "nothing found" state while the user is still typing.
    userSearchResults = []
    isSearchingUsers = true
    userSearchTask = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(300))
        guard let self, !Task.isCancelled,
          self.userSearchGeneration == requestGeneration
        else { return }
        let users = try await self.api.searchUsers(query: query, limit: 20)
        guard !Task.isCancelled,
          self.userSearchGeneration == requestGeneration
        else { return }
        self.userSearchResults = users.filter {
          $0.id != self.currentUserID
        }
        self.isSearchingUsers = false
        self.errorMessage = nil
        self.userSearchTask = nil
      } catch is CancellationError {
        guard let self,
          self.userSearchGeneration == requestGeneration
        else { return }
        self.isSearchingUsers = false
        self.userSearchTask = nil
      } catch {
        guard let self,
          self.userSearchGeneration == requestGeneration
        else { return }
        self.userSearchResults = []
        self.isSearchingUsers = false
        self.errorMessage = Self.message(for: error)
        self.userSearchTask = nil
      }
    }
  }

  public func clearUserSearch() {
    userSearchTask?.cancel()
    userSearchTask = nil
    userSearchGeneration = UUID()
    userSearchResults = []
    isSearchingUsers = false
  }

  @discardableResult
  public func addContact(_ user: CommunityUser) async -> Bool {
    guard !user.id.isEmpty, user.id != currentUserID,
      !contacts.contains(where: { $0.id == user.id })
    else {
      errorMessage =
        user.id == currentUserID
        ? "Нельзя добавить себя в контакты"
        : "Контакт уже добавлен"
      return false
    }
    busyUserIDs.insert(user.id)
    defer { busyUserIDs.remove(user.id) }
    do {
      let added = try await api.addContact(userID: user.id)
      upsertContact(added)
      userSearchResults.removeAll { $0.id == user.id }
      noticeMessage = "Контакт добавлен"
      errorMessage = nil
      updatePhase()
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  @discardableResult
  public func renameContact(userID: String, localName: String) async -> Bool {
    let name = localName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else {
      errorMessage = Self.message(
        for: CommunityContractError.invalidLocalName
      )
      return false
    }
    guard let current = contacts.first(where: { $0.id == userID }) else {
      errorMessage = Self.message(
        for: CommunityContractError.invalidIdentifier
      )
      return false
    }
    busyUserIDs.insert(userID)
    defer { busyUserIDs.remove(userID) }
    do {
      let remote = try await api.renameContact(
        userID: userID,
        localName: name
      )
      let updated = remote ?? current.replacingLocalName(name)
      upsertContact(updated.replacingLocalName(name))
      contactDetails[userID] = updated.replacingLocalName(name)
      noticeMessage = "Имя контакта сохранено"
      errorMessage = nil
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  @discardableResult
  public func removeContact(userID: String) async -> Bool {
    guard contacts.contains(where: { $0.id == userID }) else {
      return true
    }
    busyUserIDs.insert(userID)
    defer { busyUserIDs.remove(userID) }
    do {
      try await api.removeContact(userID: userID)
      contacts.removeAll { $0.id == userID }
      contactDetails.removeValue(forKey: userID)
      profilePhotosByUser.removeValue(forKey: userID)
      noticeMessage = "Контакт удалён"
      errorMessage = nil
      updatePhase()
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  @discardableResult
  public func blockUser(_ userID: String) async -> Bool {
    await setBlocked(true, userID: userID)
  }

  @discardableResult
  public func unblockUser(_ userID: String) async -> Bool {
    await setBlocked(false, userID: userID)
  }

  @discardableResult
  public func reportUser(_ userID: String, reason: String) async -> Bool {
    guard userID != currentUserID, knownContact(id: userID) != nil else {
      errorMessage = Self.message(
        for: CommunityContractError.invalidIdentifier
      )
      return false
    }
    let validatedReason: String
    do {
      validatedReason = try CommunityReportReason.validated(reason)
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
    guard !busyUserIDs.contains(userID) else { return false }
    busyUserIDs.insert(userID)
    defer { busyUserIDs.remove(userID) }
    do {
      try await api.reportUser(userID, reason: validatedReason)
      noticeMessage = "Жалоба отправлена модераторам"
      errorMessage = nil
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  @discardableResult
  public func createCommunity(_ rawDraft: CommunityCreationDraft) async
    -> Community?
  {
    do {
      let draft = try rawDraft.validated(currentUserID: currentUserID)
      let created = try await api.createCommunity(draft)
      upsertCommunity(created)
      communityDetails[created.id] = created
      noticeMessage = "\(created.kind.title) создан"
      errorMessage = nil
      updatePhase()
      return created
    } catch {
      errorMessage = Self.message(for: error)
      return nil
    }
  }

  @discardableResult
  public func join(_ result: CommunitySearchResult) async
    -> CommunityJoinResult?
  {
    guard result.membership == .notMember else {
      errorMessage =
        result.membership.isMember
        ? "Вы уже состоите в этом сообществе"
        : Self.message(for: CommunityContractError.actionNotAllowed)
      return nil
    }
    return await performJoin(id: result.id) {
      try await api.joinCommunity(id: result.id)
    }
  }

  @discardableResult
  public func joinByInvite(_ value: String) async -> CommunityJoinResult? {
    guard let code = CommunityInviteCode.extract(from: value) else {
      errorMessage = Self.message(
        for: CommunityContractError.invalidInviteCode
      )
      return nil
    }
    return await performJoin(id: "invite:\(code)") {
      try await api.joinByInvite(code)
    }
  }

  public func loadContactDetail(id: String) {
    guard !id.isEmpty, !loadingDetailIDs.contains(id) else { return }
    loadingDetailIDs.insert(id)
    detailErrors.removeValue(forKey: id)
    Task { [weak self] in
      guard let self else { return }
      defer { self.loadingDetailIDs.remove(id) }
      do {
        let user = try await self.api.fetchUser(id: id)
        self.contactDetails[id] =
          self.contacts.first(where: {
            $0.id == id
          }).flatMap { contact in
            user.replacingLocalName(contact.localName)
          } ?? user
      } catch {
        self.detailErrors[id] = Self.message(for: error)
      }
    }
  }

  public func loadContactProfilePhotos(id: String) {
    guard !id.isEmpty, !loadingProfilePhotoIDs.contains(id) else { return }
    loadingProfilePhotoIDs.insert(id)
    Task { [weak self] in
      guard let self else { return }
      defer { self.loadingProfilePhotoIDs.remove(id) }
      do {
        self.profilePhotosByUser[id] = try await self.api.fetchProfilePhotos(
          userID: id
        )
      } catch {
        // Profile-photo history is optional profile content. Keep the
        // authoritative user profile usable when privacy settings hide it or
        // an older server does not expose the endpoint.
        self.profilePhotosByUser[id] = []
      }
    }
  }

  public func loadCommunityDetail(id: String) {
    guard !id.isEmpty, !loadingDetailIDs.contains(id) else { return }
    loadingDetailIDs.insert(id)
    detailErrors.removeValue(forKey: id)
    Task { [weak self] in
      guard let self else { return }
      defer { self.loadingDetailIDs.remove(id) }
      do {
        var value = try await self.api.fetchCommunity(id: id)
        let known = self.knownCommunity(id: id)
        let membership =
          value.membership == .unknown
          ? known?.membership ?? .unknown : value.membership
        let permissions =
          value.myPermissions.isEmpty
          ? known?.myPermissions ?? [:] : value.myPermissions
        value = value.replacingAuthorization(
          membership: membership,
          permissions: permissions
        )
        self.communityDetails[id] = value
        self.upsertCommunityIfMember(value)
        if value.membership.isMember {
          let members = try await self.api.fetchMembers(
            communityID: id
          )
          self.membersByCommunity[id] = members
          if let me = members.first(where: {
            $0.userID == self.currentUserID
          }) {
            let withRole = value.replacingMembership(
              .member(role: me.role)
            )
            self.communityDetails[id] = withRole
            self.upsertCommunity(withRole)
          }
        }
      } catch {
        self.detailErrors[id] = Self.message(for: error)
      }
    }
  }

  public func knownContact(id: String) -> CommunityUser? {
    contactDetails[id] ?? contacts.first { $0.id == id }
  }

  public func profilePhotos(userID: String) -> [CommunityProfilePhoto] {
    profilePhotosByUser[userID] ?? []
  }

  /// Mutual groups are exposed only when the authenticated community payload
  /// explicitly lists the contact as a participant. A membership count or a
  /// search result is not enough evidence to claim a shared group.
  public func mutualGroups(with userID: String) -> [Community] {
    communities
      .filter {
        $0.kind == .group
          && $0.membership.isMember
          && !$0.isArchived
          && $0.participantIDs.contains(userID)
      }
      .sorted(by: communityPrecedes)
  }

  public func knownCommunity(id: String) -> Community? {
    communityDetails[id] ?? communities.first { $0.id == id }
  }

  /// Only live providers that implement the confirmed chat-notification
  /// contract expose notification controls in production UI.
  public var supportsNotificationMutations: Bool {
    api is any NexusCommunityNotificationsAPI
  }

  public func members(communityID: String) -> [CommunityMember] {
    membersByCommunity[communityID] ?? []
  }

  public func accessPolicy(communityID: String) -> CommunityAccessPolicy {
    let memberRole = membersByCommunity[communityID]?.first(where: {
      $0.userID == currentUserID
    })?.role
    let role =
      memberRole
      ?? knownCommunity(id: communityID)?.membership.role
      ?? .unknown("")
    return CommunityAccessPolicy(
      currentUserID: currentUserID,
      actorRole: role,
      actorPermissions: knownCommunity(id: communityID)?.myPermissions ?? [:]
    )
  }

  @discardableResult
  public func setCommunityNotifications(
    id: String,
    enabled: Bool
  ) async -> Bool {
    guard
      let notificationAPI = api as? any NexusCommunityNotificationsAPI,
      let current = knownCommunity(id: id),
      current.membership.isMember,
      let chatID = current.authoritativeChatID,
      !busyCommunityIDs.contains(id)
    else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return false
    }

    let desiredMutedState = !enabled
    if current.isMuted == desiredMutedState { return true }

    let previousList = communities.first { $0.id == id }
    let previousDetail = communityDetails[id]
    let optimistic = current.replacingMuted(desiredMutedState)
    upsertCommunity(optimistic)
    communityDetails[id] = optimistic
    busyCommunityIDs.insert(id)
    defer { busyCommunityIDs.remove(id) }

    do {
      try await notificationAPI.setChatNotifications(
        chatID: chatID,
        enabled: enabled
      )
      noticeMessage = enabled ? "Уведомления включены" : "Уведомления выключены"
      errorMessage = nil
      return true
    } catch {
      if let previousList {
        upsertCommunity(previousList)
      } else {
        communities.removeAll { $0.id == id }
      }
      communityDetails[id] = previousDetail
      errorMessage = Self.message(for: error)
      return false
    }
  }

  @discardableResult
  public func editCommunity(
    id: String,
    draft rawDraft: CommunityEditDraft
  ) async -> Bool {
    let policy = accessPolicy(communityID: id)
    guard policy.canEditCommunity, let current = knownCommunity(id: id),
      !busyCommunityIDs.contains(id)
    else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return false
    }
    guard current.isPublic != nil, current.requiresApproval != nil else {
      errorMessage = Self.message(
        for: CommunityContractError.communityPolicyContractUnavailable
      )
      return false
    }
    let draft: CommunityEditDraft
    do {
      draft = try rawDraft.validated()
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
    let previousList = communities.first { $0.id == id }
    let previousDetail = communityDetails[id]
    let optimistic = current.replacingDetails(
      title: draft.title,
      description: draft.description,
      isPublic: draft.isPublic,
      requiresApproval: draft.requiresApproval
    )
    upsertCommunity(optimistic)
    communityDetails[id] = optimistic
    busyCommunityIDs.insert(id)
    defer { busyCommunityIDs.remove(id) }
    do {
      try await api.updateCommunity(id: id, draft: draft)
      noticeMessage = "Изменения сохранены"
      errorMessage = nil
      return true
    } catch {
      if let previousList {
        upsertCommunity(previousList)
      } else {
        communities.removeAll { $0.id == id }
      }
      communityDetails[id] = previousDetail
      errorMessage = Self.message(for: error)
      return false
    }
  }

  @discardableResult
  public func removeCommunity(
    id: String,
    mode: CommunityRemovalMode
  ) async -> Bool {
    let policy = accessPolicy(communityID: id)
    let allowed =
      mode == .deleteForEveryone
      ? policy.canDeleteForEveryone : policy.canLeaveCommunity
    guard allowed, knownCommunity(id: id)?.membership.isMember == true,
      !busyCommunityIDs.contains(id)
    else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return false
    }
    busyCommunityIDs.insert(id)
    defer { busyCommunityIDs.remove(id) }
    do {
      try await api.removeCommunity(
        id: id,
        forEveryone: mode.forEveryone
      )
      purgeCommunity(id: id)
      noticeMessage =
        mode == .deleteForEveryone
        ? "Сообщество удалено" : "Вы покинули сообщество"
      errorMessage = nil
      updatePhase()
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  public func loadInvites(communityID: String) async {
    let policy = accessPolicy(communityID: communityID)
    guard policy.canCreateInvites,
      !loadingInviteIDs.contains(communityID)
    else {
      if !policy.canCreateInvites {
        managementErrors[inviteErrorKey(communityID)] = Self.message(
          for: CommunityContractError.actionNotAllowed
        )
      }
      return
    }
    loadingInviteIDs.insert(communityID)
    managementErrors.removeValue(forKey: inviteErrorKey(communityID))
    defer { loadingInviteIDs.remove(communityID) }
    do {
      invitesByCommunity[communityID] = try await api.fetchInvites(
        communityID: communityID
      )
    } catch {
      managementErrors[inviteErrorKey(communityID)] = Self.message(for: error)
    }
  }

  @discardableResult
  public func createInvite(communityID: String) async -> CommunityInvite? {
    let policy = accessPolicy(communityID: communityID)
    guard policy.canCreateInvites,
      !creatingInviteIDs.contains(communityID)
    else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return nil
    }
    creatingInviteIDs.insert(communityID)
    defer { creatingInviteIDs.remove(communityID) }
    do {
      let invite = try await api.createInvite(
        communityID: communityID,
        expiresHours: 24 * 7,
        maximumUses: 0
      )
      var values = invitesByCommunity[communityID] ?? []
      values.removeAll { $0.code == invite.code }
      values.insert(invite, at: 0)
      invitesByCommunity[communityID] = values
      noticeMessage = "Ссылка приглашения создана на 7 дней"
      errorMessage = nil
      return invite
    } catch {
      errorMessage = Self.message(for: error)
      return nil
    }
  }

  @discardableResult
  public func revokeInvite(
    communityID: String,
    code: String
  ) async -> Bool {
    let policy = accessPolicy(communityID: communityID)
    let key = inviteBusyKey(communityID: communityID, code: code)
    guard policy.canCreateInvites, !busyInviteKeys.contains(key),
      let index = invitesByCommunity[communityID]?.firstIndex(where: {
        $0.code == code && $0.isActive
      })
    else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return false
    }
    guard let previous = invitesByCommunity[communityID]?[index] else {
      errorMessage = Self.message(
        for: CommunityContractError.malformedResponse
      )
      return false
    }
    invitesByCommunity[communityID]?[index] = previous.replacingRevoked(true)
    busyInviteKeys.insert(key)
    defer { busyInviteKeys.remove(key) }
    do {
      try await api.revokeInvite(communityID: communityID, code: code)
      noticeMessage = "Ссылка отозвана"
      errorMessage = nil
      return true
    } catch {
      if let restoreIndex = invitesByCommunity[communityID]?.firstIndex(
        where: { $0.code == code }
      )
      {
        invitesByCommunity[communityID]?[restoreIndex] = previous
      }
      errorMessage = Self.message(for: error)
      return false
    }
  }

  public func loadJoinRequests(communityID: String) async {
    let policy = accessPolicy(communityID: communityID)
    guard policy.canReviewJoinRequests,
      !loadingJoinRequestIDs.contains(communityID)
    else {
      if !policy.canReviewJoinRequests {
        managementErrors[joinRequestErrorKey(communityID)] = Self.message(
          for: CommunityContractError.actionNotAllowed
        )
      }
      return
    }
    loadingJoinRequestIDs.insert(communityID)
    managementErrors.removeValue(forKey: joinRequestErrorKey(communityID))
    defer { loadingJoinRequestIDs.remove(communityID) }
    do {
      joinRequestsByCommunity[communityID] =
        try await api.fetchJoinRequests(communityID: communityID)
    } catch {
      managementErrors[joinRequestErrorKey(communityID)] =
        Self.message(for: error)
    }
  }

  @discardableResult
  public func decideJoinRequest(
    communityID: String,
    request: CommunityJoinRequest,
    approve: Bool
  ) async -> Bool {
    let policy = accessPolicy(communityID: communityID)
    let key = joinRequestBusyKey(
      communityID: communityID,
      userID: request.userID
    )
    guard policy.canReviewJoinRequests,
      !busyJoinRequestKeys.contains(key),
      let index = joinRequestsByCommunity[communityID]?.firstIndex(
        where: { $0.userID == request.userID }
      )
    else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return false
    }
    joinRequestsByCommunity[communityID]?.remove(at: index)
    busyJoinRequestKeys.insert(key)
    defer { busyJoinRequestKeys.remove(key) }
    do {
      try await api.decideJoinRequest(
        communityID: communityID,
        userID: request.userID,
        approve: approve
      )
      if approve { try? await reloadMembers(communityID: communityID) }
      noticeMessage = approve ? "Заявка одобрена" : "Заявка отклонена"
      errorMessage = nil
      return true
    } catch {
      var values = joinRequestsByCommunity[communityID] ?? []
      if !values.contains(where: { $0.userID == request.userID }) {
        values.insert(request, at: min(index, values.count))
      }
      joinRequestsByCommunity[communityID] = values
      errorMessage = Self.message(for: error)
      return false
    }
  }

  public func isInviteBusy(communityID: String, code: String) -> Bool {
    busyInviteKeys.contains(
      inviteBusyKey(communityID: communityID, code: code)
    )
  }

  public func isJoinRequestBusy(
    communityID: String,
    userID: String
  ) -> Bool {
    busyJoinRequestKeys.contains(
      joinRequestBusyKey(communityID: communityID, userID: userID)
    )
  }

  public func inviteManagementError(communityID: String) -> String? {
    managementErrors[inviteErrorKey(communityID)]
  }

  public func joinRequestManagementError(communityID: String) -> String? {
    managementErrors[joinRequestErrorKey(communityID)]
  }

  public func allows(
    _ mutation: CommunityMemberMutation,
    target: CommunityMember,
    communityID: String
  ) -> Bool {
    accessPolicy(communityID: communityID).allows(
      mutation,
      target: target
    )
  }

  @discardableResult
  public func addMember(
    _ user: CommunityUser,
    communityID: String
  ) async -> Bool {
    let policy = accessPolicy(communityID: communityID)
    guard policy.canAddMembers,
      user.id != currentUserID,
      !(membersByCommunity[communityID] ?? []).contains(where: {
        $0.userID == user.id
      })
    else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return false
    }
    busyUserIDs.insert(user.id)
    defer { busyUserIDs.remove(user.id) }
    do {
      try await api.addMember(
        communityID: communityID,
        userID: user.id
      )
      try await reloadMembers(communityID: communityID)
      noticeMessage = "Участник добавлен"
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  @discardableResult
  public func mutateMember(
    _ target: CommunityMember,
    communityID: String,
    mutation: CommunityMemberMutation
  ) async -> Bool {
    if case .promoteToAdmin = mutation {
      errorMessage = Self.message(
        for: CommunityContractError.adminPermissionContractUnavailable
      )
      return false
    }
    guard allows(mutation, target: target, communityID: communityID) else {
      errorMessage = Self.message(
        for: CommunityContractError.actionNotAllowed
      )
      return false
    }
    busyUserIDs.insert(target.userID)
    defer { busyUserIDs.remove(target.userID) }
    do {
      switch mutation {
      case .promoteToAdmin(let customTitle, let permissions):
        try await api.updateMember(
          communityID: communityID,
          userID: target.userID,
          role: .admin,
          customTitle: customTitle,
          permissions: permissions
        )
      case .demoteToMember:
        try await api.updateMember(
          communityID: communityID,
          userID: target.userID,
          role: .member,
          customTitle: nil,
          permissions: nil
        )
      case .remove:
        try await api.removeMember(
          communityID: communityID,
          userID: target.userID
        )
      }
      try await reloadMembers(communityID: communityID)
      noticeMessage = "Состав сообщества обновлён"
      errorMessage = nil
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  public func dismissMessages() {
    errorMessage = nil
    noticeMessage = nil
  }

  private func performRefresh(generation requestGeneration: UUID) async {
    isRefreshing = true
    if contacts.isEmpty && communities.isEmpty { phase = .loading }
    errorMessage = nil
    var firstError: Error?
    var anySuccess = false
    do {
      contacts = try await api.fetchContacts()
      anySuccess = true
    } catch is CancellationError {
      finishRefresh(generation: requestGeneration)
      return
    } catch {
      firstError = error
    }
    guard generation == requestGeneration, !Task.isCancelled else {
      finishRefresh(generation: requestGeneration)
      return
    }
    do {
      communities = try await api.fetchCommunities()
      anySuccess = true
    } catch is CancellationError {
      finishRefresh(generation: requestGeneration)
      return
    } catch {
      firstError = firstError ?? error
    }
    guard generation == requestGeneration, !Task.isCancelled else {
      finishRefresh(generation: requestGeneration)
      return
    }
    if !anySuccess, let firstError {
      phase = .failed(Self.message(for: firstError))
      errorMessage = nil
    } else {
      errorMessage = firstError.map(Self.message(for:))
      updatePhase()
    }
    if firstError == nil {
      authoritativeRefreshGeneration = requestGeneration
    }
    finishRefresh(generation: requestGeneration)
  }

  private func finishRefresh(generation requestGeneration: UUID) {
    guard generation == requestGeneration else { return }
    isRefreshing = false
    loadTask = nil
  }

  private func scheduleCommunitySearch(
    kind: CommunityKind,
    query: String
  ) {
    searchTask?.cancel()
    let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty else {
      discoveryResults = []
      isSearching = false
      updatePhase()
      return
    }
    searchTask = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(350))
        guard let self, !Task.isCancelled,
          self.selectedCommunityKind == kind,
          self.searchQuery.trimmingCharacters(
            in: .whitespacesAndNewlines
          ) == clean
        else { return }
        self.isSearching = true
        let values = try await self.api.searchCommunities(
          kind: kind,
          query: clean,
          limit: 20
        )
        guard !Task.isCancelled,
          self.selectedCommunityKind == kind
        else { return }
        self.discoveryResults = values
        self.isSearching = false
        self.updatePhase()
      } catch is CancellationError {
        self?.isSearching = false
      } catch {
        self?.discoveryResults = []
        self?.isSearching = false
        self?.errorMessage = Self.message(for: error)
        self?.updatePhase()
      }
    }
  }

  private func performJoin(
    id: String,
    operation: () async throws -> CommunityJoinResult
  ) async -> CommunityJoinResult? {
    guard !busyCommunityIDs.contains(id) else { return nil }
    busyCommunityIDs.insert(id)
    defer { busyCommunityIDs.remove(id) }
    do {
      let result = try await operation()
      switch result {
      case .joined(let community):
        upsertCommunity(community)
        communityDetails[community.id] = community
        pendingCommunityIDs.remove(community.id)
        discoveryResults.removeAll { $0.id == community.id }
        noticeMessage = "Вы присоединились к сообществу"
      case .pending(let message):
        if !id.hasPrefix("invite:") { pendingCommunityIDs.insert(id) }
        noticeMessage = message ?? "Заявка на вступление отправлена"
      }
      errorMessage = nil
      updatePhase()
      return result
    } catch {
      errorMessage = Self.message(for: error)
      return nil
    }
  }

  private func reloadMembers(communityID: String) async throws {
    let members = try await api.fetchMembers(communityID: communityID)
    membersByCommunity[communityID] = members
  }

  private func setBlocked(_ value: Bool, userID: String) async -> Bool {
    guard userID != currentUserID, let current = knownContact(id: userID) else {
      errorMessage = Self.message(
        for: CommunityContractError.invalidIdentifier
      )
      return false
    }
    if current.isBlocked == value { return true }
    guard !busyUserIDs.contains(userID) else { return false }
    busyUserIDs.insert(userID)
    defer { busyUserIDs.remove(userID) }
    do {
      if value {
        try await api.blockUser(userID)
      } else {
        try await api.unblockUser(userID)
      }
      replaceUserBlockState(userID: userID, isBlocked: value)
      noticeMessage = value
        ? "Пользователь заблокирован" : "Пользователь разблокирован"
      errorMessage = nil
      return true
    } catch {
      errorMessage = Self.message(for: error)
      return false
    }
  }

  private func replaceUserBlockState(userID: String, isBlocked: Bool) {
    if let index = contacts.firstIndex(where: { $0.id == userID }) {
      contacts[index] = contacts[index].replacingBlockState(isBlocked)
    }
    if let detail = contactDetails[userID] {
      contactDetails[userID] = detail.replacingBlockState(isBlocked)
    }
    if let index = userSearchResults.firstIndex(where: { $0.id == userID }) {
      userSearchResults[index] =
        userSearchResults[index].replacingBlockState(isBlocked)
    }
  }

  private func upsertContact(_ user: CommunityUser) {
    if let index = contacts.firstIndex(where: { $0.id == user.id }) {
      contacts[index] = user
    } else {
      contacts.append(user)
    }
  }

  private func upsertCommunityIfMember(_ value: Community) {
    guard value.membership.isMember else { return }
    upsertCommunity(value)
  }

  private func upsertCommunity(_ value: Community) {
    if let index = communities.firstIndex(where: { $0.id == value.id }) {
      communities[index] = value
    } else {
      communities.append(value)
    }
  }

  private func purgeCommunity(id: String) {
    communities.removeAll { $0.id == id }
    discoveryResults.removeAll { $0.id == id }
    pendingCommunityIDs.remove(id)
    communityDetails.removeValue(forKey: id)
    membersByCommunity.removeValue(forKey: id)
    invitesByCommunity.removeValue(forKey: id)
    joinRequestsByCommunity.removeValue(forKey: id)
    detailErrors.removeValue(forKey: id)
    managementErrors.removeValue(forKey: inviteErrorKey(id))
    managementErrors.removeValue(forKey: joinRequestErrorKey(id))
  }

  private func inviteBusyKey(
    communityID: String,
    code: String
  ) -> String {
    "\(communityID)\u{001F}\(code)"
  }

  private func joinRequestBusyKey(
    communityID: String,
    userID: String
  ) -> String {
    "\(communityID)\u{001F}\(userID)"
  }

  private func inviteErrorKey(_ communityID: String) -> String {
    "invites:\(communityID)"
  }

  private func joinRequestErrorKey(_ communityID: String) -> String {
    "join-requests:\(communityID)"
  }

  private func updatePhase() {
    switch selectedSection {
    case .contacts:
      phase = visibleContacts.isEmpty ? .empty : .content
    case .groups:
      phase = communityPhase(kind: .group)
    case .channels:
      phase = communityPhase(kind: .channel)
    }
  }

  private func communityPhase(kind: CommunityKind) -> CommunitiesPhase {
    if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return discoveryResults.isEmpty ? .empty : .content
    }
    return joinedCommunities(kind: kind).isEmpty ? .empty : .content
  }

  private func communityPrecedes(_ lhs: Community, _ rhs: Community) -> Bool {
    if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
    let leftDate = lhs.lastMessageAt ?? .distantPast
    let rightDate = rhs.lastMessageAt ?? .distantPast
    if leftDate != rightDate { return leftDate > rightDate }
    let order = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
    if order != .orderedSame { return order == .orderedAscending }
    return lhs.id < rhs.id
  }

  private func normalized(_ value: String) -> String {
    value.replacingOccurrences(of: "ё", with: "е")
      .folding(
        options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
        locale: Locale(identifier: "ru_RU")
      )
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func message(for error: Error) -> String {
    NexusUserFacingError.message(for: error)
      ?? "Не удалось выполнить действие. Попробуйте ещё раз."
  }
}
