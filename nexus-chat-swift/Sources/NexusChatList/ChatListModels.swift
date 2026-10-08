import Foundation
import NexusDomain

public enum ChatListScope: String, CaseIterable, Hashable, Identifiable,
    Sendable
{
    case inbox
    case archive

    public var id: Self { self }

    public var title: String {
        switch self {
        case .inbox: "Чаты"
        case .archive: "Архив"
        }
    }

    public var isArchived: Bool { self == .archive }

    func title(locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return title }
        return self == .inbox ? "Chats" : "Archive"
    }
}

public enum ChatListPhase: Equatable, Sendable {
    case idle
    case loading
    case content
    case empty
    case failed
}

public enum ChatListDataOrigin: Equatable, Sendable {
    case none
    case cache
    case remote
}

public enum ChatListFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case unread
    case personal
    case communities

    public var id: Self { self }

    public var title: String {
        switch self {
        case .all: "Все"
        case .unread: "Непрочитанные"
        case .personal: "Личные"
        case .communities: "Сообщества"
        }
    }

    /// Short visual labels for the four-item iPhone folder rail. `title`
    /// remains the complete semantic label announced by accessibility.
    public var compactTitle: String {
        switch self {
        case .all: "Все"
        case .unread: "Новые"
        case .personal: "Личные"
        case .communities: "Сообщества"
        }
    }

    func title(locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return title }
        return switch self {
        case .all: "All"
        case .unread: "Unread"
        case .personal: "Personal"
        case .communities: "Communities"
        }
    }

    func compactTitle(locale: Locale) -> String {
        locale.language.languageCode?.identifier == "ru" ? compactTitle : title(locale: locale)
    }

    public func includes(_ chat: ChatSummary) -> Bool {
        switch self {
        case .all: true
        case .unread: chat.unreadCount > 0
        case .personal: chat.kind == .personal || chat.kind == .secret
        case .communities: chat.kind == .group || chat.kind == .channel
        }
    }
}

/// Search scopes from Figma `6929:29043`. Production surfaces render only
/// scopes backed by the verified Nexus response; unimplemented server
/// features must not appear as disabled or deceptively interactive controls.
enum ChatListSearchCategory: String, CaseIterable, Identifiable, Sendable {
    case chats
    case channels
    case apps
    case posts
    case files
    case links
    case media

    var id: Self { self }

    var title: String {
        switch self {
        case .chats: "Чаты"
        case .channels: "Каналы"
        case .apps: "Приложения"
        case .posts: "Сообщения"
        case .files: "Файлы"
        case .links: "Ссылки"
        case .media: "Медиа"
        }
    }

    var isBackedByVerifiedContract: Bool {
        switch self {
        case .chats, .channels, .posts, .files, .links: true
        case .apps, .media: false
        }
    }

    func title(locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return title }
        return switch self {
        case .chats: "Chats"
        case .channels: "Channels"
        case .apps: "Apps"
        case .posts: "Messages"
        case .files: "Files"
        case .links: "Links"
        case .media: "Media"
        }
    }

    static var productionCases: [Self] {
        allCases.filter(\.isBackedByVerifiedContract)
    }
}

/// Account-screen-local search history used by the native search destination.
///
/// The current Nexus backend exposes account-wide search, but it does not
/// expose a verified endpoint for reading or deleting search history. `nil`
/// therefore means that the UI may show its deterministic chat suggestions;
/// once the user clears or selects an item, this value becomes an explicit
/// local ordering. Clearing this model never sends a request to the backend.
struct ChatListLocalRecentHistory: Equatable, Sendable {
    private(set) var explicitChatIDs: [ChatID]?

    init(explicitChatIDs: [ChatID]? = nil) {
        self.explicitChatIDs = explicitChatIDs
    }

    func visibleIDs(
        fallback: [ChatID],
        limit: Int
    ) -> [ChatID] {
        Array((explicitChatIDs ?? fallback).prefix(max(0, limit)))
    }

    mutating func record(
        _ chatID: ChatID,
        fallback: [ChatID],
        limit: Int
    ) {
        var values = explicitChatIDs ?? fallback
        values.removeAll { $0 == chatID }
        values.insert(chatID, at: 0)
        explicitChatIDs = Array(values.prefix(max(0, limit)))
    }

    mutating func remove(_ chatID: ChatID, fallback: [ChatID]) {
        explicitChatIDs = (explicitChatIDs ?? fallback).filter { $0 != chatID }
    }

    mutating func clear() {
        explicitChatIDs = []
    }
}

