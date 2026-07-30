import NexusDesignSystem
import NexusNetworking
import Observation
import SwiftUI

#if canImport(AVKit)
import AVFoundation
import AVKit
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public struct NexusStoryViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var store: NexusStoriesStore

    @State private var activeGroupID: String
    @State private var index = 0
    @State private var activeStoryID: String?
    @State private var progress = 0.0
    @State private var reply = ""
    @State private var showsDeleteConfirmation = false
    @State private var pendingDeletionStoryID: String?
    @State private var showsReactionTray = false
    @State private var interactionIsPaused = false
    @State private var didResolveInitialIndex = false
    @State private var pullOffset: CGFloat = 0
    @State private var reactionBursts: [StoryReactionBurst] = []
    @State private var showsActionsMenu = false
    @State private var scrubIsActive = false
    @State private var scrubStartProgress = 0.0
    @State private var gestureIsActive = false
    @State private var gestureTranslation = CGSize.zero
    @State private var gestureMaximumTravel: CGFloat = 0
    @State private var scrubHoldTask: Task<Void, Never>?
    @State private var seekRequest: StoryVideoSeekRequest?
    @State private var playbackRate = 1.0
    @State private var isMuted = false
    @State private var localMessage: String?
    @State private var localMessageTask: Task<Void, Never>?
    @State private var navigationDirection = StoryNavigationDirection.forward
    @State private var haptics = StoryHapticEngine()
    @State private var videoPlayback = StoryVideoPlaybackController()
    @State private var mediaIsReady = true
    @FocusState private var replyIsFocused: Bool

    private let reactions = ["👍", "🔥", "😈", "🤓", "😁", "❤️", "👎"]

    public init(store: NexusStoriesStore, groupID: String) {
        self.store = store
        _activeGroupID = State(initialValue: groupID)
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(1 - pullProgress * 0.45).ignoresSafeArea()
            GeometryReader { _ in
                if let story = currentStory, let group = currentGroup {
                    storyLayout(group: group, story: story)
                } else {
                    ContentUnavailableView(
                        "История недоступна",
                        systemImage: "clock.badge.exclamationmark",
                        description: Text("Она удалена или уже завершилась")
                    )
                    .foregroundStyle(.white)
                }
            }

            ForEach(reactionBursts) { burst in
                StoryReactionBurstView(burst: burst) {
                    withAnimation(
                        NexusMotion.resolved(
                            .quick,
                            reduceMotion: reduceMotion
                        )
                    ) {
                        reactionBursts.removeAll { $0.id == burst.id }
                    }
                }
                .padding(.trailing, 14)
                .padding(.bottom, 64)
                .transition(
                    NexusMotion.popTransition(
                        reduceMotion: reduceMotion,
                        anchor: .bottomTrailing
                    )
                )
            }
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("story-viewer")
        .onAppear { resolveInitialIndex() }
        .onChange(of: currentGroup?.stories.map(\.id)) { _, identifiers in
            reconcileCurrentStory(with: identifiers ?? [])
        }
        .onChange(of: index) { _, _ in
            resetTransientSurfaces()
        }
        .onChange(of: activeGroupID) { _, _ in
            resetTransientSurfaces()
        }
        .task(id: currentStory?.id) {
            guard let story = currentStory else { return }
            progress = 0
            mediaIsReady = story.mediaKind != .image
                || story.mediaURL == nil
            async let markViewed: Void = store.markViewed(story)
            if story.mediaKind == .video, let url = story.mediaURL {
                await videoPlayback.load(
                    storyID: story.id,
                    url: url,
                    fallbackDuration: playbackDuration(for: story)
                )
                guard currentStory?.id == story.id else { return }
                videoPlayback.setPlayback(
                    isPaused: progressIsPaused,
                    rate: playbackRate,
                    isMuted: isMuted
                )
            } else {
                videoPlayback.stop()
                await runProgress(for: story)
            }
            _ = await markViewed
        }
        .onChange(of: videoPlayback.progress) { _, value in
            guard currentStory?.mediaKind == .video,
                  !scrubIsActive
            else { return }
            progress = value
        }
        .onChange(of: videoPlayback.finishedStoryID) { _, storyID in
            guard let storyID, currentStory?.id == storyID else { return }
            next()
        }
        .onChange(of: videoPlayback.didFail) { _, didFail in
            guard didFail,
                  let story = currentStory,
                  story.mediaKind == .video
            else { return }
            Task {
                await runProgress(for: story)
            }
        }
        .onChange(of: progressIsPaused) { _, paused in
            videoPlayback.setPlayback(
                isPaused: paused,
                rate: playbackRate,
                isMuted: isMuted
            )
        }
        .onChange(of: playbackRate) { _, rate in
            videoPlayback.setPlayback(
                isPaused: progressIsPaused,
                rate: rate,
                isMuted: isMuted
            )
        }
        .onChange(of: isMuted) { _, muted in
            videoPlayback.setPlayback(
                isPaused: progressIsPaused,
                rate: playbackRate,
                isMuted: muted
            )
        }
        .onChange(of: seekRequest) { _, request in
            guard let request else { return }
            videoPlayback.seek(to: request.progress)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active, gestureIsActive else { return }
            scrubHoldTask?.cancel()
            scrubHoldTask = nil
            resetGestureState()
        }
        .onDisappear {
            scrubHoldTask?.cancel()
            scrubHoldTask = nil
            localMessageTask?.cancel()
            localMessageTask = nil
            videoPlayback.stop()
        }
        .confirmationDialog(
            "Удалить историю?",
            isPresented: $showsDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Удалить", role: .destructive) {
                guard let storyID = pendingDeletionStoryID,
                      let story = store.story(id: storyID)
                else {
                    pendingDeletionStoryID = nil
                    return
                }
                Task {
                    if await store.delete(story), currentGroup == nil {
                        dismiss()
                    }
                    pendingDeletionStoryID = nil
                }
            }
            Button("Отмена", role: .cancel) {
                pendingDeletionStoryID = nil
            }
        } message: {
            Text("История исчезнет у всех, кто мог её видеть.")
        }
    }

    private var currentGroup: StoryGroup? { store.group(id: activeGroupID) }

    private var currentStory: StoryItem? {
        guard let stories = currentGroup?.stories else { return nil }
        if let activeStoryID,
           let story = stories.first(where: { $0.id == activeStoryID })
        {
            return story
        }
        guard stories.indices.contains(index) else { return nil }
        return stories[index]
    }

    private var progressIsPaused: Bool {
        interactionIsPaused || replyIsFocused || showsReactionTray
            || showsActionsMenu || showsDeleteConfirmation
            || scrubIsActive || !mediaIsReady || scenePhase != .active
    }

    private var pullProgress: CGFloat {
        min(1, max(0, pullOffset) / 260)
    }

    private func storyLayout(
        group: StoryGroup,
        story: StoryItem
    ) -> some View {
        let swipe = StoryViewerGestureResolver.presentation(
            translationX: reduceMotion ? 0 : gestureTranslation.width
        )
        return VStack(spacing: 10) {
            ZStack {
                storyContent(story)
                    .id(story.id)
                    .transition(storyTransition)

                LinearGradient(
                    colors: [
                        .black.opacity(0.48),
                        .black.opacity(0.10),
                        .clear,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(maxHeight: 190)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)

                navigationLayer
                swipeNavigationCue
                storyChrome(group: group, story: story)

                if showsActionsMenu {
                    actionsMenuOverlay(story)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(
                RoundedRectangle(
                    cornerRadius: 14 + pullProgress * 16,
                    style: .continuous
                )
            )
            .overlay {
                RoundedRectangle(
                    cornerRadius: 14 + pullProgress * 16,
                    style: .continuous
                )
                .stroke(.white.opacity(0.08), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.34), radius: 18, y: 7)
            .accessibilityIdentifier("story-viewer-card")

            interactionBar(story)
                .frame(minHeight: 52)
                .opacity(scrubIsActive ? 0 : 1)
                .allowsHitTesting(!scrubIsActive)
                .accessibilityHidden(scrubIsActive)
        }
        .padding(.top, 4)
        .padding(.bottom, 5)
        .scaleEffect(
            (reduceMotion ? 1 : 1 - pullProgress * 0.055) * swipe.scale
        )
        .rotation3DEffect(
            .degrees(swipe.rotationDegrees),
            axis: (x: 0, y: 1, z: 0),
            perspective: 0.36
        )
        .offset(
            x: scrubIsActive ? 0 : swipe.xOffset,
            y: max(0, pullOffset)
        )
        .animation(
            NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
            value: currentStory?.id
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: showsActionsMenu
        )
    }

    private var storyTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        switch navigationDirection {
        case .forward:
            return .asymmetric(
                insertion: .modifier(
                    active: StoryDirectionalTransitionModifier(
                        xOffset: 34,
                        opacity: 0,
                        scale: 0.985
                    ),
                    identity: StoryDirectionalTransitionModifier()
                ),
                removal: .modifier(
                    active: StoryDirectionalTransitionModifier(
                        xOffset: -22,
                        opacity: 0,
                        scale: 0.99
                    ),
                    identity: StoryDirectionalTransitionModifier()
                )
            )
        case .backward:
            return .asymmetric(
                insertion: .modifier(
                    active: StoryDirectionalTransitionModifier(
                        xOffset: -34,
                        opacity: 0,
                        scale: 0.985
                    ),
                    identity: StoryDirectionalTransitionModifier()
                ),
                removal: .modifier(
                    active: StoryDirectionalTransitionModifier(
                        xOffset: 22,
                        opacity: 0,
                        scale: 0.99
                    ),
                    identity: StoryDirectionalTransitionModifier()
                )
            )
        }
    }

    @ViewBuilder
    private var swipeNavigationCue: some View {
        let translation = gestureTranslation.width
        if !reduceMotion, abs(translation) > 12, !scrubIsActive {
            Image(
                systemName:
                    translation > 0 ? "chevron.backward" : "chevron.forward"
            )
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(.black.opacity(0.28), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 0.5))
            .scaleEffect(min(1, 0.72 + abs(translation) / 180))
            .opacity(min(1, Double((abs(translation) - 12) / 42)))
            .frame(
                maxWidth: .infinity,
                alignment: translation > 0 ? .leading : .trailing
            )
            .padding(.horizontal, 14)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.opacity)
        }
    }

    private var navigationLayer: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
            .padding(.top, 82)
            .padding(.bottom, 76)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        handleGestureChanged(value, width: proxy.size.width)
                    }
                    .onEnded { value in
                        handleGestureEnded(value, width: proxy.size.width)
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Область навигации истории")
            .accessibilityIdentifier("story-viewer-navigation")
            .accessibilityAction(named: "Предыдущая история", previous)
            .accessibilityAction(named: "Следующая история", next)
            .accessibilityAction(named: "Закрыть историю") { dismiss() }
        }
    }

    private func handleGestureChanged(
        _ value: DragGesture.Value,
        width: CGFloat
    ) {
        guard !showsActionsMenu else { return }
        if !gestureIsActive {
            gestureIsActive = true
            interactionIsPaused = true
            scrubStartProgress = progress
            gestureMaximumTravel = 0
            haptics.prepare()
            scrubHoldTask?.cancel()
            scrubHoldTask = Task { @MainActor in
                do {
                    try await Task.sleep(for: .milliseconds(220))
                } catch {
                    return
                }
                guard gestureIsActive,
                      gestureMaximumTravel < 18,
                      pullOffset == 0
                else { return }
                scrubIsActive = true
                showsReactionTray = false
                replyIsFocused = false
                haptics.play(.scrubStarted)
                seekRequest = StoryVideoSeekRequest(progress: progress)
            }
        }

        let travel = hypot(
            value.translation.width,
            value.translation.height
        )
        gestureMaximumTravel = max(gestureMaximumTravel, travel)

        if scrubIsActive {
            progress = StoryViewerGestureResolver.scrubProgress(
                startProgress: scrubStartProgress,
                translationX: value.translation.width,
                width: width
            )
            seekRequest = StoryVideoSeekRequest(progress: progress)
            gestureTranslation = .zero
            pullOffset = 0
            haptics.updateScrubMilestone(progress)
            return
        }

        if travel > 18 {
            scrubHoldTask?.cancel()
            scrubHoldTask = nil
        }

        if value.translation.height > 0,
           abs(value.translation.height) > abs(value.translation.width)
        {
            pullOffset = value.translation.height
            gestureTranslation = .zero
        } else {
            pullOffset = 0
            gestureTranslation = CGSize(
                width: value.translation.width,
                height: 0
            )
        }
    }

    private func handleGestureEnded(
        _ value: DragGesture.Value,
        width: CGFloat
    ) {
        scrubHoldTask?.cancel()
        scrubHoldTask = nil

        if scrubIsActive {
            seekRequest = StoryVideoSeekRequest(progress: progress)
            haptics.play(.scrubEnded)
            resetGestureState()
            return
        }

        if showsReactionTray,
           abs(value.translation.width) < 18,
           abs(value.translation.height) < 18
        {
            withAnimation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion)
            ) {
                showsReactionTray = false
            }
            resetGestureState()
            return
        }

        let decision = StoryViewerGestureResolver.resolve(
            translation: value.translation,
            predictedEndTranslation: value.predictedEndTranslation,
            startX: value.startLocation.x,
            width: width
        )
        resetGestureState()
        switch decision {
        case .dismiss:
            haptics.play(.dismissed)
            dismiss()
        case .previous:
            previous()
        case .next:
            next()
        case .none:
            break
        }
    }

    private func resetGestureState() {
        interactionIsPaused = false
        scrubIsActive = false
        gestureIsActive = false
        gestureMaximumTravel = 0
        withAnimation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion)
        ) {
            pullOffset = 0
            gestureTranslation = .zero
        }
    }

    private func storyChrome(group: StoryGroup, story: StoryItem) -> some View {
        VStack(spacing: 0) {
            progressSegments(group)

            if scrubIsActive {
                Label(
                    "Для перемотки проведите влево или вправо",
                    systemImage: "arrow.left.and.right"
                )
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, NexusSpacing.md)
                .padding(.top, 22)
                .transition(.opacity)

                Spacer(minLength: 0)
            } else {
                identityHeader(group: group, story: story)
                    .padding(.top, 9)

                if let message = store.message ?? localMessage {
                    storyMessage(
                        message,
                        isError: store.message != nil
                            ? store.messageIsError : false
                    )
                    .padding(.top, NexusSpacing.xs)
                    .transition(
                        reduceMotion
                            ? .identity
                            : .opacity.combined(with: .move(edge: .top))
                    )
                }

                Spacer(minLength: 24)

                if let caption = story.caption, story.mediaKind != .text {
                    Text(caption)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(5)
                        .padding(.horizontal, NexusSpacing.lg)
                        .padding(.vertical, NexusSpacing.sm)
                        .background(
                            .black.opacity(0.42),
                            in: .rect(cornerRadius: 18)
                        )
                        .padding(.bottom, NexusSpacing.sm)
                }

                if showsReactionTray, !store.canManage(story) {
                    reactionTray(story)
                        .transition(
                            NexusMotion.popTransition(
                                reduceMotion: reduceMotion,
                                anchor: .bottom
                            )
                        )
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .animation(
            NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
            value: scrubIsActive
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.message
        )
    }

    private func progressSegments(_ group: StoryGroup) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(group.stories.indices), id: \.self) { itemIndex in
                let value = segmentProgress(itemIndex)
                GeometryReader { proxy in
                    Capsule()
                        .fill(.white.opacity(0.30))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(.white)
                                .frame(
                                    width: proxy.size.width * value
                                )
                                .shadow(
                                    color: .white.opacity(value > 0 ? 0.32 : 0),
                                    radius: 2
                                )
                        }
                }
                .frame(height: 3)
                .animation(
                    reduceMotion ? nil : .linear(duration: 0.055),
                    value: value
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "История \(index + 1) из \(group.stories.count)"
        )
        .accessibilityValue("\(Int(progress * 100)) процентов")
        .accessibilityIdentifier("story-viewer-progress")
    }

    private func identityHeader(
        group: StoryGroup,
        story: StoryItem
    ) -> some View {
        HStack(spacing: 10) {
            StoryAvatar(
                url: group.displayAvatarURL,
                title: group.displayTitle,
                size: 38
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(group.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityIdentifier("story-viewer-title")
                Text(relativeTime(story.createdAt))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)

            if story.mediaKind == .video {
                Button {
                    isMuted.toggle()
                    haptics.play(.selection)
                } label: {
                    Image(
                        systemName: isMuted
                            ? "speaker.slash.fill" : "speaker.wave.2.fill"
                    )
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 42, height: 42)
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(
                    isMuted ? "Включить звук" : "Выключить звук"
                )
            }

            Button {
                withAnimation(
                    NexusLiquidMotion.morph(reduceMotion: reduceMotion)
                ) {
                    showsActionsMenu.toggle()
                    showsReactionTray = false
                    replyIsFocused = false
                }
                haptics.play(.selection)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 42, height: 42)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel("Действия с историей")
            .accessibilityIdentifier("story-viewer-actions")

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 21, weight: .medium))
                    .frame(width: 42, height: 42)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel("Закрыть")
            .accessibilityIdentifier("story-viewer-close")
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.38), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("story-viewer-header")
    }

    private func storyMessage(_ message: String, isError: Bool) -> some View {
        Button {
            if store.message != nil {
                store.dismissMessage()
            } else {
                localMessage = nil
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                Text(message)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, NexusSpacing.sm)
            .padding(.vertical, 7)
            .background(
                isError ? Color.red.opacity(0.82) : Color.black.opacity(0.58),
                in: Capsule()
            )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(message)
        .accessibilityHint("Коснитесь, чтобы скрыть")
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private func interactionBar(_ story: StoryItem) -> some View {
        if store.canManage(story) {
            HStack(spacing: NexusSpacing.md) {
                Label("\(story.viewsCount)", systemImage: "eye.fill")
                Label("\(story.reactionsCount)", systemImage: "heart.fill")
            }
            .font(.footnote.bold().monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, NexusSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.black.opacity(0.44), in: Capsule())
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 9) {
                if !story.isChannelStory, story.allowReplies {
                    TextField(
                        "Ответить сообщением…",
                        text: $reply,
                        axis: .vertical
                    )
                        .focused($replyIsFocused)
                        .lineLimit(1...3)
                        .submitLabel(.send)
                        .onSubmit { sendReply(story) }
                        .padding(.horizontal, 17)
                        .frame(minHeight: 48)
                        .background(.white.opacity(0.10), in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(.white.opacity(0.12), lineWidth: 0.5)
                        }
                        .onChange(of: reply) { _, value in
                            if value.count > 1_000 {
                                reply = String(value.prefix(1_000))
                            }
                        }
                        .accessibilityIdentifier("story-viewer-reply")

                    if !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { sendReply(story) } label: {
                            if store.busyStoryIDs.contains(story.id) {
                                ProgressView().tint(.white).controlSize(.small)
                                    .frame(width: 44, height: 44)
                            } else {
                                Image(systemName: "arrow.up")
                                    .font(.headline.bold())
                                    .foregroundStyle(.white)
                                    .frame(width: 48, height: 48)
                                    .background(NexusColor.electricBlue, in: Circle())
                            }
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .transition(
                            reduceMotion
                                ? .identity
                                : .opacity.combined(with: .scale(scale: 0.88))
                        )
                        .accessibilityLabel("Отправить ответ")
                        .accessibilityIdentifier("story-viewer-send-reply")
                    } else if story.allowSharing {
                        ShareLink(item: sharePayload(story)) {
                            Image(systemName: "arrowshape.turn.up.right")
                                .font(.system(size: 23, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .accessibilityLabel("Поделиться историей")
                        .accessibilityIdentifier("story-viewer-share")
                    }
                } else {
                    Text(story.isChannelStory ? "История канала" : "Ответы отключены")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, NexusSpacing.md)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: 48,
                            alignment: .leading
                        )
                        .background(.white.opacity(0.10), in: Capsule())
                }

                if (story.isChannelStory || !story.allowReplies),
                   story.allowSharing
                {
                    ShareLink(item: sharePayload(story)) {
                        Image(systemName: "arrowshape.turn.up.right")
                            .font(.system(size: 23, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel("Поделиться историей")
                    .accessibilityIdentifier("story-viewer-share")
                }

                Button {
                    withAnimation(
                        NexusMotion.resolved(
                            .standard,
                            reduceMotion: reduceMotion
                        )
                    ) {
                        showsReactionTray.toggle()
                    }
                } label: {
                    Group {
                        if let reaction = story.myReaction {
                            Text(reaction).font(.title3)
                        } else {
                            Image(systemName: "heart")
                                .font(.system(size: 20, weight: .medium))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(store.busyStoryIDs.contains(story.id))
                .accessibilityLabel(story.myReaction == nil ? "Выбрать реакцию" : "Изменить реакцию")
                .accessibilityValue(story.myReaction ?? "Не выбрана")
                .accessibilityIdentifier("story-viewer-reactions")
            }
            .padding(.horizontal, 10)
            .foregroundStyle(.white)
            .animation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
                value: !reply.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty
            )
            .animation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
                value: story.myReaction
            )
        }
    }

    private func reactionTray(_ story: StoryItem) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(reactions.enumerated()), id: \.element) {
                reactionIndex, emoji in
                Button {
                    Task {
                        let targetStoryID = story.id
                        store.dismissMessage()
                        let wasSelected = story.myReaction == emoji
                        await store.toggleReaction(
                            emoji,
                            storyID: targetStoryID
                        )
                        guard currentStory?.id == targetStoryID else {
                            return
                        }
                        if !store.messageIsError {
                            if !wasSelected,
                               store.story(id: targetStoryID)?.myReaction
                                == emoji
                            {
                                withAnimation(
                                    NexusMotion.resolved(
                                        .quick,
                                        reduceMotion: reduceMotion
                                    )
                                ) {
                                    reactionBursts.append(
                                        StoryReactionBurst(emoji: emoji)
                                    )
                                }
                            }
                            withAnimation(
                                NexusMotion.resolved(
                                    .quick,
                                    reduceMotion: reduceMotion
                                )
                            ) {
                                showsReactionTray = false
                            }
                            haptics.play(.reaction)
                        }
                    }
                } label: {
                    Text(emoji)
                        .font(.system(size: 27))
                        .frame(width: 42, height: 42)
                        .scaleEffect(story.myReaction == emoji ? 1.12 : 1)
                        .background(
                            story.myReaction == emoji
                                ? NexusColor.electricBlue.opacity(0.55)
                                : Color.clear,
                            in: Circle()
                        )
                }
                .buttonStyle(NexusLiquidPressStyle())
                .nexusStaggeredEntrance(
                    index: reactionIndex,
                    offset: 6
                )
                .disabled(store.busyStoryIDs.contains(story.id))
                .accessibilityLabel("Реакция \(emoji)")
                .accessibilityValue(
                    story.reactionCounts[emoji].map { "\($0)" } ?? "0"
                )
            }
        }
        .padding(7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: story.myReaction
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("story-viewer-reaction-tray")
    }

    private func actionsMenuOverlay(_ story: StoryItem) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.08)
                .contentShape(Rectangle())
                .onTapGesture {
                    closeActionsMenu()
                }

            VStack(spacing: 0) {
                if story.mediaKind == .video {
                    Menu {
                        ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) {
                            rate in
                            Button {
                                playbackRate = rate
                                haptics.play(.selection)
                                closeActionsMenu()
                            } label: {
                                if playbackRate == rate {
                                    Label(
                                        playbackRateTitle(rate),
                                        systemImage: "checkmark"
                                    )
                                } else {
                                    Text(playbackRateTitle(rate))
                                }
                            }
                        }
                    } label: {
                        StoryActionMenuRow(
                            title: "Скорость",
                            subtitle: playbackRate == 1
                                ? "Обычная"
                                : playbackRateTitle(playbackRate),
                            systemImage: "gauge.with.dots.needle.33percent"
                        )
                    }

                    Button {
                        isMuted.toggle()
                        haptics.play(.selection)
                        closeActionsMenu()
                    } label: {
                        StoryActionMenuRow(
                            title: isMuted
                                ? "Включить звук" : "Выключить звук",
                            systemImage: isMuted
                                ? "speaker.wave.2" : "speaker.slash"
                        )
                    }
                }

                if story.allowSharing {
                    ShareLink(item: sharePayload(story)) {
                        StoryActionMenuRow(
                            title: "Поделиться",
                            systemImage: "arrowshape.turn.up.right"
                        )
                    }
                    .simultaneousGesture(TapGesture().onEnded {
                        closeActionsMenu()
                    })
                }

                if let url = story.mediaURL {
                    Button {
                        copyStoryLink(url)
                        closeActionsMenu()
                    } label: {
                        StoryActionMenuRow(
                            title: "Скопировать ссылку",
                            systemImage: "link"
                        )
                    }
                }

                if store.canManage(story) {
                    Divider()
                        .overlay(.white.opacity(0.14))
                        .padding(.horizontal, 14)

                    Button(role: .destructive) {
                        pendingDeletionStoryID = story.id
                        closeActionsMenu()
                        showsDeleteConfirmation = true
                    } label: {
                        StoryActionMenuRow(
                            title: "Удалить историю",
                            systemImage: "trash",
                            tint: .red
                        )
                    }
                }
            }
            .frame(width: 286)
            .background(.regularMaterial)
            .clipShape(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(.white.opacity(0.14), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.38), radius: 24, y: 10)
            .padding(.top, 76)
            .padding(.trailing, 12)
            .nexusEntrance(offset: -8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("story-viewer-actions-menu")
        }
    }

    private func closeActionsMenu() {
        withAnimation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion)
        ) {
            showsActionsMenu = false
        }
    }

    private func playbackRateTitle(_ rate: Double) -> String {
        rate == rate.rounded()
            ? String(format: "%.0fx", rate)
            : String(format: "%.1fx", rate)
    }

    private func sharePayload(_ story: StoryItem) -> String {
        if let url = story.mediaURL {
            return url.absoluteString
        }
        return story.caption ?? "История в Nexus"
    }

    private func copyStoryLink(_ url: URL) {
        #if canImport(UIKit)
        UIPasteboard.general.url = url
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            url.absoluteString,
            forType: .string
        )
        #endif
        presentLocalMessage("Ссылка скопирована")
        haptics.play(.selection)
    }

    private func presentLocalMessage(_ value: String) {
        localMessageTask?.cancel()
        localMessage = value
        localMessageTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(1.6))
            } catch {
                return
            }
            guard localMessage == value else { return }
            localMessage = nil
            localMessageTask = nil
        }
    }

    @ViewBuilder
    private func storyContent(_ story: StoryItem) -> some View {
        switch story.mediaKind {
        case .text:
            ZStack {
                Color(storyHex: story.backgroundColor ?? "#166FD9")
                Text(story.caption ?? "")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(36)
                    .frame(maxWidth: 680)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(story.caption ?? "Текстовая история")
        case .image:
            if let url = story.mediaURL {
                NexusRemoteImage(
                    url: url,
                    transaction: .init(
                        animation: reduceMotion ? nil : .easeOut(duration: 0.2)
                    )
                ) { phase in
                    switch phase {
                    case let .success(image):
                        image.resizable().scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .onAppear {
                                markMediaReady(storyID: story.id)
                            }
                    case .empty:
                        ProgressView().tint(.white).controlSize(.large)
                    case .failure:
                        mediaFailure
                            .onAppear {
                                markMediaReady(storyID: story.id)
                            }
                    @unknown default:
                        mediaFailure
                            .onAppear {
                                markMediaReady(storyID: story.id)
                            }
                    }
                }
                .accessibilityLabel(story.caption ?? "Фотоистория")
            } else {
                mediaFailure
            }
        case .video:
            if story.mediaURL != nil {
                StoryVideoSurface(playback: videoPlayback)
            } else {
                mediaFailure
            }
        }
    }

    private var mediaFailure: some View {
        ContentUnavailableView(
            "Медиа недоступно",
            systemImage: "photo.badge.exclamationmark",
            description: Text("Не удалось загрузить содержимое истории")
        )
        .foregroundStyle(.white)
    }

    private func markMediaReady(storyID: String) {
        guard currentStory?.id == storyID else { return }
        mediaIsReady = true
    }

    private func segmentProgress(_ itemIndex: Int) -> Double {
        if itemIndex < index { return 1 }
        if itemIndex > index { return 0 }
        return progress
    }

    private func resolveInitialIndex() {
        guard !didResolveInitialIndex, let group = currentGroup else { return }
        didResolveInitialIndex = true
        select(
            group: group,
            index: group.initialViewerIndex,
            direction: .forward,
            feedback: false
        )
    }

    private func runProgress(for story: StoryItem) async {
        let duration = playbackDuration(for: story)
        while currentStory?.id == story.id {
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return
            }
            guard currentStory?.id == story.id else { return }
            guard !progressIsPaused else { continue }
            progress = min(1, progress + 0.05 / duration)
            if progress >= 1 {
                next()
                return
            }
        }
    }

    private func previous() {
        replyIsFocused = false
        showsReactionTray = false
        guard let group = currentGroup else { return }
        if index > 0 {
            select(
                group: group,
                index: index - 1,
                direction: .backward
            )
            return
        }
        guard let groupIndex = store.groups.firstIndex(where: {
            $0.id == group.id
        }), groupIndex > 0 else {
            progress = 0
            seekRequest = StoryVideoSeekRequest(progress: 0)
            haptics.play(.selection)
            return
        }
        let previousGroup = store.groups[groupIndex - 1]
        select(
            group: previousGroup,
            index: max(0, previousGroup.stories.count - 1),
            direction: .backward
        )
    }

    private func next() {
        replyIsFocused = false
        showsReactionTray = false
        guard let group = currentGroup else { return }
        if index + 1 < group.stories.count {
            select(
                group: group,
                index: index + 1,
                direction: .forward
            )
            return
        }
        guard let groupIndex = store.groups.firstIndex(where: {
            $0.id == group.id
        }), groupIndex + 1 < store.groups.count else {
            dismiss()
            return
        }
        let nextGroup = store.groups[groupIndex + 1]
        select(
            group: nextGroup,
            index: nextGroup.initialViewerIndex,
            direction: .forward
        )
    }

    private func select(
        group: StoryGroup,
        index requestedIndex: Int,
        direction: StoryNavigationDirection,
        feedback: Bool = true
    ) {
        guard !group.stories.isEmpty else { return }
        let resolvedIndex = min(
            max(0, requestedIndex),
            group.stories.count - 1
        )
        navigationDirection = direction
        activeGroupID = group.id
        index = resolvedIndex
        activeStoryID = group.stories[resolvedIndex].id
        progress = 0
        seekRequest = nil
        if feedback {
            haptics.play(.navigation)
        }
    }

    private func reconcileCurrentStory(with identifiers: [String]) {
        guard !identifiers.isEmpty else {
            dismiss()
            return
        }
        if let activeStoryID,
           let resolvedIndex = identifiers.firstIndex(of: activeStoryID)
        {
            index = resolvedIndex
            return
        }
        let resolvedIndex = min(index, identifiers.count - 1)
        index = resolvedIndex
        activeStoryID = identifiers[resolvedIndex]
        progress = 0
    }

    private func resetTransientSurfaces() {
        reply = ""
        replyIsFocused = false
        showsReactionTray = false
        showsActionsMenu = false
        localMessage = nil
        localMessageTask?.cancel()
        localMessageTask = nil
        scrubHoldTask?.cancel()
        scrubHoldTask = nil
        resetGestureState()
    }

    private func playbackDuration(for story: StoryItem) -> Double {
        Double(max(
            3,
            min(
                story.durationSeconds
                    ?? (story.mediaKind == .video ? 30 : 7),
                30
            )
        ))
    }

    private func sendReply(_ story: StoryItem) {
        let value = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        Task {
            let targetStoryID = story.id
            if await store.sendReply(value, storyID: targetStoryID),
               currentStory?.id == targetStoryID
            {
                reply = ""
                replyIsFocused = false
                haptics.play(.selection)
            }
        }
    }

    private func relativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

