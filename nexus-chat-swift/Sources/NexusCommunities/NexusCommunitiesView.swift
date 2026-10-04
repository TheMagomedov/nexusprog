import NexusDesignSystem
import NexusCore
import SwiftUI

public struct NexusCommunitiesView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Bindable private var store: NexusCommunitiesStore
  @State private var presentedSheet: CommunitiesSheet?
  @Binding private var routedContactID: String?
  private let sections: [CommunitiesSection]
  private let title: String
  private let callAction: (@MainActor (String, String, Bool) async throws -> Void)?
  private let messageAction: (@MainActor (String) async throws -> Void)?
  private let openCommunityChatAction: (@MainActor (String) async throws -> Void)?

  public init(
    store: NexusCommunitiesStore,
    sections: [CommunitiesSection] = CommunitiesSection.allCases,
    title: String = "Люди и сообщества",
    routedContactID: Binding<String?> = .constant(nil),
    callAction:
      (@MainActor (String, String, Bool) async throws -> Void)? = nil,
    messageAction: (@MainActor (String) async throws -> Void)? = nil,
    openCommunityChatAction:
      (@MainActor (String) async throws -> Void)? = nil
  ) {
    self.store = store
    self._routedContactID = routedContactID
    let available =
      sections.isEmpty
      ? CommunitiesSection.allCases : sections
    self.sections = available
    self.title = title
    self.callAction = callAction
    self.messageAction = messageAction
    self.openCommunityChatAction = openCommunityChatAction
  }

  public var body: some View {
    searchableDirectory
    .navigationTitle(title)
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .toolbar { toolbar }
    .navigationDestination(for: CommunitiesRoute.self) { route in
      switch route {
      case .contact(let id):
        ContactDetailView(
          store: store,
          userID: id,
          callAction: callAction,
          messageAction: messageAction
        )
      case .community(let id):
        CommunityDetailView(
          store: store,
          communityID: id,
          openChatAction: openCommunityChatAction
        )
      }
    }
    .navigationDestination(item: $routedContactID) { userID in
      ContactDetailView(
        store: store,
        userID: userID,
        callAction: callAction,
        messageAction: messageAction
      )
    }
    .sheet(item: $presentedSheet) { sheet in
      switch sheet {
      case .addContact:
        AddContactView(store: store)
      case .create(let kind):
        CreateCommunityView(store: store, kind: kind)
      case .joinByInvite:
        JoinCommunityByInviteView(store: store)
      }
    }
    .task { store.start() }
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: store.selectedSection
    )
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: store.errorMessage ?? store.noticeMessage
    )
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: store.busyCommunityIDs
    )
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: store.pendingCommunityIDs
    )
  }

  private var directoryList: some View {
    List {
      sectionPicker
      if usesStandaloneContactLayout, store.searchQuery.isEmpty {
        inviteFriendsRow
      }
      feedback
      content
    }
    .listStyle(.plain)
    .nexusSoftScrollEdges()
    .scrollDismissesKeyboard(.interactively)
  }

  @ViewBuilder
  private var searchableDirectory: some View {
    if usesStandaloneContactLayout {
      directoryList
    } else {
    #if os(iOS)
      directoryList.searchable(
        text: Binding(
          get: { store.searchQuery },
          set: { store.setSearchQuery($0) }
        ),
        placement: .navigationBarDrawer(displayMode: .always),
        prompt: Text(searchPrompt)
      )
    #else
      directoryList.searchable(
        text: Binding(
          get: { store.searchQuery },
          set: { store.setSearchQuery($0) }
        ),
        prompt: Text(searchPrompt)
      )
    #endif
    }
  }

  private var usesStandaloneContactLayout: Bool {
    sections == [.contacts]
  }

  private var inviteFriendsRow: some View {
    ShareLink(
      item: URL(string: "https://app.nexus-corp.ru")!,
      subject: Text("Nexus"),
      message: Text("Присоединяйтесь ко мне в Nexus")
    ) {
      HStack(spacing: 8) {
        Image(systemName: "person.badge.plus")
          .font(.system(size: 24, weight: .regular))
          .foregroundStyle(NexusColor.electricBlue)
          .frame(width: 42, height: 52)
        Text("Пригласить друзей")
          .font(.system(size: 17, weight: .regular))
          .foregroundStyle(NexusColor.textPrimary)
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .listRowInsets(
      EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
    )
    .listRowSeparator(.visible)
    .alignmentGuide(.listRowSeparatorLeading) { _ in 68 }
    .accessibilityHint("Открывает системное меню приглашения")
  }

  @ViewBuilder
  private var sectionPicker: some View {
    if sections.count > 1 {
      Picker(
        "Раздел",
        selection: Binding(
          get: { store.selectedSection },
          set: { section in
            withAnimation(reduceMotion ? nil : NexusMotion.quick) {
              store.select(section)
            }
          }
        )
      ) {
        ForEach(sections) { section in
          Text(section.title).tag(section)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
      .accessibilityLabel("Раздел")
    }
  }

  private var searchField: some View {
    NexusInputField(
      searchPrompt,
      systemImage: "magnifyingglass",
      text: Binding(
        get: { store.searchQuery },
        set: { store.setSearchQuery($0) }
      )
    ) {
      if store.isSearching {
        ProgressView().tint(NexusColor.loadingIndicator)
          .controlSize(.small)
          .tint(NexusColor.loadingIndicator)
          .accessibilityLabel("Идёт поиск")
      } else if !store.searchQuery.isEmpty {
        Button {
          store.setSearchQuery("")
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(NexusColor.textSecondary)
            .frame(
              width: NexusControlMetric.minimumTouch,
              height: NexusControlMetric.minimumTouch
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Очистить поиск")
      }
    }
    .submitLabel(.search)
  }

  private var searchPrompt: String {
    switch store.selectedSection {
    case .contacts: "Имя, @username или ID"
    case .groups: "Найти открытую группу"
    case .channels: "Найти открытый канал"
    }
  }

  @ViewBuilder
  private var feedback: some View {
    if let message = store.errorMessage {
      CommunitiesFeedbackBanner(
        message: message,
        tone: .error,
        dismiss: store.dismissMessages
      )
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    } else if let message = store.noticeMessage {
      CommunitiesFeedbackBanner(
        message: message,
        tone: .success,
        dismiss: store.dismissMessages
      )
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    }
  }

  @ViewBuilder
  private var content: some View {
    switch store.phase {
    case .idle, .loading:
      CommunitiesStatusView(
        systemImage: store.selectedSection.systemImage,
        title: "Синхронизируем данные",
        detail: "Загружаем контакты и сообщества с сервера",
        showsProgress: true
      )
    case .failed(let message):
      CommunitiesErrorView(message: message, retry: store.refresh)
    case .content, .empty:
      switch store.selectedSection {
      case .contacts:
        contactsContent
      case .groups:
        communitiesContent(kind: .group)
      case .channels:
        communitiesContent(kind: .channel)
      }
    }
  }

  @ViewBuilder
  private var contactsContent: some View {
    if store.visibleContacts.isEmpty {
      CommunitiesStatusView(
        systemImage: store.searchQuery.isEmpty
          ? "person.2.slash" : "magnifyingglass",
        title: store.searchQuery.isEmpty
          ? "Контактов пока нет" : "Контакты не найдены",
        detail: store.searchQuery.isEmpty
          ? "Добавьте человека по имени, username или ID"
          : "Проверьте запрос или очистите строку поиска"
      )
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    } else {
      ForEach(store.visibleContacts) { user in
        Button {
          routedContactID = user.id
        } label: {
          ContactRow(user: user)
        }
        .buttonStyle(.plain)
        .listRowInsets(
          EdgeInsets(
            top: 0,
            leading: 16,
            bottom: 0,
            trailing: 16
          )
        )
        .listRowSeparatorTint(Color.primary.opacity(0.12))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 68 }
        .accessibilityHint("Открывает данные контакта")
      }
    }
  }

  @ViewBuilder
  private func communitiesContent(kind: CommunityKind) -> some View {
    let hasQuery = !store.searchQuery.trimmingCharacters(
      in: .whitespacesAndNewlines
    ).isEmpty

    if hasQuery, store.isSearching, store.discoveryResults.isEmpty {
      CommunitiesStatusView(
        systemImage: "magnifyingglass",
        title: "Ищем \(kind.pluralTitle.lowercased())",
        detail: "Запрашиваем актуальные результаты у сервера",
        showsProgress: true
      )
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    } else if hasQuery, store.discoveryResults.isEmpty {
      CommunitiesStatusView(
        systemImage: "magnifyingglass",
        title: "Ничего не найдено",
        detail: "Измените запрос или вступите по приглашению"
      )
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    } else if hasQuery {
      ForEach(store.discoveryResults) { result in
        CommunityDiscoveryRow(result: result, store: store)
          .listRowInsets(
            EdgeInsets(
              top: 3,
              leading: 16,
              bottom: 3,
              trailing: 12
            ))
      }
    } else {
      let values = store.joinedCommunities(kind: kind)
      if values.isEmpty {
        CommunitiesStatusView(
          systemImage: kind == .channel ? "megaphone" : "person.3",
          title: "Нет \(kind.pluralTitle.lowercased())",
          detail: "Создайте \(kind.title.lowercased()) или найдите открытую через поиск"
        )
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
      } else {
        ForEach(values) { community in
          NavigationLink(
            value: CommunitiesRoute.community(community.id)
          ) {
            CommunityRow(community: community)
          }
          .buttonStyle(.plain)
          .listRowInsets(
            EdgeInsets(
              top: 3,
              leading: 16,
              bottom: 3,
              trailing: 12
            )
          )
          .accessibilityHint("Открывает информацию о сообществе")
        }
      }
    }
  }

  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    if usesStandaloneContactLayout {
      ToolbarItem(placement: .cancellationAction) {
        Menu {
          Picker(
            "Сортировка",
            selection: Binding(
              get: { store.contactSortOrder },
              set: { store.selectContactSortOrder($0) }
            )
          ) {
            ForEach(ContactSortOrder.allCases) { order in
              Text(order.title).tag(order)
            }
          }
        } label: {
          Text("Сорт.")
            .font(.system(size: 17, weight: .regular))
        }
        .accessibilityLabel("Сортировать контакты")
        .accessibilityValue(store.contactSortOrder.title)
      }
    }
    ToolbarItemGroup(placement: .primaryAction) {
      if store.selectedSection == .contacts {
        Button {
          presentedSheet = .addContact
        } label: {
          Image(systemName: "plus")
        }
        .accessibilityLabel("Добавить контакт")
      } else if let kind = store.selectedCommunityKind {
        Menu {
          Button {
            presentedSheet = .create(kind)
          } label: {
            Label(
              "Создать \(kind.title.lowercased())",
              systemImage: "plus.circle"
            )
          }
          Button {
            presentedSheet = .joinByInvite
          } label: {
            Label(
              "Вступить по приглашению",
              systemImage: "link.badge.plus"
            )
          }
        } label: {
          Image(systemName: "plus")
        }
        .accessibilityLabel("Действия сообщества")
      }
    }
  }
}

private enum CommunitiesRoute: Hashable {
  case contact(String)
  case community(String)
}

private enum CommunitiesSheet: Identifiable {
  case addContact
  case create(CommunityKind)
  case joinByInvite

  var id: String {
    switch self {
    case .addContact: "add-contact"
    case .create(let kind): "create-\(kind.rawValue)"
    case .joinByInvite: "join-invite"
    }
  }
}

private struct ContactRow: View {
  let user: CommunityUser

  var body: some View {
    HStack(spacing: 10) {
      CommunitiesAvatar(
        url: user.avatarURL,
        title: user.resolvedName,
        systemImage: "person.fill",
        isOnline: user.isOnline,
        size: 42
      )
      VStack(alignment: .leading, spacing: 2) {
        Text(user.resolvedName)
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(.primary)
          .lineLimit(1)
        Text(contactSubtitle)
          .font(.system(size: 13, weight: .regular))
          .foregroundStyle(
            user.isOnline ? NexusColor.electricBlue : .secondary
          )
          .lineLimit(1)
        if user.isBlocked || user.blockedMe {
          Label(
            user.isBlocked ? "Заблокирован" : "Ограничил связь",
            systemImage: "hand.raised.fill"
          )
          .font(.caption.weight(.semibold))
          .foregroundStyle(NexusColor.warning)
        }
      }
      Spacer(minLength: 0)
    }
    .frame(minHeight: 52)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityLabel(contactAccessibilityLabel)
  }

  private var contactSubtitle: String {
    if user.isOnline { return "в сети" }
    if let lastSeen = user.lastSeen, !lastSeen.isEmpty { return lastSeen }
    if let username = user.usernameLabel { return username }
    return "не в сети"
  }

  private var contactAccessibilityLabel: String {
    var values = [user.resolvedName]
    if let username = user.usernameLabel { values.append(username) }
    values.append(user.isOnline ? "в сети" : "не в сети")
    if user.isBlocked { values.append("заблокирован") }
    if user.blockedMe { values.append("ограничил связь") }
    return values.joined(separator: ", ")
  }
}

private struct CommunityRow: View {
  let community: Community

  var body: some View {
    HStack(spacing: NexusSpacing.sm) {
      CommunitiesAvatar(
        url: community.avatarURL,
        title: community.title,
        systemImage: community.kind.systemImage,
        size: 50
      )
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: NexusSpacing.xs) {
          Text(community.title)
            .font(.body.weight(.semibold))
            .foregroundStyle(NexusColor.textPrimary)
            .lineLimit(1)
          if community.isPinned {
            Image(systemName: "pin.fill")
              .font(.caption2)
              .foregroundStyle(NexusColor.textSecondary)
              .accessibilityLabel("Закреплено")
          }
        }
        if let message = community.lastMessage,
          !message.trimmingCharacters(
            in: .whitespacesAndNewlines
          ).isEmpty
        {
          Text(message)
            .font(.subheadline)
            .foregroundStyle(NexusColor.textSecondary)
            .lineLimit(1)
        } else {
          CommunityMetadata(
            kind: community.kind,
            memberCount: community.memberCount,
            isPublic: community.isPublic
          )
        }
      }
      Spacer(minLength: 4)
      VStack(alignment: .trailing, spacing: NexusSpacing.xs) {
        if let date = community.lastMessageAt {
          NexusRelativeTimestamp(date: date)
            .font(.caption2)
            .foregroundStyle(NexusColor.textSecondary)
            .lineLimit(1)
        }
        if community.unreadCount > 0 {
          Text("\(community.unreadCount)")
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(NexusColor.unreadBadgeText)
            .padding(.horizontal, 7)
            .frame(minHeight: 22)
            .background(NexusColor.unreadBadge, in: Capsule())
            .accessibilityLabel(
              "Непрочитанных: \(community.unreadCount)"
            )
        } else {
          Image(systemName: "chevron.right")
            .font(.caption.weight(.bold))
            .foregroundStyle(NexusColor.textSecondary)
            .accessibilityHidden(true)
        }
      }
    }
    .padding(.horizontal, NexusSpacing.md)
    .padding(.vertical, 10)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

private struct CommunityDiscoveryRow: View {
  let result: CommunitySearchResult
  @Bindable var store: NexusCommunitiesStore

  var body: some View {
    HStack(spacing: NexusSpacing.sm) {
      NavigationLink(value: CommunitiesRoute.community(result.id)) {
        HStack(spacing: NexusSpacing.sm) {
          CommunitiesAvatar(
            url: result.avatarURL,
            title: result.title,
            systemImage: result.kind.systemImage,
            size: 50
          )
          VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
            Text(result.title)
              .font(.body.weight(.semibold))
              .foregroundStyle(NexusColor.textPrimary)
              .lineLimit(2)
            Text(memberCountLabel)
              .font(.caption)
              .foregroundStyle(NexusColor.textSecondary)
            if result.requiresApproval == true {
              Label(
                "Вступление по заявке",
                systemImage: "person.badge.clock"
              )
              .font(.caption2.weight(.semibold))
              .foregroundStyle(NexusColor.warning)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Открывает информацию")

      membershipAction
    }
    .padding(.horizontal, NexusSpacing.md)
    .padding(.vertical, 10)
  }

  @ViewBuilder
  private var membershipAction: some View {
    if store.busyCommunityIDs.contains(result.id) {
      ProgressView().tint(NexusColor.loadingIndicator)
        .controlSize(.small)
        .frame(
          width: NexusControlMetric.minimumTouch,
          height: NexusControlMetric.minimumTouch
        )
        .accessibilityLabel("Отправляем запрос")
    } else if store.pendingCommunityIDs.contains(result.id)
      || result.membership == .pending
    {
      Image(systemName: "clock.badge.checkmark")
        .foregroundStyle(NexusColor.warning)
        .frame(
          width: NexusControlMetric.minimumTouch,
          height: NexusControlMetric.minimumTouch
        )
        .accessibilityLabel("Заявка отправлена")
    } else {
      switch result.membership {
      case .notMember:
        CompactCommunitiesButton(
          title: result.requiresApproval == true ? "Заявка" : "Вступить",
          systemImage: result.requiresApproval == true
            ? "person.badge.clock" : "plus",
          prominence: .prominent
        ) {
          Task { await store.join(result) }
        }
      case .member:
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(NexusColor.success)
          .frame(
            width: NexusControlMetric.minimumTouch,
            height: NexusControlMetric.minimumTouch
          )
          .accessibilityLabel("Вы участник")
      case .pending:
        EmptyView()
      case .unknown:
        Image(systemName: "questionmark.circle")
          .foregroundStyle(NexusColor.textSecondary)
          .frame(
            width: NexusControlMetric.minimumTouch,
            height: NexusControlMetric.minimumTouch
          )
          .accessibilityLabel("Статус участия неизвестен")
      }
    }
  }

  private var memberCountLabel: String {
    "\(result.memberCount) \(result.kind == .channel ? "подписчиков" : "участников")"
  }
}

private struct ContactProfileScrollOffsetPreferenceKey: PreferenceKey {
  static let defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = nextValue()
  }
}

private struct ContactDetailView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.colorScheme) private var colorScheme
  @Bindable var store: NexusCommunitiesStore
  let userID: String
  let callAction: (@MainActor (String, String, Bool) async throws -> Void)?
  let messageAction: (@MainActor (String) async throws -> Void)?

  @State private var localName = ""
  @State private var hasEditedLocalName = false
  @State private var confirmsRemoval = false
  @State private var confirmsBlockChange = false
  @State private var showsReport = false
  @State private var showsRenameEditor = false
  @State private var isStartingCall = false
  @State private var isOpeningChat = false
  @State private var actionError: String?
  @State private var selectedProfileSection = ContactProfileSection.photos
  @State private var selectedPhoto: CommunityProfilePhoto?
  @State private var profileScrollOffset: CGFloat = 0

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        contactProfileBackground.ignoresSafeArea()
        ScrollView {
          LazyVStack(spacing: 0) {
            detailContent(safeAreaTop: geometry.safeAreaInsets.top)
          }
          .frame(maxWidth: 680)
          .frame(maxWidth: .infinity)
          .background {
            GeometryReader { proxy in
              Color.clear.preference(
                key: ContactProfileScrollOffsetPreferenceKey.self,
                value: proxy.frame(
                  in: .named("nexus-contact-profile-scroll")
                ).minY
              )
            }
          }
        }
        .coordinateSpace(name: "nexus-contact-profile-scroll")
        .ignoresSafeArea(edges: .top)
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .nexusSoftScrollEdges()
        .onPreferenceChange(
          ContactProfileScrollOffsetPreferenceKey.self
        ) { minY in
          profileScrollOffset = max(0, -minY)
        }
        .nexusTrackScrollOffset { contentOffset in
          profileScrollOffset = max(0, contentOffset)
        }
      }
    }
    .navigationTitle("Контакт")
    #if os(iOS)
      .navigationBarBackButtonHidden(true)
      .modifier(CommunitiesHiddenNavigationBar())
    #else
      .modifier(CommunitiesInlineNavigationTitle())
    #endif
    .task {
      seedLocalName(from: user)
      store.loadContactDetail(id: userID)
      store.loadContactProfilePhotos(id: userID)
    }
    .onChange(of: store.contactDetails[userID]) { _, value in
      seedLocalName(from: value)
    }
    .onChange(of: profileSections) { _, sections in
      guard !sections.contains(selectedProfileSection) else { return }
      withAnimation(reduceMotion ? nil : NexusMotion.quick) {
        selectedProfileSection = sections.first ?? .photos
      }
    }
    .confirmationDialog(
      "Удалить контакт?",
      isPresented: $confirmsRemoval,
      titleVisibility: .visible
    ) {
      Button("Удалить контакт", role: .destructive) {
        Task { @MainActor in
          let removed = await store.removeContact(userID: userID)
          guard removed else { return }
          dismiss()
        }
      }
      Button("Отмена", role: .cancel) {}
    } message: {
      Text("Человек исчезнет из вашего списка контактов.")
    }
    .confirmationDialog(
      user?.isBlocked == true
        ? "Разблокировать пользователя?"
        : "Заблокировать пользователя?",
      isPresented: $confirmsBlockChange,
      titleVisibility: .visible
    ) {
      if user?.isBlocked == true {
        Button("Разблокировать") {
          Task { await store.unblockUser(userID) }
        }
      } else {
        Button("Заблокировать", role: .destructive) {
          Task { await store.blockUser(userID) }
        }
      }
      Button("Отмена", role: .cancel) {}
    } message: {
      Text(
        user?.isBlocked == true
          ? "После разблокировки снова станут доступны чат и звонки."
          : "Пользователь больше не сможет связаться с вами."
      )
    }
    .sheet(isPresented: $showsReport) {
      ContactReportView(
        store: store,
        userID: userID,
        displayName: user?.resolvedName ?? "Пользователь"
      )
    }
    .sheet(isPresented: $showsRenameEditor) {
      renameEditor
    }
    .modifier(
      ContactProfilePhotoPresentation(
        photo: $selectedPhoto,
        displayName: user?.resolvedName ?? "Пользователь"
      )
    )
    .alert(
      "Не удалось выполнить действие",
      isPresented: Binding(
        get: { actionError != nil },
        set: { if !$0 { actionError = nil } }
      )
    ) {
      Button("Понятно", role: .cancel) { actionError = nil }
    } message: {
      Text(resolvedActionErrorMessage)
    }
  }

  private var resolvedActionErrorMessage: String {
    actionError ?? "Повторите попытку позже."
  }

  @ViewBuilder
  private func detailContent(safeAreaTop: CGFloat) -> some View {
    if let user {
      profileHeader(
        user,
        safeAreaTop: safeAreaTop,
        scrollOffset: profileScrollOffset
      )
      VStack(spacing: 24) {
        detailFeedback
        if user.isBlocked || user.blockedMe {
          Label(
            user.isBlocked
              ? "Вы заблокировали этот контакт"
              : "Контакт ограничил взаимодействие",
            systemImage: "hand.raised.fill"
          )
          .font(.footnote.weight(.semibold))
          .foregroundStyle(NexusColor.warning)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
        }

        if !mutualGroups.isEmpty {
          linkedCommunitiesPanel
        }

        profileInformation(user)
        if !profileSections.isEmpty {
          profileSectionPicker
          profileSectionContent
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .id(selectedProfileSection)
        }
      }
      .padding(.horizontal, NexusContactProfileMetric.horizontalInset)
      .padding(.bottom, 34)
    } else if store.loadingDetailIDs.contains(userID) {
      CommunitiesStatusView(
        systemImage: "person.crop.circle",
        title: "Загружаем контакт",
        detail: "Получаем актуальные данные профиля",
        showsProgress: true
      )
      .padding(NexusContactProfileMetric.horizontalInset)
      .padding(.top, safeAreaTop + NexusSpacing.lg)
    } else if let message = store.detailErrors[userID] {
      CommunitiesErrorView(
        message: message,
        retry: { store.loadContactDetail(id: userID) }
      )
      .padding(NexusContactProfileMetric.horizontalInset)
      .padding(.top, safeAreaTop + NexusSpacing.lg)
    } else {
      CommunitiesStatusView(
        systemImage: "person.crop.circle.badge.questionmark",
        title: "Контакт недоступен",
        detail: "Повторите загрузку профиля"
      )
      .padding(NexusContactProfileMetric.horizontalInset)
      .padding(.top, safeAreaTop + NexusSpacing.lg)
    }
  }

  @ViewBuilder
  private var detailFeedback: some View {
    if let message = store.detailErrors[userID] {
      CommunitiesErrorView(
        message: message,
        retry: { store.loadContactDetail(id: userID) }
      )
    } else if let message = store.errorMessage {
      CommunitiesFeedbackBanner(
        message: message,
        tone: .error,
        dismiss: store.dismissMessages
      )
    } else if let message = store.noticeMessage {
      CommunitiesFeedbackBanner(
        message: message,
        tone: .success,
        dismiss: store.dismissMessages
      )
    }
  }

  private var contactProfileBackground: Color {
    colorScheme == .dark
      ? NexusColor.ink
      : Color(red: 242 / 255, green: 242 / 255, blue: 247 / 255)
  }

  private var user: CommunityUser? {
    store.knownContact(id: userID)
  }

  private var profilePhotos: [CommunityProfilePhoto] {
    store.profilePhotos(userID: userID)
  }

  private var mutualGroups: [Community] {
    store.mutualGroups(with: userID)
  }

  private var profileSections: [ContactProfileSection] {
    ContactProfileSection.available(
      photoCount: profilePhotos.count,
      mutualGroupCount: mutualGroups.count
    )
  }

  private func profileHeader(
    _ user: CommunityUser,
    safeAreaTop: CGFloat,
    scrollOffset: CGFloat
  ) -> some View {
    let topInset = max(0, safeAreaTop)
    return GeometryReader { proxy in
      ZStack(alignment: .topLeading) {
        NexusProfilePatternBackground(
          color: NexusContactProfileMetric.headerBlue,
          symbol: "link"
        )

        Button { dismiss() } label: {
          NexusLiquidOrb {
            Image(systemName: "chevron.left")
              .font(.system(size: 20, weight: .semibold))
              .foregroundStyle(.white)
              .frame(width: 44, height: 44)
          }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel("Назад")
        .offset(x: 16, y: topInset)

        Button { showsRenameEditor = true } label: {
          NexusLiquidCapsule {
            Text("Изм.")
              .font(.system(size: 17, weight: .medium))
              .foregroundStyle(.white)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
              .frame(width: 68, height: 44)
          }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel("Изменить имя контакта")
        .offset(x: max(16, proxy.size.width - 84), y: topInset)

        CommunitiesAvatar(
          url: user.avatarURL,
          title: user.resolvedName,
          systemImage: "person.fill",
          isOnline: user.isOnline,
          size: NexusContactProfileMetric.avatar
        )
        .overlay(Circle().stroke(.white.opacity(0.78), lineWidth: 1))
        .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
        .nexusDynamicIslandAvatar(
          progress: min(1, max(0, scrollOffset / 120))
        )
        .position(
          x: proxy.size.width / 2,
          y: topInset + NexusContactProfileMetric.avatarTop
            + NexusContactProfileMetric.avatar / 2
        )

        VStack(spacing: 0) {
          Text(user.resolvedName)
            .font(.system(size: 28, weight: .bold))
            .tracking(0.38)
            .foregroundStyle(.white)
            .frame(height: 34)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
          Text(user.isOnline ? "в сети" : (user.lastSeen ?? "не в сети"))
            .font(.system(size: 15, weight: .medium))
            .tracking(-0.25)
            .foregroundStyle(.white.opacity(0.76))
            .frame(height: 20)
            .lineLimit(1)
        }
        .frame(width: proxy.size.width)
        .offset(y: topInset + NexusContactProfileMetric.titleTop)

        profileActions(user)
          .frame(
            width: NexusContactProfileMetric.contentWidth,
            height: NexusContactProfileMetric.actionHeight
          )
          .offset(
            x: NexusContactProfileMetric.horizontalInset,
            y: topInset + NexusContactProfileMetric.actionTop
          )

        HStack(spacing: 5) {
          Image(systemName: "link")
            .font(.system(size: 12, weight: .semibold))
          Text(user.usernameLabel ?? "Nexus")
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(width: proxy.size.width, height: 25)
        .background(.white.opacity(0.10))
        .offset(y: topInset + NexusContactProfileMetric.statusStripTop)
        .accessibilityLabel(user.usernameLabel ?? "Профиль Nexus")
      }
    }
    .frame(
      height: dynamicTypeSize.isAccessibilitySize
        ? NexusContactProfileMetric.headerHeight(safeAreaTop: topInset) + 54
        : NexusContactProfileMetric.headerHeight(safeAreaTop: topInset)
    )
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .contain)
  }

  private func profileActions(_ user: CommunityUser) -> some View {
    HStack(spacing: NexusContactProfileMetric.actionSpacing) {
      if callAction != nil {
        Button { startCall(video: false) } label: {
          FigmaProfileActionLabel(
            title: "Звонок",
            systemImage: isStartingCall ? "hourglass" : "phone.fill"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isStartingCall || user.isBlocked || user.blockedMe)

        Button { startCall(video: true) } label: {
          FigmaProfileActionLabel(
            title: "Видео",
            systemImage: isStartingCall ? "hourglass" : "video.fill"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isStartingCall || user.isBlocked || user.blockedMe)
      }

      if messageAction != nil, !user.isBlocked, !user.blockedMe {
        Button(action: openChat) {
          FigmaProfileActionLabel(
            title: "Сообщение",
            systemImage: isOpeningChat ? "hourglass" : "message.fill"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isOpeningChat)
      }

      Menu {
        if user.isBlocked {
          Button {
            confirmsBlockChange = true
          } label: {
            Label("Разблокировать", systemImage: "lock.open.fill")
          }
        } else {
          Button(role: .destructive) {
            confirmsBlockChange = true
          } label: {
            Label("Заблокировать", systemImage: "hand.raised.fill")
          }
        }
        Button {
          store.dismissMessages()
          showsReport = true
        } label: {
          Label("Пожаловаться", systemImage: "flag.fill")
        }
        if isContact {
          Button(role: .destructive) {
            confirmsRemoval = true
          } label: {
            Label(
              "Удалить контакт",
              systemImage: "person.crop.circle.badge.minus"
            )
          }
        }
      } label: {
        FigmaProfileActionLabel(
          title: "Ещё",
          systemImage: "ellipsis"
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
      .disabled(store.busyUserIDs.contains(userID))
    }
  }

  private func openChat() {
    guard let messageAction, !isOpeningChat else { return }
    isOpeningChat = true
    Task { @MainActor in
      defer { isOpeningChat = false }
      do {
        try await messageAction(userID)
      } catch {
        actionError = communitiesUserFacingMessage(for: error)
      }
    }
  }

  private func startCall(video: Bool) {
    guard !isStartingCall else { return }
    guard let callAction else { return }
    isStartingCall = true
    Task { @MainActor in
      defer { isStartingCall = false }
      do {
        try await callAction(userID, user?.resolvedName ?? userID, video)
      } catch {
        actionError = communitiesUserFacingMessage(for: error)
      }
    }
  }

  private var profileSectionPicker: some View {
    NexusLiquidContainer(spacing: 4) {
      NexusLiquidCapsule {
        ScrollView(.horizontal) {
          HStack(spacing: 0) {
            ForEach(profileSections) { section in
              Button {
                withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                  selectedProfileSection = section
                }
              } label: {
                Text(section.title)
                  .font(.system(size: 14, weight: .medium))
                  .tracking(-0.08)
                  .foregroundStyle(
                    selectedProfileSection == section
                      ? NexusColor.electricBlue : Color.primary
                  )
                  .padding(.horizontal, 18)
                  .frame(minWidth: 82, minHeight: 41)
                  .background {
                    if selectedProfileSection == section {
                      Capsule(style: .continuous)
                        .fill(NexusColor.electricBlue.opacity(0.14))
                        .padding(3)
                    }
                  }
                  .contentShape(Rectangle())
              }
              .buttonStyle(NexusLiquidPressStyle())
              .accessibilityAddTraits(
                selectedProfileSection == section ? .isSelected : []
              )
            }
          }
          .frame(minWidth: NexusContactProfileMetric.contentWidth)
        }
        .scrollIndicators(.hidden)
      }
    }
    .frame(height: 41)
    .accessibilityLabel("Содержимое профиля")
  }

  @ViewBuilder
  private var profileSectionContent: some View {
    switch selectedProfileSection {
    case .photos:
      profilePhotoGallery
    case .groups:
      mutualGroupsContent
    }
  }

  @ViewBuilder
  private var profilePhotoGallery: some View {
    if store.loadingProfilePhotoIDs.contains(userID), profilePhotos.isEmpty {
      CommunitiesStatusView(
        systemImage: "photo.on.rectangle.angled",
        title: "Загружаем фото",
        detail: "Получаем доступную историю фотографий профиля",
        showsProgress: true
      )
    } else {
      LazyVGrid(
        columns: [
          GridItem(.adaptive(minimum: 132), spacing: NexusSpacing.sm)
        ],
        spacing: NexusSpacing.sm
      ) {
        ForEach(profilePhotos) { photo in
          Button {
            selectedPhoto = photo
          } label: {
            ContactProfilePhotoTile(photo: photo)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(
            photo.isCurrent ? "Текущее фото профиля" : "Фото профиля"
          )
          .accessibilityHint("Открывает фото на весь экран")
        }
      }
    }
  }

  private var mutualGroupsContent: some View {
    CommunityProfileGroupedPanel {
      ForEach(Array(mutualGroups.enumerated()), id: \.element.id) {
        index, community in
        NavigationLink(value: CommunitiesRoute.community(community.id)) {
          CommunityRow(community: community)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Открывает общую группу")
        if index < mutualGroups.count - 1 {
          CommunitiesListDivider()
        }
      }
    }
  }

  @ViewBuilder
  private func profileInformation(_ user: CommunityUser) -> some View {
    let values = ContactProfileField.confirmedFields(for: user)
    CommunityProfileGroupedPanel {
      VStack(spacing: 0) {
        ForEach(Array(values.enumerated()), id: \.offset) { index, value in
          ContactFigmaInformationRow(title: value.title, value: value.value)
          if index < values.count - 1 {
            Divider()
              .overlay(NexusColor.separator)
              .padding(.horizontal, 16)
          }
        }
      }
    }
  }

  private var linkedCommunitiesPanel: some View {
    VStack(spacing: 8) {
      HStack {
        Text("ОБЩИЕ ГРУППЫ")
        Spacer()
        Text("\(mutualGroups.count.formatted())")
      }
      .font(.system(size: 13))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 16)
      mutualGroupsContent
    }
  }

  private var isContact: Bool {
    store.contacts.contains { $0.id == userID }
  }

  private var renameEditor: some View {
    NavigationStack {
      ZStack {
        contactProfileBackground.ignoresSafeArea()
        VStack(spacing: 0) {
          if let user {
            CommunitiesGlassModalHeader(
              title: "Имя контакта",
              cancel: cancelRename,
              done: { commitRename(user) },
              doneDisabled: !canCommitRename(user)
                || store.busyUserIDs.contains(userID)
            )

            ScrollView {
              VStack(spacing: 28) {
                CommunitiesAvatar(
                  url: user.avatarURL,
                  title: user.resolvedName,
                  systemImage: "person.fill",
                  isOnline: user.isOnline,
                  size: 116
                )
                .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 1))
                .accessibilityHidden(true)

                NexusLiquidPanel(cornerRadius: 26) {
                  VStack(alignment: .leading, spacing: 10) {
                    Text("Имя в контактах")
                      .font(.headline)
                    CommunitiesGlassTextField(
                      title: "Имя контакта",
                      systemImage: "pencil",
                      text: $localName,
                      kind: .displayName,
                      accessory: {
                        Text("\(localName.count)/80")
                          .font(.caption.monospacedDigit())
                          .foregroundStyle(.secondary)
                      }
                    )
                    .onChange(of: localName) { _, value in
                      hasEditedLocalName = true
                      if value.count > 80 {
                        localName = String(value.prefix(80))
                      }
                    }
                    Text("Это имя видно только вам и не меняет профиль пользователя.")
                      .font(.footnote)
                      .foregroundStyle(.secondary)
                  }
                  .padding(16)
                }

                if isContact {
                  Button(role: .destructive) {
                    hasEditedLocalName = false
                    showsRenameEditor = false
                    Task { @MainActor in
                      await Task.yield()
                      confirmsRemoval = true
                    }
                  } label: {
                    NexusLiquidPanel(cornerRadius: 24) {
                      Text("Удалить контакт")
                        .font(.body.weight(.medium))
                        .foregroundStyle(NexusColor.danger)
                        .frame(maxWidth: .infinity, minHeight: 56)
                    }
                  }
                  .buttonStyle(NexusLiquidPressStyle())
                }
              }
              .padding(.horizontal, 16)
              .padding(.top, 26)
              .padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.interactively)
          }
        }
      }
      .modifier(CommunitiesHiddenNavigationBar())
    }
    .presentationDetents([.large])
    .interactiveDismissDisabled(hasEditedLocalName)
  }

  private func canCommitRename(_ user: CommunityUser) -> Bool {
    let clean = localName.trimmingCharacters(in: .whitespacesAndNewlines)
    return !clean.isEmpty && clean.count <= 80
  }

  private func cancelRename() {
    if let user {
      localName = user.localName ?? user.resolvedName
    }
    hasEditedLocalName = false
    showsRenameEditor = false
  }

  private func commitRename(_ user: CommunityUser) {
    let clean = localName.trimmingCharacters(in: .whitespacesAndNewlines)
    let current = (user.localName ?? user.resolvedName)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard clean != current else {
      hasEditedLocalName = false
      showsRenameEditor = false
      return
    }
    Task {
      if await store.renameContact(userID: userID, localName: clean) {
        hasEditedLocalName = false
        showsRenameEditor = false
      }
    }
  }

  private func seedLocalName(from user: CommunityUser?) {
    guard !hasEditedLocalName, let user else { return }
    localName = user.localName ?? user.resolvedName
    hasEditedLocalName = false
  }
}

/// Standard-size geometry extracted from Figma personal profile
/// `6802:22938`. The exported 353 pt hero includes the device status area, so
/// runtime height is the 291 pt content region plus the measured safe inset.
enum NexusContactProfileMetric {
  static let baseHeaderHeight: CGFloat = 353 - 62
  static func headerHeight(safeAreaTop: CGFloat) -> CGFloat {
    baseHeaderHeight + max(0, safeAreaTop)
  }
  static let horizontalInset: CGFloat = 16
  static let contentWidth: CGFloat = 370
  static let avatar: CGFloat = 104
  static let avatarTop: CGFloat = 8
  static let titleTop: CGFloat = 120
  static let actionTop: CGFloat = 190
  static let actionHeight: CGFloat = 60
  static let actionSpacing: CGFloat = 8
  static let statusStripTop: CGFloat = 266
  /// Figma `I6802:22955;6795:19639`, RGB 72/144/191.
  static let headerBlue = Color(
    red: 72 / 255,
    green: 144 / 255,
    blue: 191 / 255
  )
}

/// A code-native Nexus motif used in place of the source kit's themed raster
/// patterns. It retains the measured density without shipping third-party
/// brand artwork.
private struct NexusProfilePatternBackground: View {
  let color: Color
  let symbol: String

  var body: some View {
    ZStack {
      color
      Canvas { context, size in
        var icon = context.resolve(Image(systemName: symbol))
        icon.shading = .color(.black)
        context.opacity = 0.11
        let stepX: CGFloat = 64
        let stepY: CGFloat = 58
        let columns = Int(ceil(size.width / stepX)) + 1
        let rows = Int(ceil(size.height / stepY)) + 1
        for row in 0..<rows {
          for column in 0..<columns {
            let stagger = row.isMultiple(of: 2) ? CGFloat(0) : stepX / 2
            let point = CGPoint(
              x: CGFloat(column) * stepX + stagger,
              y: CGFloat(row) * stepY + 18
            )
            context.draw(icon, at: point)
          }
        }
      }
      .blendMode(.multiply)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}

private struct FigmaProfileActionLabel: View {
  let title: String
  let systemImage: String

  var body: some View {
    NexusLiquidPanel(cornerRadius: 22) {
      VStack(spacing: 0) {
        Image(systemName: systemImage)
          .font(.system(size: 24, weight: .regular))
          .frame(height: 28)
        Text(title)
          .font(.system(size: 12, weight: .regular))
          .frame(height: 16)
          .lineLimit(1)
          .minimumScaleFactor(0.72)
      }
      .foregroundStyle(.white)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(.vertical, 8)
      .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
    .frame(maxWidth: .infinity)
    .frame(height: NexusContactProfileMetric.actionHeight)
  }
}

private struct ContactFigmaInformationRow: View {
  let title: String
  let value: String

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(title.lowercased())
        .font(.system(size: 15, weight: .regular))
        .foregroundStyle(.primary)
      Text(value)
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(NexusCommunityProfileMetric.accent)
        .lineLimit(2)
        .textSelection(.enabled)
    }
    .padding(.horizontal, 16)
    .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

private struct CommunityProfileActionLabel: View {
  let title: String
  let systemImage: String

  var body: some View {
    NexusLiquidPanel(cornerRadius: 22) {
      VStack(spacing: 0) {
        Image(systemName: systemImage)
          .font(.system(size: 24, weight: .regular))
          .frame(height: 28)
        Text(title)
          .font(.system(size: 12, weight: .regular))
          .frame(height: 16)
          .lineLimit(1)
          .minimumScaleFactor(0.72)
      }
      .foregroundStyle(NexusCommunityProfileMetric.accent)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(.vertical, 8)
      .contentShape(
        RoundedRectangle(cornerRadius: 22, style: .continuous)
      )
    }
    .frame(maxWidth: .infinity)
    .frame(height: NexusCommunityProfileMetric.actionHeight)
  }
}

private struct ContactProfileActionLabel: View {
  let title: String
  let systemImage: String

  var body: some View {
    NexusLiquidPanel(cornerRadius: 13) {
      VStack(spacing: 6) {
        Image(systemName: systemImage)
          .font(.system(size: 20, weight: .semibold))
          .foregroundStyle(NexusColor.electricBlue)
          .frame(height: 24)
        Text(title)
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .minimumScaleFactor(0.76)
      }
      .frame(maxWidth: .infinity)
      .frame(minHeight: 62)
      .padding(.horizontal, 5)
    }
    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
  }
}

private struct ContactProfileBackdrop: View {
  let user: CommunityUser

  var body: some View {
    NexusRemoteImage(url: user.avatarURL) { phase in
      switch phase {
      case .success(let image):
        image
          .resizable()
          .scaledToFill()
          .blur(radius: 1.5, opaque: true)
      default:
        ZStack {
          LinearGradient(
            colors: [
              NexusColor.electricBlue.opacity(0.96),
              NexusColor.violet.opacity(0.84),
              NexusColor.ink,
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
          Text(initials)
            .font(.system(size: 86, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.88))
        }
      }
    }
  }

  private var initials: String {
    let values = user.resolvedName
      .split(separator: " ")
      .prefix(2)
      .compactMap(\.first)
    return values.isEmpty ? "N" : String(values).uppercased()
  }
}

private struct ContactProfilePhotoTile: View {
  let photo: CommunityProfilePhoto

  var body: some View {
    ZStack(alignment: .topTrailing) {
      NexusRemoteImage(
        url: photo.url,
        targetSize: CGSize(width: 512, height: 190)
      ) { phase in
        if case .success(let image) = phase {
          image.resizable().scaledToFill()
        } else {
          ZStack {
            LinearGradient(
              colors: [
                NexusColor.electricBlue.opacity(0.62),
                NexusColor.violet.opacity(0.62),
              ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
            ProgressView().tint(.white)
          }
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: 190)
      .clipped()

      if photo.isCurrent {
        Label("Текущее", systemImage: "checkmark.circle.fill")
          .font(.caption2.weight(.bold))
          .foregroundStyle(.white)
          .padding(.horizontal, 9)
          .padding(.vertical, 6)
          .background(NexusColor.electricBlue, in: Capsule())
          .padding(8)
      }
    }
    .clipShape(
      RoundedRectangle(cornerRadius: NexusRadius.control, style: .continuous)
    )
    .overlay {
      RoundedRectangle(cornerRadius: NexusRadius.control, style: .continuous)
        .stroke(Color.primary.opacity(0.14), lineWidth: 1)
    }
    .overlay(alignment: .bottomLeading) {
      if let createdAt = photo.createdAt {
        Text(
          createdAt,
          format: .dateTime.day().month(.abbreviated).year()
        )
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.black.opacity(0.46), in: Capsule())
        .padding(8)
        .accessibilityLabel(
          "Дата фото: \(createdAt.formatted(date: .long, time: .omitted))"
        )
      }
    }
  }
}

private struct ContactProfilePhotoViewer: View {
  @Environment(\.dismiss) private var dismiss
  let photo: CommunityProfilePhoto
  let displayName: String

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      NexusRemoteImage(url: photo.url) { phase in
        switch phase {
        case .success(let image):
          image
            .resizable()
            .scaledToFit()
        case .failure:
          ContentUnavailableView(
            "Фото недоступно",
            systemImage: "photo.badge.exclamationmark",
            description: Text("Не удалось загрузить оригинал")
          )
          .foregroundStyle(.white)
        default:
          ProgressView().tint(NexusColor.loadingIndicator)
            .controlSize(.large)
            .tint(.white)
        }
      }
      .ignoresSafeArea(edges: .horizontal)
    }
    .safeAreaInset(edge: .top) {
      HStack(spacing: NexusSpacing.sm) {
        NexusGlassIconButton(
          systemName: "xmark",
          accessibilityLabel: "Закрыть"
        ) {
          dismiss()
        }
        Spacer(minLength: NexusSpacing.sm)
        VStack(spacing: 2) {
          Text(displayName)
            .font(.headline)
            .lineLimit(1)
          if photo.isCurrent {
            Text("Текущее фото")
              .font(.caption)
              .foregroundStyle(Color.white.opacity(0.68))
          }
        }
        .foregroundStyle(.white)
        Spacer(minLength: NexusSpacing.sm)
        Color.clear
          .frame(
            width: NexusControlMetric.iconButton,
            height: NexusControlMetric.iconButton
          )
      }
      .padding(.horizontal, NexusSpacing.md)
      .padding(.vertical, NexusSpacing.xs)
    }
  }
}

private struct ContactProfilePhotoPresentation: ViewModifier {
  @Binding var photo: CommunityProfilePhoto?
  let displayName: String

  @ViewBuilder
  func body(content: Content) -> some View {
    #if os(iOS)
      content.fullScreenCover(item: $photo) { value in
        ContactProfilePhotoViewer(
          photo: value,
          displayName: displayName
        )
      }
    #else
      content.sheet(item: $photo) { value in
        ContactProfilePhotoViewer(
          photo: value,
          displayName: displayName
        )
      }
    #endif
  }
}

private struct ContactReportView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Bindable var store: NexusCommunitiesStore
  let userID: String
  let displayName: String

  @State private var reason = ""
  @State private var isSubmitting = false
  @State private var selectedDetent: PresentationDetent = .medium
  @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 112
  @FocusState private var reasonIsFocused: Bool

  var body: some View {
    NavigationStack {
      ZStack {
        NexusFormBackground()
        VStack(spacing: 0) {
          navigationHeader
          reportContent
            .frame(minHeight: 0)
            .clipped()
          submitButton
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, NexusSpacing.md)
            .padding(.vertical, NexusSpacing.sm)
        }
      }
      .tint(NexusColor.electricBlue)
      #if os(iOS)
      .toolbar {
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Готово") { reasonIsFocused = false }
            .frame(minHeight: NexusControlMetric.minimumTouch)
            .accessibilityIdentifier("contact-report-keyboard-done")
        }
      }
      .toolbar(.hidden, for: .navigationBar)
      #endif
      .interactiveDismissDisabled(isSubmitting)
    }
    .presentationDetents(
      dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large],
      selection: $selectedDetent
    )
    .presentationDragIndicator(.visible)
    .presentationBackground(.clear)
    #if os(iOS)
    .presentationCornerRadius(NexusRadius.panel)
    #endif
    .accessibilityIdentifier("contact-report-sheet")
    .onChange(of: reasonIsFocused) { _, focused in
      if focused { selectedDetent = .large }
    }
    .onChange(of: dynamicTypeSize, initial: true) { _, size in
      if size.isAccessibilitySize { selectedDetent = .large }
    }
  }

  private var reportContent: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: NexusSpacing.md) {
        reportHeader

        if let message = store.errorMessage {
          CommunitiesFeedbackBanner(
            message: message,
            tone: .error,
            dismiss: store.dismissMessages
          )
        }

        reportReasonField
        privacyGuidance
      }
      .frame(maxWidth: 620)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, NexusSpacing.md)
      .padding(.top, NexusSpacing.sm)
      .padding(.bottom, NexusSpacing.md)
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize)
    .scrollDismissesKeyboard(.interactively)
    .accessibilityIdentifier("contact-report-scroll")
  }

  private var navigationHeader: some View {
    HStack(alignment: .center, spacing: NexusSpacing.sm) {
      Text("Пожаловаться")
        .font(.headline)
        .foregroundStyle(NexusColor.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)

      Spacer(minLength: 0)

      Button { dismiss() } label: {
        NexusLiquidCapsule {
          Group {
            if dynamicTypeSize.isAccessibilitySize {
              Image(systemName: "xmark")
                .font(.system(size: 18, weight: .semibold))
            } else {
              Text("Отмена")
                .font(.body.weight(.semibold))
                .padding(.horizontal, NexusSpacing.md)
            }
          }
            .frame(minWidth: NexusControlMetric.iconButton,
                   minHeight: NexusControlMetric.iconButton)
            .contentShape(Capsule())
        }
      }
      .buttonStyle(NexusLiquidPressStyle())
      .fixedSize(horizontal: true, vertical: false)
      .disabled(isSubmitting)
      .accessibilityLabel("Отмена")
      .accessibilityIdentifier("contact-report-cancel")
    }
    .frame(maxWidth: 620)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, NexusSpacing.md)
    .padding(.top, NexusSpacing.sm)
    .padding(.bottom, NexusSpacing.xs)
  }

  private var submitButton: some View {
    Button {
      submit()
    } label: {
      NexusLiquidCapsule {
        ZStack {
          HStack(spacing: NexusSpacing.xs) {
            if !dynamicTypeSize.isAccessibilitySize {
              Image(systemName: "paperplane.fill")
                .accessibilityHidden(true)
            }
            Text("Отправить жалобу")
              .fixedSize(horizontal: false, vertical: true)
          }
          .opacity(isSubmitting ? 0 : 1)
          if isSubmitting {
            ProgressView()
              .tint(.white)
          }
        }
        .font(.headline)
        .multilineTextAlignment(.center)
        .foregroundStyle(canSubmit ? Color.white : NexusColor.textSecondary)
        .padding(.horizontal, NexusSpacing.md)
        .padding(.vertical, NexusSpacing.sm)
        .frame(maxWidth: .infinity, minHeight: NexusControlMetric.regularHeight)
        .background(canSubmit ? NexusColor.electricBlue : Color.clear, in: Capsule())
        .contentShape(Capsule())
      }
    }
    .buttonStyle(NexusLiquidPressStyle())
    .disabled(!canSubmit || isSubmitting)
    .accessibilityLabel("Отправить жалобу")
    .accessibilityValue(isSubmitting ? "Отправляется" : "")
    .accessibilityIdentifier("contact-report-submit")
  }

  private var reportHeader: some View {
    HStack(alignment: .top, spacing: NexusSpacing.sm) {
      ZStack {
        Circle()
          .fill(NexusColor.danger.opacity(
            colorScheme == .dark ? 0.18 : 0.11
          ))
        Image(systemName: "flag.fill")
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(NexusColor.danger)
      }
      .frame(
        width: NexusControlMetric.minimumTouch,
        height: NexusControlMetric.minimumTouch
      )
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
        Text("Жалоба на \(displayName)")
          .font(.headline)
          .foregroundStyle(NexusColor.textPrimary)
          .fixedSize(horizontal: false, vertical: true)

        Text("Опишите, что произошло. Жалоба будет отправлена модераторам.")
          .font(.footnote)
          .foregroundStyle(NexusColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityElement(children: .combine)
  }

  private var reportReasonField: some View {
    NexusLiquidPanel(
      cornerRadius: 22,
      isInteractive: true
    ) {
      VStack(alignment: .leading, spacing: NexusSpacing.xs) {
        Text("Причина жалобы")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(NexusColor.textPrimary)
          .accessibilityHidden(true)

        ZStack(alignment: .topLeading) {
          if reason.isEmpty {
            Text("Опишите причину жалобы")
              .font(.body)
              .foregroundStyle(NexusColor.textSecondary)
              .padding(.horizontal, 5)
              .padding(.vertical, 8)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }

          configuredReasonEditor
        }
        // TextEditor has no intrinsic height inside a ScrollView. Bound the
        // editing area while keeping its native scroll and Dynamic Type.
        .frame(height: min(editorHeight, 240))

        characterCounter
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(NexusSpacing.sm)
      .contentShape(
        RoundedRectangle(cornerRadius: 22, style: .continuous)
      )
      .onTapGesture { reasonIsFocused = true }
    }
  }

  @ViewBuilder
  private var configuredReasonEditor: some View {
    #if os(iOS)
    baseReasonEditor.textInputAutocapitalization(.sentences)
    #else
    baseReasonEditor
    #endif
  }

  private var baseReasonEditor: some View {
    TextEditor(text: Binding(
      get: { reason },
      set: { proposed in
        // Constrain the value before publishing state. Correcting it in
        // onChange can lose the last correction during rapid native edits.
        reason = String(proposed.prefix(CommunityReportReason.maximumLength))
      }
    ))
      .font(.body)
      .scrollContentBackground(.hidden)
      .focused($reasonIsFocused)
      .accessibilityLabel("Причина жалобы")
      .accessibilityHint(
        "Опишите нарушение, не указывая пароли и секретные данные"
      )
      .accessibilityIdentifier("contact-report-reason-field")
  }

  private var privacyGuidance: some View {
    Label(
      "Не добавляйте пароли и секретные данные",
      systemImage: "lock.shield.fill"
    )
    .font(.footnote)
    .foregroundStyle(NexusColor.textSecondary)
    .fixedSize(horizontal: false, vertical: true)
  }

  private var characterCounter: some View {
    Text("\(reason.count)/\(CommunityReportReason.maximumLength)")
      .font(.caption.monospacedDigit())
      .foregroundStyle(NexusColor.textSecondary)
      .contentTransition(.numericText())
      .accessibilityLabel(
        "Введено \(reason.count) из \(CommunityReportReason.maximumLength) символов"
      )
      .accessibilityIdentifier("contact-report-counter")
  }

  private var canSubmit: Bool {
    !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && reason.count <= CommunityReportReason.maximumLength
  }

  private func submit() {
    guard canSubmit, !isSubmitting else { return }
    isSubmitting = true
    Task { @MainActor in
      defer { isSubmitting = false }
      if await store.reportUser(userID, reason: reason) {
        dismiss()
      }
    }
  }
}

/// A server-backed group/channel profile that can be routed to directly from
/// an authoritative chat summary. The underlying detail surface remains the
/// same one used by the communities directory, so membership, permissions and
/// destructive actions cannot drift between entry points.
public struct NexusCommunityProfileView: View {
  private let store: NexusCommunitiesStore
  private let communityID: String
  private let openChatAction: (@MainActor (String) async throws -> Void)?

  public init(
    store: NexusCommunitiesStore,
    communityID: String,
    openChatAction: (@MainActor (String) async throws -> Void)? = nil
  ) {
    self.store = store
    self.communityID = communityID
    self.openChatAction = openChatAction
  }

  public var body: some View {
    CommunityDetailView(
      store: store,
      communityID: communityID,
      openChatAction: openChatAction
    )
  }
}

/// Server-backed channel surface for Figma states `6972:31153` (join) and
/// `6972:31561` (subscribed). The UI deliberately renders only content present
/// in `Community`: reactions, comments, gifts and full post history are not
/// fabricated when their messaging contracts are absent.
public struct NexusChannelConversationPreviewView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Bindable private var store: NexusCommunitiesStore

  private let communityID: String
  @State private var actionError: String?
  @State private var isPrimaryActionRunning = false

  public init(store: NexusCommunitiesStore, communityID: String) {
    self.store = store
    self.communityID = communityID
  }

  public var body: some View {
    ZStack {
      NexusChannelConversationBackground()
        .ignoresSafeArea()

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          if let message = store.detailErrors[communityID] {
            CommunitiesFeedbackBanner(
              message: message,
              tone: .error,
              actionTitle: "Повторить",
              action: { store.loadCommunityDetail(id: communityID) }
            )
          }

          if let community {
            channelContentCard(community)
          } else if store.loadingDetailIDs.contains(communityID) {
            channelLoadingCard
          } else if store.detailErrors[communityID] == nil {
            channelUnavailableCard
          }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 16)
      }
      .scrollIndicators(.hidden)
    }
    .safeAreaInset(edge: .top, spacing: 0) {
      channelToolbar
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      channelBottomBar
    }
    .navigationTitle(community?.title ?? "Канал")
    #if os(iOS)
      .navigationBarBackButtonHidden(true)
      .toolbar(.hidden, for: .navigationBar)
    #endif
    .task { store.loadCommunityDetail(id: communityID) }
    .alert(
      "Не удалось выполнить действие",
      isPresented: Binding(
        get: { actionError != nil },
        set: { if !$0 { actionError = nil } }
      )
    ) {
      Button("ОК", role: .cancel) { actionError = nil }
    } message: {
      Text(actionError ?? "")
    }
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: accessState
    )
  }

  private var community: Community? {
    store.knownCommunity(id: communityID)
  }

  private var accessState: CommunityChannelAccessState {
    guard let community else { return .unavailable }
    return CommunityChannelAccessState.resolve(community)
  }

  private var channelToolbar: some View {
    ZStack {
      HStack {
        Button { dismiss() } label: {
          NexusLiquidOrb {
            Image(systemName: "chevron.left")
              .font(.system(size: 22, weight: .semibold))
              .foregroundStyle(.primary)
              .frame(width: 44, height: 44)
          }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel("Назад")

        Spacer(minLength: 0)

        if let community {
          CommunitiesAvatar(
            url: community.avatarURL,
            title: community.title,
            systemImage: community.kind.systemImage,
            size: 44
          )
          .overlay(Circle().stroke(Color.white.opacity(0.78), lineWidth: 2))
          .accessibilityLabel("Аватар канала (community.title)")
        } else {
          Circle()
            .fill(Color.secondary.opacity(0.2))
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
        }
      }

      NexusLiquidCapsule {
        VStack(spacing: 0) {
          Text(community?.title ?? "Канал")
            .font(.system(size: 16, weight: .semibold))
            .lineLimit(1)
          Text(channelSubscriberLabel)
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(NexusColor.textSecondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: 196, minHeight: 44)
      }
      .frame(maxWidth: 196)
    }
    .padding(.horizontal, 16)
    .frame(height: 54)
    .accessibilityElement(children: .contain)
  }

  private var channelSubscriberLabel: String {
    guard let count = community?.memberCount else { return "Канал Nexus" }
    return "\(count.formatted()) подписчиков"
  }

  private func channelContentCard(_ community: Community) -> some View {
    let lastMessage = normalizedChannelText(community.lastMessage)
    let description = normalizedChannelText(community.description)
    let content = lastMessage ?? description

    return CommunityProfileGroupedPanel {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          CommunitiesAvatar(
            url: community.avatarURL,
            title: community.title,
            systemImage: "megaphone.fill",
            size: 32
          )
          VStack(alignment: .leading, spacing: 1) {
            Text(community.title)
              .font(.system(size: 15, weight: .semibold))
              .lineLimit(1)
            Text(lastMessage == nil ? "Описание канала" : "Последняя активность")
              .font(.caption)
              .foregroundStyle(NexusColor.textSecondary)
          }
        }

        if let content {
          Text(content)
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        } else {
          Label(
            "Сервер не передал публикации или описание",
            systemImage: "rectangle.slash"
          )
          .font(.subheadline)
          .foregroundStyle(NexusColor.textSecondary)
        }

        if let date = community.lastMessageAt {
          Text(date.formatted(date: .abbreviated, time: .shortened))
            .font(.caption)
            .foregroundStyle(NexusColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
      }
      .padding(16)
    }
    .frame(maxWidth: 302, alignment: .leading)
    .transition(.opacity.combined(with: .scale(scale: 0.98)))
  }

  private var channelLoadingCard: some View {
    CommunityProfileGroupedPanel {
      HStack(spacing: 12) {
        ProgressView().tint(NexusColor.loadingIndicator)
        Text("Загружаем канал")
          .font(.headline)
      }
      .frame(maxWidth: .infinity)
      .padding(24)
    }
  }

  private var channelUnavailableCard: some View {
    CommunityProfileGroupedPanel {
      VStack(spacing: 10) {
        Image(systemName: "megaphone")
          .font(.system(size: 30, weight: .semibold))
          .foregroundStyle(NexusCommunityProfileMetric.accent)
        Text("Канал недоступен")
          .font(.headline)
        Text("Сервер не подтвердил данные этого канала.")
          .font(.subheadline)
          .foregroundStyle(NexusColor.textSecondary)
      }
      .frame(maxWidth: .infinity)
      .padding(24)
      .accessibilityElement(children: .combine)
    }
  }

  @ViewBuilder
  private var channelBottomBar: some View {
    if showsPrimaryAction {
      primaryActionButton
    } else if case .pending = accessState {
      channelActionStatus
    }
  }

  private var primaryActionButton: some View {
    Button { performPrimaryAction() } label: {
      NexusLiquidCapsule {
        ZStack {
          if isJoinAction {
            Capsule(style: .continuous)
              .fill(NexusCommunityProfileMetric.accent)
              .padding(2)
          }
          if isPrimaryActionRunning {
            ProgressView().tint(NexusColor.loadingIndicator)
              .tint(isJoinAction ? .white : NexusCommunityProfileMetric.accent)
              .transition(.opacity)
          } else {
            Text(primaryActionTitle)
              .font(.system(size: 17, weight: .medium))
              .foregroundStyle(isJoinAction ? Color.white : Color.primary)
              .contentTransition(.opacity)
          }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
      }
    }
    .buttonStyle(NexusLiquidPressStyle())
    .disabled(isPrimaryActionRunning)
    .accessibilityHint(primaryActionAccessibilityHint)
    .padding(.horizontal, 16)
    .padding(.top, 6)
    .padding(.bottom, 6)
    .frame(minHeight: 62)
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: isPrimaryActionRunning
    )
  }

  private var channelActionStatus: some View {
    NexusLiquidCapsule {
      Label(primaryActionTitle, systemImage: "clock.badge.checkmark")
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(NexusColor.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 44)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 6)
    .frame(minHeight: 62)
    .accessibilityHint(primaryActionAccessibilityHint)
  }

  private var showsPrimaryAction: Bool {
    switch accessState {
    case .canJoin:
      return true
    case .subscribed:
      return store.supportsNotificationMutations
    case .pending, .unavailable:
      return false
    }
  }

  private var isJoinAction: Bool {
    if case .canJoin = accessState { return true }
    return false
  }

  private var primaryActionTitle: String {
    switch accessState {
    case .canJoin(let requiresApproval):
      return requiresApproval == true ? "Отправить заявку" : "Вступить"
    case .pending:
      return "Заявка отправлена"
    case .subscribed(_, let isMuted):
      return isMuted ? "Включить звук" : "Без звука"
    case .unavailable:
      return "Недоступно"
    }
  }

  private var primaryActionAccessibilityHint: String {
    switch accessState {
    case .canJoin:
      return "Отправляет подтверждённый запрос на вступление"
    case .pending:
      return "Заявка уже рассматривается"
    case .subscribed:
      return "Изменяет настройки уведомлений на сервере"
    case .unavailable:
      return "Сервер не подтвердил доступ"
    }
  }

  private func performPrimaryAction() {
    switch accessState {
    case .canJoin:
      guard let community, !isPrimaryActionRunning else { return }
      isPrimaryActionRunning = true
      let result = CommunitySearchResult(
        id: community.id,
        kind: .channel,
        title: community.title,
        avatarURL: community.avatarURL,
        memberCount: community.memberCount ?? 0,
        membership: .notMember,
        requiresApproval: community.requiresApproval
      )
      Task { @MainActor in
        defer { isPrimaryActionRunning = false }
        _ = await store.join(result)
      }
    case .subscribed(_, let isMuted):
      guard store.supportsNotificationMutations,
        !isPrimaryActionRunning
      else { return }
      isPrimaryActionRunning = true
      Task { @MainActor in
        defer { isPrimaryActionRunning = false }
        let succeeded = await store.setCommunityNotifications(
          id: communityID,
          enabled: isMuted
        )
        if !succeeded {
          actionError =
            store.errorMessage ?? "Сервер отклонил изменение уведомлений."
        }
      }
    case .pending, .unavailable:
      break
    }
  }

  private func normalizedChannelText(_ value: String?) -> String? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
      !value.isEmpty
    else { return nil }
    return value
  }
}

/// Code-native Nexus wallpaper retaining the measured Figma density without
/// embedding the source kit's branded raster pattern.
private struct NexusChannelConversationBackground: View {
  var body: some View {
    ZStack {
      LinearGradient(
        colors: [
          Color(red: 108 / 255, green: 211 / 255, blue: 139 / 255),
          Color(red: 190 / 255, green: 225 / 255, blue: 111 / 255),
          Color(red: 85 / 255, green: 198 / 255, blue: 204 / 255),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      Canvas { context, size in
        var symbol = context.resolve(Image(systemName: "n.circle"))
        symbol.shading = .color(.black)
        context.opacity = 0.09
        let step: CGFloat = 52
        let columns = Int(ceil(size.width / step)) + 1
        let rows = Int(ceil(size.height / step)) + 1
        for row in 0..<rows {
          for column in 0..<columns {
            context.draw(
              symbol,
              at: CGPoint(
                x: CGFloat(column) * step + (row.isMultiple(of: 2) ? 8 : 30),
                y: CGFloat(row) * step + 18
              )
            )
          }
        }
      }
      .blendMode(.multiply)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}

/// Exact standard-size geometry extracted from Figma group profile frame
/// `6965:20376` and toolbar component instance `I6965:20401`.
/// The 328 pt Figma toolbar includes the 62 pt status-bar region; SwiftUI
/// supplies that safe area, so this view owns the remaining 266 pt.
private enum NexusCommunityProfileMetric {
  static let figmaToolbarHeight: CGFloat = 328
  static let figmaStatusBarHeight: CGFloat = 62
  static let headerHeight = figmaToolbarHeight - figmaStatusBarHeight
  static let horizontalInset: CGFloat = 16
  static let backControl: CGFloat = 44
  static let avatar: CGFloat = 104
  static let avatarTop: CGFloat = 8
  static let titleTop: CGFloat = 120
  static let actionTop: CGFloat = 190
  static let actionHeight: CGFloat = 60
  static let actionSpacing: CGFloat = 8
  static let folderWidth: CGFloat = 370
  static let folderHeight: CGFloat = 41
  static let folderBottomSpacing: CGFloat = 16
  static let groupedCornerRadius: CGFloat = 26
  static let memberRowHeight: CGFloat = 52
  static let memberAvatar: CGFloat = 42
  static let memberTextLeading: CGFloat = 68
  static let memberTextTrailing: CGFloat = 16
  static let addMemberTextLeading: CGFloat = 74
  static let addMemberTextTrailing: CGFloat = 28
  /// Figma variable used by profile actions and online presence.
  /// Source: node `6965:20376`, solid RGB `0, 139, 255`.
  static let accent = Color(red: 0, green: 139 / 255, blue: 1)
}

struct CommunityMemberDirectorySnapshot: Equatable {
  let orderedMembers: [CommunityMember]
  let visibleMembers: [CommunityMember]

  init(
    members: [CommunityMember],
    currentUserID: String,
    query: String
  ) {
    // Match the profile directory's confirmed presentation state without
    // inventing a last-seen value: current account first, then users explicitly
    // marked online, preserving server order inside each bucket.
    var currentMembers: [CommunityMember] = []
    var onlineMembers: [CommunityMember] = []
    var offlineMembers: [CommunityMember] = []
    currentMembers.reserveCapacity(1)
    onlineMembers.reserveCapacity(members.count / 2)
    offlineMembers.reserveCapacity(members.count / 2)
    for member in members {
      if member.userID == currentUserID {
        currentMembers.append(member)
      } else if member.isOnline {
        onlineMembers.append(member)
      } else {
        offlineMembers.append(member)
      }
    }
    orderedMembers = currentMembers + onlineMembers + offlineMembers

    let normalizedQuery = query.trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    guard !normalizedQuery.isEmpty else {
      visibleMembers = orderedMembers
      return
    }
    visibleMembers = orderedMembers.filter { member in
      member.resolvedName.localizedCaseInsensitiveContains(normalizedQuery)
        || member.username.localizedCaseInsensitiveContains(normalizedQuery)
        || member.userID.localizedCaseInsensitiveContains(normalizedQuery)
    }
  }
}

private struct CommunityDetailView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.colorScheme) private var colorScheme
  @Bindable var store: NexusCommunitiesStore
  let communityID: String
  let openChatAction: (@MainActor (String) async throws -> Void)?

  @State private var showsAddMember = false
  @State private var showsEditCommunity = false
  @State private var showsManagement = false
  @State private var pendingMemberAction: PendingMemberAction?
  @State private var pendingRemovalMode: CommunityRemovalMode?
  @State private var isOpeningChat = false
  @State private var isRemoving = false
  @State private var openChatError: String?
  @State private var selectedSection = CommunityProfileSection.members
  @State private var memberQuery = ""
  @State private var isMemberSearchPresented = false
  @FocusState private var memberSearchFocused: Bool

  var body: some View {
    ZStack {
      communityProfileBackground
        .ignoresSafeArea()
      ScrollView {
        LazyVStack(spacing: 0) {
          detailFeedback
          detailContent
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
    }
    .navigationTitle(community?.kind.title ?? "Сообщество")
    #if os(iOS)
      .navigationBarBackButtonHidden(true)
      .toolbar(.hidden, for: .navigationBar)
    #else
      .modifier(CommunitiesInlineNavigationTitle())
    .toolbar {
      if community?.membership.isMember == true {
        ToolbarItem(placement: .primaryAction) {
          Menu { communityManagementMenuItems } label: {
            if isRemoving {
              ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
            } else {
              Image(systemName: "ellipsis.circle")
            }
          }
          .disabled(isRemoving || store.busyCommunityIDs.contains(communityID))
          .accessibilityLabel("Управление сообществом")
        }
      }
    }
    #endif
    .sheet(isPresented: $showsAddMember) {
      AddCommunityMemberView(store: store, communityID: communityID)
    }
    .sheet(isPresented: $showsEditCommunity) {
      if let community {
        EditCommunityView(store: store, community: community)
      }
    }
    .sheet(isPresented: $showsManagement) {
      CommunityManagementView(
        store: store,
        communityID: communityID,
        kind: community?.kind ?? .group
      )
    }
    .confirmationDialog(
      pendingMemberAction?.title ?? "Изменить роль?",
      isPresented: Binding(
        get: { pendingMemberAction != nil },
        set: { if !$0 { pendingMemberAction = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let pendingMemberAction {
        Button(
          pendingMemberAction.confirmationTitle,
          role: pendingMemberAction.isDestructive ? .destructive : nil
        ) {
          let action = pendingMemberAction
          self.pendingMemberAction = nil
          Task {
            await store.mutateMember(
              action.member,
              communityID: communityID,
              mutation: action.mutation
            )
          }
        }
      }
      Button("Отмена", role: .cancel) {
        pendingMemberAction = nil
      }
    } message: {
      if let pendingMemberAction {
        Text(pendingMemberAction.message)
      }
    }
    .confirmationDialog(
      removalTitle,
      isPresented: Binding(
        get: { pendingRemovalMode != nil },
        set: { if !$0 { pendingRemovalMode = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let mode = pendingRemovalMode {
        Button(removalConfirmationTitle(mode), role: .destructive) {
          pendingRemovalMode = nil
          removeCommunity(mode)
        }
      }
      Button("Отмена", role: .cancel) {
        pendingRemovalMode = nil
      }
    } message: {
      Text(removalMessage)
    }
    .task { store.loadCommunityDetail(id: communityID) }
    .onChange(of: community?.membership.isMember) { _, isMember in
      guard isMember != true, selectedSection != .overview else { return }
      withAnimation(reduceMotion ? nil : NexusMotion.quick) {
        selectedSection = .overview
      }
    }
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: store.busyCommunityIDs.contains(communityID)
    )
  }

  @ViewBuilder
  private var detailFeedback: some View {
    VStack(spacing: NexusSpacing.sm) {
      if let message = store.detailErrors[communityID] {
        CommunitiesFeedbackBanner(
          message: message,
          tone: .error,
          actionTitle: "Повторить",
          action: { store.loadCommunityDetail(id: communityID) }
        )
      }
      if let message = store.errorMessage {
        CommunitiesFeedbackBanner(
          message: message,
          tone: .error,
          dismiss: store.dismissMessages
        )
      } else if let message = store.noticeMessage {
        CommunitiesFeedbackBanner(
          message: message,
          tone: .success,
          dismiss: store.dismissMessages
        )
      }
      if let openChatError {
        CommunitiesFeedbackBanner(
          message: openChatError,
          tone: .error,
          dismiss: { self.openChatError = nil }
        )
      }
    }
    .padding(.horizontal, NexusCommunityProfileMetric.horizontalInset)
    .padding(.bottom, feedbackIsVisible ? NexusSpacing.sm : 0)
    .animation(
      reduceMotion ? nil : NexusMotion.quick,
      value: feedbackAnimationValue
    )
  }

  private var feedbackIsVisible: Bool {
    store.detailErrors[communityID] != nil
      || store.errorMessage != nil
      || store.noticeMessage != nil
      || openChatError != nil
  }

  private var feedbackAnimationValue: String {
    [
      store.detailErrors[communityID],
      store.errorMessage,
      store.noticeMessage,
      openChatError,
    ]
    .compactMap { $0 }
    .joined(separator: "\u{001F}")
  }

  private var communityProfileBackground: Color {
    colorScheme == .dark
      ? NexusColor.ink
      : Color(red: 242 / 255, green: 242 / 255, blue: 247 / 255)
  }

  @ViewBuilder
  private var detailContent: some View {
    if let community {
      communityHeader(community)
      if community.kind == .channel {
        channelProfileContent(community)
      } else {
        if communityProfileSections.count > 1 {
          communitySectionPicker
        }
        switch selectedSection {
        case .overview:
          VStack(spacing: NexusSpacing.sm) {
            communityInformation(community)
            if !community.membership.isMember {
              CommunitiesStatusView(
                systemImage: "lock.shield",
                title: membershipTitle(community.membership),
                detail: "Состав доступен только участникам сообщества"
              )
            }
          }
          .padding(.horizontal, NexusCommunityProfileMetric.horizontalInset)
        case .members:
          if community.membership.isMember {
            membersPanel
              .padding(
                .horizontal,
                NexusCommunityProfileMetric.horizontalInset
              )
          } else {
            VStack(spacing: NexusSpacing.sm) {
              communityInformation(community)
              CommunitiesStatusView(
                systemImage: "lock.shield",
                title: membershipTitle(community.membership),
                detail: "Состав доступен только участникам сообщества"
              )
            }
            .padding(.horizontal, NexusCommunityProfileMetric.horizontalInset)
          }
        }
      }
    } else if store.loadingDetailIDs.contains(communityID) {
      CommunitiesStatusView(
        systemImage: "person.3.fill",
        title: "Загружаем сообщество",
        detail: "Получаем информацию и список участников",
        showsProgress: true
      )
      .padding(NexusCommunityProfileMetric.horizontalInset)
    } else if store.detailErrors[communityID] == nil {
      CommunitiesStatusView(
        systemImage: "questionmark.folder",
        title: "Сообщество недоступно",
        detail: "Повторите загрузку данных"
      )
      .padding(NexusCommunityProfileMetric.horizontalInset)
    }
  }

  private var communitySectionPicker: some View {
    NexusLiquidCapsule {
      HStack(spacing: 0) {
        ForEach(communityProfileSections) { section in
          Button {
            withAnimation(reduceMotion ? nil : NexusMotion.quick) {
              selectedSection = section
              if section != .members {
                isMemberSearchPresented = false
                memberSearchFocused = false
              }
            }
          } label: {
            Text(section.title)
              .font(.system(size: 14, weight: .medium))
              .tracking(-0.08)
              .foregroundStyle(Color.primary)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
              .background {
                if selectedSection == section {
                  Capsule(style: .continuous)
                    .fill(
                      colorScheme == .dark
                        ? Color.white.opacity(0.14)
                        : Color(red: 237 / 255, green: 237 / 255, blue: 237 / 255)
                    )
                    .padding(3)
                }
              }
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(
            selectedSection == section ? .isSelected : []
          )
        }
      }
    }
    .frame(maxWidth: NexusCommunityProfileMetric.folderWidth)
    .frame(height: NexusCommunityProfileMetric.folderHeight)
    .padding(.horizontal, NexusCommunityProfileMetric.horizontalInset)
    .padding(.bottom, NexusCommunityProfileMetric.folderBottomSpacing)
    .accessibilityLabel("Содержимое сообщества")
  }

  private var community: Community? {
    store.knownCommunity(id: communityID)
  }

  private var communityProfileSections: [CommunityProfileSection] {
    let available = CommunityProfileSection.available(
      for: community?.membership ?? .unknown
    )
    guard available.contains(.members) else { return available }
    // Figma `6965:20376` opens on the member directory; keep the existing
    // overview reachable without presenting unimplemented media tabs.
    return [.members, .overview]
  }

  private var policy: CommunityAccessPolicy {
    store.accessPolicy(communityID: communityID)
  }

  private func communityHeader(_ community: Community) -> some View {
    GeometryReader { proxy in
      ZStack(alignment: .topLeading) {
        if community.kind == .channel {
          NexusProfilePatternBackground(
            color: Color(
              red: 26 / 255,
              green: 27 / 255,
              blue: 27 / 255
            ),
            symbol: "n.circle"
          )
        }

        Button { dismiss() } label: {
          NexusLiquidOrb {
            Image(systemName: "chevron.left")
              .font(.system(size: 20, weight: .semibold))
              .foregroundStyle(
                community.kind == .channel ? Color.white : Color.primary
              )
              .frame(
                width: NexusCommunityProfileMetric.backControl,
                height: NexusCommunityProfileMetric.backControl
              )
          }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel("Назад")
        .offset(x: NexusCommunityProfileMetric.horizontalInset)

        CommunitiesAvatar(
          url: community.avatarURL,
          title: community.title,
          systemImage: community.kind.systemImage,
          size: NexusCommunityProfileMetric.avatar
        )
        .position(
          x: proxy.size.width / 2,
          y: NexusCommunityProfileMetric.avatarTop
            + NexusCommunityProfileMetric.avatar / 2
        )

        VStack(spacing: 0) {
          Text(community.title)
            .font(.system(size: 28, weight: .bold))
            .tracking(0.38)
            .foregroundStyle(
              community.kind == .channel
                ? Color.white
                : (colorScheme == .dark
                  ? Color.primary
                  : Color(red: 0.2, green: 0.2, blue: 0.2))
            )
            .frame(height: 34)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
          Text(communityProfileSubtitle(community))
            .font(.system(size: 15, weight: .medium))
            .tracking(-0.25)
            .foregroundStyle(
              community.kind == .channel
                ? Color.white.opacity(0.68) : Color.secondary
            )
            .frame(height: 20)
            .lineLimit(1)
            .minimumScaleFactor(0.82)
        }
        .frame(width: proxy.size.width)
        .offset(y: NexusCommunityProfileMetric.titleTop)

        communityActions(community)
          .frame(
            width: NexusCommunityProfileMetric.folderWidth,
            height: NexusCommunityProfileMetric.actionHeight
          )
          .offset(
            x: NexusCommunityProfileMetric.horizontalInset,
            y: NexusCommunityProfileMetric.actionTop
          )
      }
    }
    .frame(
      height: dynamicTypeSize.isAccessibilitySize
        ? NexusCommunityProfileMetric.headerHeight + 54
        : NexusCommunityProfileMetric.headerHeight
    )
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .contain)
  }

  private func communityProfileSubtitle(_ community: Community) -> String {
    guard let memberCount = community.memberCount else {
      return community.kind.title
    }
    return community.kind == .channel
      ? "\(memberCount.formatted()) подписчиков"
      : "\(memberCount.formatted()) участников"
  }

  @ViewBuilder
  private func communityActions(_ community: Community) -> some View {
    if community.kind == .channel {
      channelActions(community)
    } else {
    HStack(spacing: NexusCommunityProfileMetric.actionSpacing) {
      if let chatID = community.authoritativeChatID,
        openChatAction != nil
      {
        Button { openChat(chatID) } label: {
          CommunityProfileActionLabel(
            title: community.kind == .channel ? "Канал" : "Чат",
            systemImage: isOpeningChat ? "hourglass" : "message.fill"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isOpeningChat)
        .accessibilityHint("Открывает сообщения сообщества")
      } else {
        Button { selectSection(.overview) } label: {
          CommunityProfileActionLabel(
            title: "Инфо",
            systemImage: "info.circle"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
      }

      secondaryCommunityAction(community)

      if community.membership.isMember {
        Button { presentMemberSearch() } label: {
          CommunityProfileActionLabel(
            title: "Поиск",
            systemImage: "magnifyingglass"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
      } else {
        Button { selectSection(.overview) } label: {
          CommunityProfileActionLabel(
            title: "О группе",
            systemImage: "text.justify.left"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
      }

      Menu { communityManagementMenuItems } label: {
        CommunityProfileActionLabel(
          title: "Ещё",
          systemImage: isRemoving ? "hourglass" : "ellipsis"
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
      .disabled(isRemoving || store.busyCommunityIDs.contains(communityID))
      .accessibilityLabel("Управление сообществом")
    }
    }
  }

  private func channelActions(_ community: Community) -> some View {
    HStack(spacing: NexusCommunityProfileMetric.actionSpacing) {
      if let chatID = community.authoritativeChatID,
        openChatAction != nil
      {
        Button { openChat(chatID) } label: {
          FigmaProfileActionLabel(
            title: "Канал",
            systemImage: isOpeningChat ? "hourglass" : "message.fill"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isOpeningChat)
      } else if community.membership == .notMember {
        Button { joinCommunity(community) } label: {
          FigmaProfileActionLabel(
            title: community.requiresApproval == true ? "Заявка" : "Вступить",
            systemImage: store.busyCommunityIDs.contains(communityID)
              ? "hourglass" : "person.badge.plus"
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.busyCommunityIDs.contains(communityID))
      }

      if community.membership.isMember,
        community.authoritativeChatID != nil,
        store.supportsNotificationMutations
      {
        Button { toggleNotifications(community) } label: {
          FigmaProfileActionLabel(
            title: community.isMuted ? "Включить" : "Без звука",
            systemImage: store.busyCommunityIDs.contains(communityID)
              ? "hourglass"
              : (community.isMuted ? "bell.fill" : "bell.slash.fill")
          )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.busyCommunityIDs.contains(communityID))
      }

      Menu { communityManagementMenuItems } label: {
        FigmaProfileActionLabel(title: "Ещё", systemImage: "ellipsis")
      }
      .buttonStyle(NexusLiquidPressStyle())
      .disabled(isRemoving || store.busyCommunityIDs.contains(communityID))
      .accessibilityLabel("Управление каналом")
    }
  }

  /// Channel information layout measured from Figma frame `6842:11109`.
  /// Production keeps only server-backed information and the latest activity;
  /// unsupported media/gift/file folders are not rendered as fake controls.
  private func channelProfileContent(_ community: Community) -> some View {
    VStack(spacing: 0) {
      channelInformation(community)
      if let lastMessage = normalized(community.lastMessage) {
        channelPostContent(community, lastMessage: lastMessage)
          .padding(.top, 15)
          .transition(.opacity.combined(with: .move(edge: .bottom)))
      }
    }
    .padding(.top, 24)
    .padding(.horizontal, NexusCommunityProfileMetric.horizontalInset)
    .padding(.bottom, 34)
  }

  private func channelInformation(_ community: Community) -> some View {
    CommunityProfileGroupedPanel {
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 2) {
          Text("ссылка для публикации")
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(.primary)
          Text(
            community.isPublic == false
              ? "Закрытый канал"
              : "Ссылка не передана сервером"
          )
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(
            community.isPublic == false
              ? NexusColor.textSecondary
              : NexusCommunityProfileMetric.accent
          )
          .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .accessibilityElement(children: .combine)

        Divider()
          .overlay(NexusColor.separator)
          .padding(.horizontal, 16)

        VStack(alignment: .leading, spacing: 2) {
          Text("описание")
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(.primary)
          Text(confirmedCommunityDescription(community))
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(
              community.description?.trimmingCharacters(
                in: .whitespacesAndNewlines
              ).isEmpty == false
                ? Color.primary : NexusColor.textSecondary
            )
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 77, alignment: .leading)
        .accessibilityElement(children: .combine)
      }
      .frame(minHeight: 136)
    }
  }

  @ViewBuilder
  private func channelPostContent(
    _ community: Community,
    lastMessage: String
  ) -> some View {
    CommunityProfileGroupedPanel {
      if let chatID = community.authoritativeChatID,
        openChatAction != nil
      {
        Button { openChat(chatID) } label: {
          channelLastActivity(community, text: lastMessage)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityHint("Открывает канал")
      } else {
        channelLastActivity(community, text: lastMessage)
          .accessibilityElement(children: .combine)
      }
    }
  }

  private func channelLastActivity(
    _ community: Community,
    text: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: "text.bubble.fill")
          .foregroundStyle(NexusCommunityProfileMetric.accent)
        Text("Последняя активность")
          .font(.system(size: 15, weight: .semibold))
        Spacer(minLength: 8)
        if let date = community.lastMessageAt {
          Text(
            date.formatted(
              date: .abbreviated,
              time: .shortened
            )
          )
          .font(.caption)
          .foregroundStyle(NexusColor.textSecondary)
        }
      }
      Text(text)
        .font(.system(size: 16, weight: .regular))
        .foregroundStyle(.primary)
        .lineLimit(5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(16)
  }

  private func confirmedCommunityDescription(_ community: Community) -> String {
    normalized(community.description) ?? "Описание не передано сервером"
  }

  private func normalized(_ value: String?) -> String? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
      !value.isEmpty
    else { return nil }
    return value
  }

  @ViewBuilder
  private func secondaryCommunityAction(_ community: Community) -> some View {
    if community.membership == .notMember {
      Button { joinCommunity(community) } label: {
        CommunityProfileActionLabel(
          title: community.requiresApproval == true ? "Заявка" : "Вступить",
          systemImage: store.busyCommunityIDs.contains(communityID)
            ? "hourglass" : "person.badge.plus"
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
      .disabled(store.busyCommunityIDs.contains(communityID))
    } else if community.membership == .pending {
      CommunityProfileActionLabel(
        title: "Заявка",
        systemImage: "clock"
      )
      .opacity(0.62)
      .accessibilityLabel("Заявка рассматривается")
    } else if policy.canAddMembers {
      Button { showsAddMember = true } label: {
        CommunityProfileActionLabel(
          title: "Добавить",
          systemImage: "person.badge.plus"
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
    } else if policy.canCreateInvites {
      Button { showsManagement = true } label: {
        CommunityProfileActionLabel(
          title: "Заявки",
          systemImage: "person.badge.key"
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
    } else if policy.canEditCommunity,
      community.isPublic != nil,
      community.requiresApproval != nil
    {
      Button { showsEditCommunity = true } label: {
        CommunityProfileActionLabel(
          title: "Изменить",
          systemImage: "pencil"
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
    } else {
      Button { selectSection(.members) } label: {
        CommunityProfileActionLabel(
          title: "Участники",
          systemImage: "person.2"
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
      .disabled(!community.membership.isMember)
    }
  }

  @ViewBuilder
  private var communityManagementMenuItems: some View {
    Button { selectSection(.overview) } label: {
      Label("О сообществе", systemImage: "info.circle")
    }
    if community?.membership.isMember == true {
      Button { selectSection(.members) } label: {
        Label("Участники", systemImage: "person.2")
      }
    }
    if policy.canEditCommunity,
      community?.isPublic != nil,
      community?.requiresApproval != nil
    {
      Button { showsEditCommunity = true } label: {
        Label("Изменить", systemImage: "pencil")
      }
    }
    if policy.canCreateInvites {
      Button { showsManagement = true } label: {
        Label(
          "Приглашения и заявки",
          systemImage: "person.badge.key.fill"
        )
      }
    }
    if policy.canAddMembers {
      Button { showsAddMember = true } label: {
        Label("Добавить участника", systemImage: "person.badge.plus")
      }
    }
    if policy.canLeaveCommunity || policy.canDeleteForEveryone {
      Divider()
    }
    if policy.canLeaveCommunity {
      Button(role: .destructive) {
        pendingRemovalMode = .leave
      } label: {
        Label(
          community?.kind == .channel ? "Отписаться" : "Покинуть группу",
          systemImage: "rectangle.portrait.and.arrow.right"
        )
      }
    }
    if policy.canDeleteForEveryone {
      Button(role: .destructive) {
        pendingRemovalMode = .deleteForEveryone
      } label: {
        Label(
          community?.kind == .channel
            ? "Удалить канал у всех" : "Удалить группу у всех",
          systemImage: "trash.fill"
        )
      }
    }
  }

  private func selectSection(_ section: CommunityProfileSection) {
    withAnimation(reduceMotion ? nil : NexusMotion.quick) {
      selectedSection = section
      if section != .members {
        isMemberSearchPresented = false
        memberSearchFocused = false
      }
    }
  }

  private func presentMemberSearch() {
    guard community?.membership.isMember == true else { return }
    withAnimation(reduceMotion ? nil : NexusMotion.quick) {
      selectedSection = .members
      isMemberSearchPresented = true
    }
    Task { @MainActor in
      await Task.yield()
      memberSearchFocused = true
    }
  }

  private func joinCommunity(_ community: Community) {
    guard community.membership == .notMember,
      !store.busyCommunityIDs.contains(communityID)
    else { return }
    let result = CommunitySearchResult(
      id: community.id,
      kind: community.kind,
      title: community.title,
      avatarURL: community.avatarURL,
      memberCount: community.memberCount ?? 0,
      membership: .notMember,
      requiresApproval: community.requiresApproval
    )
    Task { await store.join(result) }
  }

  private func openChat(_ chatID: String) {
    guard let openChatAction, !isOpeningChat else { return }
    isOpeningChat = true
    openChatError = nil
    Task { @MainActor in
      defer { isOpeningChat = false }
      do {
        try await openChatAction(chatID)
      } catch {
        openChatError = communitiesUserFacingMessage(for: error)
      }
    }
  }

  private func toggleNotifications(_ community: Community) {
    guard store.supportsNotificationMutations,
      community.membership.isMember,
      !store.busyCommunityIDs.contains(communityID)
    else { return }

    openChatError = nil
    Task { @MainActor in
      let succeeded = await store.setCommunityNotifications(
        id: communityID,
        enabled: community.isMuted
      )
      if !succeeded {
        openChatError =
          store.errorMessage ?? "Сервер отклонил изменение уведомлений."
      }
    }
  }

  private var removalTitle: String {
    guard let community, let pendingRemovalMode else {
      return "Покинуть сообщество?"
    }
    if pendingRemovalMode == .deleteForEveryone {
      return community.kind == .channel
        ? "Удалить канал у всех?" : "Удалить группу у всех?"
    }
    return community.kind == .channel
      ? "Отписаться от канала?" : "Покинуть группу?"
  }

  private var removalMessage: String {
    guard let community, let pendingRemovalMode else { return "" }
    if pendingRemovalMode == .deleteForEveryone {
      return community.kind == .channel
        ? "Канал и его сообщения будут удалены для всех подписчиков. Это действие нельзя отменить."
        : "Группа и её сообщения будут удалены для всех участников. Это действие нельзя отменить."
    }
    if policy.actorRole == .owner {
      return
        "После выхода сервер передаст владение другому участнику. Сообщество исчезнет из вашего списка."
    }
    return community.kind == .channel
      ? "Канал исчезнет из вашего списка, и новые публикации больше не будут приходить."
      : "Вы перестанете получать сообщения этой группы."
  }

  private func removalConfirmationTitle(_ mode: CommunityRemovalMode) -> String {
    if mode == .deleteForEveryone { return "Удалить у всех" }
    return community?.kind == .channel ? "Отписаться" : "Покинуть"
  }

  private func removeCommunity(_ mode: CommunityRemovalMode) {
    guard !isRemoving else { return }
    isRemoving = true
    Task { @MainActor in
      defer { isRemoving = false }
      if await store.removeCommunity(id: communityID, mode: mode) {
        dismiss()
      }
    }
  }

  private func communityInformation(_ community: Community) -> some View {
    VStack(spacing: NexusSpacing.sm) {
      if let description = community.description,
        !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        CommunityProfileGroupedPanel {
          Text(description)
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(NexusSpacing.md)
        }
      }

      CommunityProfileGroupedPanel {
        VStack(spacing: 0) {
          CommunitiesInformationRow(
            title: "Доступ",
            systemImage: policyIcon(community.isPublic),
            value: visibilityTitle(community.isPublic)
          )
          Divider().overlay(NexusColor.separator)
          CommunitiesInformationRow(
            title: "Вступление",
            systemImage: approvalIcon(community.requiresApproval),
            value: approvalTitle(community.requiresApproval)
          )
          if let role = community.membership.role {
            Divider().overlay(NexusColor.separator)
            CommunitiesInformationRow(
              title: "Ваша роль",
              systemImage: "person.badge.shield.checkmark",
              value: role.title
            )
          }
        }
        .padding(.horizontal, NexusSpacing.md)
      }
    }
  }

  private func policyIcon(_ value: Bool?) -> String {
    switch value {
    case true: "globe"
    case false: "lock.fill"
    case nil: "questionmark.circle"
    }
  }

  private func visibilityTitle(_ value: Bool?) -> String {
    switch value {
    case true: "Публичный"
    case false: "Закрытый"
    case nil: "Не указан"
    }
  }

  private func approvalIcon(_ value: Bool?) -> String {
    switch value {
    case true: "person.badge.clock"
    case false: "person.badge.plus"
    case nil: "questionmark.circle"
    }
  }

  private func approvalTitle(_ value: Bool?) -> String {
    switch value {
    case true: "После одобрения"
    case false: "Без одобрения"
    case nil: "Не указано"
    }
  }

  @ViewBuilder
  private var membersPanel: some View {
    let snapshot = CommunityMemberDirectorySnapshot(
      members: store.members(communityID: communityID),
      currentUserID: store.currentUserID,
      query: memberQuery
    )
    let orderedMembers = snapshot.orderedMembers
    let visibleMembers = snapshot.visibleMembers
    let lastVisibleMemberID = visibleMembers.last?.id

    CommunityProfileGroupedPanel {
      LazyVStack(alignment: .leading, spacing: 0) {
        if policy.canAddMembers {
          Button { showsAddMember = true } label: {
            HStack(spacing: 10) {
              Image(systemName: "person.badge.plus")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(NexusCommunityProfileMetric.accent)
                .frame(width: NexusCommunityProfileMetric.memberAvatar)
              Text("Добавить участников")
                .font(.system(size: 17, weight: .medium))
                .tracking(-0.43)
                .frame(height: 22)
                .foregroundStyle(.primary)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, NexusSpacing.md)
            .frame(height: NexusCommunityProfileMetric.memberRowHeight)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityHint("Открывает выбор участников")

          if !orderedMembers.isEmpty
            || store.loadingDetailIDs.contains(communityID)
          {
            addMemberDivider
          }
        }

        if policy.actorRole == .owner,
          orderedMembers.contains(where: { $0.role == .member })
        {
          Label(
            "Назначение администраторов недоступно без подтверждённой сервером схемы прав.",
            systemImage: "lock.shield.fill"
          )
          .font(.caption)
          .foregroundStyle(NexusColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityLabel(
            "Назначение администраторов недоступно: сервер не передал схему прав."
          )
          .padding(NexusSpacing.sm)

          memberDivider
        }

        if isMemberSearchPresented || orderedMembers.count > 8 {
          NexusInputField(
            "Найти участника",
            systemImage: "magnifyingglass",
            text: $memberQuery
          ) {
            if !memberQuery.isEmpty {
              Button {
                memberQuery = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
                  .foregroundStyle(NexusColor.textSecondary)
                  .frame(
                    width: NexusControlMetric.minimumTouch,
                    height: NexusControlMetric.minimumTouch
                  )
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Очистить поиск участников")
            }
          }
          .focused($memberSearchFocused)
          .submitLabel(.search)
          .padding(NexusSpacing.sm)

          if !orderedMembers.isEmpty {
            memberDivider
          }
        }

        if store.loadingDetailIDs.contains(communityID),
          orderedMembers.isEmpty
        {
          ProgressView("Загружаем участников").tint(NexusColor.loadingIndicator)
            .frame(maxWidth: .infinity)
            .padding(.vertical, NexusSpacing.lg)
        } else if visibleMembers.isEmpty {
          Text(
            memberQuery.trimmingCharacters(
              in: .whitespacesAndNewlines
            ).isEmpty
              ? "Участников пока нет"
              : "Участники не найдены"
          )
          .font(.subheadline)
          .foregroundStyle(NexusColor.textSecondary)
          .frame(maxWidth: .infinity)
          .padding(.vertical, NexusSpacing.lg)
        } else {
          ForEach(visibleMembers) { member in
            CommunityMemberRow(
              member: member,
              isCurrentUser: member.userID == store.currentUserID,
              isBusy: store.busyUserIDs.contains(member.userID),
              actions: memberActions(for: member)
            ) { action in
              pendingMemberAction = PendingMemberAction(
                member: member,
                mutation: action
              )
            }
            if member.id != lastVisibleMemberID {
              memberDivider
            }
          }
        }
      }
    }
  }

  private var memberDivider: some View {
    Divider()
      .overlay(NexusColor.separator)
      .padding(.leading, NexusCommunityProfileMetric.memberTextLeading)
      .padding(.trailing, NexusCommunityProfileMetric.memberTextTrailing)
      .accessibilityHidden(true)
  }

  /// The add-member row uses a wider leading image slot than avatar rows in
  /// Figma, so its separator is measured independently (`90...358` on the
  /// 402 pt reference frame).
  private var addMemberDivider: some View {
    Divider()
      .overlay(NexusColor.separator)
      .padding(.leading, NexusCommunityProfileMetric.addMemberTextLeading)
      .padding(.trailing, NexusCommunityProfileMetric.addMemberTextTrailing)
      .accessibilityHidden(true)
  }

  private func memberActions(
    for member: CommunityMember
  ) -> [CommunityMemberMutation] {
    var actions: [CommunityMemberMutation] = []
    if store.allows(
      .demoteToMember,
      target: member,
      communityID: communityID
    ) {
      actions.append(.demoteToMember)
    }
    if store.allows(.remove, target: member, communityID: communityID) {
      actions.append(.remove)
    }
    return actions
  }

  @ViewBuilder
  private func membershipBadge(_ membership: CommunityMembership) -> some View {
    Label(membershipTitle(membership), systemImage: membershipIcon(membership))
      .font(.caption.weight(.semibold))
      .foregroundStyle(membershipColor(membership))
      .padding(.horizontal, NexusSpacing.sm)
      .padding(.vertical, 6)
      .background(membershipColor(membership).opacity(0.12), in: Capsule())
  }

  private func membershipTitle(_ membership: CommunityMembership) -> String {
    switch membership {
    case .member(let role): role.title
    case .notMember: "Вы не участник"
    case .pending: "Заявка рассматривается"
    case .unknown: "Статус участия неизвестен"
    }
  }

  private func membershipIcon(_ membership: CommunityMembership) -> String {
    switch membership {
    case .member: "checkmark.seal.fill"
    case .notMember: "person.badge.minus"
    case .pending: "clock.fill"
    case .unknown: "questionmark.circle"
    }
  }

  private func membershipColor(_ membership: CommunityMembership) -> Color {
    switch membership {
    case .member: NexusColor.success
    case .pending: NexusColor.warning
    case .notMember, .unknown: NexusColor.textSecondary
    }
  }
}

private struct EditCommunityView: View {
  @Environment(\.dismiss) private var dismiss
  @Bindable var store: NexusCommunitiesStore
  let community: Community

  @State private var title: String
  @State private var description: String
  @State private var isPublic: Bool
  @State private var requiresApproval: Bool
  @State private var isSubmitting = false

  init(store: NexusCommunitiesStore, community: Community) {
    self.store = store
    self.community = community
    _title = State(initialValue: community.title)
    _description = State(initialValue: community.description ?? "")
    _isPublic = State(initialValue: community.isPublic ?? false)
    _requiresApproval = State(initialValue: community.requiresApproval ?? false)
  }

  var body: some View {
    NavigationStack {
      ZStack {
        NexusAmbientBackground()
        ScrollView {
          VStack(spacing: NexusSpacing.md) {
            if let message = store.errorMessage {
              CommunitiesFeedbackBanner(
                message: message,
                tone: .error,
                dismiss: store.dismissMessages
              )
            }
            NexusInputField(
              community.kind == .channel
                ? "Название канала" : "Название группы",
              systemImage: "textformat",
              text: $title
            )
            .onChange(of: title) { _, value in
              if value.count > CommunityEditDraft.maximumTitleLength {
                title = String(
                  value.prefix(
                    CommunityEditDraft.maximumTitleLength
                  )
                )
              }
            }

            CommunitiesPanel {
              VStack(alignment: .leading, spacing: NexusSpacing.xs) {
                HStack {
                  Label("Описание", systemImage: "text.alignleft")
                    .font(.subheadline.weight(.semibold))
                  Spacer()
                  Text(
                    "\(description.count)/\(CommunityEditDraft.maximumDescriptionLength)"
                  )
                  .font(.caption.monospacedDigit())
                  .foregroundStyle(NexusColor.textSecondary)
                }
                TextEditor(text: $description)
                  .frame(minHeight: 120)
                  .scrollContentBackground(.hidden)
                  .padding(NexusSpacing.xs)
                  .background(
                    Color.black.opacity(0.16),
                    in: RoundedRectangle(
                      cornerRadius: NexusRadius.control,
                      style: .continuous
                    )
                  )
                  .onChange(of: description) { _, value in
                    if value.count
                      > CommunityEditDraft.maximumDescriptionLength
                    {
                      description = String(
                        value.prefix(
                          CommunityEditDraft
                            .maximumDescriptionLength
                        )
                      )
                    }
                  }
              }
            }

            CommunitiesPanel {
              VStack(spacing: 0) {
                CommunitiesToggleRow(
                  title: "Публичное сообщество",
                  detail: "Можно найти через серверный поиск",
                  systemImage: "globe",
                  isOn: $isPublic
                )
                Divider().overlay(NexusColor.separator)
                CommunitiesToggleRow(
                  title: "Одобрять вступление",
                  detail: "Новые участники попадут в список заявок",
                  systemImage: "person.badge.clock",
                  isOn: $requiresApproval
                )
              }
            }
            .disabled(!privacyPolicyIsConfirmed)

            if !privacyPolicyIsConfirmed {
              Label(
                "Сервер не передал текущие настройки доступа. Сохранение отключено, чтобы не заменить их догадкой.",
                systemImage: "exclamationmark.shield.fill"
              )
              .font(.footnote)
              .foregroundStyle(NexusColor.warning)
              .frame(maxWidth: .infinity, alignment: .leading)
              .accessibilityLabel(
                "Настройки доступа неизвестны. Сохранение отключено."
              )
            }

            NexusGlassButton(
              prominence: .prominent,
              isLoading: isSubmitting,
              action: submit
            ) {
              Label("Сохранить", systemImage: "checkmark.circle.fill")
            }
            .disabled(!canSubmit || isSubmitting)
          }
          .frame(maxWidth: 620)
          .frame(maxWidth: .infinity)
          .padding(NexusSpacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
      }
      .navigationTitle("Изменить \(community.kind.title.lowercased())")
      .modifier(CommunitiesInlineNavigationTitle())
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Отмена") { dismiss() }
            .disabled(isSubmitting)
        }
      }
    }
    .presentationDetents([.large])
  }

  private var canSubmit: Bool {
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return privacyPolicyIsConfirmed
      && !cleanTitle.isEmpty
      && cleanTitle.count <= CommunityEditDraft.maximumTitleLength
      && description.count <= CommunityEditDraft.maximumDescriptionLength
  }

  private var privacyPolicyIsConfirmed: Bool {
    community.isPublic != nil && community.requiresApproval != nil
  }

  private func submit() {
    guard canSubmit, !isSubmitting else { return }
    isSubmitting = true
    Task { @MainActor in
      defer { isSubmitting = false }
      if await store.editCommunity(
        id: community.id,
        draft: CommunityEditDraft(
          title: title,
          description: description,
          isPublic: isPublic,
          requiresApproval: requiresApproval
        )
      ) {
        dismiss()
      }
    }
  }
}

private enum CommunityManagementSection: String, CaseIterable, Identifiable {
  case invites
  case requests

  var id: Self { self }
  var title: String {
    switch self {
    case .invites: "Приглашения"
    case .requests: "Заявки"
    }
  }
}

private struct CommunityManagementView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Bindable var store: NexusCommunitiesStore
  let communityID: String
  let kind: CommunityKind

  @State private var section = CommunityManagementSection.invites
  @State private var pendingRevoke: CommunityInvite?
  @Namespace private var managementSectionNamespace

  var body: some View {
    NavigationStack {
      ZStack {
        NexusAmbientBackground()
        ScrollView {
          LazyVStack(spacing: NexusSpacing.md) {
            managementSectionPicker

            if let message = store.errorMessage {
              CommunitiesFeedbackBanner(
                message: message,
                tone: .error,
                dismiss: store.dismissMessages
              )
            } else if let message = store.noticeMessage {
              CommunitiesFeedbackBanner(
                message: message,
                tone: .success,
                dismiss: store.dismissMessages
              )
            }

            switch section {
            case .invites: invitesContent
            case .requests: requestsContent
            }
          }
          .frame(maxWidth: 680)
          .frame(maxWidth: .infinity)
          .padding(NexusSpacing.md)
        }
      }
      .navigationTitle("Управление")
      .modifier(CommunitiesInlineNavigationTitle())
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Готово") { dismiss() }
        }
      }
    }
    .presentationDetents([.large])
    .task {
      async let invites: Void = store.loadInvites(
        communityID: communityID
      )
      async let requests: Void = store.loadJoinRequests(
        communityID: communityID
      )
      _ = await (invites, requests)
    }
    .confirmationDialog(
      "Отозвать ссылку?",
      isPresented: Binding(
        get: { pendingRevoke != nil },
        set: { if !$0 { pendingRevoke = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let pendingRevoke {
        Button("Отозвать", role: .destructive) {
          let invite = pendingRevoke
          self.pendingRevoke = nil
          Task {
            await store.revokeInvite(
              communityID: communityID,
              code: invite.code
            )
          }
        }
      }
      Button("Отмена", role: .cancel) { pendingRevoke = nil }
    } message: {
      Text("После отзыва вступить по этой ссылке будет нельзя.")
    }
  }

  private var managementSectionPicker: some View {
    NexusGlassSurface(cornerRadius: NexusRadius.control) {
      HStack(spacing: NexusSpacing.xxs) {
        ForEach(CommunityManagementSection.allCases) { value in
          let isSelected = section == value
          Button {
            withAnimation(reduceMotion ? nil : NexusMotion.quick) {
              section = value
            }
          } label: {
            Text(value.title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(
                isSelected
                  ? Color.white : NexusColor.textSecondary
              )
              .frame(maxWidth: .infinity)
              .frame(minHeight: 42)
              .background {
                if isSelected {
                  Capsule()
                    .fill(
                      LinearGradient(
                        colors: [
                          NexusColor.electricBlue,
                          NexusColor.violet.opacity(0.86),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                      )
                    )
                    .matchedGeometryEffect(
                      id: "community-management-section",
                      in: managementSectionNamespace
                    )
                }
              }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(value.title)
          .accessibilityValue(isSelected ? "Выбрано" : "")
          .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
      }
      .padding(5)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Раздел управления")
  }

  @ViewBuilder
  private var invitesContent: some View {
    NexusGlassButton(
      prominence: .prominent,
      isLoading: store.creatingInviteIDs.contains(communityID)
    ) {
      Task { await store.createInvite(communityID: communityID) }
    } label: {
      Label("Создать ссылку на 7 дней", systemImage: "link.badge.plus")
    }

    if let error = store.inviteManagementError(communityID: communityID) {
      CommunitiesFeedbackBanner(
        message: error,
        tone: .error,
        actionTitle: "Повторить",
        action: {
          Task { await store.loadInvites(communityID: communityID) }
        }
      )
    }

    if store.loadingInviteIDs.contains(communityID), invites.isEmpty {
      CommunitiesStatusView(
        systemImage: "link",
        title: "Загружаем приглашения",
        detail: "Получаем активные ссылки с сервера",
        showsProgress: true
      )
    } else if invites.isEmpty {
      CommunitiesStatusView(
        systemImage: "link.badge.plus",
        title: "Приглашений пока нет",
        detail: "Создайте ссылку и отправьте её будущим участникам"
      )
    } else {
      ForEach(invites) { invite in
        inviteCard(invite)
      }
    }
  }

  private var invites: [CommunityInvite] {
    store.invitesByCommunity[communityID] ?? []
  }

  private func inviteCard(_ invite: CommunityInvite) -> some View {
    CommunitiesPanel(cornerRadius: NexusRadius.control) {
      VStack(alignment: .leading, spacing: NexusSpacing.sm) {
        HStack(spacing: NexusSpacing.sm) {
          Image(systemName: invite.isActive ? "key.fill" : "key.slash.fill")
            .foregroundStyle(
              invite.isActive
                ? NexusColor.electricBlue : NexusColor.textSecondary
            )
          Text(invite.code)
            .font(.subheadline.weight(.semibold).monospaced())
            .lineLimit(1)
            .textSelection(.enabled)
          Spacer(minLength: 0)
          Text(invite.isActive ? "Активна" : "Неактивна")
            .font(.caption.weight(.semibold))
            .foregroundStyle(
              invite.isActive
                ? NexusColor.success : NexusColor.textSecondary
            )
        }
        if let link = invite.link {
          Text(link)
            .font(.caption)
            .foregroundStyle(NexusColor.textSecondary)
            .lineLimit(2)
            .textSelection(.enabled)
        }
        if let expiresAt = invite.expiresAt {
          Label {
            Text(expiresAt, style: .relative)
          } icon: {
            Image(systemName: "clock")
          }
          .font(.caption)
          .foregroundStyle(NexusColor.textSecondary)
        }
        HStack(spacing: NexusSpacing.sm) {
          ShareLink(item: invite.link ?? invite.code) {
            Label("Поделиться", systemImage: "square.and.arrow.up")
          }
          .buttonStyle(.bordered)
          if invite.isActive {
            Button(role: .destructive) {
              pendingRevoke = invite
            } label: {
              if store.isInviteBusy(
                communityID: communityID,
                code: invite.code
              ) {
                ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
              } else {
                Label("Отозвать", systemImage: "xmark.circle")
              }
            }
            .buttonStyle(.bordered)
            .disabled(
              store.isInviteBusy(
                communityID: communityID,
                code: invite.code
              )
            )
          }
        }
      }
    }
  }

  @ViewBuilder
  private var requestsContent: some View {
    if let error = store.joinRequestManagementError(
      communityID: communityID
    ) {
      CommunitiesFeedbackBanner(
        message: error,
        tone: .error,
        actionTitle: "Повторить",
        action: {
          Task {
            await store.loadJoinRequests(communityID: communityID)
          }
        }
      )
    }

    if store.loadingJoinRequestIDs.contains(communityID), requests.isEmpty {
      CommunitiesStatusView(
        systemImage: "person.badge.clock",
        title: "Загружаем заявки",
        detail: "Проверяем очередь вступления на сервере",
        showsProgress: true
      )
    } else if requests.isEmpty {
      CommunitiesStatusView(
        systemImage: "tray",
        title: "Нет ожидающих заявок",
        detail: "Новые запросы на вступление появятся здесь"
      )
    } else {
      ForEach(requests) { request in
        joinRequestCard(request)
      }
    }
  }

  private var requests: [CommunityJoinRequest] {
    store.joinRequestsByCommunity[communityID] ?? []
  }

  private func joinRequestCard(_ request: CommunityJoinRequest) -> some View {
    CommunitiesPanel(cornerRadius: NexusRadius.control) {
      HStack(spacing: NexusSpacing.sm) {
        CommunitiesAvatar(
          url: request.avatarURL,
          title: request.resolvedName,
          systemImage: "person.fill",
          size: 48
        )
        VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
          Text(request.resolvedName)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
          if !request.username.isEmpty {
            Text("@\(request.username)")
              .font(.caption)
              .foregroundStyle(NexusColor.textSecondary)
          }
          if let code = request.inviteCode {
            Text("По коду \(code)")
              .font(.caption2)
              .foregroundStyle(NexusColor.textSecondary)
          }
        }
        Spacer(minLength: 0)
        if store.isJoinRequestBusy(
          communityID: communityID,
          userID: request.userID
        ) {
          ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
        } else {
          Button(role: .destructive) {
            decide(request, approve: false)
          } label: {
            Image(systemName: "xmark")
              .frame(
                width: NexusControlMetric.minimumTouch,
                height: NexusControlMetric.minimumTouch
              )
          }
          .buttonStyle(.bordered)
          .accessibilityLabel("Отклонить заявку")
          Button {
            decide(request, approve: true)
          } label: {
            Image(systemName: "checkmark")
              .frame(
                width: NexusControlMetric.minimumTouch,
                height: NexusControlMetric.minimumTouch
              )
          }
          .buttonStyle(.borderedProminent)
          .tint(NexusColor.success)
          .accessibilityLabel("Одобрить заявку")
        }
      }
    }
  }

  private func decide(_ request: CommunityJoinRequest, approve: Bool) {
    Task {
      await store.decideJoinRequest(
        communityID: communityID,
        request: request,
        approve: approve
      )
    }
  }

  private func refreshSelectedSection() async {
    switch section {
    case .invites:
      await store.loadInvites(communityID: communityID)
    case .requests:
      await store.loadJoinRequests(communityID: communityID)
    }
  }
}

private struct PendingMemberAction: Identifiable {
  let id = UUID()
  let member: CommunityMember
  let mutation: CommunityMemberMutation

  var title: String {
    switch mutation {
    case .promoteToAdmin: "Назначить администратора?"
    case .demoteToMember: "Снять администратора?"
    case .remove: "Удалить участника?"
    }
  }

  var confirmationTitle: String {
    switch mutation {
    case .promoteToAdmin: "Назначить"
    case .demoteToMember: "Снять роль"
    case .remove: "Удалить"
    }
  }

  var message: String {
    switch mutation {
    case .promoteToAdmin:
      "\(member.resolvedName) получит стандартные права администратора."
    case .demoteToMember:
      "\(member.resolvedName) станет обычным участником."
    case .remove:
      "\(member.resolvedName) будет удалён из сообщества."
    }
  }

  var isDestructive: Bool {
    if case .remove = mutation { return true }
    return false
  }
}

private struct CommunityMemberRow: View {
  let member: CommunityMember
  let isCurrentUser: Bool
  let isBusy: Bool
  let actions: [CommunityMemberMutation]
  let selectAction: (CommunityMemberMutation) -> Void

  var body: some View {
    HStack(spacing: 10) {
      CommunitiesAvatar(
        url: member.avatarURL,
        title: member.resolvedName,
        systemImage: "person.fill",
        isOnline: member.isOnline,
        size: NexusCommunityProfileMetric.memberAvatar
      )
      VStack(alignment: .leading, spacing: -2.5) {
        Text(member.resolvedName)
          .font(.system(size: 17, weight: .medium))
          .tracking(-0.43)
          .frame(height: 22, alignment: .leading)
          .lineLimit(1)
        HStack(spacing: 6) {
          if member.isOnline {
            Text("В сети")
              .foregroundStyle(NexusCommunityProfileMetric.accent)
          } else if !member.username.isEmpty {
            Text("@\(member.username)")
              .foregroundStyle(NexusColor.textSecondary)
          }
          if let visibleRoleTitle {
            Text(visibleRoleTitle)
              .foregroundStyle(roleColor)
          }
          if let customTitle = member.customTitle,
            !customTitle.isEmpty
          {
            Text(customTitle)
              .foregroundStyle(roleColor)
          }
        }
        .font(.system(size: 13, weight: .regular))
        .tracking(-0.08)
        .frame(height: 20)
        .lineLimit(1)
      }
      Spacer(minLength: 0)
      if isBusy {
        ProgressView().tint(NexusColor.loadingIndicator)
          .controlSize(.small)
          .accessibilityLabel("Обновляем участника")
      } else if !actions.isEmpty {
        Menu {
          ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
            Button(role: action.isRemoval ? .destructive : nil) {
              selectAction(action)
            } label: {
              Label(action.title, systemImage: action.systemImage)
            }
          }
        } label: {
          Image(systemName: "ellipsis.circle")
            .font(.title3)
            .frame(
              width: NexusControlMetric.minimumTouch,
              height: NexusControlMetric.minimumTouch
            )
        }
        .accessibilityLabel("Действия с участником")
      }
    }
    .padding(.horizontal, NexusSpacing.md)
    .frame(minHeight: NexusCommunityProfileMetric.memberRowHeight)
    .contentShape(Rectangle())
    .accessibilityElement(children: actions.isEmpty ? .combine : .contain)
    .accessibilityLabel(memberAccessibilityLabel)
  }

  private var memberAccessibilityLabel: String {
    var values = [member.resolvedName]
    if isCurrentUser { values.append("это вы") }
    if member.isOnline { values.append("в сети") }
    if !member.username.isEmpty { values.append("@\(member.username)") }
    values.append(member.role.title)
    if let customTitle = member.customTitle, !customTitle.isEmpty {
      values.append(customTitle)
    }
    return values.joined(separator: ", ")
  }

  private var roleColor: Color {
    switch member.role {
    case .owner: NexusColor.warning
    case .admin: NexusColor.cyan
    case .member, .unknown: NexusColor.textSecondary
    }
  }

  /// Regular membership is implicit in the directory and is not repeated on
  /// every row in the Figma component. Elevated roles remain visible because
  /// they affect the permission-gated actions available from the row menu.
  private var visibleRoleTitle: String? {
    switch member.role {
    case .owner, .admin: member.role.title
    case .member, .unknown: nil
    }
  }
}

extension CommunityMemberMutation {
  fileprivate var title: String {
    switch self {
    case .promoteToAdmin: "Назначить администратором"
    case .demoteToMember: "Сделать участником"
    case .remove: "Удалить из сообщества"
    }
  }

  fileprivate var systemImage: String {
    switch self {
    case .promoteToAdmin: "person.badge.shield.checkmark"
    case .demoteToMember: "person.fill"
    case .remove: "person.crop.circle.badge.minus"
    }
  }

  fileprivate var isRemoval: Bool {
    if case .remove = self { return true }
    return false
  }
}

private struct CommunitiesGlassModalHeader: View {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  let title: String
  let cancel: () -> Void
  let done: () -> Void
  var doneDisabled = false

  var body: some View {
    ZStack {
      HStack(spacing: 12) {
        glassTextButton("Отмена", action: cancel)
        Spacer(minLength: 84)
        glassTextButton("Готово", action: done)
          .disabled(doneDisabled)
          .opacity(doneDisabled ? 0.48 : 1)
      }

      Text(title)
        .font(.headline)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        .minimumScaleFactor(0.72)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 102)
        .allowsHitTesting(false)
        .accessibilityAddTraits(.isHeader)
    }
    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 66 : 54)
    .padding(.horizontal, 16)
    .padding(.vertical, 6)
  }

  private func glassTextButton(
    _ title: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      NexusLiquidCapsule {
        Text(title)
          .font(.body.weight(.medium))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 16)
          .frame(minWidth: 88, minHeight: 44)
      }
    }
    .buttonStyle(NexusLiquidPressStyle())
  }
}

private struct CommunitiesGlassTextField<Accessory: View>: View {
  let title: String
  let systemImage: String
  @Binding var text: String
  let kind: NexusInputKind
  let accessory: Accessory

  init(
    title: String,
    systemImage: String,
    text: Binding<String>,
    kind: NexusInputKind = .standard,
    @ViewBuilder accessory: () -> Accessory
  ) {
    self.title = title
    self.systemImage = systemImage
    _text = text
    self.kind = kind
    self.accessory = accessory()
  }

  var body: some View {
    NexusLiquidPanel(cornerRadius: 22) {
      HStack(spacing: 12) {
        Image(systemName: systemImage)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(NexusColor.electricBlue)
          .frame(width: 24)
          .accessibilityHidden(true)
        configuredField
          .frame(minHeight: 48)
        accessory
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 4)
    }
  }

  @ViewBuilder
  private var configuredField: some View {
    #if os(iOS)
      switch kind {
      case .username:
        baseField
          .keyboardType(.asciiCapable)
          .textContentType(.username)
          .textInputAutocapitalization(.never)
      case .displayName:
        baseField
          .textContentType(.name)
          .textInputAutocapitalization(.words)
      case .email:
        baseField
          .keyboardType(.emailAddress)
          .textContentType(.emailAddress)
          .textInputAutocapitalization(.never)
      case .oneTimeCode:
        baseField
          .keyboardType(.numberPad)
          .textContentType(.oneTimeCode)
      case .standard:
        baseField
      }
    #else
      baseField
    #endif
  }

  private var baseField: some View {
    TextField(title, text: $text)
      .autocorrectionDisabled()
  }
}

private extension CommunitiesGlassTextField where Accessory == EmptyView {
  init(
    title: String,
    systemImage: String,
    text: Binding<String>,
    kind: NexusInputKind = .standard
  ) {
    self.init(
      title: title,
      systemImage: systemImage,
      text: text,
      kind: kind,
      accessory: { EmptyView() }
    )
  }
}

struct AddContactView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @Bindable var store: NexusCommunitiesStore
  @State private var query = ""
  @FocusState private var searchFocused: Bool

  var body: some View {
    NavigationStack {
      ZStack {
        canvasBackground.ignoresSafeArea()
        VStack(spacing: 0) {
          modalHeader

          ScrollView {
            LazyVStack(spacing: NexusSpacing.sm) {
              searchField

              if let message = store.errorMessage,
                searchPresentation != .failure
              {
                CommunitiesFeedbackBanner(
                  message: message,
                  tone: .error,
                  dismiss: store.dismissMessages
                )
              } else if let message = store.noticeMessage,
                !store.userSearchResults.isEmpty
              {
                CommunitiesFeedbackBanner(
                  message: message,
                  tone: .success,
                  dismiss: store.dismissMessages
                )
              }

              searchContent
                .id(searchPresentation)
                .transition(searchTransition)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, NexusSpacing.md)
            .padding(.top, NexusSpacing.xxs)
            .padding(.bottom, NexusSpacing.xl)
          }
          .scrollDismissesKeyboard(.interactively)
        }
      }
      .modifier(CommunitiesHiddenNavigationBar())
    }
    .onAppear {
      store.clearUserSearch()
      store.dismissMessages()
      Task { @MainActor in
        await Task.yield()
        searchFocused = true
      }
    }
    .onChange(of: query) { oldValue, value in
      if oldValue != value { store.dismissMessages() }
      store.searchUsers(value)
    }
    .onDisappear {
      store.clearUserSearch()
      store.dismissMessages()
    }
    .animation(
      NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
      value: searchPresentation
    )
    .animation(
      NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
      value: store.userSearchResults.map(\.id)
    )
  }

  private var modalHeader: some View {
    ZStack {
      HStack {
        Button { dismiss() } label: {
          NexusLiquidOrb {
            Image(systemName: "xmark")
              .font(.system(size: 20, weight: .medium))
              .frame(
                width: NexusControlMetric.iconButton,
                height: NexusControlMetric.iconButton
              )
              .contentShape(Circle())
          }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel("Закрыть")
        .accessibilityIdentifier("add-contact-close")

        Spacer(minLength: 0)
      }

      Text("Добавить контакт")
        .font(.title3.weight(.semibold))
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        .minimumScaleFactor(0.78)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 72)
        .allowsHitTesting(false)
        .accessibilityAddTraits(.isHeader)
    }
    .padding(.horizontal, NexusSpacing.md)
    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 76 : 68)
  }

  private var searchField: some View {
    NexusLiquidCapsule(isInteractive: true) {
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 18, weight: .regular))
          .foregroundStyle(NexusColor.textSecondary)
          .accessibilityHidden(true)

        TextField("Имя, @username или ID", text: $query)
          .font(.body)
          .focused($searchFocused)
          .submitLabel(.search)
          .autocorrectionDisabled()
          #if os(iOS)
          .textInputAutocapitalization(.never)
          #endif
          .accessibilityLabel("Поиск контактов")
          .accessibilityHint("Введите минимум 2 символа имени, username или ID")
          .accessibilityIdentifier("add-contact-search-field")

        if store.isSearchingUsers {
          ProgressView().tint(NexusColor.loadingIndicator)
            .controlSize(.small)
            .tint(NexusColor.loadingIndicator)
            .accessibilityLabel("Идёт поиск")
        }

        if !query.isEmpty {
          Button {
            query = ""
            searchFocused = true
          } label: {
            Image(systemName: "xmark.circle.fill")
              .foregroundStyle(NexusColor.textSecondary)
              .frame(
                width: NexusControlMetric.minimumTouch,
                height: NexusControlMetric.minimumTouch
              )
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Очистить поиск")
          .accessibilityIdentifier("add-contact-search-clear")
        }
      }
      .padding(.leading, 18)
      .padding(.trailing, 8)
      .frame(minHeight: 54)
    }
  }

  @ViewBuilder
  private var searchContent: some View {
    switch searchPresentation {
    case .guidance(let remaining):
      AddContactSearchStatus(
        systemImage: "person.crop.circle.badge.plus",
        title: remaining == 2
          ? "Найдите человека"
          : "Введите ещё один символ",
        detail: remaining == 2
          ? "По имени, @username или ID"
          : "Для поиска нужно минимум 2 символа"
      )
    case .loading:
      AddContactSearchStatus(
        systemImage: "magnifyingglass",
        title: "Ищем пользователей",
        detail: "Проверяем актуальные данные сервера",
        showsProgress: true
      )
    case .failure:
      AddContactSearchStatus(
        systemImage: "wifi.exclamationmark",
        title: "Поиск не выполнен",
        detail: store.errorMessage
          ?? "Проверьте соединение и измените запрос"
      )
    case .empty:
      AddContactSearchStatus(
        systemImage: "person.crop.circle.badge.questionmark",
        title: "Никого не нашли",
        detail: "Проверьте написание имени, username или ID"
      )
    case .success:
      AddContactSearchStatus(
        systemImage: "checkmark",
        title: store.noticeMessage ?? "Контакт добавлен",
        detail: "Можно закрыть окно или продолжить поиск",
        tone: NexusColor.success
      )
    case .results:
      AddContactSearchResults(
        users: store.userSearchResults,
        contacts: store.contacts,
        busyUserIDs: store.busyUserIDs
      ) { user in
        Task { await store.addContact(user) }
      }
    }
  }

  private var searchPresentation: AddContactSearchPresentation {
    AddContactSearchPresentation.resolve(
      query: query,
      isSearching: store.isSearchingUsers,
      hasResults: !store.userSearchResults.isEmpty,
      hasError: store.errorMessage != nil,
      hasCompletionNotice: store.noticeMessage != nil
    )
  }

  private var searchTransition: AnyTransition {
    reduceMotion
      ? .identity
      : .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
  }

  private var canvasBackground: Color {
    colorScheme == .dark
      ? NexusColor.ink
      : Color(red: 0.96, green: 0.97, blue: 0.99)
  }
}

enum AddContactSearchPresentation: Hashable {
  case guidance(remaining: Int)
  case loading
  case failure
  case empty
  case success
  case results

  static func resolve(
    query: String,
    isSearching: Bool,
    hasResults: Bool,
    hasError: Bool,
    hasCompletionNotice: Bool
  ) -> Self {
    let length = UserSearchNormalizer.normalize(query).count
    guard length >= 2 else {
      return .guidance(remaining: max(1, 2 - length))
    }
    if hasResults { return .results }
    if isSearching { return .loading }
    if hasError { return .failure }
    if hasCompletionNotice { return .success }
    return .empty
  }
}

private struct AddContactSearchStatus: View {
  let systemImage: String
  let title: String
  let detail: String
  var showsProgress = false
  var tone = NexusColor.electricBlue

  var body: some View {
    VStack(spacing: 10) {
      ZStack {
        Circle()
          .fill(tone.opacity(0.12))
        if showsProgress {
          ProgressView().tint(NexusColor.loadingIndicator)
            .controlSize(.regular)
            .tint(tone)
            .accessibilityLabel("Загрузка")
        } else {
          Image(systemName: systemImage)
            .font(.system(size: 25, weight: .medium))
            .foregroundStyle(tone)
            .accessibilityHidden(true)
        }
      }
      .frame(width: 56, height: 56)

      Text(title)
        .font(.headline)
        .multilineTextAlignment(.center)

      Text(detail)
        .font(.subheadline)
        .foregroundStyle(NexusColor.textSecondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, NexusSpacing.lg)
    .padding(.top, NexusSpacing.xl)
    .padding(.bottom, NexusSpacing.lg)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("add-contact-search-status")
  }
}

private struct AddContactSearchResults: View {
  let users: [CommunityUser]
  let contacts: [CommunityUser]
  let busyUserIDs: Set<String>
  let add: (CommunityUser) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: NexusSpacing.xs) {
      Text("РЕЗУЛЬТАТЫ")
        .font(.caption.weight(.semibold))
        .foregroundStyle(NexusColor.textSecondary)
        .padding(.horizontal, NexusSpacing.xs)
        .accessibilityLabel("Результаты поиска: \(users.count)")

      NexusLiquidPanel(cornerRadius: 24) {
        LazyVStack(spacing: 0) {
          ForEach(Array(users.enumerated()), id: \.element.id) { index, user in
            AddContactSearchResultRow(
              user: user,
              isContact: contacts.contains(where: { $0.id == user.id }),
              isBusy: busyUserIDs.contains(user.id),
              add: { add(user) }
            )
            if index < users.count - 1 {
              Divider()
                .overlay(NexusColor.separator)
                .padding(.leading, 76)
            }
          }
        }
      }
    }
    .accessibilityIdentifier("add-contact-search-results")
  }
}

private struct AddContactSearchResultRow: View {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  let user: CommunityUser
  let isContact: Bool
  let isBusy: Bool
  let add: () -> Void

  @ViewBuilder
  var body: some View {
    if dynamicTypeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: NexusSpacing.xs) {
        HStack(spacing: NexusSpacing.sm) {
          avatar
          identity
        }
        actionControl
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, NexusSpacing.xs)
      .frame(minHeight: 88)
      .contentShape(Rectangle())
      .accessibilityElement(children: .contain)
    } else {
      HStack(spacing: NexusSpacing.sm) {
        avatar
        identity
        Spacer(minLength: NexusSpacing.xs)
        actionControl
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 66)
      .contentShape(Rectangle())
      .accessibilityElement(children: .contain)
    }
  }

  private var avatar: some View {
    CommunitiesAvatar(
      url: user.avatarURL,
      title: user.resolvedName,
      systemImage: "person.fill",
      isOnline: user.isOnline,
      size: 48
    )
  }

  private var identity: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(user.resolvedName)
        .font(.body.weight(.semibold))
        .foregroundStyle(NexusColor.textPrimary)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
      Text(user.usernameLabel ?? (user.isOnline ? "в сети" : "Пользователь Nexus"))
        .font(.subheadline)
        .foregroundStyle(
          user.usernameLabel == nil && user.isOnline
            ? NexusColor.electricBlue
            : NexusColor.textSecondary
        )
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private var actionControl: some View {
    if isBusy {
      ProgressView().tint(NexusColor.loadingIndicator)
        .controlSize(.small)
        .frame(
          width: NexusControlMetric.minimumTouch,
          height: NexusControlMetric.minimumTouch
        )
        .accessibilityLabel("Добавляем \(user.resolvedName)")
    } else if isContact {
      Label("В контактах", systemImage: "checkmark.circle.fill")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(NexusColor.success)
        .frame(minHeight: NexusControlMetric.minimumTouch)
        .accessibilityLabel("Уже в контактах")
    } else {
      Button(action: add) {
        ViewThatFits(in: .horizontal) {
          Text("Добавить")
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
          Image(systemName: "plus")
            .font(.system(size: 16, weight: .bold))
            .frame(width: NexusControlMetric.minimumTouch)
        }
        .frame(minHeight: NexusControlMetric.minimumTouch)
        .foregroundStyle(.white)
        .background(NexusColor.electricBlue, in: Capsule())
      }
      .buttonStyle(NexusLiquidPressStyle())
      .accessibilityLabel("Добавить \(user.resolvedName) в контакты")
    }
  }
}

private struct AddCommunityMemberView: View {
  @Environment(\.dismiss) private var dismiss
  @Bindable var store: NexusCommunitiesStore
  let communityID: String
  @State private var query = ""

  var body: some View {
    NavigationStack {
      ZStack {
        NexusAmbientBackground()
        ScrollView {
          LazyVStack(spacing: NexusSpacing.md) {
            NexusInputField(
              "Имя, @username или ID",
              systemImage: "person.badge.plus",
              text: $query,
              kind: .username
            ) {
              if store.isSearchingUsers {
                ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
              }
            }

            if let message = store.errorMessage {
              CommunitiesFeedbackBanner(
                message: message,
                tone: .error,
                dismiss: store.dismissMessages
              )
            } else if let message = store.noticeMessage {
              CommunitiesFeedbackBanner(
                message: message,
                tone: .success,
                dismiss: store.dismissMessages
              )
            }

            searchContent
          }
          .frame(maxWidth: 620)
          .frame(maxWidth: .infinity)
          .padding(NexusSpacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
      }
      .navigationTitle("Добавить участника")
      .modifier(CommunitiesInlineNavigationTitle())
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Готово") { dismiss() }
        }
      }
    }
    .onAppear { store.clearUserSearch() }
    .onChange(of: query) { _, value in store.searchUsers(value) }
    .onDisappear { store.clearUserSearch() }
  }

  @ViewBuilder
  private var searchContent: some View {
    let clean = UserSearchNormalizer.normalize(query)
    if clean.count < 2 {
      CommunitiesStatusView(
        systemImage: "textformat.abc",
        title: "Введите хотя бы 2 символа",
        detail: "Найдите человека, которого хотите добавить"
      )
    } else if store.isSearchingUsers, store.userSearchResults.isEmpty {
      CommunitiesStatusView(
        systemImage: "person.2",
        title: "Ищем пользователей",
        detail: "Запрашиваем данные у сервера",
        showsProgress: true
      )
    } else if store.userSearchResults.isEmpty {
      CommunitiesStatusView(
        systemImage: "person.crop.circle.badge.questionmark",
        title: "Никого не нашли",
        detail: "Проверьте запрос"
      )
    } else {
      ForEach(store.userSearchResults) { user in
        UserSearchRow(
          user: user,
          status: memberStatus(for: user),
          isBusy: store.busyUserIDs.contains(user.id)
        ) {
          Task {
            await store.addMember(user, communityID: communityID)
          }
        }
      }
    }
  }

  private func memberStatus(for user: CommunityUser) -> UserSearchRow.Status {
    if store.members(communityID: communityID).contains(where: {
      $0.userID == user.id
    }) {
      return .completed("Уже участник")
    }
    return .action("Добавить", "person.badge.plus")
  }
}

struct CreateCommunityView: View {
  @Environment(\.dismiss) private var dismiss
  @Bindable var store: NexusCommunitiesStore
  let kind: CommunityKind

  @State private var title = ""
  @State private var description = ""
  @State private var isPublic = false
  @State private var requiresApproval = false
  @State private var userQuery = ""
  @State private var selectedUsers: [String: CommunityUser] = [:]
  @State private var isSubmitting = false

  var body: some View {
    NavigationStack {
      ZStack {
        NexusAmbientBackground()
        ScrollView {
          VStack(spacing: NexusSpacing.md) {
            mainFields
            privacyFields
            participants
            feedback
            submitButton
          }
          .frame(maxWidth: 620)
          .frame(maxWidth: .infinity)
          .padding(NexusSpacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
      }
      .navigationTitle("Новая \(kind.title.lowercased())")
      .modifier(CommunitiesInlineNavigationTitle())
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Отмена") { dismiss() }
            .disabled(isSubmitting)
        }
      }
    }
    .onAppear { store.clearUserSearch() }
    .onDisappear { store.clearUserSearch() }
  }

  private var mainFields: some View {
    CommunitiesPanel {
      VStack(alignment: .leading, spacing: NexusSpacing.sm) {
        Label("Основное", systemImage: kind.systemImage)
          .font(.headline)
        NexusInputField(
          "Название",
          systemImage: "textformat",
          text: $title,
          kind: .displayName
        )
        TextField(
          "Описание (необязательно)",
          text: $description,
          axis: .vertical
        )
        .lineLimit(3...7)
        .padding(NexusSpacing.md)
        .background(
          Color.primary.opacity(0.06),
          in: RoundedRectangle(
            cornerRadius: NexusRadius.control,
            style: .continuous
          )
        )
        .overlay {
          RoundedRectangle(
            cornerRadius: NexusRadius.control,
            style: .continuous
          )
          .stroke(Color.primary.opacity(0.13), lineWidth: 1)
        }
      }
    }
  }

  private var privacyFields: some View {
    CommunitiesPanel {
      VStack(spacing: 0) {
        CommunitiesToggleRow(
          title: "Публичное сообщество",
          detail: "Его можно будет найти через поиск",
          systemImage: "globe",
          isOn: $isPublic
        )
        Divider().overlay(NexusColor.separator)
        CommunitiesToggleRow(
          title: "Одобрять заявки",
          detail: "Новые участники войдут после подтверждения",
          systemImage: "person.badge.clock",
          isOn: $requiresApproval
        )
      }
    }
  }

  private var participants: some View {
    CommunitiesPanel {
      VStack(alignment: .leading, spacing: NexusSpacing.sm) {
        HStack {
          Label("Участники", systemImage: "person.2.fill")
            .font(.headline)
          Spacer(minLength: 0)
          Text("\(selectedUsers.count)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(NexusColor.textSecondary)
        }

        if !selectedUsers.isEmpty {
          ScrollView(.horizontal) {
            HStack(spacing: NexusSpacing.sm) {
              ForEach(
                selectedUsers.values.sorted(by: userPrecedes)
              ) { user in
                SelectedUserChip(user: user) {
                  selectedUsers.removeValue(forKey: user.id)
                }
              }
            }
          }
          .scrollIndicators(.hidden)
        }

        NexusInputField(
          "Найти пользователя",
          systemImage: "magnifyingglass",
          text: $userQuery,
          kind: .username
        ) {
          if store.isSearchingUsers {
            ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
          }
        }
        .onChange(of: userQuery) { _, value in
          store.searchUsers(value)
        }

        if UserSearchNormalizer.normalize(userQuery).count >= 2 {
          if store.isSearchingUsers, store.userSearchResults.isEmpty {
            ProgressView("Ищем пользователей").tint(NexusColor.loadingIndicator)
              .frame(maxWidth: .infinity)
              .padding(.vertical, NexusSpacing.sm)
          } else if store.userSearchResults.isEmpty {
            Text("Пользователи не найдены")
              .font(.subheadline)
              .foregroundStyle(NexusColor.textSecondary)
              .frame(maxWidth: .infinity)
              .padding(.vertical, NexusSpacing.sm)
          } else {
            ForEach(store.userSearchResults) { user in
              UserSearchRow(
                user: user,
                status: selectedUsers[user.id] == nil
                  ? .action("Выбрать", "plus")
                  : .completed("Выбран"),
                isBusy: false
              ) {
                selectedUsers[user.id] = user
              }
            }
          }
        } else {
          Text(
            "Введите не менее двух символов. Участников можно добавить и позже, если у вас есть права."
          )
          .font(.caption)
          .foregroundStyle(NexusColor.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  @ViewBuilder
  private var feedback: some View {
    if let message = store.errorMessage {
      CommunitiesFeedbackBanner(
        message: message,
        tone: .error,
        dismiss: store.dismissMessages
      )
    }
  }

  private var submitButton: some View {
    NexusGlassButton(
      prominence: .prominent,
      isLoading: isSubmitting
    ) {
      submit()
    } label: {
      Label(
        "Создать \(kind.title.lowercased())",
        systemImage: kind.systemImage
      )
    }
    .disabled(
      title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || isSubmitting
    )
  }

  private func submit() {
    guard !isSubmitting else { return }
    isSubmitting = true
    Task {
      let draft = CommunityCreationDraft(
        kind: kind,
        title: title,
        participantIDs: Array(selectedUsers.keys),
        description: description,
        isPublic: isPublic,
        requiresApproval: requiresApproval
      )
      if await store.createCommunity(draft) != nil {
        dismiss()
      } else {
        isSubmitting = false
      }
    }
  }

  private func userPrecedes(_ lhs: CommunityUser, _ rhs: CommunityUser) -> Bool {
    lhs.resolvedName.localizedCaseInsensitiveCompare(rhs.resolvedName)
      == .orderedAscending
  }
}

private struct JoinCommunityByInviteView: View {
  @Environment(\.dismiss) private var dismiss
  @Bindable var store: NexusCommunitiesStore
  @State private var invite = ""
  @State private var isSubmitting = false

  var body: some View {
    NavigationStack {
      ZStack {
        NexusAmbientBackground()
        ScrollView {
          VStack(spacing: NexusSpacing.md) {
            CommunitiesPanel {
              VStack(alignment: .leading, spacing: NexusSpacing.md) {
                Image(systemName: "link.badge.plus")
                  .font(.system(size: 42, weight: .semibold))
                  .foregroundStyle(NexusColor.electricBlue)
                  .frame(maxWidth: .infinity)
                  .accessibilityHidden(true)
                Text("Вставьте код или ссылку приглашения")
                  .font(.headline)
                  .frame(maxWidth: .infinity)
                  .multilineTextAlignment(.center)
                Text("Поддерживаются обычные коды, веб-ссылки и ссылки nexus://.")
                  .font(.subheadline)
                  .foregroundStyle(NexusColor.textSecondary)
                  .multilineTextAlignment(.center)
                  .fixedSize(horizontal: false, vertical: true)
                NexusInputField(
                  "Код или ссылка",
                  systemImage: "link",
                  text: $invite,
                  kind: .username
                )
              }
            }

            if let message = store.errorMessage {
              CommunitiesFeedbackBanner(
                message: message,
                tone: .error,
                dismiss: store.dismissMessages
              )
            }

            NexusGlassButton(
              prominence: .prominent,
              isLoading: isSubmitting
            ) {
              join()
            } label: {
              Label("Вступить", systemImage: "arrow.right.circle.fill")
            }
            .disabled(
              invite.trimmingCharacters(
                in: .whitespacesAndNewlines
              ).isEmpty || isSubmitting
            )
          }
          .frame(maxWidth: 620)
          .frame(maxWidth: .infinity)
          .padding(NexusSpacing.md)
        }
      }
      .navigationTitle("Приглашение")
      .modifier(CommunitiesInlineNavigationTitle())
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Отмена") { dismiss() }
            .disabled(isSubmitting)
        }
      }
    }
  }

  private func join() {
    guard !isSubmitting else { return }
    isSubmitting = true
    Task {
      if await store.joinByInvite(invite) != nil {
        dismiss()
      } else {
        isSubmitting = false
      }
    }
  }
}

private struct UserSearchRow: View {
  enum Status {
    case action(String, String)
    case completed(String)
  }

  let user: CommunityUser
  let status: Status
  let isBusy: Bool
  let action: () -> Void

  var body: some View {
    CommunitiesPanel(cornerRadius: NexusRadius.control) {
      HStack(spacing: NexusSpacing.sm) {
        CommunitiesAvatar(
          url: user.avatarURL,
          title: user.resolvedName,
          systemImage: "person.fill",
          isOnline: user.isOnline,
          size: 48
        )
        VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
          Text(user.resolvedName)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
          if let username = user.usernameLabel {
            Text(username)
              .font(.caption)
              .foregroundStyle(NexusColor.textSecondary)
              .lineLimit(1)
          }
        }
        Spacer(minLength: NexusSpacing.xs)
        if isBusy {
          ProgressView().tint(NexusColor.loadingIndicator)
            .controlSize(.small)
            .frame(
              width: NexusControlMetric.minimumTouch,
              height: NexusControlMetric.minimumTouch
            )
        } else {
          switch status {
          case .action(let title, let systemImage):
            CompactCommunitiesButton(
              title: title,
              systemImage: systemImage,
              prominence: .prominent,
              action: action
            )
          case .completed(let title):
            Label(title, systemImage: "checkmark.circle.fill")
              .font(.caption.weight(.semibold))
              .foregroundStyle(NexusColor.success)
          }
        }
      }
    }
  }
}

private struct SelectedUserChip: View {
  let user: CommunityUser
  let remove: () -> Void

  var body: some View {
    HStack(spacing: NexusSpacing.xs) {
      CommunitiesAvatar(
        url: user.avatarURL,
        title: user.resolvedName,
        systemImage: "person.fill",
        size: 30
      )
      Text(user.resolvedName)
        .font(.caption.weight(.semibold))
        .lineLimit(1)
      Button(action: remove) {
        Image(systemName: "xmark.circle.fill")
          .foregroundStyle(NexusColor.textSecondary)
          .frame(width: 30, height: 30)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Убрать \(user.resolvedName)")
    }
    .padding(.leading, 5)
    .padding(.trailing, 3)
    .padding(.vertical, 3)
    .background(Color.white.opacity(0.08), in: Capsule())
    .overlay(Capsule().stroke(Color.primary.opacity(0.10), lineWidth: 1))
  }
}

private struct CommunitiesToggleRow: View {
  let title: String
  let detail: String
  let systemImage: String
  @Binding var isOn: Bool

  var body: some View {
    Toggle(isOn: $isOn) {
      HStack(spacing: NexusSpacing.sm) {
        Image(systemName: systemImage)
          .foregroundStyle(NexusColor.electricBlue)
          .frame(width: 24)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
          Text(title)
            .font(.subheadline.weight(.semibold))
          Text(detail)
            .font(.caption)
            .foregroundStyle(NexusColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .tint(NexusColor.electricBlue)
    .padding(.vertical, NexusSpacing.sm)
  }
}

private struct CommunitiesInformationRow: View {
  let title: String
  let systemImage: String
  let value: String

  var body: some View {
    HStack(alignment: .top, spacing: NexusSpacing.sm) {
      Image(systemName: systemImage)
        .foregroundStyle(NexusColor.electricBlue)
        .frame(width: 24)
        .accessibilityHidden(true)
      Text(title)
        .font(.subheadline)
        .foregroundStyle(NexusColor.textSecondary)
      Spacer(minLength: NexusSpacing.md)
      Text(value)
        .font(.subheadline.weight(.medium))
        .multilineTextAlignment(.trailing)
        .textSelection(.enabled)
    }
    .padding(.vertical, NexusSpacing.sm)
    .accessibilityElement(children: .combine)
  }
}

private struct CommunityMetadata: View {
  let kind: CommunityKind
  let memberCount: Int?
  let isPublic: Bool?
  var color: Color = NexusColor.textSecondary

  var body: some View {
    HStack(spacing: NexusSpacing.xs) {
      Label(
        kind.title,
        systemImage: kind.systemImage
      )
      if let memberCount {
        Text("· \(memberCount)")
          .monospacedDigit()
      }
      Text("·")
      switch isPublic {
      case true:
        Image(systemName: "globe")
          .accessibilityLabel("Публичное")
      case false:
        Image(systemName: "lock.fill")
          .accessibilityLabel("Закрытое")
      case nil:
        Image(systemName: "questionmark.circle")
          .accessibilityLabel("Доступ не указан сервером")
      }
    }
    .font(.caption)
    .foregroundStyle(color)
  }
}

private struct CommunitiesAvatar: View {
  let url: URL?
  let title: String
  let systemImage: String
  var isOnline = false
  let size: CGFloat

  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      Group {
        if let url {
          NexusRemoteImage(
            url: url,
            targetSize: CGSize(width: size, height: size)
          ) { phase in
            if case .success(let image) = phase {
              image.resizable().scaledToFill()
            } else {
              fallback
            }
          }
        } else {
          fallback
        }
      }
      .frame(width: size, height: size)
      .clipShape(Circle())
      .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 1))

      if isOnline {
        Circle()
          .fill(NexusColor.success)
          .frame(width: max(12, size * 0.24), height: max(12, size * 0.24))
          .overlay(Circle().stroke(NexusColor.ink, lineWidth: 2.5))
          .accessibilityLabel("В сети")
      }
    }
    .accessibilityHidden(true)
  }

  private var fallback: some View {
    ZStack {
      LinearGradient(
        colors: [NexusColor.electricBlue, NexusColor.violet],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      if let character = title.trimmingCharacters(
        in: .whitespacesAndNewlines
      ).first {
        Text(String(character).uppercased())
          .font(.system(size: size * 0.34, weight: .bold))
          .foregroundStyle(.white)
      } else {
        Image(systemName: systemImage)
          .font(.system(size: size * 0.34, weight: .semibold))
          .foregroundStyle(.white)
      }
    }
  }
}

private struct CommunitiesPanel<Content: View>: View {
  let cornerRadius: CGFloat
  let content: Content

  init(
    cornerRadius: CGFloat = NexusRadius.panel,
    @ViewBuilder content: () -> Content
  ) {
    self.cornerRadius = cornerRadius
    self.content = content()
  }

  var body: some View {
    NexusGlassSurface(cornerRadius: cornerRadius) {
      content.padding(NexusSpacing.md)
    }
  }
}

/// Flat grouped surface used by Figma group profile `6965:20376`. The source
/// frame uses a solid adaptive table background with a 26 pt radius, not an
/// independent glass material for every row.
private struct CommunityProfileGroupedPanel<Content: View>: View {
  @Environment(\.colorScheme) private var colorScheme
  let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    content
      .background(
        colorScheme == .dark ? NexusColor.inkElevated : Color.white,
        in: RoundedRectangle(
          cornerRadius: NexusCommunityProfileMetric.groupedCornerRadius,
          style: .continuous
        )
      )
      .clipShape(
        RoundedRectangle(
          cornerRadius: NexusCommunityProfileMetric.groupedCornerRadius,
          style: .continuous
        )
      )
  }
}

/// Compact grouped-list glass used by contacts and communities. Rows share a
/// single material surface, matching native iOS information density while
/// retaining Nexus color, radii and typography instead of cloning another
/// messenger's assets.
private struct CommunitiesListPanel<Content: View>: View {
  let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    NexusGlassSurface(cornerRadius: NexusRadius.control) {
      VStack(spacing: 0) { content }
    }
  }
}

private struct CommunitiesListDivider: View {
  var body: some View {
    Divider()
      .overlay(NexusColor.separator)
      .padding(.leading, 50 + NexusSpacing.sm + NexusSpacing.md)
      .accessibilityHidden(true)
  }
}

private struct CommunitiesStatusView: View {
  let systemImage: String
  let title: String
  let detail: String
  var showsProgress = false

  var body: some View {
    CommunitiesPanel {
      VStack(spacing: NexusSpacing.sm) {
        if showsProgress {
          ProgressView().tint(NexusColor.loadingIndicator)
            .controlSize(.large)
            .tint(NexusColor.loadingIndicator)
            .accessibilityLabel("Загрузка")
        } else {
          Image(systemName: systemImage)
            .font(.system(size: 38, weight: .semibold))
            .foregroundStyle(NexusColor.textSecondary)
            .accessibilityHidden(true)
        }
        Text(title)
          .font(.headline)
          .multilineTextAlignment(.center)
        Text(detail)
          .font(.subheadline)
          .foregroundStyle(NexusColor.textSecondary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, NexusSpacing.lg)
      .accessibilityElement(children: .combine)
    }
  }
}

private struct CommunitiesErrorView: View {
  @Environment(\.locale) private var locale
  let message: String
  let retry: () -> Void

  var body: some View {
    NexusStatusNotice(
      message: message,
      systemImage: "wifi.exclamationmark",
      tone: .critical,
      accessibilityIdentifier: "communities-load-error",
      actionTitle: isEnglish ? "Retry" : "Повторить",
      actionAccessibilityHint: isEnglish
        ? "Reloads data from the server" : "Повторно загружает данные с сервера",
      action: retry
    )
    .padding(.vertical, NexusSpacing.xxs)
    .listRowBackground(Color.clear)
    .listRowSeparator(.hidden)
  }

  private var isEnglish: Bool { locale.language.languageCode?.identifier == "en" }
}

private struct CommunitiesFeedbackBanner: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale

  enum Tone {
    case error
    case success
  }

  let message: String
  let tone: Tone
  var actionTitle: String?
  var action: (() -> Void)?
  var dismiss: (() -> Void)?

  init(
    message: String,
    tone: Tone,
    actionTitle: String? = nil,
    action: (() -> Void)? = nil,
    dismiss: (() -> Void)? = nil
  ) {
    self.message = message
    self.tone = tone
    self.actionTitle = actionTitle
    self.action = action
    self.dismiss = dismiss
  }

  var body: some View {
    NexusStatusNotice(
      message: message,
      tone: tone == .error ? .critical : .success,
      accessibilityIdentifier: tone == .error
        ? "communities-feedback-error" : "communities-feedback-success",
      actionTitle: actionTitle,
      actionAccessibilityHint: actionTitle.map {
        isEnglish ? "Performs action: \($0)" : "Выполняет действие: \($0)"
      },
      action: action,
      dismissAccessibilityLabel: isEnglish ? "Dismiss message" : "Закрыть сообщение",
      dismiss: dismiss
    )
    .transition(
      reduceMotion
        ? .opacity
        : .asymmetric(
          insertion: .move(edge: .top).combined(with: .opacity),
          removal: .opacity
        )
    )
  }

  private var isEnglish: Bool { locale.language.languageCode?.identifier == "en" }
}

private func communitiesUserFacingMessage(for error: Error) -> String {
  NexusUserFacingError.message(for: error)
    ?? "Не удалось выполнить действие. Попробуйте ещё раз."
}

private struct CompactCommunitiesButton: View {
  let title: String
  let systemImage: String
  var prominence: NexusButtonProminence = .standard
  let action: () -> Void

  var body: some View {
    Group {
      if #available(iOS 26.0, macOS 26.0, *) {
        if prominence == .prominent {
          button.buttonStyle(.glassProminent)
        } else {
          button.buttonStyle(.glass)
        }
      } else if prominence == .prominent {
        button.buttonStyle(.borderedProminent)
      } else {
        button.buttonStyle(.bordered)
      }
    }
    .tint(NexusColor.electricBlue)
  }

  private var button: some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .frame(minHeight: NexusControlMetric.minimumTouch)
    }
  }
}

private struct CommunitiesInlineNavigationTitle: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    #if os(iOS)
      content.navigationBarTitleDisplayMode(.inline)
    #else
      content
    #endif
  }
}

private struct CommunitiesHiddenNavigationBar: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    #if os(iOS)
      content
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    #else
      content
    #endif
  }
}