enum ChatListInteractiveSurface: Equatable, Sendable {
    case story(String)
    case archive
    case chat(ChatID)
}

/// Deterministic counterpart to the native list disclosure contract. SwiftUI
/// owns the physical `swipeActions` presentation; this state model makes the
/// routing and one-open-row/scroll-close rules independently testable without
/// replacing native gestures with a fragile custom offset implementation.
struct ChatListDisclosureState: Equatable, Sendable {
    private(set) var disclosedChatID: ChatID?

    init(disclosedChatID: ChatID? = nil) {
        self.disclosedChatID = disclosedChatID
    }

    mutating func disclose(_ chatID: ChatID) {
        disclosedChatID = chatID
    }

    mutating func closeForScroll() {
        disclosedChatID = nil
    }
}

enum ChatListInteractionContract {
    /// Matches the Figma contextual-menu hierarchy while retaining every
    /// mutation supported by the verified Nexus contract.
    static let contextMenuOrder: [ChatListMutation] = [
        .unread, .pin, .mute, .archive,
    ]

    static func allowsNativeSwipe(
        on surface: ChatListInteractiveSurface
    ) -> Bool {
        if case .chat = surface { return true }
        return false
    }

    static func routedChatID(
        for surface: ChatListInteractiveSurface
    ) -> ChatID? {
        guard case let .chat(chatID) = surface else { return nil }
        return chatID
    }
}

/// Pure policy for the pull-to-expand story rail shown in the chat list.
/// `offset` is the normalized scroll offset: zero at rest, negative while the
/// user pulls content down and positive after scrolling the list upward.
enum ChatListStoryRailPolicy {
    static let fullExpansionDistance: CGFloat = 78
    static let fullCollapseDistance: CGFloat = 78
    /// A strong pull starts only after the rail has completely opened. Keeping
    /// a second 92 pt stage makes an ordinary reveal and an intentional
    /// "open first unread" gesture unambiguous.
    static let firstStoryLaunchDistance: CGFloat = 92
    static let settleThreshold: CGFloat = 0.52
    static let collapseSettleDistance: CGFloat = 18
    /// Expanding the safe-area story slot can leave UIKit's normalized
    /// content offset around 30 pt until the next layout pass. Treat that
    /// transient inset compensation as the visual top so an immediate second
    /// pull is never ignored.
    static let expandedTopTolerance: CGFloat = 36

    /// Compact and expanded avatars cross-fade with complementary opacity.
    /// There is no invisible dead zone or visual step at the tap-activation
    /// threshold; geometry is controlled separately by the same pull progress.
    static func expandedOpacity(for progress: CGFloat) -> CGFloat {
        guard progress.isFinite else { return 0 }
        let progress = min(1, max(0, progress))
        return progress * progress * (3 - 2 * progress)
    }

    static func expansionProgress(for offset: CGFloat) -> CGFloat {
        min(1, max(0, -offset / fullExpansionDistance))
    }

    static func collapseProgress(for offset: CGFloat) -> CGFloat {
        min(
            1,
            max(0, 1 - (max(0, offset) / fullCollapseDistance))
        )
    }

    static func progress(
        for offset: CGFloat,
        restingExpanded: Bool
    ) -> CGFloat {
        restingExpanded
            ? collapseProgress(for: offset)
            : expansionProgress(for: offset)
    }

    static func firstStoryLaunchProgress(
        for offset: CGFloat,
        restingExpanded: Bool
    ) -> CGFloat {
        let pullDistance = max(0, -offset)
        let launchStart = restingExpanded ? 0 : fullExpansionDistance
        return min(
            1,
            max(
                0,
                (pullDistance - launchStart)
                    / firstStoryLaunchDistance
            )
        )
    }

    static func shouldLaunchFirstStory(progress: CGFloat) -> Bool {
        progress >= 1
    }

    /// The chat header reveals stories by default. Viewer launch is a separate
    /// opt-in so a long pull or native rebound cannot unexpectedly leave Chats.
    static func automaticLaunchProgress(
        for offset: CGFloat,
        restingExpanded: Bool,
        allowsAutomaticLaunch: Bool = false,
        hasLaunchableStory: Bool
    ) -> CGFloat {
        guard allowsAutomaticLaunch, hasLaunchableStory else { return 0 }
        return firstStoryLaunchProgress(
            for: offset,
            restingExpanded: restingExpanded
        )
    }

    /// Expanded chrome is driven from the gesture's own origin so a safe-area
    /// inset update cannot leave the next pull with a stale UIKit baseline.
    /// A downward gesture that begins inside the list is ordinary scrolling
    /// and must never stretch or launch Stories.
    static func tracksPan(
        translationY: CGFloat,
        startedAtTop: Bool,
        restingExpanded: Bool
    ) -> Bool {
        startedAtTop || (restingExpanded && translationY < 0)
    }