enum StoryViewerNavigationDecision: Equatable {
    case previous
    case next
    case dismiss
    case none
}

enum StoryNavigationDirection: Equatable {
    case forward
    case backward
}

struct StorySwipePresentation: Equatable {
    let xOffset: CGFloat
    let scale: CGFloat
    let rotationDegrees: Double

    static let identity = StorySwipePresentation(
        xOffset: 0,
        scale: 1,
        rotationDegrees: 0
    )
}

private struct StoryDirectionalTransitionModifier: ViewModifier {
    var xOffset: CGFloat = 0
    var opacity: Double = 1
    var scale: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .offset(x: xOffset)
            .opacity(opacity)
            .scaleEffect(scale)
    }
}

struct StoryVideoSeekRequest: Equatable {
    let id = UUID()
    let progress: Double
}

enum StoryViewerGestureResolver {
    static func presentation(
        translationX: CGFloat
    ) -> StorySwipePresentation {
        guard translationX.isFinite else { return .identity }
        let distance = min(abs(translationX), 140)
        return StorySwipePresentation(
            xOffset: min(34, max(-34, translationX * 0.18)),
            scale: 1 - (0.012 * distance / 140),
            rotationDegrees: Double(
                min(1.6, max(-1.6, translationX / 90))
            )
        )
    }

