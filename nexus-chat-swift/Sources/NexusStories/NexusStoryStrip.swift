import NexusDesignSystem
import Observation
import SwiftUI

#if canImport(PhotosUI)
import CoreTransferable
import PhotosUI
import UniformTypeIdentifiers
#endif

#if canImport(AVKit)
import AVKit
#endif

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

#if canImport(PhotosUI)
private struct StagedStoryPickerMedia: Transferable, Sendable {
    let media: PreparedStoryMedia

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try await importFile(received.file, kind: .image)
        }
        FileRepresentation(importedContentType: .movie) { received in
            try await importFile(received.file, kind: .video)
        }
    }

    private static func importFile(
        _ source: URL,
        kind: StoryMediaKind
    ) async throws -> StagedStoryPickerMedia {
        let media = try StoryMediaDraftStager.stage(from: source, kind: kind)
        do {
            try Task.checkCancellation()
            return StagedStoryPickerMedia(media: media)
        } catch {
            media.removeTemporaryFile()
            throw error
        }
    }
}
#endif

public struct NexusStoryStrip: View {
    @Environment(\.nexusTopChromeSlotPresentation) private var presentation
    @Environment(\.nexusTopChromeSlotIsActive) private var isActiveProjection
    @Environment(\.nexusTopChromeStoryLaunchProgress)
    private var storyLaunchProgress
    @Environment(\.nexusTopChromeStoryLaunchRequest)
    private var storyLaunchRequest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption2) private var ownTitlePointSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption2) private var captionLineHeight: CGFloat = 14
    @Bindable private var store: NexusStoriesStore
    private let currentUser: StoryOwnerSummary?
    private let composerRequest: Int

    @State private var selection: StorySelection?
    @State private var composerMode: StoryComposerMode?
    @State private var showsArchive = false
    @State private var showsPublishingActivity = false
    @State private var storyRailPositionID: String? =
        StoryRailPresentationPolicy.ownTileID
    @State private var didPrepareStoryRail = false
    @State private var railPreparationID = UUID()
    @State private var lastVisibleRailPositionID: String?
    @State private var isVisible = false
    @State private var pendingLaunchGroupID: String?
    @State private var playedLaunchThresholdHaptic = false
    @Namespace private var storyTransition

    public init(
        store: NexusStoriesStore,
        currentUser: StoryOwnerSummary? = nil,
        composerRequest: Int = 0
    ) {
        self.store = store
        self.currentUser = currentUser
        self.composerRequest = composerRequest
    }

    public var body: some View {
        viewerPresentation(
            presentationContent
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(
                NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
                value: store.phase
            )
            .animation(
                NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
                value: presentationMotionKey
            )
            .task {
                // Both projections share one store. Its mounted expanded rail
                // owns loading, even while clipped closed. Switching which
                // projection accepts taps must not cancel an in-flight load.
                guard case .expanded = presentation else { return }
                if store.phase == .idle { await store.load() }
            }
            .task(id: store.isPublishing) {
                if store.isPublishing {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    guard !Task.isCancelled else { return }
                    showsPublishingActivity = true
                } else {
                    showsPublishingActivity = false
                }
            }
            .sheet(item: $composerMode) { mode in
                NexusStoryComposer(store: store, initialMode: mode)
            }
            .sheet(isPresented: $showsArchive) {
                NavigationStack {
                    NexusStoryArchiveView(store: store)
                }
            }
            .preference(
                key:
                    NexusTopChromeStoryLaunchAvailabilityPreferenceKey.self,
                value: hasLaunchablePeerStory
            )
            .onChange(of: composerRequest) { oldValue, newValue in
                guard isActiveProjection, newValue > oldValue else { return }
                composerMode = .media
            }
            .onChange(of: storyLaunchRequest) { oldValue, newValue in
                guard isVisible, isActiveProjection, newValue > oldValue else { return }
                guard case .expanded = presentation else { return }
                guard let groupID =
                    StoryRailPresentationPolicy.automaticLaunchGroupID(
                        groups: store.visibleGroups,
                        currentUserID: store.currentUserID
                    )
                else { return }
                pendingLaunchGroupID = groupID
            }
            .onChange(of: storyLaunchProgress) { _, newValue in
                guard isActiveProjection else { return }
                if playedLaunchThresholdHaptic {
                    if newValue <= 0.01 {
                        playedLaunchThresholdHaptic = false
                    }
                    return
                }
                guard newValue >= 1 else { return }
                guard StoryRailPresentationPolicy.automaticLaunchGroupID(
                    groups: store.visibleGroups,
                    currentUserID: store.currentUserID
                ) != nil else { return }
                playedLaunchThresholdHaptic = true
                playLaunchThresholdHaptic()
            }
            .onAppear { isVisible = true }
            .onDisappear {
                isVisible = false
                pendingLaunchGroupID = nil
            }
        )
    }

    private var hasLaunchablePeerStory: Bool {
        guard case .expanded = presentation else { return false }
        return StoryRailPresentationPolicy.automaticLaunchGroupID(
            groups: store.visibleGroups,
            currentUserID: store.currentUserID
        ) != nil
    }

    private var presentationMotionKey: String {
        switch presentation {
        case .expanded: "expanded"
        case .compact: "compact"
        }
    }

    @ViewBuilder
    private var presentationContent: some View {
        switch presentation {
        case .expanded:
            storyRail
                .transition(stripTransition)
        case .compact:
            compactStoryStack
                .transition(stripTransition)
        }
    }

    private var stripTransition: AnyTransition {
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
    }

    /// A visual summary inside ChatListView's single 44 pt reveal button.
    /// Individual 32 pt avatars are decorative; viewing starts from a tile in
    /// the expanded rail, so overlapping avatars never become tiny controls.
    private var compactStoryStack: some View {
        let groups = Array(store.visibleGroups.prefix(3))
        return ZStack(alignment: .leading) {
            if groups.isEmpty {
                ZStack(alignment: .bottomTrailing) {
                    compactAvatar(
                        url: currentUser?.avatarURL,
                        title: currentUser?.displayName ?? "Nexus",
                        viewed: []
                    )
                    Image(systemName: "plus")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 11, height: 11)
                        .background(NexusColor.electricBlue, in: Circle())
                        .overlay(Circle().stroke(.background, lineWidth: 1))
                }
            } else {
                ForEach(Array(groups.enumerated()), id: \.element.id) {
                    index, group in
                    let fan = StoryRailPresentationPolicy.compactFan(
                        index: index,
                        count: groups.count,
                        progress: reduceMotion ? 0 : storyLaunchProgress
                    )
                    compactAvatar(
                        url: group.displayAvatarURL,
                        title: group.displayTitle,
                        viewed: group.stories.map(\.viewedByMe)
                    )
                    .scaleEffect(fan.scale)
                    .rotationEffect(.degrees(fan.rotationDegrees))
                    .offset(x: fan.xOffset, y: fan.yOffset)
                    .zIndex(Double(groups.count - index))
                }
            }
        }
        .frame(width: 60, height: 32, alignment: .leading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func compactAvatar(
        url: URL?,
        title: String,
        viewed: [Bool]
    ) -> some View {
        ZStack {
            if viewed.isEmpty {
                Circle()
                    .stroke(Color.secondary.opacity(0.32), lineWidth: 1.5)
            } else {
                NexusSegmentedRing(
                    viewed: viewed,
                    lineWidth: 1.75,
                    gapDegrees: 5,
                    activeColor: NexusColor.electricBlue
                )
            }
            StoryAvatar(url: url, title: title, size: 25)
        }
        .frame(width: 32, height: 32)
        .background(.background, in: Circle())
        .contentShape(Circle())
    }

    private var storyRail: some View {
        let createTileIsReady = didPrepareStoryRail
        let reducesCreateTileMotion = reduceMotion
        return GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(
                        spacing: StoryCreateRevealPolicy.itemSpacing
                    ) {
                        StoryCreateRailTile {
                            composerMode = .media
                        }
                        .padding(
                            .leading,
                            StoryCreateRevealPolicy.contentInset
                        )
                        .padding(
                            .trailing,
                            StoryCreateRevealPolicy.trailingGuard
                        )
                        .id(StoryRailPresentationPolicy.createTileID)
                        .scrollTransition(.interactive, axis: .horizontal) {
                            content, phase in
                            content
                                .opacity(
                                    createTileIsReady
                                        ? (
                                            reducesCreateTileMotion
                                                ? (phase.isIdentity ? 1 : 0)
                                                : StoryCreateRevealPolicy
                                                    .visualProgress(
                                                        phaseValue: phase.value
                                                    )
                                        )
                                        : 0
                                )
                                .scaleEffect(
                                    reducesCreateTileMotion
                                        ? 1
                                        : 0.76 + (
                                            0.24
                                                * StoryCreateRevealPolicy
                                                    .visualProgress(
                                                        phaseValue: phase.value
                                                    )
                                        ),
                                    anchor: .trailing
                                )
                                .offset(
                                    x: reducesCreateTileMotion
                                        ? 0 : -10 * (
                                            1
                                                - StoryCreateRevealPolicy
                                                    .visualProgress(
                                                        phaseValue: phase.value
                                                    )
                                        )
                                )
                        }
                        .transition(stripTransition)

                        ownTile
                            .padding(
                                .leading,
                                StoryCreateRevealPolicy.contentInset
                            )
                            .id(StoryRailPresentationPolicy.ownTileID)
                            .scrollTransition(
                                .interactive,
                                axis: .horizontal
                            ) { content, phase in
                                content
                                    .opacity(
                                        StoryRailPresentationPolicy.depth(
                                            phaseValue:
                                                reducesCreateTileMotion
                                                    ? 0 : phase.value
                                        ).opacity
                                    )
                                    .scaleEffect(
                                        StoryRailPresentationPolicy.depth(
                                            phaseValue:
                                                reducesCreateTileMotion
                                                    ? 0 : phase.value
                                        ).scale
                                    )
                                    .offset(
                                        y: StoryRailPresentationPolicy.depth(
                                            phaseValue:
                                                reducesCreateTileMotion
                                                    ? 0 : phase.value
                                        ).yOffset
                                    )
                                    .rotation3DEffect(
                                        .degrees(
                                            StoryRailPresentationPolicy.depth(
                                                phaseValue:
                                                    reducesCreateTileMotion
                                                        ? 0 : phase.value
                                            ).rotationDegrees
                                        ),
                                        axis: (x: 0, y: 1, z: 0),
                                        perspective: 0.45
                                    )
                            }
                            .transition(stripTransition)

                        if store.visibleGroups.isEmpty {
                            switch store.phase {
                            case .idle, .loading:
                                loadingStrip.frame(width: 220)
                            case let .failed(message):
                                failureStrip(message).frame(width: 240)
                            default:
                                EmptyView()
                            }
                        }

                        let launchGroupID =
                            StoryRailPresentationPolicy
                                .automaticLaunchGroupID(
                                    groups: store.visibleGroups,
                                    currentUserID: store.currentUserID
                                )
                        ForEach(peerGroups) { group in
                            StoryRailTile(
                                title: group.displayTitle,
                                avatarURL: group.displayAvatarURL,
                                hasStory: true,
                                hasUnviewed: group.hasUnviewed,
                                viewedSegments: group.stories.map(\.viewedByMe),
                                showsAddBadge: false,
                                transitionID: group.id,
                                transitionNamespace: storyTransition,
                                emphasisProgress:
                                    group.id == launchGroupID
                                        ? storyLaunchProgress : 0
                            ) {
                                selection = StorySelection(id: group.id)
                            }
                            .contextMenu {
                                Button { store.hideGroup(id: group.id) } label: {
                                    Label(copy("Скрыть из ленты историй", "Hide from the story rail"), systemImage: "eye.slash")
                                }
                                .accessibilityIdentifier("story-hide-\(group.id)")
                            }
                            .accessibilityAction(named: copy("Скрыть из ленты историй", "Hide from the story rail")) {
                                store.hideGroup(id: group.id)
                            }
                            .id(
                                StoryRailPresentationPolicy.peerTileID(
                                    group.id
                                )
                            )
                            .scrollTransition(
                                .interactive,
                                axis: .horizontal
                            ) { content, phase in
                                content
                                    .opacity(
                                        StoryRailPresentationPolicy.depth(
                                            phaseValue:
                                                reducesCreateTileMotion
                                                    ? 0 : phase.value
                                        ).opacity
                                    )
                                    .scaleEffect(
                                        StoryRailPresentationPolicy.depth(
                                            phaseValue:
                                                reducesCreateTileMotion
                                                    ? 0 : phase.value
                                        ).scale
                                    )
                                    .offset(
                                        y: StoryRailPresentationPolicy.depth(
                                            phaseValue:
                                                reducesCreateTileMotion
                                                    ? 0 : phase.value
                                        ).yOffset
                                    )
                                    .rotation3DEffect(
                                        .degrees(
                                            StoryRailPresentationPolicy.depth(
                                                phaseValue:
                                                    reducesCreateTileMotion
                                                        ? 0 : phase.value
                                            ).rotationDegrees
                                        ),
                                        axis: (x: 0, y: 1, z: 0),
                                        perspective: 0.45
                                    )
                            }
                            .zIndex(group.id == launchGroupID ? 2 : 1)
                            .transition(stripTransition)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.trailing, StoryCreateRevealPolicy.contentInset)
                    .padding(.vertical, 5)
                    .frame(
                        minWidth:
                            StoryCreateRevealPolicy.minimumContentWidth(
                                viewportWidth: geometry.size.width
                            ),
                        alignment: .leading
                    )
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.always, axes: .horizontal)
                .scrollTargetBehavior(LeadingStoryCreateRevealBehavior())
                .scrollPosition(
                    id: $storyRailPositionID,
                    anchor: .leading
                )
                .animation(
                    NexusMotion.resolved(
                        .standard,
                        reduceMotion: reduceMotion
                    ),
                    value: store.visibleGroups.map(\.id)
                )
                .task(id: railPreparationID) {
                    // The expanded projection stays mounted behind the host's
                    // clipping. Prepare it there, before a pull exposes it;
                    // crossing the interactive threshold is not a new rail.
                    guard pendingLaunchGroupID == nil else { return }
                    prepareStoryRail(using: proxy)
                }
                .onChange(of: storyRailPositionID) { _, positionID in
                    guard isActiveProjection, let positionID else { return }
                    lastVisibleRailPositionID = positionID
                }
                .onChange(of: composerMode) { previousMode, mode in
                    guard previousMode != nil, mode == nil else { return }
                    railPreparationID = UUID()
                }
                .task(id: StoryRailLaunchKey(groupID: pendingLaunchGroupID, isActive: isActiveProjection)) {
                    guard isActiveProjection, let groupID = pendingLaunchGroupID else { return }
                    let targetID =
                        StoryRailPresentationPolicy.peerTileID(groupID)
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        storyRailPositionID = targetID
                        proxy.scrollTo(targetID, anchor: .leading)
                    }
                    await Task.yield()
                    // Cancellation belongs to this visible rail/request. A
                    // previous request cannot present after collapse or exit.
                    do { try await Task.sleep(for: .milliseconds(20)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    guard isVisible, isActiveProjection,
                          pendingLaunchGroupID == groupID,
                          store.visibleGroups.contains(where: { $0.id == groupID })
                    else {
                        if pendingLaunchGroupID == groupID {
                            pendingLaunchGroupID = nil
                        }
                        return
                    }
                    selection = StorySelection(id: groupID)
                    pendingLaunchGroupID = nil
                }
                .onChange(of: isActiveProjection) { _, isActive in
                    if !isActive { pendingLaunchGroupID = nil }
                }
                .onDisappear {
                    pendingLaunchGroupID = nil
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(copy("Истории Nexus", "Nexus stories"))
                .accessibilityIdentifier("story-rail-scroll")
            }
        }
        .frame(
            height: StoryRailPresentationPolicy.expandedRailHeight(
                usesAccessibilityTextSize: dynamicTypeSize.isAccessibilitySize,
                emphasisProgress: storyLaunchProgress,
                captionLineHeight: captionLineHeight
            ),
            alignment: .top
        )
    }

    private func prepareStoryRail(using proxy: ScrollViewProxy) {
        let targetID = StoryRailPresentationPolicy.preparationTarget(
            storyRailPositionID,
            lastVisiblePositionID: lastVisibleRailPositionID,
            availableGroupIDs: store.visibleGroups.map(\.id),
            hasPrepared: didPrepareStoryRail
        )
        // Leave an already valid scroll offset alone: snapping even the same
        // ID back to .leading loses the reader's fractional tile position.
        if let targetID {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                storyRailPositionID = targetID
                proxy.scrollTo(targetID, anchor: .leading)
            }
        }
        didPrepareStoryRail = true
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }

    private var ownTile: some View {
        let group = store.ownGroup
        return Menu {
            if let group {
                Button {
                    selection = StorySelection(id: group.id)
                } label: {
                    Label(copy("Посмотреть мою историю", "View my story"), systemImage: "play.circle")
                }
                .accessibilityIdentifier("story-view-own")
            }
            Button {
                composerMode = .media
            } label: {
                Label(copy("Фото или видео", "Photo or video"), systemImage: "photo.on.rectangle")
            }
            .accessibilityIdentifier("story-create-media")
            Button {
                composerMode = .text
            } label: {
                Label(copy("Текстовая история", "Text story"), systemImage: "textformat")
            }
            .disabled(!store.publishingCapabilities.allowsTextStories)
            .accessibilityIdentifier("story-create-text")
            Button {
                showsArchive = true
            } label: {
                Label(copy("Архив историй", "Story archive"), systemImage: "archivebox")
            }
            .accessibilityIdentifier("story-open-archive")
            if !store.hiddenGroups.isEmpty {
                Menu {
                    ForEach(store.hiddenGroups) { group in
                        Button { store.showGroup(id: group.id) } label: {
                            Label(group.displayTitle, systemImage: "eye")
                        }
                        .accessibilityIdentifier("story-show-\(group.id)")
                    }
                } label: {
                    Label(copy("Скрытые истории", "Hidden stories"), systemImage: "eye.slash")
                }
                .accessibilityIdentifier("story-hidden-menu")
            }
            Button {
                Task { await store.load() }
            } label: {
                Label(copy("Обновить истории", "Refresh stories"), systemImage: "arrow.clockwise")
            }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .bottomTrailing) {
                    ZStack {
                        if let group {
                            NexusSegmentedRing(
                                viewed: group.stories.map { _ in true },
                                activeColor: Color.secondary.opacity(0.48)
                            )
                        } else {
                            Circle()
                                .stroke(Color.secondary.opacity(0.28), lineWidth: 1)
                        }
                        StoryAvatar(
                            url: currentUser?.avatarURL ?? group?.displayAvatarURL,
                            title: currentUser?.displayName ?? copy("Моя история", "My story"),
                            size: 52
                        )
                        if showsPublishingActivity {
                            Circle().fill(.regularMaterial).frame(width: 40, height: 40)
                            ProgressView()
                                .tint(NexusColor.electricBlue)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(width: 60, height: 60)
                    .storyTransitionSource(
                        id: group?.id ?? "nexus-story-new",
                        namespace: storyTransition
                    )
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(NexusColor.electricBlue, in: Circle())
                        .overlay(Circle().stroke(.background, lineWidth: 2))
                }
                Text(copy("Моя история", "My story"))
                    .font(.system(size: ownTitlePointSize))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.center)
            }
            .frame(width: dynamicTypeSize.isAccessibilitySize
                ? max(96, ownTitlePointSize * 5.2) : 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(copy("Моя история, действия", "My story, actions"))
        .accessibilityHint(copy("Просмотр, создание фото или текстовой истории и архив",
                                 "View stories, create photo or text stories, and open the archive"))
        .accessibilityValue(store.isPublishing ? copy("Публикация истории…", "Publishing story…") : "")
        .accessibilityIdentifier("story-own-menu")
    }

    private var peerGroups: [StoryGroup] {
        store.visibleGroups.filter { group in
            group.isChannel || group.owner?.id != store.currentUserID
        }
    }

    private func playLaunchThresholdHaptic() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .rigid)
        generator.prepare()
        generator.impactOccurred(intensity: 0.58)
        #endif
    }

    private var loadingStrip: some View {
        HStack(spacing: NexusSpacing.sm) {
            ProgressView().tint(NexusColor.loadingIndicator)
            Text(copy("Загружаем истории", "Loading stories"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, NexusSpacing.md)
        .frame(height: 76)
        .accessibilityElement(children: .combine)
    }

    private func failureStrip(_ message: String) -> some View {
        HStack(spacing: NexusSpacing.sm) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .foregroundStyle(NexusColor.warning)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button {
                Task { await store.load() }
            } label: {
                Text(copy("Повторить", "Try again"))
                    .font(.caption.bold())
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(NexusLiquidPressStyle())
        }
        .padding(.horizontal, NexusSpacing.md)
        .frame(minHeight: 76)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func viewerPresentation<Content: View>(
        _ content: Content
    ) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $selection) { value in
            NexusStoryViewer(store: store, groupID: value.id)
                .presentationBackground(.clear)
                .storyViewerTransition(
                    sourceID: value.id,
                    namespace: storyTransition,
                    reduceMotion: reduceMotion
                )
        }
        #else
        content.sheet(item: $selection) { value in
            NexusStoryViewer(store: store, groupID: value.id)
        }
        #endif
    }
}