    /// An expanded rail deliberately remains open through its short collapse
    /// hysteresis. UIKit can therefore report a small positive offset even
    /// while the content is still visually at the rail's top boundary.
    static func startsAtVisualTop(
        normalizedOffset: CGFloat,
        restingExpanded: Bool
    ) -> Bool {
        if normalizedOffset <= 1 { return true }
        guard restingExpanded else { return false }
        return normalizedOffset <= expandedTopTolerance
    }

    static func gestureOffset(
        startOffset: CGFloat,
        translationY: CGFloat,
        restingExpanded: Bool
    ) -> CGFloat {
        restingExpanded
            ? -translationY
            : startOffset - translationY
    }

    /// Native `List` geometry returns to zero while its top rubber band
    /// settles. Preserve the furthest pull reached before that recovery so
    /// release can commit the interaction instead of snapping the rail shut.
    static func settlementProgress(
        currentProgress: CGFloat,
        peakPullProgress: CGFloat,
        wasExpanded: Bool
    ) -> CGFloat {
        let boundedCurrent = min(1, max(0, currentProgress))
        guard !wasExpanded else { return boundedCurrent }
        let boundedPeak = min(1, max(0, peakPullProgress))
        return max(boundedCurrent, boundedPeak)
    }

    /// Opening requires a deliberate pull, while an already-open rail yields
    /// after a short upward scroll, matching the directional Telegram gesture.
    static func shouldSettleExpanded(
        progress: CGFloat,
        wasExpanded: Bool
    ) -> Bool {
        let boundedProgress = min(1, max(0, progress))
        if wasExpanded {
            let collapseThreshold = collapseProgress(
                for: collapseSettleDistance
            )
            return boundedProgress > collapseThreshold
        }
        return boundedProgress >= settleThreshold
    }
}

enum ChatListHeaderAction: Hashable, Sendable {
    case createStory
    case composeMessage
}

enum ChatListControlCopy {
    static let done = "Готово"
    static let bulkRead = "Прочитать все"
    static let bulkArchive = "В архив"
    static let bulkDelete = "Удалить"
}

/// Small, deterministic presentation rules shared by the native chat list and
/// its accessibility output. Keeping these rules outside the view prevents
/// visual and VoiceOver counters from drifting apart.
enum ChatListPresentation {
    /// Cached conversations remain usable while an authoritative refresh is
    /// running. A blocking progress state is only appropriate before any
    /// renderable account data exists.
    static func showsBlockingLoading(
        phase: ChatListPhase,
        hasRenderableChats: Bool
    ) -> Bool {
        guard !hasRenderableChats else { return false }
        return phase == .idle || phase == .loading
    }

    /// Cached-fallback already carries the refresh failure and retry action in
    /// one truthful banner, so a second generic content error would duplicate
    /// both information and controls.
    static func showsStandaloneLoadError(
        phase: ChatListPhase,
        hasError: Bool,
        isShowingCachedFallback: Bool
    ) -> Bool {
        hasError && phase == .content && !isShowingCachedFallback
    }

    static func unreadBadge(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 999 ? "999+" : String(count)
    }

    static func chatCount(_ count: Int) -> String {
        russianCount(max(0, count), forms: ("чат", "чата", "чатов"))
    }