    static func resolve(
        translation: CGSize,
        predictedEndTranslation: CGSize,
        startX: CGFloat,
        width: CGFloat
    ) -> StoryViewerNavigationDecision {
        let vertical = max(translation.height, predictedEndTranslation.height)
        if vertical > 92,
           abs(vertical) > abs(predictedEndTranslation.width) {
            return .dismiss
        }
        let horizontal = abs(predictedEndTranslation.width)
            > abs(translation.width)
            ? predictedEndTranslation.width : translation.width
        if horizontal > 64,
           abs(horizontal) > abs(predictedEndTranslation.height) * 0.82
        {
            return .previous
        }
        if horizontal < -64,
           abs(horizontal) > abs(predictedEndTranslation.height) * 0.82
        {
            return .next
        }
        guard abs(translation.width) < 18, abs(translation.height) < 18,
              width > 0
        else { return .none }
        return startX < width / 2 ? .previous : .next
    }

    static func scrubProgress(
        startProgress: Double,
        translationX: CGFloat,
        width: CGFloat
    ) -> Double {
        guard width > 0 else {
            return min(1, max(0, startProgress))
        }
        return min(
            1,
            max(0, startProgress + Double(translationX / width))
        )
    }
}

private struct StoryActionMenuRow: View {
    let title: String
    var subtitle: String? = nil
    let systemImage: String
    var tint = Color.white

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .medium))
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.58))
                }
            }

            Spacer(minLength: 0)
        }
        .foregroundStyle(tint)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 17)
        .frame(maxWidth: .infinity, minHeight: subtitle == nil ? 54 : 66)
        .contentShape(Rectangle())
    }
}