private struct StorySelection: Identifiable {
    let id: String
}

private struct StoryRailLaunchKey: Equatable {
    let groupID: String?
    let isActive: Bool
}

enum StoryRailPresentationPolicy {
    static let createTileID = "nexus-story-create"
    static let ownTileID = "nexus-story-own"

    static func peerTileID(_ groupID: String) -> String {
        "nexus-story-peer:\(groupID)"
    }

    /// A layout preparation may align the initial rail or replace an invalid
    /// anchor. A valid existing ID must not be aligned again: that would throw
    /// away the reader's partial-tile offset even when the ID is unchanged.
    static func preparationTarget(
        _ positionID: String?,
        lastVisiblePositionID: String? = nil,
        availableGroupIDs: [String],
        hasPrepared: Bool
    ) -> String? {
        let targetID = restoredPosition(
            positionID,
            lastVisiblePositionID: lastVisiblePositionID,
            availableGroupIDs: availableGroupIDs
        )
        return !hasPrepared || positionID != targetID ? targetID : nil
    }

    /// Reopening a rail/composer preserves a visible peer or a deliberately
    /// revealed Create tile. Only vanished groups fall back to the own story.
    static func restoredPosition(
        _ positionID: String?,
        lastVisiblePositionID: String? = nil,
        availableGroupIDs: [String]
    ) -> String {
        guard let positionID = positionID ?? lastVisiblePositionID else { return ownTileID }
        if positionID == ownTileID || positionID == createTileID { return positionID }
        return availableGroupIDs.contains { peerTileID($0) == positionID }
            ? positionID : ownTileID
    }

