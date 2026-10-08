import NexusDesignSystem
import SwiftUI

struct FeedInterestsView: View {
    @Environment(\.locale) private var locale
    private func copy(_ value: String) -> String { FeedInterfaceCopy.text(value, locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore

    @State private var isUpdatingInterests = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(FeedCategory.allCases) { category in
                        let selected = store.preferences.interests.contains(category)
                        Button {
                            guard !isUpdatingInterests else { return }
                            isUpdatingInterests = true
                            var interests = store.preferences.interests
                            if selected { interests.remove(category) } else { interests.insert(category) }
                            Task {
                                await store.perform(.setInterests(interests))
                                isUpdatingInterests = false
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: category.feedSymbol)
                                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(category.feedAccent, in: RoundedRectangle(cornerRadius: 7))
                                    .accessibilityHidden(true)
                                Text(copy(category.title)).foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22)).foregroundStyle(selected ? Color.primary : .secondary)
                                    .accessibilityHidden(true)
                            }.frame(minHeight: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(store.isWorking || isUpdatingInterests)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("feed-interest-\(category.rawValue)")
                    }
                } footer: {
                    Text(copy("Выберите интересные темы. Их публикации будут появляться выше, остальные останутся доступны."))
                }
                if !store.preferences.hiddenPostIDs.isEmpty || !store.preferences.notInterestedPostIDs.isEmpty || !store.preferences.blockedAuthorIDs.isEmpty {
                    Section {
                        if !store.preferences.hiddenPostIDs.isEmpty {
                            restoreButton(copy("Вернуть скрытые публикации"), count: store.preferences.hiddenPostIDs.count) {
                                let ids = store.preferences.hiddenPostIDs
                                Task { for id in ids { await store.perform(.setHidden(postID: id, value: false)) } }
                            }
                        }
                        if !store.preferences.notInterestedPostIDs.isEmpty {
                            restoreButton(copy("Сбросить отметки «Не интересно»"), count: store.preferences.notInterestedPostIDs.count) {
                                let ids = store.preferences.notInterestedPostIDs
                                Task { for id in ids { await store.perform(.setNotInterested(postID: id, value: false)) } }
                            }
                        }
                        if !store.preferences.blockedAuthorIDs.isEmpty {
                            restoreButton(copy("Разблокировать авторов"), count: store.preferences.blockedAuthorIDs.count) {
                                let ids = store.preferences.blockedAuthorIDs
                                Task { for id in ids { await store.setBlocked(authorID: id, value: false) } }
                            }
                        }
                    }
                }
                if let error = store.errorMessage {
                    Section {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-interests-error")
                    }
                }
            }
            .feedFormStyle()
            .navigationTitle(copy("Мои интересы")).feedInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(copy("Готово")) { dismiss() }.accessibilityIdentifier("feed-interests-done")
            } }
        }
    }

    private func restoreButton(_ title: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(count.formatted()).monospacedDigit()
            }.font(.body).frame(minHeight: 44).contentShape(Rectangle())
        }.disabled(store.isWorking || isUpdatingInterests)
    }
}

struct FeedReportView: View {
    @Environment(\.locale) private var locale
    private func copy(_ value: String) -> String { FeedInterfaceCopy.text(value, locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    @State private var reason: FeedReportReason = .spam
    @State private var note = ""
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(copy("Причина"), selection: $reason) {
                        ForEach(FeedReportReason.allCases) { reason in Text(copy(reason.title)).tag(reason) }
                    }.accessibilityIdentifier("feed-report-reason")
                } header: { Text(copy("Что не так с публикацией?")) } footer: {
                    Text("\(post.author.name) · \(post.title.isEmpty ? String(post.body.prefix(90)) : post.title)")
                }
                Section {
                    TextField(copy("Расскажите, на что обратить внимание"), text: $note, axis: .vertical)
                        .lineLimit(4...10).frame(minHeight: 88, alignment: .topLeading)
                        .accessibilityIdentifier("feed-report-note")
                } header: { Text(copy("Подробности — по желанию")) } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(note.count)/1000").monospacedDigit()
                            .foregroundStyle(note.count > 1_000 ? NexusColor.danger : Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text(copy("Обращение сохранится на этом устройстве. Оно не отправляется службе поддержки."))
                    }
                }
                if let error = store.errorMessage {
                    Section {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-report-error")
                    }
                }
            }
            .feedFormStyle()
            .disabled(isSubmitting)
            .navigationTitle(copy("Жалоба")).feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Отмена")) { dismiss() }.disabled(isSubmitting).accessibilityIdentifier("feed-report-cancel")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isSubmitting ? copy("Сохраняем…") : copy("Сохранить")) {
                        isSubmitting = true
                        Task {
                            await store.perform(.report(postID: post.id, reason: reason, note: note))
                            isSubmitting = false
                            if store.errorMessage == nil { dismiss() }
                        }
                    }.disabled(isSubmitting || store.isWorking || note.count > 1_000)
                    .accessibilityIdentifier("feed-report-submit")
                }
            }
            .interactiveDismissDisabled(isSubmitting)
        }
    }
}