@MainActor
private final class StoryHapticEngine {
    enum Event {
        case selection
        case navigation
        case scrubStarted
        case scrubEnded
        case reaction
        case dismissed
    }

    #if canImport(UIKit)
    private let selection = UISelectionFeedbackGenerator()
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    #endif
    private var lastScrubMilestone: Int?

    func prepare() {
        #if canImport(UIKit)
        selection.prepare()
        soft.prepare()
        rigid.prepare()
        #endif
        lastScrubMilestone = nil
    }

    func play(_ event: Event) {
        #if canImport(UIKit)
        switch event {
        case .selection, .navigation:
            selection.selectionChanged()
            selection.prepare()
        case .scrubStarted:
            rigid.impactOccurred(intensity: 0.58)
            rigid.prepare()
        case .scrubEnded, .dismissed:
            soft.impactOccurred(intensity: 0.62)
            soft.prepare()
        case .reaction:
            rigid.impactOccurred(intensity: 0.72)
            rigid.prepare()
        }
        #else
        _ = event
        #endif
    }

    func updateScrubMilestone(_ progress: Double) {
        let milestone = Int((min(1, max(0, progress)) * 4).rounded())
        guard lastScrubMilestone != milestone else { return }
        if lastScrubMilestone != nil {
            play(.selection)
        }
        lastScrubMilestone = milestone
    }
}