    static func automaticLaunchGroupID(
        groups: [StoryGroup],
        currentUserID: String
    ) -> String? {
        let peers = groups.filter {
            $0.isChannel || $0.owner?.id != currentUserID
        }
        return peers.first(where: \.hasUnviewed)?.id ?? peers.first?.id
    }

    static func emphasisScale(for progress: CGFloat) -> CGFloat {
        let bounded = min(1, max(0, progress))
        let eased = bounded * bounded * (3 - (2 * bounded))
        return 1 + (0.42 * eased)
    }

    static func compactFan(
        index: Int,
        count: Int,
        progress: CGFloat
    ) -> StoryRailFanTransform {
        let safeCount = max(1, count)
        let safeIndex = min(max(0, index), safeCount - 1)
        let bounded = min(1, max(0, progress))
        let center = CGFloat(safeCount - 1) / 2
        let distance = CGFloat(safeIndex) - center
        return StoryRailFanTransform(
            xOffset: CGFloat(safeIndex) * (14 + 3 * bounded),
            yOffset: abs(distance) * 2 * bounded,
            scale: 1 - abs(distance) * 0.025 * bounded,
            rotationDegrees: Double(distance * 5 * bounded)
        )
    }

    static func depth(phaseValue: Double) -> StoryRailDepthTransform {
        let phase = CGFloat(min(1, max(-1, phaseValue)))
        let distance = abs(phase)
        return StoryRailDepthTransform(
            opacity: Double(1 - (0.22 * distance)),
            scale: 1 - (0.075 * distance),
            yOffset: 4 * distance,
            rotationDegrees: Double(phase * 9)
        )
    }