    static func chatCount(_ count: Int, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return chatCount(count) }
        let value = max(0, count)
        return "\(value) \(value == 1 ? "chat" : "chats")"
    }

    static func unreadCount(_ count: Int) -> String {
        guard count > 0 else { return "Нет непрочитанных сообщений" }
        return russianCount(
            count,
            forms: (
                "непрочитанное сообщение",
                "непрочитанных сообщения",
                "непрочитанных сообщений"
            )
        )
    }

    static func unreadCount(_ count: Int, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "en" else { return unreadCount(count) }
        guard count > 0 else { return "No unread messages" }
        return "\(count) unread message\(count == 1 ? "" : "s")"
    }

    static func kindName(_ kind: ChatKind) -> String {
        switch kind {
        case .personal: "Личный чат"
        case .secret: "Секретный чат"
        case .group: "Группа"
        case .channel: "Канал"
        case .saved: "Избранное"
        case .unknown: "Чат"
        }
    }

    static func kindName(_ kind: ChatKind, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "en" else { return kindName(kind) }
        switch kind {
        case .personal: return "Personal chat"
        case .secret: return "Secret chat"
        case .group: return "Group"
        case .channel: return "Channel"
        case .saved: return "Saved Messages"
        case .unknown: return "Chat"
        }
    }

    /// Server titles stay authoritative for normal chats. The saved-chat
    /// system row is the one exception: some deployed list responses still
    /// expose it as a personal/unknown chat named `Saved Messages`, while
    /// dedicated responses already use `kind=saved`. Both shapes represent
    /// the same reserved system surface and must render consistently.
    static func displayTitle(for chat: ChatSummary) -> String {
        isSavedMessages(chat) ? "Избранное" : chat.title
    }

    static func displayTitle(for chat: ChatSummary, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "en", isSavedMessages(chat) else {
            return displayTitle(for: chat)
        }
        return "Saved Messages"
    }

    static func isSavedMessages(_ chat: ChatSummary) -> Bool {
        if chat.kind == .saved { return true }
        let normalizedTitle = chat.title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
        return [
            "saved messages",
            "saved message",
            "избранное",
            "сохраненные сообщения",
            "сохранённые сообщения",
        ].contains(normalizedTitle)
    }

    static func timestamp(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
                .locale(locale)
            style.timeZone = calendar.timeZone
            return date.formatted(style)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return locale.language.languageCode?.identifier == "en" ? "Yesterday" : "Вчера"
        }
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: now),
           date >= calendar.startOfDay(for: weekAgo), date <= now
        {
            var style = Date.FormatStyle()
                .weekday(.abbreviated)
                .locale(locale)
            style.timeZone = calendar.timeZone
            return date.formatted(style)
        }
        var style = Date.FormatStyle()
            .day()
            .month(.twoDigits)
            .locale(locale)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func combinedCommunityResults(
        localChatIDs: some Sequence<ChatID>,
        groups: [GlobalSearchChatResult],
        channels: [GlobalSearchChatResult]
    ) -> [GlobalSearchChatResult] {
        var seen = Set(localChatIDs.map(\.rawValue))
        return (groups + channels).filter { result in
            guard result.kind == .group || result.kind == .channel else {
                return false
            }
            return seen.insert(result.chatID).inserted
        }
    }

    private static func russianCount(
        _ count: Int,
        forms: (one: String, few: String, many: String)
    ) -> String {
        let lastTwo = count % 100
        let form: String
        if (11...14).contains(lastTwo) {
            form = forms.many
        } else {
            switch count % 10 {
            case 1: form = forms.one
            case 2...4: form = forms.few
            default: form = forms.many
            }
        }
        return "\(count) \(form)"
    }
}

public enum ChatListMutation: String, CaseIterable, Identifiable, Sendable {
    case archive
    case pin
    case mute
    case unread

    public var id: Self { self }

    public var systemImage: String {
        switch self {
        case .archive: "archivebox"
        case .pin: "pin"
        case .mute: "bell.slash"
        case .unread: "envelope.badge"
        }
    }

    public func title(for chat: ChatSummary, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return title(for: chat) }
        return switch self {
        case .archive: chat.isArchived ? "Unarchive" : "Archive"
        case .pin: chat.isPinned ? "Unpin" : "Pin"
        case .mute: chat.isMuted ? "Unmute" : "Mute"
        case .unread: chat.unreadCount > 0 ? "Mark as read" : "Mark as unread"
        }
    }

    public func title(for chat: ChatSummary) -> String {
        switch self {
        case .archive:
            chat.isArchived ? "Вернуть из архива" : "Архивировать"
        case .pin:
            chat.isPinned ? "Открепить" : "Закрепить"
        case .mute:
            chat.isMuted ? "Включить уведомления" : "Выключить уведомления"
        case .unread:
            chat.unreadCount > 0
                ? "Отметить прочитанным" : "Отметить непрочитанным"
        }
    }
}

public enum ChatListMutationAvailability: Equatable, Sendable {
    case enabled
    case inProgress
    case disabled(reason: String)
}

public struct ChatListMutationPolicy: Equatable, Sendable {
    public let allowsVerifiedLegacyContracts: Bool
    public let disabledReason: String?

    public init(
        allowsVerifiedLegacyContracts: Bool,
        disabledReason: String? = nil
    ) {
        self.allowsVerifiedLegacyContracts = allowsVerifiedLegacyContracts
        self.disabledReason = disabledReason
    }

    public func availability(
        for mutation: ChatListMutation,
        chat: ChatSummary
    ) -> ChatListMutationAvailability {
        if mutation == .archive, chat.kind == .saved {
            return .disabled(reason: "Избранное нельзя архивировать")
        }
        guard allowsVerifiedLegacyContracts else {
            return .disabled(
                reason: disabledReason ?? "Действие временно недоступно"
            )
        }
        return .enabled
    }