private struct StoryReactionBurst: Identifiable {
    let id = UUID()
    let emoji: String
}

private struct StoryReactionBurstView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let burst: StoryReactionBurst
    let completion: () -> Void

    @State private var isActive = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ForEach(0..<(reduceMotion ? 1 : 7), id: \.self) { index in
                Text(burst.emoji)
                    .font(.system(size: 22 + CGFloat(index % 3) * 2))
                    .scaleEffect(
                        reduceMotion ? 1 : (isActive ? 0.72 : 0.42)
                    )
                    .rotationEffect(.degrees(
                        reduceMotion
                            ? 0
                            : (isActive ? Double(index - 3) * 9 : 0)
                    ))
                    .offset(
                        x: reduceMotion || !isActive
                            ? 0
                            : CGFloat(index - 3) * 18,
                        y: reduceMotion || !isActive
                            ? 0
                            : -CGFloat(76 + (index % 3) * 28)
                    )
                    .opacity(reduceMotion ? 1 : (isActive ? 0 : 1))
                    .animation(
                        reduceMotion
                            ? nil
                            : .easeOut(duration: NexusLiquidMotion.particleDuration)
                                .delay(Double(index) * 0.035),
                        value: isActive
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            isActive = true
            Task { @MainActor in
                try? await Task.sleep(
                    for: .seconds(reduceMotion ? 0.22 : 1.35)
                )
                completion()
            }
        }
    }
}