    /// Preserves the authored 84 pt rail at standard text sizes. Accessibility
    /// sizes gain room for a two-line, scaled caption instead of clipping it.
    static func expandedRailHeight(
        usesAccessibilityTextSize: Bool,
        emphasisProgress: CGFloat,
        captionLineHeight: CGFloat = 0
    ) -> CGFloat {
        let baseHeight: CGFloat = usesAccessibilityTextSize ? 132 : 84
        let captionLines: CGFloat = usesAccessibilityTextSize ? 2 : 1
        let contentHeight = 60 + 3 + captionLines * max(0, captionLineHeight) + 10
        let boundedProgress = min(1, max(0, emphasisProgress))
        return max(baseHeight, contentHeight) + (30 * boundedProgress)
    }
}

struct StoryRailFanTransform: Equatable {
    let xOffset: CGFloat
    let yOffset: CGFloat
    let scale: CGFloat
    let rotationDegrees: Double
}

struct StoryRailDepthTransform: Equatable {
    let opacity: Double
    let scale: CGFloat
    let yOffset: CGFloat
    let rotationDegrees: Double
}

enum StoryCreateRevealPolicy {
    static let createTileWidth: CGFloat = 72
    static let contentInset: CGFloat = 16
    static let trailingGuard: CGFloat = 8
    static let itemSpacing: CGFloat = 9
    static let commitProgress: CGFloat = 0.72

    /// The create tile owns a 16 pt leading inset and an 8 pt trailing guard.
    /// Together with the regular item spacing this places "My Story" exactly
    /// one reveal span away, with the create tile fully beyond the clip.
    static let restOffset =
        contentInset + createTileWidth + trailingGuard + itemSpacing

    static func revealProgress(for proposedOffset: CGFloat) -> CGFloat {
        let boundedOffset = min(restOffset, max(0, proposedOffset))
        return (restOffset - boundedOffset) / restOffset
    }

