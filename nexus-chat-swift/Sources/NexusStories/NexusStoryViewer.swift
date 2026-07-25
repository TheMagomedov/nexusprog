import NexusDesignSystem
import NexusNetworking
import Observation
import SwiftUI

#if canImport(AVKit)
import AVKit
#endif

public struct NexusStoryViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var store: NexusStoriesStore
    private let groupID: String

    @State private var index = 0
    @State private var progress = 0.0
    @State private var reply = ""
    @State private var showsDeleteConfirmation = false
    @State private var showsReactionTray = false
    @State private var interactionIsPaused = false
    @State private var didResolveInitialIndex = false
    @State private var pullOffset: CGFloat = 0
    @State private var reactionBursts: [StoryReactionBurst] = []
    @FocusState private var replyIsFocused: Bool

    private let reactions = ["❤️", "👍", "🔥", "🥰", "😂", "😮"]

    public init(store: NexusStoriesStore, groupID: String) {
        self.store = store
        self.groupID = groupID
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(1 - pullProgress * 0.45).ignoresSafeArea()
            Group {
                if let story = currentStory, let group = currentGroup {
                    ZStack {
                        storyContent(story)
                            .id(story.id)
                            .transition(
                                NexusMotion.presentationTransition(
                                    reduceMotion: reduceMotion
                                )
                            )
                            .ignoresSafeArea()
                            .accessibilityHidden(true)
                        navigationLayer
                        storyChrome(group: group, story: story)
                    }
                } else {
                    ContentUnavailableView(
                        "История недоступна",
                        systemImage: "clock.badge.exclamationmark",
                        description: Text("Она удалена или уже завершилась")
                    )
                    .foregroundStyle(.white)
                }
            }
            .clipShape(
                RoundedRectangle(
                    cornerRadius: pullProgress * 28,
                    style: .continuous
                )
            )
            .scaleEffect(1 - pullProgress * 0.055)
            .offset(y: max(0, pullOffset))
            .animation(
                NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
                value: index
            )

            ForEach(reactionBursts) { burst in
                StoryReactionBurstView(burst: burst) {
                    reactionBursts.removeAll { $0.id == burst.id }
                }
                .padding(.trailing, 14)
                .padding(.bottom, 64)
            }
        }
        .preferredColorScheme(.dark)
        .storyStatusBarHidden()
        .onAppear { resolveInitialIndex() }
        .onChange(of: currentGroup?.stories.count) { _, count in
            guard let count, count > 0 else {
                dismiss()
                return
            }
            index = min(index, count - 1)
        }
        .onChange(of: index) { _, _ in
            reply = ""
            replyIsFocused = false
            showsReactionTray = false
        }
        .task(id: currentStory?.id) {
            guard let story = currentStory else { return }
            progress = 0
            await store.markViewed(story)
            await runProgress(for: story)
        }
        .confirmationDialog(
            "Удалить историю?",
            isPresented: $showsDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Удалить", role: .destructive) {
                guard let story = currentStory else { return }
                Task {
                    if await store.delete(story), currentGroup == nil {
                        dismiss()
                    }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("История исчезнет у всех, кто мог её видеть.")
        }
    }

    private var currentGroup: StoryGroup? { store.group(id: groupID) }

    private var currentStory: StoryItem? {
        guard let stories = currentGroup?.stories, stories.indices.contains(index)
        else { return nil }
        return stories[index]
    }

    private var progressIsPaused: Bool {
        interactionIsPaused || replyIsFocused || showsReactionTray
            || scenePhase != .active
    }

    private var pullProgress: CGFloat {
        min(1, max(0, pullOffset) / 260)
    }

    private var navigationLayer: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
            .padding(.top, 88)
            .padding(.bottom, 142)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        interactionIsPaused = true
                        if value.translation.height > 0,
                           abs(value.translation.height) > abs(value.translation.width) {
                            pullOffset = value.translation.height
                        }
                    }
                    .onEnded { value in
                        interactionIsPaused = false
                        let decision = StoryViewerGestureResolver.resolve(
                            translation: value.translation,
                            predictedEndTranslation: value.predictedEndTranslation,
                            startX: value.startLocation.x,
                            width: proxy.size.width
                        )
                        switch decision {
                        case .dismiss:
                            dismiss()
                        case .previous:
                            previous()
                        case .next:
                            next()
                        case .none:
                            break
                        }
                        if decision != .dismiss {
                            withAnimation(
                                NexusLiquidMotion.morph(reduceMotion: reduceMotion)
                            ) {
                                pullOffset = 0
                            }
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Область навигации истории")
            .accessibilityAction(named: "Предыдущая история", previous)
            .accessibilityAction(named: "Следующая история", next)
            .accessibilityAction(named: "Закрыть историю") { dismiss() }
        }
    }

    private func storyChrome(group: StoryGroup, story: StoryItem) -> some View {
        VStack(spacing: 0) {
            header(group: group, story: story)
            if let message = store.message {
                storyMessage(message, isError: store.messageIsError)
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
                    .background(.black.opacity(0.42), in: .rect(cornerRadius: 18))
                    .padding(.bottom, NexusSpacing.sm)
            }
            if showsReactionTray, !store.canManage(story) {
                reactionTray(story)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .padding(.bottom, NexusSpacing.xs)
            }
            interactionBar(story)
        }
        .padding(.horizontal, NexusSpacing.md)
        .padding(.top, 4)
        .padding(.bottom, NexusSpacing.sm)
        .animation(
            NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
            value: showsReactionTray
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.message
        )
    }

    private func header(group: StoryGroup, story: StoryItem) -> some View {
        VStack(spacing: 9) {
            HStack(spacing: 3) {
                ForEach(Array(group.stories.indices), id: \.self) { itemIndex in
                    GeometryReader { proxy in
                        Capsule()
                            .fill(.white.opacity(0.30))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(.white)
                                    .frame(
                                        width: proxy.size.width * segmentProgress(itemIndex)
                                    )
                            }
                    }
                    .frame(height: 2.5)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("История \(index + 1) из \(group.stories.count)")
            .accessibilityValue("\(Int(progress * 100)) процентов")

            HStack(spacing: 9) {
                StoryAvatar(
                    url: group.displayAvatarURL,
                    title: group.displayTitle,
                    size: 34
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.displayTitle)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text(relativeTime(story.createdAt))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                }
                Spacer(minLength: 0)

                if store.canManage(story) {
                    Menu {
                        Button("Удалить историю", systemImage: "trash", role: .destructive) {
                            showsDeleteConfirmation = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.headline)
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Действия с историей")
                }

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel("Закрыть")
            }
            .foregroundStyle(.white)
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
    }

    private func storyMessage(_ message: String, isError: Bool) -> some View {
        Button {
            store.dismissMessage()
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
            .frame(minHeight: 42)
            .background(.black.opacity(0.44), in: Capsule())
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: NexusSpacing.xs) {
                if !story.isChannelStory, story.allowReplies {
                    TextField("Ответить", text: $reply, axis: .vertical)
                        .focused($replyIsFocused)
                        .lineLimit(1...3)
                        .submitLabel(.send)
                        .onSubmit { sendReply(story) }
                        .padding(.horizontal, 15)
                        .frame(minHeight: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 0.5))
                        .onChange(of: reply) { _, value in
                            if value.count > 1_000 { reply = String(value.prefix(1_000)) }
                        }

                    if !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { sendReply(story) } label: {
                            if store.busyStoryIDs.contains(story.id) {
                                ProgressView().tint(.white).controlSize(.small)
                                    .frame(width: 44, height: 44)
                            } else {
                                Image(systemName: "arrow.up")
                                    .font(.headline.bold())
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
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
                    }
                } else {
                    Text(story.isChannelStory ? "История канала" : "Ответы отключены")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, NexusSpacing.md)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(.ultraThinMaterial, in: Capsule())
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
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 0.5))
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(store.busyStoryIDs.contains(story.id))
                .accessibilityLabel(story.myReaction == nil ? "Выбрать реакцию" : "Изменить реакцию")
                .accessibilityValue(story.myReaction ?? "Не выбрана")
            }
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
            ForEach(reactions, id: \.self) { emoji in
                Button {
                    Task {
                        store.dismissMessage()
                        let wasSelected = story.myReaction == emoji
                        await store.toggleReaction(emoji, storyID: story.id)
                        if !store.messageIsError {
                            if !wasSelected,
                               store.story(id: story.id)?.myReaction == emoji {
                                reactionBursts.append(
                                    StoryReactionBurst(emoji: emoji)
                                )
                            }
                            withAnimation(
                                NexusMotion.resolved(
                                    .quick,
                                    reduceMotion: reduceMotion
                                )
                            ) {
                                showsReactionTray = false
                            }
                        }
                    }
                } label: {
                    Text(emoji)
                        .font(.title3)
                        .frame(width: 38, height: 38)
                        .scaleEffect(story.myReaction == emoji ? 1.08 : 1)
                        .background(
                            story.myReaction == emoji
                                ? NexusColor.electricBlue.opacity(0.55)
                                : Color.clear,
                            in: Circle()
                        )
                }
                .buttonStyle(NexusLiquidPressStyle())
                .disabled(store.busyStoryIDs.contains(story.id))
                .accessibilityLabel("Реакция \(emoji)")
                .accessibilityValue(
                    story.reactionCounts[emoji].map { "\($0)" } ?? "0"
                )
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: story.myReaction
        )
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
                    case .empty:
                        ProgressView().tint(.white).controlSize(.large)
                    case .failure:
                        mediaFailure
                    @unknown default:
                        mediaFailure
                    }
                }
            } else {
                mediaFailure
            }
        case .video:
            if let url = story.mediaURL {
                StoryVideoSurface(url: url, isPaused: progressIsPaused)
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

    private func segmentProgress(_ itemIndex: Int) -> Double {
        if itemIndex < index { return 1 }
        if itemIndex > index { return 0 }
        return progress
    }

    private func resolveInitialIndex() {
        guard !didResolveInitialIndex, let group = currentGroup else { return }
        didResolveInitialIndex = true
        index = group.initialViewerIndex
    }

    private func runProgress(for story: StoryItem) async {
        let duration = max(
            3,
            min(story.durationSeconds ?? (story.mediaKind == .video ? 30 : 7), 30)
        )
        let steps = duration * 20
        for step in 1...steps {
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return }
            while progressIsPaused {
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { return }
            }
            guard currentStory?.id == story.id else { return }
            progress = Double(step) / Double(steps)
        }
        next()
    }

    private func previous() {
        replyIsFocused = false
        showsReactionTray = false
        if index > 0 {
            index -= 1
        } else {
            progress = 0
        }
    }

    private func next() {
        replyIsFocused = false
        showsReactionTray = false
        guard let count = currentGroup?.stories.count else { return }
        if index + 1 < count {
            index += 1
        } else {
            dismiss()
        }
    }

    private func sendReply(_ story: StoryItem) {
        let value = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        Task {
            if await store.sendReply(value, storyID: story.id) {
                reply = ""
                replyIsFocused = false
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

enum StoryViewerGestureResolver {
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
        if translation.width > 64 { return .previous }
        if translation.width < -64 { return .next }
        guard abs(translation.width) < 18, abs(translation.height) < 18,
              width > 0
        else { return .none }
        return startX < width / 2 ? .previous : .next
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
private struct StoryVideoSurface: View {
    let url: URL
    let isPaused: Bool
    @State private var playbackURL: URL?
    @State private var didFail = false

    var body: some View {
        Group {
            if let playbackURL {
                PreparedStoryVideoSurface(url: playbackURL, isPaused: isPaused)
            } else if didFail {
                ContentUnavailableView(
                    "Видео недоступно",
                    systemImage: "video.slash",
                    description: Text("Не удалось подготовить видео к воспроизведению")
                )
            } else {
                ProgressView().tint(.white).controlSize(.large)
            }
        }
        .background(Color.black)
        .task(id: url) {
            playbackURL = nil
            didFail = false
            do {
                playbackURL = try await NexusPlaybackResourceResolver.shared
                    .playbackURL(for: url)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                didFail = true
            }
        }
        .accessibilityLabel("Видеоистория")
    }
}

private struct PreparedStoryVideoSurface: View {
    @State private var player: AVPlayer
    let isPaused: Bool

    init(url: URL, isPaused: Bool) {
        _player = State(initialValue: AVPlayer(url: url))
        self.isPaused = isPaused
    }

    var body: some View {
        VideoPlayer(player: player)
            .onAppear { if !isPaused { player.play() } }
            .onDisappear { player.pause() }
            .onChange(of: isPaused) { _, paused in
                paused ? player.pause() : player.play()
            }
    }
}
#else
private struct StoryVideoSurface: View {
    let url: URL
    let isPaused: Bool
    var body: some View {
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

private extension View {
    @ViewBuilder
    func storyStatusBarHidden() -> some View {
        #if os(iOS)
        statusBarHidden()
        #else
        self
        #endif
    }
}