#if canImport(AVKit)
@MainActor
@Observable
private final class StoryVideoPlaybackController {
    let player = AVPlayer()
    private(set) var progress = 0.0
    private(set) var isLoading = false
    private(set) var isBuffering = false
    private(set) var didFail = false
    private(set) var finishedStoryID: String?

    private var currentStoryID: String?
    private var durationSeconds = 30.0
    private var loadGeneration = UUID()
    @ObservationIgnored private var playbackMonitorTask: Task<Void, Never>?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var failureObserver: NSObjectProtocol?

    func load(
        storyID: String,
        url: URL,
        fallbackDuration: Double
    ) async {
        let generation = UUID()
        loadGeneration = generation
        teardownPlayer(invalidateGeneration: false)
        currentStoryID = storyID
        durationSeconds = max(0.1, fallbackDuration)
        progress = 0
        finishedStoryID = nil
        didFail = false
        isBuffering = false
        isLoading = true

        do {
            let playbackURL = try await NexusPlaybackResourceResolver.shared
                .playbackURL(for: url)
            try Task.checkCancellation()

            let asset = AVURLAsset(url: playbackURL)
            let isPlayable = try await asset.load(.isPlayable)
            let duration = try await asset.load(.duration)
            try Task.checkCancellation()
            guard loadGeneration == generation,
                  currentStoryID == storyID
            else { return }
            guard isPlayable else {
                throw StoryVideoPlaybackError.notPlayable
            }

            let seconds = duration.seconds
            if seconds.isFinite, seconds > 0 {
                durationSeconds = seconds
            }

            let item = AVPlayerItem(asset: asset)
            player.replaceCurrentItem(with: item)
            installObservers(item: item, storyID: storyID)
            isLoading = false
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == generation,
                  currentStoryID == storyID
            else { return }
            isLoading = false
            didFail = true
        }
    }