    static func settledOffset(for proposedOffset: CGFloat) -> CGFloat {
        revealProgress(for: proposedOffset) >= commitProgress
            ? 0 : restOffset
    }

    static func visualProgress(phaseValue: Double) -> CGFloat {
        1 - min(1, max(0, abs(CGFloat(phaseValue))))
    }

    static func minimumContentWidth(viewportWidth: CGFloat) -> CGFloat {
        max(0, viewportWidth) + restOffset
    }
}

private struct LeadingStoryCreateRevealBehavior: ScrollTargetBehavior {
    func updateTarget(
        _ target: inout ScrollTarget,
        context: TargetContext
    ) {
        guard context.axes.contains(.horizontal) else { return }

        let proposedOffset = target.rect.minX
        guard proposedOffset <= StoryCreateRevealPolicy.restOffset else {
            // Outside the create/own leading pair the story rail keeps the
            // standard free-scroll projection and native deceleration.
            return
        }

        target.rect.origin.x = StoryCreateRevealPolicy.settledOffset(
            for: proposedOffset
        )
        target.anchor = .leading
    }
}

private struct StoryCreateRailTile: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption2)
    private var titlePointSize: CGFloat = 11

    let action: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            Button(action: action) {
                Circle()
                    .fill(NexusColor.electricBlue)
                    .frame(width: 60, height: 60)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(NexusLiquidPressStyle())

            Text(copy("Новая история", "New story"))
                .font(.system(size: titlePointSize, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(width: 72)
        }
        // The tile owns one explicit primary action; its decorative glyph and
        // physical button must not create a duplicate VoiceOver control.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(copy("Новая история", "New story"))
        .accessibilityHint(copy("Открывает редактор истории", "Opens the story editor"))
        .accessibilityIdentifier("story-create-tile")
        .accessibilityAction { action() }
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}

private struct StoryRailTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption2)
    private var titlePointSize: CGFloat = 11

    let title: String
    let avatarURL: URL?
    let hasStory: Bool
    let hasUnviewed: Bool
    let viewedSegments: [Bool]
    let showsAddBadge: Bool
    let transitionID: String
    let transitionNamespace: Namespace.ID
    let emphasisProgress: CGFloat
    let action: () -> Void
    let addAction: (() -> Void)?

    init(
        title: String,
        avatarURL: URL?,
        hasStory: Bool,
        hasUnviewed: Bool,
        viewedSegments: [Bool],
        showsAddBadge: Bool,
        transitionID: String,
        transitionNamespace: Namespace.ID,
        emphasisProgress: CGFloat = 0,
        action: @escaping () -> Void,
        addAction: (() -> Void)? = nil
    ) {
        self.title = title
        self.avatarURL = avatarURL
        self.hasStory = hasStory
        self.hasUnviewed = hasUnviewed
        self.viewedSegments = viewedSegments
        self.showsAddBadge = showsAddBadge
        self.transitionID = transitionID
        self.transitionNamespace = transitionNamespace
        self.emphasisProgress = emphasisProgress
        self.action = action
        self.addAction = addAction
    }

    var body: some View {
        let scale = StoryRailPresentationPolicy.emphasisScale(
            for: emphasisProgress
        )
        VStack(spacing: 3) {
            ZStack(alignment: .bottomTrailing) {
                Button(action: action) {
                    ZStack {
                        if hasStory {
                            NexusSegmentedRing(
                                viewed: viewedSegments,
                                activeColor: hasUnviewed
                                    ? NexusColor.electricBlue : Color.secondary.opacity(0.48)
                            )
                        } else {
                            Circle()
                                .stroke(Color.secondary.opacity(0.28), lineWidth: 1)
                        }
                        StoryAvatar(url: avatarURL, title: title, size: 52)
                    }
                    .frame(width: 60, height: 60)
                    .storyTransitionSource(
                        id: transitionID,
                        namespace: transitionNamespace
                    )
                }
                .buttonStyle(NexusLiquidPressStyle())

                if showsAddBadge {
                    Button(action: { addAction?() }) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 19, height: 19)
                            .background(NexusColor.electricBlue, in: Circle())
                            .overlay(Circle().stroke(.background, lineWidth: 2))
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .contentShape(Circle().inset(by: -12.5))
                    .accessibilityLabel(copy("Добавить историю", "Add story"))
                }
            }
            .frame(width: 60, height: 60)
            .scaleEffect(scale)
            .shadow(
                color: NexusColor.electricBlue.opacity(
                    0.24 * min(1, max(0, emphasisProgress))
                ),
                radius: 10 * min(1, max(0, emphasisProgress))
            )
            .frame(
                width: 60,
                height: 60 + (25.2 * min(1, max(0, emphasisProgress)))
            )

            Text(title)
                .font(.system(size: titlePointSize, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(width: 64)
        }
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: hasUnviewed
        )
        // Export one predictable element. The add badge remains a physical
        // button and is exposed below only when it is a distinct action.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier("story-rail-\(transitionID)")
        .accessibilityAction { action() }
        .accessibilityActions {
            if showsAddBadge, hasStory, let addAction {
                Button(copy("Добавить историю", "Add story"), action: addAction)
            }
        }
    }

    private var accessibilityLabel: String {
        guard hasStory else { return copy("\(title), добавить историю", "\(title), add story") }
        let unseen = hasUnviewed ? copy(", есть непросмотренные", ", unviewed stories") : ""
        return copy("\(title), историй: \(viewedSegments.count)\(unseen)",
                    "\(title), stories: \(viewedSegments.count)\(unseen)")
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}