struct FeedDashboardView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    private func copy(_ value: String) -> String { FeedInterfaceCopy.text(value, locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    @State private var tab = DashboardTab.reports
    @State private var selectedReport: FeedReport?
    @State private var decision: FeedModerationDecision = .dismiss
    @State private var reason = ""
    @State private var selectedUserID = ""
    @State private var selectedRole: FeedRole = .curator
    @State private var scopeID = ""
    @State private var scopeCategory: FeedCategory?

    private enum DashboardTab: String, CaseIterable, Identifiable {
        case reports, picks, roles, history
        var id: String { rawValue }
        var title: String {
            switch self { case .reports: "Обращения"; case .picks: "Выбор"; case .roles: "Роли"; case .history: "Журнал" }
        }
    }
    private var assignments: [FeedRoleAssignment] {
        store.context.roles + store.snapshot.roleGrants.filter { $0.userID == store.context.userID }.map(\.assignment)
    }
    private var isAdministrator: Bool { assignments.contains { $0.role == .administrator } }
    private var availableTabs: [DashboardTab] {
        assignments.isEmpty ? [.reports] : DashboardTab.allCases
    }
    private var visibleReports: [FeedReport] {
        store.reports.filter { report in
            report.reporterID == store.context.userID || store.post(id: report.postID).map {
                $0.author.id == store.context.userID || store.canModerate($0)
            } == true
        }
    }
    private var canGrantSelectedScope: Bool {
        store.permits(.administrator, communityID: scopeID.isEmpty ? nil : scopeID, category: scopeCategory)
            && (selectedRole != .owner || !scopeID.isEmpty)
    }
    private var authors: [FeedAuthor] {
        var seen = Set<String>()
        let current = FeedAuthor(id: store.context.userID, name: store.context.displayName)
        return ([current] + store.posts.map(\.author)).filter { seen.insert($0.id).inserted }
    }
    private var communities: [FeedCommunity] {
        var seen = Set<String>()
        return store.posts.compactMap(\.community).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                FeedFormBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if availableTabs.count > 1 {
                            if dynamicTypeSize.isAccessibilitySize {
                                dashboardPicker.pickerStyle(.menu)
                            } else {
                                dashboardPicker.pickerStyle(.segmented)
                            }
                        }
                        switch tab {
                        case .reports: reports
                        case .picks: curatorPicks
                        case .roles: roleControls
                        case .history: auditHistory
                        }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-dashboard-error")
                        }
                    }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(18)
                }.scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(copy("Рабочее пространство")).feedInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(copy("Закрыть")) { dismiss() }.accessibilityIdentifier("feed-dashboard-close")
            } }
            .onAppear { selectedUserID = authors.first?.id ?? "" }
            .onChange(of: availableTabs) { _, tabs in
                if !tabs.contains(tab) { tab = .reports }
            }
            .task(id: store.reports.map(\.id)) {
                for report in store.reports where store.post(id: report.postID) == nil {
                    guard !Task.isCancelled else { return }
                    _ = await store.loadPost(id: report.postID)
                }
            }
            .sheet(item: $selectedReport) { report in
                reportDecision(report)
            }
        }
    }

    private var dashboardPicker: some View {
        Picker(copy("Раздел"), selection: $tab) {
            ForEach(availableTabs) { value in Text(copy(value.title)).tag(value) }
        }.accessibilityIdentifier("feed-dashboard-section")
    }

    private var reports: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeedSectionHeading(title: copy("Обращения"), subtitle: copy("Решение и пояснение сохраняются в журнале."))
            if visibleReports.isEmpty {
                FeedEmptyView(title: copy("Обращений пока нет"), message: copy("Жалобы на публикации появятся здесь."), symbol: "checkmark.shield")
            }
            ForEach(visibleReports) { report in
                Button {
                    reason = ""; decision = .dismiss; selectedReport = report
                } label: {
                    FeedGroupedPanel {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(copy(report.reason.title)).font(.headline)
                                Spacer(minLength: 8)
                                Text(copy(report.status.feedTitle)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("feed-report-status-\(report.id)")
                            }
                            Text(store.post(id: report.postID)?.title ?? copy("Публикация"))
                                .font(.subheadline).foregroundStyle(.secondary)
                            if !report.note.isEmpty { Text(report.note).font(.subheadline).lineLimit(3) }
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                }.buttonStyle(NexusLiquidPressStyle()).accessibilityIdentifier("feed-report-row-\(report.id)")
            }
        }
    }

    private var curatorPicks: some View {
        VStack(alignment: .leading, spacing: 12) {
            FeedSectionHeading(title: copy("Выбор редакции"), subtitle: copy("Отмечайте полезные публикации в пределах своих сообществ."))
            if !store.posts.contains(where: { store.canCurate($0) }) {
                Text(copy("В текущей ленте нет публикаций, для которых у вас есть права куратора."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(store.posts.filter { store.canCurate($0) }) { post in
                Toggle(isOn: Binding(get: { post.isCuratorPick }, set: { value in
                    Task { await store.perform(.setCuratorPick(postID: post.id, value: value)) }
                })) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(post.title.isEmpty ? String(post.body.prefix(100)) : post.title).font(.subheadline.weight(.medium))
                        Text(post.community?.name ?? post.author.name).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(16).background { FeedGroupedPanel { Color.clear } }
                .disabled(store.isWorking)
            }
        }
    }

    private var roleControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            FeedSectionHeading(title: copy("Роли и области доступа"), subtitle: copy("Редактор публикует от сообщества, куратор выбирает полезное, модератор разбирает обращения. Доступ можно ограничить темой и сообществом."))
            if isAdministrator {
                FeedGroupedPanel {
                    VStack(spacing: 16) {
                        Picker(copy("Участник"), selection: $selectedUserID) {
                            ForEach(authors) { author in Text(author.name).tag(author.id) }
                        }
                        Picker(copy("Роль"), selection: $selectedRole) {
                            Text(copy("Редактор")).tag(FeedRole.editor)
                            Text(copy("Владелец сообщества")).tag(FeedRole.owner)
                            Text(copy("Куратор")).tag(FeedRole.curator)
                            Text(copy("Модератор")).tag(FeedRole.moderator)
                            Text(copy("Администратор")).tag(FeedRole.administrator)
                        }
                        Picker(copy("Область доступа"), selection: $scopeID) {
                            Text(copy("Вся лента")).tag("")
                            ForEach(communities) { community in Text(community.name).tag(community.id) }
                        }
                        Picker(copy("Темы"), selection: $scopeCategory) {
                            Text(copy("Все темы")).tag(nil as FeedCategory?)
                            ForEach(FeedCategory.allCases) { category in
                                Text(copy(category.title)).tag(Optional(category))
                            }
                        }
                        FeedPillButton(title: copy("Назначить роль"), symbol: "person.badge.key", isProminent: true) {
                            Task { await store.perform(.grantRole(userID: selectedUserID, role: selectedRole,
                                                                communityID: scopeID.isEmpty ? nil : scopeID, category: scopeCategory)) }
                        }.disabled(store.isWorking || selectedUserID.isEmpty || !canGrantSelectedScope)
                        if !canGrantSelectedScope {
                            Text(selectedRole == .owner && scopeID.isEmpty
                                 ? copy("Выберите сообщество для владельца.")
                                 : copy("Выберите тему и сообщество в пределах ваших прав администратора."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.padding(18)
                }
            }
            ForEach(store.snapshot.roleGrants) { grant in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(authors.first { $0.id == grant.userID }?.name ?? copy("Участник")).font(.headline)
                        Text("\(copy(grant.assignment.role.feedTitle)) · \(scopeTitle(grant.assignment.communityID)) · \(copy(grant.assignment.category?.title ?? "Все темы"))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if store.permits(.administrator, communityID: grant.assignment.communityID, category: grant.assignment.category) {
                        Button(role: .destructive) {
                            Task { await store.perform(.revokeRole(grantID: grant.id)) }
                        } label: { Image(systemName: "person.badge.minus").frame(width: 48, height: 48) }
                        .accessibilityLabel(copy("Отозвать роль")).disabled(store.isWorking)
                    }
                }.padding(16).background { FeedGroupedPanel { Color.clear } }
            }
            if !isAdministrator && store.snapshot.roleGrants.isEmpty {
                Text(copy("Назначать роли может администратор соответствующего сообщества.")).foregroundStyle(.secondary)
            }
        }
    }

    private var auditHistory: some View {
        VStack(alignment: .leading, spacing: 16) {
            FeedSectionHeading(title: copy("История решений"), subtitle: copy("Кто и почему изменил публикацию или права доступа."))
            if store.audit.isEmpty {
                Text(copy("Решений пока нет.")).foregroundStyle(.secondary)
            }
            ForEach(store.audit.reversed()) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy(entry.action.feedAuditTitle)).font(.subheadline.weight(.semibold))
                    if !entry.note.isEmpty { Text(auditNote(entry)).font(.subheadline) }
                    Text(authors.first { $0.id == entry.actorID }?.name ?? copy("Участник"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(entry.createdAt, style: .date).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background { FeedGroupedPanel { Color.clear } }
            }
        }
    }

    private func reportDecision(_ report: FeedReport) -> some View {
        NavigationStack {
            Form {
                let mayModerate = (report.status == .open || report.status == .appealed)
                    && (store.post(id: report.postID).map { store.canModerate($0) } ?? false)
                let mayAppeal = (report.status == .dismissed || report.status == .removed)
                    && report.appealNote == nil
                    && (report.reporterID == store.context.userID || store.post(id: report.postID)?.author.id == store.context.userID)
                Section {
                    Text(copy(report.reason.title)).font(.body.weight(.medium))
                    if !report.note.isEmpty { Text(report.note) }
                    if let resolution = report.resolutionNote { Text(resolution).foregroundStyle(.secondary) }
                }
                if mayModerate {
                    Section {
                        Picker(copy("Решение"), selection: $decision) {
                            ForEach(FeedModerationDecision.allCases.filter { $0 != .restore || report.status == .appealed }, id: \.self) {
                                decision in Text(copy(decision.title)).tag(decision)
                            }
                        }
                    }
                }
                if mayModerate || mayAppeal {
                    Section {
                        TextField(mayModerate ? copy("Объясните решение") : copy("Почему решение стоит пересмотреть?"), text: $reason, axis: .vertical)
                            .accessibilityLabel(mayModerate ? copy("Объясните решение") : copy("Почему решение стоит пересмотреть?"))
                            .accessibilityIdentifier("feed-decision-note")
                            .lineLimit(4...10).frame(minHeight: 88, alignment: .topLeading)
                    } footer: {
                        Text("\(reason.count)/1000").monospacedDigit()
                            .foregroundStyle(reason.count > 1_000 ? NexusColor.danger : Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    Section {
                        Button(mayModerate ? copy("Сохранить решение") : copy("Подать апелляцию")) {
                            Task {
                                if mayModerate {
                                    await store.perform(.resolveReport(id: report.id, decision: decision, note: reason))
                                } else {
                                    await store.perform(.appealReport(id: report.id, note: reason))
                                }
                                if store.errorMessage == nil { selectedReport = nil }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .disabled(store.isWorking || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reason.count > 1_000)
                        .accessibilityIdentifier("feed-decision-submit")
                    }
                } else {
                    Section {
                        Text(report.status == .open || report.status == .appealed
                             ? copy("Обращение ожидает рассмотрения.")
                             : copy("Рассмотрение завершено."))
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = store.errorMessage {
                    Section {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical, accessibilityIdentifier: "feed-decision-error")
                    }
                }
            }
            .feedFormStyle()
            .disabled(store.isWorking)
            .navigationTitle(copy("Обращение")).feedInlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(copy("Закрыть")) { selectedReport = nil }.accessibilityIdentifier("feed-decision-close")
            } }
            .task { _ = await store.loadPost(id: report.postID) }
        }
    }

    private func scopeTitle(_ id: String?) -> String {
        guard let id else { return copy("Вся лента") }
        return communities.first { $0.id == id }?.name ?? copy("Сообщество")
    }

    private func auditNote(_ entry: FeedAuditEntry) -> String {
        guard entry.action.hasPrefix("role.") else {
            if entry.action == "report.created", let report = store.reports.first(where: { $0.id == entry.reportID }) {
                return copy(report.reason.title) + (report.note.isEmpty ? "" : ": " + report.note)
            }
            return entry.note
        }
        let parts = entry.note.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return copy("Изменены права участника.") }
        let name = authors.first { $0.id == parts[0] }?.name ?? copy("Участник")
        let role = copy(FeedRole(rawValue: parts[1])?.feedTitle ?? "Роль")
        return name + " · " + role
    }
}

private extension FeedRole {
    var feedTitle: String {
        switch self {
        case .editor: "Редактор"
        case .owner: "Владелец"
        case .curator: "Куратор"
        case .moderator: "Модератор"
        case .administrator: "Администратор"
        }
    }
}
private extension FeedReportStatus {
    var feedTitle: String {
        switch self {
        case .open: "Новое"
        case .dismissed: "Отклонено"
        case .removed: "Скрыто"
        case .appealed: "Апелляция"
        case .restored: "Восстановлено"
        }
    }
}
private extension String {
    var feedAuditTitle: String {
        switch self {
        case "report.created": "Создано обращение"
        case "report.remove": "Публикация скрыта"
        case "report.restore": "Публикация восстановлена"
        case "report.dismiss": "Жалоба отклонена"
        case "report.appealed": "Подана апелляция"
        case "curator.added", "curator.removed": "Обновлён выбор редакции"
        case "role.granted": "Назначена роль"
        case "role.revoked": "Роль отозвана"
        default: "Изменение в ленте"
        }
    }
}