    func setPlayback(
        isPaused: Bool,
        rate: Double,
        isMuted: Bool
    ) {
        player.isMuted = isMuted
        guard player.currentItem != nil, !didFail else { return }
        if isPaused {
            player.pause()
        } else {
            player.playImmediately(atRate: Float(
                min(2, max(0.5, rate))
            ))
        }
    }

    func seek(to requestedProgress: Double) {
        guard player.currentItem != nil else { return }
        let value = min(1, max(0, requestedProgress))
        progress = value
        let target = CMTime(
            seconds: durationSeconds * value,
            preferredTimescale: 600
        )
        player.seek(
            to: target,
            toleranceBefore: CMTime(seconds: 0.04, preferredTimescale: 600),
            toleranceAfter: CMTime(seconds: 0.04, preferredTimescale: 600)
        )
    }

    func stop() {
        teardownPlayer(invalidateGeneration: true)
        currentStoryID = nil
        progress = 0
        isLoading = false
        isBuffering = false
        didFail = false
        finishedStoryID = nil
    }

    private func installObservers(
        item: AVPlayerItem,
        storyID: String
    ) {
        playbackMonitorTask?.cancel()
        playbackMonitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return
                }
                guard let self,
                      self.currentStoryID == storyID,
                      self.player.currentItem === item
                else { return }

