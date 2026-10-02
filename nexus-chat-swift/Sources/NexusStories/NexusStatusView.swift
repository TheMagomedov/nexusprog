import NexusDesignSystem
import Observation
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A dedicated, non-refreshable status destination. Stories remain backed by
/// the existing authoritative store; this view only changes their navigation
/// and presentation so chats no longer own a second status surface.
public struct NexusStatusView: View {
    @Environment(\.locale) private var locale

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Bindable private var store: NexusStoriesStore

    private let currentUser: StoryOwnerSummary

    @State private var selection: NexusStatusSelection?
    @State private var showsArchive = false
    @State private var composerMode: StoryComposerMode?

    public init(
        store: NexusStoriesStore,
        currentUser: StoryOwnerSummary
    ) {
        self.store = store
        self.currentUser = currentUser
    }

    public var body: some View {
        statusPresentation(
            ZStack {
                canvasBackground.ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 22) {
                        ownStatusCard
                        statusContent
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .nexusSoftScrollEdges()
            }
            .navigationTitle(copy("Статус", "Status"))
            .statusNavigationTitleStyle()
            .toolbar { statusToolbar }
            .task {
                guard store.phase == .idle else { return }
                await store.load()
            }
            .animation(
                NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
                value: store.groups
            )
            .animation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
                value: store.phase
            )
            .accessibilityIdentifier("status-screen")
        )
    }

    private var ownStatusCard: some View {
        HStack(spacing: 12) {
            Button(action: openOwnStatus) {
                ZStack(alignment: .bottomTrailing) {
                    statusAvatar(
                        url: currentUser.avatarURL ?? store.ownGroup?.displayAvatarURL,
                        title: currentUser.displayName,
                        viewed: store.ownGroup?.stories.map { _ in true } ?? [],
                        diameter: 64,
                        imageSize: 54
                    )

                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(colorScheme == .dark ? .black : .white)
                        .frame(width: 25, height: 25)
                        .background(Color.primary, in: Circle())
                        .overlay(
                            Circle().stroke(canvasBackground, lineWidth: 2.5)
                        )
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(
                store.ownGroup == nil
                    ? copy("Добавить статус", "Add status") : copy("Открыть мой статус", "Open my status")
            )
            .accessibilityHint(copy("Статус исчезнет через 24 часа", "This status disappears after 24 hours"))

            VStack(alignment: .leading, spacing: 3) {
                Text(copy("Добавить статус", "Add status"))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
                Text(copy("Исчезает через 24 часа", "Disappears after 24 hours"))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            statusComposerButton(
                systemImage: "camera",
                label: copy("Статус с фото или видео", "Photo or video status"),
                mode: .media,
                showsPlusBadge: true
            )

            statusComposerButton(
                systemImage: "pencil",
                label: copy("Текстовый статус", "Text status"),
                mode: .text
            )
            .disabled(!store.publishingCapabilities.allowsTextStories)
            .opacity(store.publishingCapabilities.allowsTextStories ? 1 : 0.46)
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 96)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("status-own-card")
    }

    private func statusComposerButton(
        systemImage: String,
        label: String,
        mode: StoryComposerMode,
        showsPlusBadge: Bool = false
    ) -> some View {
        Button {
            openComposer(mode)
        } label: {
            NexusLiquidOrb(isInteractive: true) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: systemImage)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(Color.primary)
                    if showsPlusBadge {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.primary)
                            .offset(x: 3, y: 3)
                    }
                }
                .frame(width: 46, height: 46)
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var statusContent: some View {
        if store.groups.isEmpty {
            switch store.phase {
            case .idle, .loading:
                statusLoading
            case .failed:
                statusUnavailable
            case .content, .empty:
                statusEmpty
            }
        } else {
            let recent = peerGroups.filter(\.hasUnviewed)
            let viewed = peerGroups.filter { !$0.hasUnviewed }

            if !recent.isEmpty {
                statusSection(title: copy("Последние", "Recent"), groups: recent)
            }
            if !viewed.isEmpty {
                statusSection(
                    title: copy("Просмотренные обновления", "Viewed updates"),
                    groups: viewed
                )
            }
            if recent.isEmpty, viewed.isEmpty {
                statusEmpty
            }
        }
    }

    private func statusSection(
        title: String,
        groups: [StoryGroup]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.id) {
                    index,
                    group in
                    statusRow(group)
                    if index < groups.count - 1 {
                        Divider().padding(.leading, 86)
                    }
                }
            }
            .background(cardBackground, in: RoundedRectangle(
                cornerRadius: 28,
                style: .continuous
            ))
            .clipShape(RoundedRectangle(
                cornerRadius: 28,
                style: .continuous
            ))
        }
    }

    private func statusRow(_ group: StoryGroup) -> some View {
        Button {
            selection = NexusStatusSelection(id: group.id)
        } label: {
            HStack(spacing: 14) {
                statusAvatar(
                    url: group.displayAvatarURL,
                    title: group.displayTitle,
                    viewed: group.stories.map(\.viewedByMe)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(group.displayTitle)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    statusSubtitle(group)
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 82)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(statusAccessibilityLabel(group))
        .accessibilityHint(copy("Открывает статус", "Opens status"))
        .accessibilityIdentifier("status-row-\(group.id)")
    }

    private func statusAvatar(
        url: URL?,
        title: String,
        viewed: [Bool],
        diameter: CGFloat = 68,
        imageSize: CGFloat = 58
    ) -> some View {
        ZStack {
            if viewed.isEmpty {
                Circle()
                    .stroke(Color.secondary.opacity(0.42), lineWidth: 2.5)
            } else {
                NexusSegmentedRing(
                    viewed: viewed,
                    lineWidth: 2.75,
                    gapDegrees: 5,
                    activeColor: Color.primary,
                    viewedColor: Color.secondary.opacity(0.46)
                )
            }
            StoryAvatar(url: url, title: title, size: imageSize)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }

    private var statusLoading: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(NexusColor.loadingIndicator)
                .controlSize(.regular)
            Text(copy("Загружаем статусы", "Loading statuses"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 190)
        .accessibilityElement(children: .combine)
    }

    private var statusEmpty: some View {
        statusPlaceholder(
            systemImage: "circle.dashed",
            title: copy("Новых статусов пока нет", "No new statuses yet"),
            detail: copy("Здесь появятся обновления ваших контактов", "Updates from your contacts will appear here")
        )
    }

    private var statusUnavailable: some View {
        VStack(spacing: 14) {
            statusPlaceholder(
                systemImage: "wifi.slash",
                title: copy("Статусы сейчас недоступны", "Statuses unavailable"),
                detail: copy("Можно повторить загрузку без обновления жестом", "Try loading again")
            )
            Button(copy("Повторить", "Retry")) {
                Task { await store.load() }
            }
            .buttonStyle(.bordered)
            .tint(.primary)
        }
    }

    private func statusPlaceholder(
        systemImage: String,
        title: String,
        detail: String
    ) -> some View {
        VStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.system(size: 38, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 170)
        .background(cardBackground, in: RoundedRectangle(
            cornerRadius: 28,
            style: .continuous
        ))
        .accessibilityElement(children: .combine)
    }

    @ToolbarContentBuilder
    private var statusToolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button {
                    openComposer(.media)
                } label: {
                    Label(copy("Новый статус", "New status"), systemImage: "plus")
                }
                Button {
                    Task { await store.load() }
                } label: {
                    Label(copy("Обновить", "Refresh"), systemImage: "arrow.clockwise")
                }
                Button {
                    showsArchive = true
                } label: {
                    Label(copy("Архив статусов", "Status archive"), systemImage: "archivebox")
                }
            } label: {
                NexusLiquidOrb(isInteractive: true) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 44, height: 44)
                }
            }
            .accessibilityLabel(copy("Действия статусов", "Status actions"))
        }
    }

    private var peerGroups: [StoryGroup] {
        store.groups.filter { group in
            group.isChannel || group.owner?.id != store.currentUserID
        }
    }

    private func openOwnStatus() {
        if let ownGroup = store.ownGroup {
            selection = NexusStatusSelection(id: ownGroup.id)
        } else {
            openComposer(.media)
        }
    }

    private func openComposer(_ requestedMode: StoryComposerMode) {
        // The mode is the presentation item, so the first sheet cannot
        // capture an older mode before a separate presentation flag changes.
        composerMode = requestedMode
    }

    private func statusSubtitle(_ group: StoryGroup) -> some View {
        HStack(spacing: 6) {
            NexusRelativeTimestamp(date: group.latestAt)
            if group.stories.count > 1 { Text("•  \(group.stories.count)") }
        }
    }

    private func statusAccessibilityLabel(_ group: StoryGroup) -> String {
        let unseen = group.hasUnviewed ? copy(", есть непросмотренные", ", has unseen updates") : ""
        return copy("\(group.displayTitle), статусов: \(group.stories.count)\(unseen)", "\(group.displayTitle), statuses: \(group.stories.count)\(unseen)")
    }

    private var canvasBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemBackground)
        #elseif canImport(AppKit)
        Color(nsColor: .windowBackgroundColor)
        #else
        colorScheme == .dark ? .black : .white
        #endif
    }

    private var cardBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemBackground)
        #elseif canImport(AppKit)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.primary.opacity(0.07)
        #endif
    }

    @ViewBuilder
    private func statusPresentation<Content: View>(
        _ content: Content
    ) -> some View {
        #if os(iOS)
        content
            .fullScreenCover(item: $selection) { value in
                NexusStoryViewer(store: store, groupID: value.id)
                    .presentationBackground(.clear)
            }
            .sheet(item: $composerMode) { mode in
                NexusStoryComposer(
                    store: store,
                    initialMode: mode
                )
            }
            .sheet(isPresented: $showsArchive) {
                NavigationStack {
                    NexusStoryArchiveView(store: store)
                }
            }
        #else
        content
            .sheet(item: $selection) { value in
                NexusStoryViewer(store: store, groupID: value.id)
            }
            .sheet(item: $composerMode) { mode in
                NexusStoryComposer(
                    store: store,
                    initialMode: mode
                )
            }
            .sheet(isPresented: $showsArchive) {
                NavigationStack {
                    NexusStoryArchiveView(store: store)
                }
            }
        #endif
    }
}