    public static let verifiedLegacyContracts = ChatListMutationPolicy(
        allowsVerifiedLegacyContracts: true
    )

    public static let unverifiedRemoteContracts = ChatListMutationPolicy(
        allowsVerifiedLegacyContracts: false,
        disabledReason: "Изменения недоступны до проверки серверного контракта"
    )
}

public enum ChatListOrdering {
    /// Canonical complete account snapshot used for transactional persistence.
    /// Unlike presentation pages this intentionally has no client-side limit:
    /// the verified legacy `/chats/` response is unpaginated and authoritative.
    public static func accountSnapshot(
        _ chats: [ChatSummary],
        accountID: AccountID
    ) -> [ChatSummary] {
        var unique: [ChatID: ChatSummary] = [:]
        for chat in chats where chat.accountID == accountID
            && !chat.chatID.isEmpty
        {
            guard let current = unique[chat.chatID] else {
                unique[chat.chatID] = chat
                continue
            }
            if shouldReplace(current, with: chat) {
                unique[chat.chatID] = chat
            }
        }
        return sorted(unique.values)
    }

    public static func canonicalized(
        _ chats: [ChatSummary],
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) -> [ChatSummary] {
        var unique: [ChatID: ChatSummary] = [:]
        for chat in chats where chat.accountID == accountID
            && !chat.chatID.isEmpty
            && chat.isArchived == scope.isArchived
        {
            guard let current = unique[chat.chatID] else {
                unique[chat.chatID] = chat
                continue
            }
            if shouldReplace(current, with: chat) {
                unique[chat.chatID] = chat
            }
        }
        return Array(sorted(unique.values).prefix(clampedLimit(limit)))
    }

    public static func sorted(_ chats: some Sequence<ChatSummary>)
        -> [ChatSummary]
    {
        chats.sorted(by: precedes)
    }

    public static func filtered(
        _ chats: [ChatSummary],
        query: String
    ) -> [ChatSummary] {
        let terms = normalized(query)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !terms.isEmpty else { return chats }

        return chats.filter { chat in
            let haystack = normalized(
                [chat.title, chat.subtitle ?? "", chat.chatID.rawValue]
                    .joined(separator: " ")
            )
            return terms.allSatisfy(haystack.contains)
        }
    }

    private static func shouldReplace(
        _ current: ChatSummary,
        with candidate: ChatSummary
    ) -> Bool {
        if candidate.version != current.version {
            return candidate.version > current.version
        }
        let currentTime = current.lastMessageAt ?? .distantPast
        let candidateTime = candidate.lastMessageAt ?? .distantPast
        if candidateTime != currentTime { return candidateTime > currentTime }
        if candidate.isPinned != current.isPinned { return candidate.isPinned }
        return candidate.unreadCount > current.unreadCount
    }

    private static func precedes(_ lhs: ChatSummary, _ rhs: ChatSummary) -> Bool {
        if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
        let lhsTime = lhs.lastMessageAt ?? .distantPast
        let rhsTime = rhs.lastMessageAt ?? .distantPast
        if lhsTime != rhsTime { return lhsTime > rhsTime }
        let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return lhs.chatID.rawValue < rhs.chatID.rawValue
    }

    private static func normalized(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "ru_RU")
        )
    }

    private static func clampedLimit(_ limit: Int) -> Int {
        max(1, min(limit, 1_000))
    }
}

/// Relative presets resolve once on user selection, keeping retries/cache keys
/// stable rather than moving the date range on every render or keystroke.
enum ChatListSearchPeriod: String, CaseIterable, Identifiable {
    case anytime, week, month, year
    var id: Self { self }

    func title(locale: Locale) -> String {
        let russian = locale.language.languageCode?.identifier == "ru"
        return switch self {
        case .anytime: russian ? "Любое время" : "Any time"
        case .week: russian ? "За неделю" : "Past week"
        case .month: russian ? "За месяц" : "Past month"
        case .year: russian ? "За год" : "Past year"
        }
    }

    func filters(content: GlobalSearchFilters.Content, now: Date, calendar: Calendar = .current) -> GlobalSearchFilters {
        let component: Calendar.Component
        switch self {
        case .anytime: return GlobalSearchFilters(content: content)
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        return GlobalSearchFilters(
            content: content,
            dateFrom: calendar.date(byAdding: component, value: -1, to: now),
            dateTo: now
        )
    }
}