struct StoryAvatar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let url: URL?
    let title: String
    let size: CGFloat

    var body: some View {
        Group {
            if let url {
                NexusRemoteImage(
                    url: url,
                    transaction: .init(
                        animation: reduceMotion ? nil : .easeOut(duration: 0.2)
                    ),
                    targetSize: CGSize(width: size, height: size)
                ) {
                    switch $0 {
                    case let .success(image): image.resizable().scaledToFill()
                    case .empty: ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
                    case .failure: initials
                    @unknown default: initials
                    }
                }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .background(NexusColor.inkElevated)
        .clipShape(Circle())
    }

    private var initials: some View {
        Text(
            title.split(separator: " ").prefix(2)
                .compactMap(\.first).map(String.init).joined().uppercased()
        )
        .font(.headline.bold())
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [NexusColor.electricBlue, NexusColor.violet],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }
}

enum StoryComposerMode: String, Identifiable, CaseIterable {
    case media
    case text

    var id: String { rawValue }
    var title: String { self == .media ? "Фото и видео" : "Текст" }
}

extension StoryPublishingCapabilities {
    var availableComposerModes: [StoryComposerMode] {
        allowsTextStories ? [.media, .text] : [.media]
    }
}

struct NexusStoryComposer: View {
    @Environment(\.locale) private var locale

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title) private var storyTextSize: CGFloat = 28
    @FocusState private var focusedField: ComposerField?
    @Bindable var store: NexusStoriesStore

    private enum ComposerField: Hashable { case text, caption }

    @State private var mode: StoryComposerMode
    @State private var text = ""
    @State private var color = "#166FD9"
    @State private var caption = ""
    @State private var audience: StoryAudience = .contacts
    @State private var localMessage: String?
    @State private var preparedMedia: PreparedStoryMedia?

    #if canImport(PhotosUI)
    @State private var pickerItem: PhotosPickerItem?
    @State private var isPreparingMedia = false
    @State private var mediaPreparationTask: Task<Void, Never>?
    @State private var mediaPreparationID: UUID?
    #endif

    private let colors = ["#166FD9", "#0D9488", "#7C3AED", "#E11D48", "#EA580C"]

    init(
        store: NexusStoriesStore,
        initialMode: StoryComposerMode = .media
    ) {
        self.store = store
        let supportedMode = store.publishingCapabilities
            .availableComposerModes.contains(initialMode)
            ? initialMode : .media
        _mode = State(initialValue: supportedMode)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: NexusSpacing.md) {
                    modePicker
                    Group {
                        if mode == .text {
                            textComposer
                        } else {
                            mediaComposer
                        }
                    }
                    .id(mode)
                    .transition(
                        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
                    )
                }
                .frame(maxWidth: 620)
                .padding(NexusSpacing.md)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .animation(
                NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
                value: mode
            )
            .safeAreaInset(edge: .top, spacing: 0) { composerHeader }
            .safeAreaInset(edge: .bottom, spacing: 0) { publishingFooter }
            .background { NexusFormBackground() }
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
        .tint(NexusColor.electricBlue)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("story-composer")
        .interactiveDismissDisabled(store.isPublishing)
        .onChange(of: mode) { _, _ in focusedField = nil }
        .onChange(of: store.message) { _, value in
            guard store.messageIsError else { return }
            localMessage = value
        }
        .onDisappear {
            #if canImport(PhotosUI)
            mediaPreparationTask?.cancel()
            mediaPreparationTask = nil
            mediaPreparationID = nil
            #endif
            preparedMedia?.removeTemporaryFile()
        }
    }

    private var composerHeader: some View {
        HStack(spacing: NexusSpacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(copy("Новая история", "New story"))
                    .font(.title2.bold())
                    .foregroundStyle(NexusColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(copy("Исчезнет через 24 часа", "Disappears after 24 hours"))
                    .font(.footnote)
                    .foregroundStyle(NexusColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

            if focusedField != nil {
                Button { focusedField = nil } label: {
                    NexusLiquidOrb {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(NexusColor.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Скрыть клавиатуру", "Hide keyboard"))
                .accessibilityIdentifier("story-composer-dismiss-keyboard")
            }

            Button { dismiss() } label: {
                NexusLiquidOrb {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .disabled(store.isPublishing)
            .accessibilityLabel(copy("Отмена", "Cancel"))
            .accessibilityIdentifier("story-composer-cancel")
        }
        .padding(.horizontal, NexusSpacing.md)
        .padding(.top, NexusSpacing.md)
        .padding(.bottom, NexusSpacing.xs)
    }

    @ViewBuilder
    private var modePicker: some View {
        if store.publishingCapabilities.availableComposerModes.count > 1 {
            NexusLiquidPanel(cornerRadius: NexusRadius.control) {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 4))
                layout {
                    ForEach(store.publishingCapabilities.availableComposerModes) { item in
                        Button { mode = item } label: {
                            Text(item == .media ? copy("Фото и видео", "Photos and videos") : copy("Текст", "Text"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(NexusColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, NexusSpacing.xs)
                                .padding(.vertical, NexusSpacing.xs)
                                .frame(minHeight: NexusControlMetric.minimumTouch)
                                .background(
                                    Color.primary.opacity(mode == item ? 0.09 : 0),
                                    in: RoundedRectangle(cornerRadius: NexusRadius.compact)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .accessibilityAddTraits(mode == item ? .isSelected : [])
                        .accessibilityIdentifier("story-composer-mode-\(item.rawValue)")
                    }
                }
                .padding(4)
            }
        }
    }

    private var textComposer: some View {
        VStack(alignment: .leading, spacing: NexusSpacing.md) {
            ZStack {
                Color(hex: color)
                TextEditor(text: $text)
                    .font(.system(size: storyTextSize, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .tint(.white)
                    .multilineTextAlignment(.center)
                    .scrollContentBackground(.hidden)
                    .padding(NexusSpacing.md)
                    .focused($focusedField, equals: .text)
                    .overlay {
                        if text.isEmpty {
                            Text(copy("Что нового?", "What's new?"))
                                .font(.system(size: storyTextSize, weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.8))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel(copy("Текст истории", "Story text"))
                    .accessibilityIdentifier("story-composer-text")
                    .onChange(of: text) { _, value in
                        if value.count > 512 { text = String(value.prefix(512)) }
                    }
            }
            .frame(height: max(260, storyTextSize * 8))
            .clipShape(RoundedRectangle(cornerRadius: NexusRadius.panel))

            VStack(alignment: .leading, spacing: NexusSpacing.xs) {
                Text(copy("Цвет фона", "Background color"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NexusColor.textSecondary)
                HStack(spacing: NexusSpacing.sm) {
                    ForEach(colors, id: \.self) { value in
                        Button {
                            withAnimation(
                                NexusMotion.resolved(
                                    .quick,
                                    reduceMotion: reduceMotion
                                )
                            ) {
                                color = value
                            }
                        } label: {
                            Circle()
                                .fill(Color(hex: value))
                                .frame(width: 32, height: 32)
                                .scaleEffect(color == value ? 1.08 : 1)
                                .overlay(
                                    Circle().stroke(
                                        Color.primary.opacity(color == value ? 0.8 : 0.2),
                                        lineWidth: color == value ? 3 : 1
                                    )
                                )
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .accessibilityLabel(
                            StoryComposerAccessibilityPolicy
                                .backgroundColorLabel(hex: value, locale: locale)
                        )
                        .accessibilityValue(
                            StoryComposerAccessibilityPolicy.selectionValue(
                                isSelected: color == value, locale: locale
                            )
                        )
                        .accessibilityAddTraits(
                            color == value ? .isSelected : []
                        )
                        .accessibilityIdentifier("story-composer-color-\(value.dropFirst())")
                    }
                }
            }
        }
    }

    private var mediaComposer: some View {
        Group {
            #if canImport(PhotosUI)
            if isPreparingMedia {
                NexusLiquidPanel {
                    ProgressView(copy("Подготавливаем медиа", "Preparing media"))
                        .tint(NexusColor.loadingIndicator)
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 280)
                }
                .transition(.opacity)
            } else if let preparedMedia {
                mediaPreview(preparedMedia)
                    .transition(
                        NexusMotion.presentationTransition(
                            reduceMotion: reduceMotion
                        )
                    )
            } else {
                PhotosPicker(
                    selection: $pickerItem,
                    matching: .any(of: [.images, .videos]),
                    photoLibrary: .shared()
                ) {
                    NexusLiquidPanel {
                        VStack(spacing: NexusSpacing.md) {
                            StoryComposerEmptyArtwork()

                            Text(copy("Выбрать фото или видео", "Choose a photo or video"))
                                .font(.headline)
                                .foregroundStyle(NexusColor.textPrimary)
                            Text(copy("Будет опубликован только выбранный файл", "Only the selected file will be published"))
                                .font(.subheadline)
                                .foregroundStyle(NexusColor.textSecondary)
                        }
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(NexusSpacing.lg)
                        .frame(maxWidth: .infinity, minHeight: 300)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Выбрать фото или видео", "Choose a photo or video"))
                .accessibilityHint(copy("Открывает медиатеку для новой истории", "Opens your library for a new story"))
                .accessibilityIdentifier("story-composer-empty")
                .onChange(of: pickerItem) { _, item in
                    guard let item else { return }
                    prepare(item)
                }
            }
            #else
            ContentUnavailableView(
                copy("Медиатека недоступна", "Photo library unavailable"),
                systemImage: "photo.badge.exclamationmark",
                description: Text(copy("На этом устройстве нельзя выбрать медиа", "Media cannot be selected on this device"))
            )
            #endif
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func mediaPreview(_ media: PreparedStoryMedia) -> some View {
        VStack(spacing: NexusSpacing.sm) {
            ZStack(alignment: .topTrailing) {
                if media.kind == .image {
                    if let previewURL = media.previewFileURL,
                       let image = platformImage(at: previewURL)
                    {
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Label(
                            copy("Не удалось подготовить предпросмотр", "Could not prepare preview"),
                            systemImage: "photo.badge.exclamationmark"
                        )
                        .font(.headline)
                        .foregroundStyle(.white)
                    }
                } else {
                    #if canImport(AVKit)
                    LocalStoryVideoPreview(url: media.fileURL)
                    #else
                    Label(copy("Видео готово", "Video ready"), systemImage: "play.rectangle.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                    #endif
                }

                Button {
                    media.removeTemporaryFile()
                    withAnimation(
                        NexusMotion.resolved(.standard, reduceMotion: reduceMotion)
                    ) {
                        preparedMedia = nil
                        #if canImport(PhotosUI)
                        pickerItem = nil
                        #endif
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.55), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .padding(NexusSpacing.md)
                .accessibilityLabel(copy("Выбрать другое медиа", "Choose different media"))
                .accessibilityIdentifier("story-composer-remove-media")
            }
            .frame(height: 360)
            .frame(maxWidth: .infinity)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: NexusRadius.panel))

            NexusLiquidPanel(cornerRadius: NexusRadius.control) {
                TextField(copy("Добавить подпись", "Add a caption"), text: $caption, axis: .vertical)
                    .font(.body)
                    .foregroundStyle(NexusColor.textPrimary)
                    .lineLimit(1...4)
                    .focused($focusedField, equals: .caption)
                    .padding(.horizontal, NexusSpacing.md)
                    .padding(.vertical, NexusSpacing.sm)
                    .frame(minHeight: NexusControlMetric.regularHeight)
                    .accessibilityIdentifier("story-composer-caption")
                    .onChange(of: caption) { _, value in
                        if value.count > 512 { caption = String(value.prefix(512)) }
                    }
            }
        }
    }

    private var publishingFooter: some View {
        VStack(spacing: NexusSpacing.sm) {
            if let message = localMessage {
                Text(message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(NexusColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("story-composer-error")
                    .transition(
                        reduceMotion
                            ? .identity
                            : .opacity.combined(with: .move(edge: .bottom))
                    )
            }

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: NexusSpacing.sm))
                : AnyLayout(HStackLayout(spacing: NexusSpacing.sm))
            layout {
                Menu {
                    Picker(copy("Кто увидит", "Audience"), selection: $audience) {
                        Text(copy("Контакты", "Contacts")).tag(StoryAudience.contacts)
                        Text(copy("Все", "Everyone")).tag(StoryAudience.everyone)
                    }
                } label: {
                    NexusLiquidCapsule {
                        HStack(spacing: NexusSpacing.xs) {
                            Image(systemName: audience == .contacts ? "person.2" : "globe")
                            Text(audience == .contacts ? copy("Контакты", "Contacts") : copy("Все", "Everyone"))
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, NexusSpacing.md)
                        .padding(.vertical, NexusSpacing.xs)
                        .frame(minHeight: NexusControlMetric.regularHeight)
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Кто увидит историю", "Story audience"))
                .accessibilityValue(audience == .contacts ? copy("Контакты", "Contacts") : copy("Все", "Everyone"))
                .accessibilityIdentifier("story-composer-audience")

                Button(action: publish) {
                    HStack(spacing: 7) {
                        if store.isPublishing {
                            ProgressView().tint(.white).controlSize(.small)
                        } else {
                            Image(systemName: "paperplane.fill")
                        }
                        Text(store.isPublishing ? copy("Публикуем", "Publishing") : copy("Опубликовать", "Publish"))
                            .font(.subheadline.bold())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, NexusSpacing.md)
                    .padding(.vertical, NexusSpacing.xs)
                    .frame(minHeight: NexusControlMetric.regularHeight)
                    .background(NexusColor.electricBlue, in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(!canPublish || store.isPublishing)
                .opacity(canPublish ? 1 : 0.45)
                .accessibilityIdentifier("story-composer-publish")
            }
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, NexusSpacing.md)
        .padding(.vertical, NexusSpacing.sm)
        .frame(maxWidth: .infinity)
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: localMessage
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.isPublishing
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: canPublish
        )
    }

    private var canPublish: Bool {
        if mode == .text {
            return store.publishingCapabilities.allowsTextStories
                && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return preparedMedia != nil
    }

    private func publish() {
        localMessage = nil
        Task {
            do {
                let draftAudience = try StoryAudienceDraft(audience: audience)
                let result: StoryItem?
                if mode == .text {
                    guard store.publishingCapabilities.allowsTextStories else {
                        localMessage = copy("Публикация текстовых историй не включена сервером", "Text stories are currently unavailable")
                        return
                    }
                    let draft = try StoryCreateDraft.text(
                        text,
                        backgroundColor: color,
                        audience: draftAudience
                    )
                    result = await store.publish(draft)
                } else {
                    guard let media = preparedMedia else { return }
                    result = await store.uploadAndPublish(
                        fileURL: media.fileURL,
                        mimeType: media.mimeType,
                        mediaKind: media.kind,
                        caption: caption,
                        audience: draftAudience
                    )
                }
                if result != nil {
                    preparedMedia?.removeTemporaryFile()
                    dismiss()
                } else if store.messageIsError {
                    localMessage = store.message
                }
            } catch {
                localMessage = (error as? LocalizedError)?.errorDescription
                    ?? copy("Не удалось подготовить историю", "Could not prepare story")
            }
        }
    }

    #if canImport(PhotosUI)
    private func prepare(_ item: PhotosPickerItem) {
        mediaPreparationTask?.cancel()
        let requestID = UUID()
        mediaPreparationID = requestID
        withAnimation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion)
        ) {
            isPreparingMedia = true
        }
        localMessage = nil
        mediaPreparationTask = Task {
            var stagedMedia: PreparedStoryMedia?
            var installed = false
            defer {
                if !installed { stagedMedia?.removeTemporaryFile() }
                if mediaPreparationID == requestID {
                    mediaPreparationTask = nil
                }
            }
            do {
                guard let staged = try await item.loadTransferable(
                    type: StagedStoryPickerMedia.self
                ) else {
                    throw StoriesContractError.unsupportedMedia
                }
                stagedMedia = staged.media
                try Task.checkCancellation()
                let previous = preparedMedia
                preparedMedia = staged.media
                installed = true
                previous?.removeTemporaryFile()
            } catch is CancellationError {
                return
            } catch {
                guard mediaPreparationID == requestID else { return }
                localMessage = (error as? LocalizedError)?.errorDescription
                    ?? copy("Не удалось открыть выбранный файл", "Could not open the selected file")
                pickerItem = nil
            }
            guard mediaPreparationID == requestID else { return }
            mediaPreparationID = nil
            withAnimation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion)
            ) {
                isPreparingMedia = false
            }
        }
    }
    #endif
}

private struct StoryComposerEmptyArtwork: View {
    nonisolated init() {}

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(NexusColor.electricBlue.opacity(0.08))
                .overlay {
                    Circle()
                        .stroke(
                            LinearGradient(
                                colors: [
                                    NexusColor.electricBlue.opacity(0.88),
                                    NexusColor.cyan.opacity(0.52),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                }

            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 54, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(NexusColor.electricBlue, NexusColor.cyan)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Keep this decorative mark white in both appearances, independent
            // of the surrounding PhotosPicker's native symbol presentation.
            ZStack {
                Circle().fill(NexusColor.electricBlue)
                Capsule().fill(.white).frame(width: 14, height: 3)
                Capsule().fill(.white).frame(width: 3, height: 14)
            }
            .frame(width: 34, height: 34)
            .overlay {
                Circle().stroke(Color.white.opacity(0.30), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
            .offset(x: -3, y: -3)
        }
        .frame(width: 144, height: 144)
        .shadow(
            color: NexusColor.electricBlue.opacity(0.16),
            radius: 24,
            y: 10
        )
        .accessibilityHidden(true)
    }
}

#if canImport(AVKit)
private struct LocalStoryVideoPreview: View {
    @Environment(\.locale) private var locale

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let url: URL
    @State private var player: AVPlayer

    init(url: URL) {
        self.url = url
        let player = AVPlayer(url: url)
        player.isMuted = true
        _player = State(initialValue: player)
    }

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                if player.currentItem == nil {
                    player.replaceCurrentItem(with: AVPlayerItem(url: url))
                }
                updatePlaybackForMotionPreference()
            }
            .onChange(of: reduceMotion) { _, _ in
                updatePlaybackForMotionPreference()
            }
            .onDisappear {
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
            .accessibilityLabel(copy("Предпросмотр выбранного видео", "Selected video preview"))
            .accessibilityHint(
                reduceMotion
                    ? copy("Автовоспроизведение отключено. Используйте элементы управления для запуска видео", "Autoplay is off. Use the playback controls to start the video")
                    : copy("Видео воспроизводится автоматически", "Video plays automatically")
            )
    }

    private func updatePlaybackForMotionPreference() {
        if StoryMediaMotionPolicy.shouldAutoplayPreview(
            reduceMotion: reduceMotion
        ) {
            player.play()
        } else {
            player.pause()
        }
    }
}
#endif

enum StoryMediaMotionPolicy {
    static func shouldAutoplayPreview(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }
}

enum StoryComposerAccessibilityPolicy {
    static func backgroundColorLabel(hex: String, locale: Locale = Locale(identifier: "ru")) -> String {
        let name = backgroundColorName(hex: hex, locale: locale)
        return locale.language.languageCode?.identifier == "ru"
            ? "Цвет фона: \(name)" : "Background color: \(name)"
    }

    static func selectionValue(isSelected: Bool, locale: Locale = Locale(identifier: "ru")) -> String {
        if locale.language.languageCode?.identifier == "ru" {
            return isSelected ? "Выбран" : "Не выбран"
        }
        return isSelected ? "Selected" : "Not selected"
    }

    private static func backgroundColorName(hex: String, locale: Locale) -> String {
        let isRussian = locale.language.languageCode?.identifier == "ru"
        switch hex.uppercased() {
        case "#166FD9": return isRussian ? "Синий" : "Blue"
        case "#0D9488": return isRussian ? "Бирюзовый" : "Teal"
        case "#7C3AED": return isRussian ? "Фиолетовый" : "Purple"
        case "#E11D48": return isRussian ? "Малиновый" : "Rose"
        case "#EA580C": return isRussian ? "Оранжевый" : "Orange"
        default: return isRussian ? "Пользовательский" : "Custom"
        }
    }
}

private func platformImage(at url: URL) -> Image? {
    #if canImport(UIKit)
    if let image = UIImage(contentsOfFile: url.path) {
        return Image(uiImage: image)
    }
    #elseif canImport(AppKit)
    if let image = NSImage(contentsOf: url) {
        return Image(nsImage: image)
    }
    #endif
    return nil
}

private extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let number = UInt64(clean, radix: 16) ?? 0x166FD9
        self.init(
            red: Double((number >> 16) & 0xFF) / 255,
            green: Double((number >> 8) & 0xFF) / 255,
            blue: Double(number & 0xFF) / 255
        )
    }
}

private extension View {
    @ViewBuilder
    func storyInlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    @ViewBuilder
    func storyTransitionSource(
        id: String,
        namespace: Namespace.ID
    ) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func storyViewerTransition(
        sourceID: String,
        namespace: Namespace.ID,
        reduceMotion: Bool
    ) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), !reduceMotion {
            navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            self
        }
        #else
        self
        #endif
    }
}