struct NexusStoryArchiveView: View {
    @Environment(\.locale) private var locale

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusStoriesStore

    var body: some View {
        Group {
            switch store.archivePhase {
            case .idle, .loading:
                ProgressView(copy("Загружаем архив…", "Loading archive…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message):
                ContentUnavailableView {
                    Label(copy("Архив недоступен", "Archive unavailable"), systemImage: "archivebox")
                } description: {
                    Text(message)
                } actions: {
                    Button(copy("Повторить", "Retry")) {
                        Task { await store.loadArchive() }
                    }
                }
            case .empty:
                ContentUnavailableView(
                    copy("Архив пуст", "Archive is empty"),
                    systemImage: "archivebox",
                    description: Text(copy("Завершённые статусы появятся здесь", "Expired statuses will appear here"))
                )
            case .content:
                List(store.archivedStories) { story in
                    NavigationLink {
                        NexusStoryViewersView(store: store, storyID: story.id)
                    } label: {
                        HStack(spacing: 13) {
                            archiveThumbnail(story)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(archiveTitle(story))
                                    .font(.body.weight(.semibold))
                                    .lineLimit(2)
                                Text(story.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Label(
                                "\(story.viewsCount)",
                                systemImage: "eye.fill"
                            )
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .labelStyle(.titleAndIcon)
                        }
                        .frame(minHeight: 60)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(copy("Архив статусов", "Status archive"))
        .storyCompactNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(copy("Готово", "Done")) { dismiss() }
            }
        }
        .task {
            if store.archivePhase == .idle {
                await store.loadArchive()
            }
        }
    }

    @ViewBuilder
    private func archiveThumbnail(_ story: StoryItem) -> some View {
        if let url = story.mediaURL, story.mediaKind == .image {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ProgressView().controlSize(.small)
            }
            .frame(width: 54, height: 54)
            .background(.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else {
            Image(systemName: story.mediaKind == .video ? "video.fill" : "text.quote")
                .font(.title3)
                .frame(width: 54, height: 54)
                .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func archiveTitle(_ story: StoryItem) -> String {
        let caption = story.caption?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ) ?? ""
        if !caption.isEmpty { return caption }
        switch story.mediaKind {
        case .image: return copy("Фото", "Photo")
        case .video: return copy("Видео", "Video")
        case .text: return copy("Текстовый статус", "Text status")
        }
    }
}

struct NexusStoryViewersView: View {
    @Environment(\.locale) private var locale

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Bindable var store: NexusStoriesStore
    let storyID: String

    var body: some View {
        Group {
            switch store.viewerPhaseByStoryID[storyID] ?? .idle {
            case .idle, .loading:
                ProgressView(copy("Загружаем просмотры…", "Loading viewers…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(message):
                ContentUnavailableView {
                    Label(copy("Просмотры недоступны", "Viewers unavailable"), systemImage: "eye.slash")
                } description: {
                    Text(message)
                } actions: {
                    Button(copy("Повторить", "Retry")) {
                        Task { await store.loadViewers(storyID: storyID) }
                    }
                }
            case .empty:
                ContentUnavailableView(
                    copy("Пока нет просмотров", "No views yet"),
                    systemImage: "eye",
                    description: Text(copy("Зрители появятся после просмотра статуса", "People who view this status will appear here"))
                )
            case .content:
                List(store.viewersByStoryID[storyID] ?? []) { owner in
                    HStack(spacing: 12) {
                        AsyncImage(url: owner.avatarURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(owner.displayName)
                                .font(.body.weight(.semibold))
                            if !owner.username.isEmpty {
                                Text("@\(owner.username)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(minHeight: 52)
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(copy("Просмотры", "Views"))
        .storyCompactNavigationTitle()
        .task {
            if store.viewerPhaseByStoryID[storyID] == nil {
                await store.loadViewers(storyID: storyID)
            }
        }
    }
}

private struct NexusStatusSelection: Identifiable {
    let id: String
}

private extension View {
    @ViewBuilder
    func statusNavigationTitleStyle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.large)
        #else
        self
        #endif
    }

    @ViewBuilder
    func storyCompactNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