                let itemDuration = self.player.currentItem?.duration.seconds
                if let itemDuration,
                   itemDuration.isFinite,
                   itemDuration > 0
                {
                    self.durationSeconds = itemDuration
                }
                let seconds = self.player.currentTime().seconds
                if seconds.isFinite {
                    self.progress = min(
                        1,
                        max(0, seconds / self.durationSeconds)
                    )
                }
                if item.status == .failed {
                    self.didFail = true
                    self.isBuffering = false
                    self.player.pause()
                    return
                }
                self.isBuffering =
                    self.player.timeControlStatus
                        == .waitingToPlayAtSpecifiedRate
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      self.currentStoryID == storyID
                else { return }
                self.progress = 1
                self.finishedStoryID = storyID
            }
        }

        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      self.currentStoryID == storyID
                else { return }
                self.didFail = true
                self.isBuffering = false
                self.player.pause()
            }
        }
    }

    private func teardownPlayer(invalidateGeneration: Bool) {
        if invalidateGeneration {
            loadGeneration = UUID()
        }
        player.pause()
        playbackMonitorTask?.cancel()
        playbackMonitorTask = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
        player.replaceCurrentItem(with: nil)
    }
}

private enum StoryVideoPlaybackError: Error {
    case notPlayable
}

private struct StoryVideoSurface: View {
    let playback: StoryVideoPlaybackController

    var body: some View {
        ZStack {
            StoryPlayerLayer(player: playback.player)

            if playback.didFail {
                ContentUnavailableView(
                    "Видео недоступно",
                    systemImage: "video.slash",
                    description: Text(
                        "Не удалось подготовить видео к воспроизведению"
                    )
                )
                .foregroundStyle(.white)
                .background(.black.opacity(0.72))
            } else if playback.isLoading {
                ProgressView().tint(.white).controlSize(.large)
            } else if playback.isBuffering {
                ProgressView().tint(.white).controlSize(.small)
                    .padding(12)
                    .background(.black.opacity(0.42), in: Circle())
            }
        }
        .background(Color.black)
        .accessibilityLabel("Видеоистория")
    }
}

#if canImport(UIKit)
private struct StoryPlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> StoryPlayerLayerView {
        let view = StoryPlayerLayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: StoryPlayerLayerView, context: Context) {
        _ = context
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }

    final class StoryPlayerLayerView: UIView {
        override class var layerClass: AnyClass {
            AVPlayerLayer.self
        }

        var playerLayer: AVPlayerLayer {
            layer as! AVPlayerLayer
        }
    }
}
#else
private struct StoryPlayerLayer: View {
    let player: AVPlayer

    var body: some View {
        VideoPlayer(player: player)
    }
}
#endif
#else
@MainActor
@Observable
private final class StoryVideoPlaybackController {
    var progress = 0.0
    var finishedStoryID: String?
    var didFail = false

    func load(
        storyID: String,
        url: URL,
        fallbackDuration: Double
    ) async {
        _ = storyID
        _ = url
        _ = fallbackDuration
        didFail = true
    }

    func setPlayback(
        isPaused: Bool,
        rate: Double,
        isMuted: Bool
    ) {
        _ = isPaused
        _ = rate
        _ = isMuted
    }

    func seek(to progress: Double) {
        self.progress = progress
    }

    func stop() {
        didFail = false
    }
}

private struct StoryVideoSurface: View {
    let playback: StoryVideoPlaybackController

    var body: some View {
        _ = playback
        ContentUnavailableView(
            "Видео недоступно",
            systemImage: "video.slash"
        )
    }
}
#endif

private extension Color {
    init(storyHex: String) {
        let clean = storyHex.trimmingCharacters(
            in: CharacterSet(charactersIn: "#")
        )
        let number = UInt64(clean, radix: 16) ?? 0x166FD9
        self.init(
            red: Double((number >> 16) & 0xFF) / 255,
            green: Double((number >> 8) & 0xFF) / 255,
            blue: Double(number & 0xFF) / 255
        )
    }
}
