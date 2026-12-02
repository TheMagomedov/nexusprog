import AVFoundation
import AVKit
import Combine
import MapKit
import NexusDesignSystem
import NexusDomain
import NexusNetworking
import Observation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(PhotosUI)
import CoreTransferable
import PhotosUI
#endif
#if canImport(Photos)
import Photos
#endif
#if canImport(QuickLook) && canImport(UIKit)
import QuickLook
#endif

private struct NexusOutgoingMessageEnvironmentKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var nexusMessageIsOutgoing: Bool {
        get { self[NexusOutgoingMessageEnvironmentKey.self] }
        set { self[NexusOutgoingMessageEnvironmentKey.self] = newValue }
    }
}

#if canImport(PhotosUI)
private struct StagedPhotoPickerAttachment: Transferable, Sendable {
    let draft: PendingFileAttachment

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try await importFile(received.file, kind: .photo)
        }
        FileRepresentation(importedContentType: .movie) { received in
            try await importFile(received.file, kind: .video)
        }
    }

    private static func importFile(
        _ source: URL,
        kind: MessagingFileAttachmentKind
    ) async throws -> StagedPhotoPickerAttachment {
        let draft = try AttachmentDraftStager.stageMedia(
            from: source,
            kind: kind
        )
        do {
            try Task.checkCancellation()
            return StagedPhotoPickerAttachment(draft: draft)
        } catch {
            AttachmentDraftStager.discard(draft)
            throw error
        }
    }
}
#endif

/// Animates only a live row as it is appended. Initial hydration, pagination
/// and later LazyVStack materialization stay still, avoiding a global list
/// animation that would fight interactive scrolling.
private struct TimelineMessageInsertionMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    let isOutgoing: Bool
    @State private var isPresented: Bool
    @State private var hasPendingInsertionAnimation: Bool

    init(isOutgoing: Bool, animatesInsertion: Bool) {
        self.isOutgoing = isOutgoing
        _isPresented = State(initialValue: !animatesInsertion)
        _hasPendingInsertionAnimation = State(
            initialValue: animatesInsertion
        )
    }

    func body(content: Content) -> some View {
        content
            .opacity(isPresented || reduceMotion ? 1 : 0)
            .offset(
                x: isPresented || reduceMotion ? 0 : insertionOffset,
                y: isPresented || reduceMotion ? 0 : insertionVerticalOffset
            )
            .scaleEffect(
                isPresented || reduceMotion ? 1 : insertionScale,
                anchor: insertionAnchor
            )
            .onAppear {
                guard hasPendingInsertionAnimation else {
                    isPresented = true
                    return
                }
                hasPendingInsertionAnimation = false
                withAnimation(reduceMotion
                    ? nil
                    : .spring(
                        response: isOutgoing ? 0.34 : 0.27,
                        dampingFraction: isOutgoing ? 0.86 : 0.88
                    )) {
                    isPresented = true
                }
            }
    }

    private var insertionOffset: CGFloat {
        let trailingSign: CGFloat = layoutDirection == .leftToRight ? 1 : -1
        return (isOutgoing ? trailingSign : -trailingSign)
            * (isOutgoing ? 24 : 14)
    }

    private var insertionVerticalOffset: CGFloat {
        // A new outgoing bubble starts visibly closer to the write bar,
        // preserving the causal connection between the send action and the
        // row without rendering a duplicate text snapshot over the timeline.
        isOutgoing ? 18 : 4
    }

    private var insertionScale: CGFloat {
        isOutgoing ? 0.91 : 0.975
    }

    private var insertionAnchor: UnitPoint {
        if isOutgoing {
            return layoutDirection == .leftToRight
                ? .bottomTrailing : .bottomLeading
        }
        return layoutDirection == .leftToRight
            ? .bottomLeading : .bottomTrailing
    }
}

private struct TimelineMessageRemovalEffect: ViewModifier {
    let opacity: Double
    let scale: CGFloat
    let blurRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .scaleEffect(scale)
            .blur(radius: blurRadius)
    }

    static func transition(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .modifier(
            active: TimelineMessageRemovalEffect(
                opacity: 0,
                scale: 0.975,
                blurRadius: 4
            ),
            identity: TimelineMessageRemovalEffect(
                opacity: 1,
                scale: 1,
                blurRadius: 0
            )
        )
    }
}

/// Quantizing sub-point layout noise and comparing against the last committed
/// snapshot prevents geometry feedback from invalidating the timeline several
/// times in one display frame. Meaningful scroll movement still flows through
/// to read-visibility checks.
private enum ConversationTimelineFrameSnapshot {
    static let epsilon: CGFloat = 0.75
    private static let quantum: CGFloat = 0.5

    static func normalized(_ frame: CGRect) -> CGRect {
        CGRect(
            x: quantized(frame.origin.x),
            y: quantized(frame.origin.y),
            width: quantized(frame.size.width),
            height: quantized(frame.size.height)
        )
    }

    static func normalizedIfFinite(_ frame: CGRect) -> CGRect? {
        guard isFinite(frame) else { return nil }
        return normalized(frame)
    }

    static func materiallyDiffers(
        _ lhs: [String: CGRect],
        from rhs: [String: CGRect]
    ) -> Bool {
        guard lhs.count == rhs.count,
              lhs.keys.allSatisfy({ rhs[$0] != nil })
        else { return true }
        return lhs.contains { key, frame in
            guard let previous = rhs[key] else { return true }
            return abs(frame.minX - previous.minX) > epsilon
                || abs(frame.minY - previous.minY) > epsilon
                || abs(frame.width - previous.width) > epsilon
                || abs(frame.height - previous.height) > epsilon
        }
    }

    private static func quantized(_ value: CGFloat) -> CGFloat {
        (value / quantum).rounded() * quantum
    }

    private static func isFinite(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite
            && frame.origin.y.isFinite
            && frame.size.width.isFinite
            && frame.size.height.isFinite
    }
}

/// Reports geometry directly from a materialized timeline row. This avoids a
/// per-message PreferenceKey, whose bound value can be reduced several times
/// during one SwiftUI layout pass and produce a runtime fault even when its
/// state consumer is coalesced.
@MainActor
private struct ConversationTimelineFrameReporter: View {
    let messageID: String
    let generation: UInt64
    let report: (String, CGRect?, UInt64) -> Void

    var body: some View {
        GeometryReader { geometry in
            let frame = geometry.frame(
                in: .named("conversation-timeline")
            )
            Color.clear
                .onChange(of: frame, initial: true) { _, value in
                    report(messageID, value, generation)
                }
                .onDisappear {
                    report(messageID, nil, generation)
                }
        }
        // A new restoration generation destroys and recreates the reporter.
        // Its initial frame is therefore measured in a layout pass requested
        // only after the programmatic scroll command, never relabelled from a
        // pre-scroll GeometryProxy callback.
        .id(generation)
    }
}

/// Coalesces direct child geometry reports into at most one state commit per
/// display-sized interval without storing intermediate frames in SwiftUI.
@MainActor
private final class ConversationTimelineFrameCoalescer {
    private var latestFrames: [String: CGRect] = [:]
    private var scheduledTask: Task<Void, Never>?
    private var activeGeneration: UInt64 = 0

    func submit(
        messageID: String,
        frame: CGRect?,
        generation: UInt64,
        apply: @escaping @MainActor (
            UInt64,
            [String: CGRect]
        ) -> Void
    ) {
        guard generation == activeGeneration else { return }
        if let frame,
           let normalized =
               ConversationTimelineFrameSnapshot.normalizedIfFinite(frame)
        {
            latestFrames[messageID] = normalized
        } else {
            latestFrames.removeValue(forKey: messageID)
        }
        guard scheduledTask == nil else { return }

        let scheduledGeneration = generation
        scheduledTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled,
                  let self,
                  self.activeGeneration == scheduledGeneration
            else { return }
            let snapshot = self.latestFrames
            self.scheduledTask = nil
            apply(scheduledGeneration, snapshot)
        }
    }

    func reset(to generation: UInt64) {
        cancel()
        activeGeneration = generation
    }

    func cancel() {
        scheduledTask?.cancel()
        scheduledTask = nil
        latestFrames = [:]
    }
}

enum ConversationInitialGeometrySnapshotAdmission: Equatable, Sendable {
    case stale
    case current
    case firstFresh
}

/// A frame snapshot is useful for read receipts only when its generation was
/// captured by a reporter after the current programmatic initial scroll.
/// Resetting this value also gives deterministic liveness: a generation-only
/// geometry pulse may commit presentation without carrying any rows to ACK.
struct ConversationInitialGeometryGate: Equatable, Sendable {
    private(set) var generation: UInt64 = 0
    private(set) var publishedReporterGeneration: UInt64? = 0
    private(set) var committedGeneration: UInt64? = 0

    var isAwaitingFreshGeometry: Bool {
        committedGeneration != generation
    }

    mutating func beginProgrammaticScroll() -> UInt64 {
        generation &+= 1
        publishedReporterGeneration = nil
        committedGeneration = nil
        return generation
    }

    mutating func publishReporter(
        afterScrollGeneration generation: UInt64
    ) -> Bool {
        guard generation == self.generation,
              publishedReporterGeneration == nil
        else { return false }
        publishedReporterGeneration = generation
        return true
    }

    mutating func receive(
        snapshotGeneration: UInt64
    ) -> ConversationInitialGeometrySnapshotAdmission {
        guard snapshotGeneration == generation,
              publishedReporterGeneration == snapshotGeneration
        else { return .stale }
        guard committedGeneration != generation else { return .current }
        committedGeneration = generation
        return .firstFresh
    }

    func permitsRead(snapshotGeneration: UInt64?) -> Bool {
        guard let snapshotGeneration else { return false }
        return committedGeneration == generation
            && snapshotGeneration == generation
    }
}

private struct ConversationTimelineScrollAnchor: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .alignment)
                // Opening the keyboard resizes the viewport. Keep the older
                // content being read in place; explicit bottom pinning still
                // handles a reader who is already at the newest message.
                .defaultScrollAnchor(.top, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}

private enum ConversationChromeMeasurementSample {
    case bottomChromeHeight(CGFloat)
    case composerHeight(CGFloat)
    case replyHeight(CGFloat?)
    case pinnedHeight(CGFloat?)
    case timelineBottomY(CGFloat)
}

private struct ConversationChromeMeasurementSnapshot {
    var bottomChromeHeight: CGFloat?
    var composerHeight: CGFloat?
    var replyHeight: CGFloat?
    var pinnedHeight: CGFloat?
    var timelineBottomY: CGFloat?
}

/// Geometry callbacks can fire several times while native glass and the
/// keyboard settle. Buffering their latest values outside SwiftUI state keeps
/// every source to at most one state commit per display-sized interval.
@MainActor
private final class ConversationChromeMeasurementCoalescer {
    private var latest = ConversationChromeMeasurementSnapshot()
    private var scheduledTask: Task<Void, Never>?

    func submit(
        _ sample: ConversationChromeMeasurementSample,
        apply: @escaping @MainActor (
            ConversationChromeMeasurementSnapshot
        ) -> Void
    ) {
        switch sample {
        case let .bottomChromeHeight(height):
            guard height.isFinite, height > 0 else { return }
            latest.bottomChromeHeight = height
        case let .composerHeight(height):
            guard height.isFinite, height > 0 else { return }
            latest.composerHeight = height
        case let .replyHeight(height):
            if let height {
                guard height.isFinite, height > 0 else { return }
            }
            latest.replyHeight = height
        case let .pinnedHeight(height):
            if let height {
                guard height.isFinite, height > 0 else { return }
            }
            latest.pinnedHeight = height
        case let .timelineBottomY(value):
            guard value.isFinite else { return }
            latest.timelineBottomY = value
        }
        guard scheduledTask == nil else { return }

        scheduledTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, let self else { return }
            let snapshot = self.latest
            self.latest = ConversationChromeMeasurementSnapshot()
            self.scheduledTask = nil
            apply(snapshot)
        }
    }

    func cancel() {
        scheduledTask?.cancel()
        scheduledTask = nil
        latest = ConversationChromeMeasurementSnapshot()
    }
}

private struct ConversationReplyPresentation {
    let author: String
    let preview: String
    let thumbnailURL: URL?
    let mediaSystemImage: String?
    let targetMessageID: String?
    let serverTargetID: MessageID?

    var canOpen: Bool { targetMessageID != nil || serverTargetID != nil }
}

private enum ConversationAttachmentDestination {
    case photos, camera, document, voice, videoNote
}

/// The safe-area bars register the real controls with the native edge effect.
private struct ConversationScrollEdgeStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.scrollEdgeEffectStyle(
                reduceTransparency || contrast == .increased ? .hard : .soft,
                for: [.top, .bottom]
            )
        } else {
            content
        }
    }
}

/// Geometry alone is not proof of user exposure: a mounted SwiftUI hierarchy
/// can continue laying out while its scene is backgrounded or after navigation
/// has started removing it.
enum ConversationReadVisibilityGate {
    static func permitsRead(
        isConversationPresented: Bool,
        isSceneActive: Bool,
        isObscured: Bool
    ) -> Bool {
        isConversationPresented && isSceneActive && !isObscured
    }
}

/// Content-free durable position identity used only for cold-launch
/// restoration. A server ID is preferred when available; an immutable client
/// ID remains a stable fallback for optimistic/offline rows.
public enum ConversationRestorationAnchor: Equatable, Sendable,
    CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable
{
    case serverMessageID(String)
    case clientMessageID(String)

    public var description: String {
        switch self {
        case .serverMessageID:
            "ConversationRestorationAnchor.serverMessageID(<redacted>)"
        case .clientMessageID:
            "ConversationRestorationAnchor.clientMessageID(<redacted>)"
        }
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        let kind = switch self {
        case .serverMessageID: "serverMessageID"
        case .clientMessageID: "clientMessageID"
        }
        return Mirror(
            self,
            children: ["kind": kind],
            displayStyle: .enum
        )
    }
}

enum ConversationRestorationAnchorResolution: Equatable, Sendable {
    case waitingForInitialPage
    case target(clientMessageID: String)
    case bottom
}

enum ConversationInitialTimelineScrollIntent: Equatable, Sendable {
    case directMessage
    case restoredReadingPosition
    case unreadSeam

    var anchor: UnitPoint {
        switch self {
        case .restoredReadingPosition: .top
        case .directMessage, .unreadSeam: .center
        }
    }
}

enum ConversationRestorationAnchorPolicy {
    static let maximumIdentifierBytes = 512

    static func resolve(
        _ anchor: ConversationRestorationAnchor,
        messages: [Message],
        phase: MessagingLoadPhase
    ) -> ConversationRestorationAnchorResolution {
        guard isValid(anchor) else { return .bottom }
        let target: Message? = switch anchor {
        case let .serverMessageID(value):
            messages.first { $0.messageID?.rawValue == value }
        case let .clientMessageID(value):
            messages.first { $0.clientMessageID.rawValue == value }
        }
        if let target {
            return .target(clientMessageID: target.clientMessageID.rawValue)
        }
        if messages.isEmpty, phase == .idle || phase == .loading {
            return .waitingForInitialPage
        }
        return .bottom
    }

    static func captured(
        from message: Message,
        isNearBottom: Bool
    ) -> ConversationRestorationAnchor? {
        guard !isNearBottom else { return nil }
        if let serverID = message.messageID?.rawValue,
           isValidIdentifier(serverID)
        {
            return .serverMessageID(serverID)
        }
        let clientID = message.clientMessageID.rawValue
        guard isValidIdentifier(clientID) else { return nil }
        return .clientMessageID(clientID)
    }

    private static func isValid(
        _ anchor: ConversationRestorationAnchor
    ) -> Bool {
        switch anchor {
        case let .serverMessageID(value), let .clientMessageID(value):
            isValidIdentifier(value)
        }
    }

    static func isValidIdentifier(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= maximumIdentifierBytes
            && value == value.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }
}

/// Search and backend routes carry server message IDs, while SwiftUI rows are
/// keyed by immutable client IDs. Resolve either namespace to the row key and
/// resolve local identity first. The view loads a verified history window
/// before accepting a missing server target as unavailable.
enum ConversationInitialMessageTargetPolicy {
    static func resolve(
        _ identifier: String,
        messages: [Message],
        phase: MessagingLoadPhase
    ) -> ConversationRestorationAnchorResolution {
        guard ConversationRestorationAnchorPolicy.isValidIdentifier(
            identifier
        ) else { return .bottom }
        if let target = messages.first(where: {
            $0.clientMessageID.rawValue == identifier
                || $0.messageID?.rawValue == identifier
        }) {
            return .target(clientMessageID: target.clientMessageID.rawValue)
        }
        switch phase {
        case .idle, .loading:
            return .waitingForInitialPage
        case .ready, .empty, .failed:
            return .bottom
        }
    }
}

@MainActor
private enum ConversationPlatformOcclusion {
    static var hasPresentedSurface: Bool {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap {
            $0 as? UIWindowScene
        }
        guard let window = scenes
            .filter({ $0.activationState == .foregroundActive })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow),
            let root = window.rootViewController
        else { return true }
        return root.presentedViewController != nil
        #elseif canImport(AppKit)
        guard let window = NSApp.keyWindow else { return true }
        return window.attachedSheet != nil
        #else
        return true
        #endif
    }
}

public struct NexusConversationView: View {
    @Bindable private var store: MessagingStore
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var conversationContrast
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.nexusWillBeginAudioRecording) private var willBeginAudioRecording
    @Environment(\.nexusConversationHostIsVisible)
    private var conversationHostIsVisible
    @ScaledMetric(relativeTo: .body)
    private var scaledComposerCompactHeight =
        NexusConversationMetric.writeBarContentHeight
    @ScaledMetric(relativeTo: .body)
    private var scaledComposerLineStep =
        NexusConversationMetric.writeBarLineStep
    @ScaledMetric(relativeTo: .body)
    private var scaledComposerMaximumHeight =
        NexusConversationMetric.writeBarMultilineHeight
    @ScaledMetric(relativeTo: .caption)
    private var scaledReplyPanelHeight =
        NexusConversationMetric.writeBarReplyHeight
    @ScaledMetric(relativeTo: .caption)
    private var scaledPinnedBannerHeight: CGFloat = 51

    @State private var localMediaPlaybackCoordinator = MediaPlaybackCoordinator()
    @State private var pendingAttachment: PendingFileAttachment?
    @State private var queuedComposerAttachments: [PendingFileAttachment] = []
    @State private var isSendingAttachmentBatch = false
    @State private var composerMediaDraftID = UUID()
    @State private var composerMediaGeneration = UUID()
    @State private var attachmentSendTask: Task<Void, Never>?
    @State private var showsCamera = false
    @State private var composerSelection: NSRange?
    @State private var composerSelectionRevision: UInt64 = 0
    @State private var composerKeyboardHeight: CGFloat = 346
    @State private var emojiAvailableHeight: CGFloat = 720
    @State private var isTimelineScrolling = false
    @State private var returnReadingPositions: [ConversationKeyboardReadingAnchor] = []
    @State private var inspectedAttachment: PendingFileAttachment?
#if DEBUG && targetEnvironment(simulator)
    @State private var hasInstalledPreviewAttachment = false
#endif
    @State private var attachmentPreparation = ComposerAttachmentPreparation()
    @State private var showsFileImporter = false
    @State private var showsAttachmentPicker = false
    @State private var showsVoiceRecorder = false
    @State private var showsVideoNoteRecorder: Bool
    @State private var videoNoteUsesHandsFreeControls: Bool
    @State private var videoNoteCaptureCommand = VideoNoteCaptureCommand.none
    @State private var showsVideoNoteCameraChoice = false
    @State private var preferredVideoNoteCamera = VideoNoteCameraPosition.front
    @State private var isImportingAttachment = false
    @State private var editingMessage: Message?
    @State private var deletingMessage: Message?
    @State private var showsMessageSearch = false
    @State private var searchText = ""
    @State private var requestedMessageID: String?
    @State private var composerInputCommitter = ComposerInputCommitter()
    @State private var highlightedMessageID: String?
    @State private var callErrorMessage: String?
    @State private var isStartingCall = false
    @State private var captureMachine = ComposerCaptureStateMachine()
    @State private var accessoryMachine: ComposerAccessoryStateMachine
    @State private var requestedPickerKind: NexusPickerKind? = nil
    @State private var composerVoiceRecorder = NativeVoiceRecorder()
    @State private var captureHoldTask: Task<Void, Never>?
    @State private var voiceCaptureStartTask: Task<Void, Never>?
    @State private var voiceCaptureStartGeneration: UInt64 = 0
    @State private var captureScenePhase = ScenePhase.active
    @State private var attachmentImportTask: Task<Void, Never>?
    @State private var attachmentDestination: ConversationAttachmentDestination?
    @State private var accessoryPresentationTask: Task<Void, Never>?
    @State private var composerFocusTask: Task<Void, Never>?
    @State private var keyboardAnchorTask: Task<Void, Never>?
    @State private var initialPositionCommitTask: Task<Void, Never>?
    @State private var initialHistoryTask: Task<Void, Never>?
    @State private var attemptedInitialHistoryIDs: Set<String> = []
    @State private var replyHistoryTask: Task<Void, Never>?
    @State private var finishVoiceAfterStart = false
    @State private var captureDragState = ComposerCaptureDragState()
    @State private var captureHaptics = CaptureHapticEngine()
    @State private var messageHaptics = MessageInteractionHapticEngine()
    @State private var contextMessage: Message?
    @State private var messageSelection = NexusMessageSelectionState()
    @State private var showsSelectionDeleteConfirmation = false
    @State private var timelineViewportHeight: CGFloat = 0
    @State private var timelineChromeGeometry = ConversationTimelineChromeGeometry()
    @State private var timelineBottomY: CGFloat = .greatestFiniteMagnitude
    @State private var timelineMessageFrames: [String: CGRect] = [:]
    @State private var timelineMessageFrameGeneration: UInt64?
    @State private var reportingTimelineGeometryGeneration: UInt64 = 0
    @State private var initialGeometryGate =
        ConversationInitialGeometryGate()
    @State private var timelineScrollPositionID: String?
    @State private var timelineFrameCoalescer =
        ConversationTimelineFrameCoalescer()
    @State private var chromeMeasurementCoalescer =
        ConversationChromeMeasurementCoalescer()
    @State private var isTimelineNearBottom = true
    @State private var unseenMessages = ConversationUnseenMessagesState()
    @State private var isConversationPresented = false
    @State private var hasSeededTimelineMotion = false
    @State private var knownTimelineMessageIDs: Set<ClientMessageID> = []
    @State private var reactionBurstMessageID: String?
    @State private var reactionBurstEmoji: String?
    @State private var reactionBurstGeneration: UInt64 = 0
    @State private var measuredComposerFieldHeight =
        NexusConversationMetric.writeBarContentHeight
    @State private var measuredReplyPanelHeight =
        NexusConversationMetric.writeBarReplyHeight
    @State private var measuredPinnedBannerHeight: CGFloat = 51
    @State private var measuredBottomChromeHeight: CGFloat?
    @State private var wideAreaBackTranslation: CGFloat = 0
    @State private var wideAreaBackCrossedThreshold = false
    @State private var controlGestureRegions = ConversationControlGestureRegions()
    @GestureState private var backGestureStartsInControl: Bool?
    @State private var latchedBackControlExclusion: Bool?
    @State private var pendingInitialMessageID: String?
    @State private var pendingRestorationAnchor:
        ConversationRestorationAnchor?
    @State private var lastPublishedRestorationAnchor:
        ConversationRestorationAnchor?
    @State private var pendingInitialUnreadCount: Int
    @State private var hasCommittedInitialTimelinePosition = false
    @State private var clearsRestorationAnchorAfterInitialGeometry = false
    @State private var keyboardPinsTimelineToBottom = false
    @State private var latestTimelineReadingAnchor:
        ConversationKeyboardReadingAnchor?
    @State private var keyboardReadingAnchor:
        ConversationKeyboardReadingAnchor?
    @Namespace private var composerActionNamespace
    #if canImport(UIKit)
    @State private var isComposerFocused = false
    #else
    @FocusState private var isComposerFocused: Bool
    #endif
#if canImport(PhotosUI)
    @State private var showsPhotoPicker = false
    @State private var photoSelection: PhotosPickerItem?
#endif

    private let title: String
    private let subtitle: String?
    private let avatarURL: URL?
    private let chatKind: ChatKind
    private let profileAction: (() -> Void)?
    private let callAction: (@MainActor (Bool) async throws -> Void)?
    private let capabilities: MessagingCapabilityPolicy
    private let audioPlaybackSession: NexusAudioPlaybackSession?
    private let chatBackgroundAccountID: String?
    private let restorationAnchorChanged:
        @MainActor (ConversationRestorationAnchor?) -> Void

    public init(
        store: MessagingStore,
        title: String,
        subtitle: String? = nil,
        avatarURL: URL? = nil,
        chatKind: ChatKind = .unknown,
        profileAction: (() -> Void)? = nil,
        callAction: (@MainActor (Bool) async throws -> Void)? = nil,
        initialMessageID: String? = nil,
        initialUnreadCount: Int = 0,
        chatBackgroundAccountID: String? = nil,
        capabilities: MessagingCapabilityPolicy = .verifiedFoundation,
        initialAccessorySurface: ComposerAccessorySurface = .none,
        initiallyPresentsVideoNoteRecorder: Bool = false,
        initialRestorationAnchor: ConversationRestorationAnchor? = nil,
        audioPlaybackSession: NexusAudioPlaybackSession? = nil,
        restorationAnchorChanged:
            @escaping @MainActor (ConversationRestorationAnchor?) -> Void = {
                _ in
            }
    ) {
        self.store = store
        self.title = title
        self.subtitle = subtitle
        self.avatarURL = avatarURL
        self.chatKind = chatKind
        self.profileAction = profileAction
        self.callAction = callAction
        _pendingInitialMessageID = State(initialValue: initialMessageID)
        _pendingRestorationAnchor = State(
            initialValue: initialRestorationAnchor
        )
        _lastPublishedRestorationAnchor = State(
            initialValue: initialRestorationAnchor
        )
        _pendingInitialUnreadCount = State(
            initialValue: max(0, initialUnreadCount)
        )
        self.chatBackgroundAccountID = chatBackgroundAccountID
        self.restorationAnchorChanged = restorationAnchorChanged
        self.capabilities = capabilities
        self.audioPlaybackSession = audioPlaybackSession
        _accessoryMachine = State(initialValue: ComposerAccessoryStateMachine(
            surface: initialAccessorySurface
        ))
        _showsVideoNoteRecorder = State(
            initialValue: initiallyPresentsVideoNoteRecorder
        )
        _videoNoteUsesHandsFreeControls = State(
            initialValue: initiallyPresentsVideoNoteRecorder
        )
    }

    private var mediaPlaybackCoordinator: MediaPlaybackCoordinator {
        audioPlaybackSession?.coordinator ?? localMediaPlaybackCoordinator
    }

    private var conversationSurface: some View {
        ZStack {
            conversationBackground.ignoresSafeArea()
            ConversationWallpaper(accountID: chatBackgroundAccountID)
            ConversationStatusBarBackdrop(accountID: chatBackgroundAccountID)
            Group {
                // Keep the timeline mounted while the full emoji browser is
                // open. Removing the ScrollView discards its reading anchor
                // and makes collapse jump to the newest message.
                timeline
                    .simultaneousGesture(wideAreaBackGesture)
                    .modifier(ConversationTimelineChrome(
                        top: timelineTopBar,
                        bottom: timelineBottomBar
                    ))
                    // Both the native bars and the scroll viewport share
                    // layout points before the destination's back transform.
                    .coordinateSpace(name: "conversation-chrome-layout")
                    .opacity(
                        accessoryMachine.surface == .emojiFull ? 0 : 1
                    )
                    .allowsHitTesting(
                        accessoryMachine.surface != .emojiFull
                    )
                    .accessibilityHidden(
                        accessoryMachine.surface == .emojiFull
                    )

                if accessoryMachine.surface == .emojiFull {
                    fullEmojiSurface
                        .transition(reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(
                                scale: 0.985,
                                anchor: .bottom
                            )))
                }
            }
            .animation(
                NexusMotion.resolved(
                    .quick,
                    reduceMotion: reduceMotion
                ),
                value: accessoryMachine.surface == .emojiFull
            )
            .offset(x: wideAreaBackTranslation)
            .scaleEffect(
                reduceMotion ? 1 : wideAreaBackScale,
                anchor: .trailing
            )
            .opacity(reduceMotion ? 1 : wideAreaBackOpacity)
            .shadow(
                color: reduceMotion || wideAreaBackTranslation <= 0
                    ? .clear : Color.black.opacity(0.16),
                radius: 18,
                x: -8
            )
            .accessibilityHidden(showsVideoNoteRecorder)

            Group {
                if showsVideoNoteRecorder {
                    VideoNoteRecordingSheet(
                        preferredCamera: preferredVideoNoteCamera,
                        command: videoNoteCaptureCommand,
                        isLocked: videoNoteCaptureIsLocked,
                        isCancelArmed: captureDragState.isCancelArmed,
                        cancelProgress: captureDragState.cancelProgress,
                        lockProgress: videoNoteCaptureLockProgress,
                        copy: copy,
                        onLock: lockVideoNoteCapture,
                        onCancelFeedback: {
                            captureHaptics.play(.cancelled)
                        },
                        completion: completeVideoNoteCapture
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity)
                    )
                }
            }
            .animation(
                reduceMotion
                    ? nil
                    : .spring(response: 0.28, dampingFraction: 0.86),
                value: showsVideoNoteRecorder
            )
            .zIndex(5)

            Group {
                if let contextMessage {
                    messageContextOverlay(for: contextMessage)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .scale(
                                        scale: 0.94,
                                        anchor: contextMessage.isOutgoing
                                            ? .bottomTrailing : .bottomLeading
                                    ).combined(with: .opacity),
                                    removal: .scale(
                                        scale: 0.985,
                                        anchor: contextMessage.isOutgoing
                                            ? .bottomTrailing : .bottomLeading
                                    ).combined(with: .opacity)
                                )
                        )
                }
            }
            .animation(
                reduceMotion
                    ? nil
                    : .spring(response: 0.28, dampingFraction: 0.90),
                value: contextMessage?.id
            )
            .zIndex(10)
        }
        // Make the destination accept the keyboard-adjusted proposal instead
        // of expanding to the timeline's ideal size and being centred outside
        // the visible viewport. The two chrome stacks then stay pinned to the
        // visible top and bottom edges during the native keyboard transition.
        .frame(
            minWidth: 0,
            maxWidth: .infinity,
            minHeight: 0,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .onPreferenceChange(ConversationTimelineChromeGeometryKey.self) { geometry in
            // Translation of the complete destination does not change its
            // readable interval. Commit only occlusion/viewport changes, and
            // publish both together before keyboard anchor restoration runs.
            guard geometry.clearance != timelineChromeGeometry.clearance
                || geometry.viewport?.height != timelineChromeGeometry.viewport?.height
            else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                timelineChromeGeometry = geometry
                if let height = geometry.viewport?.height, height.isFinite, height > 0 {
                    timelineViewportHeight = height
                }
            }
            updateTimelineBottomState()
            markVisibleIncomingRead(timelineMessageFrames)
        }
        .modifier(ComposerKeyboardHeightObserver(height: $composerKeyboardHeight))
        .onChange(of: store.isPreparingSend) { _, preparing in
            if !preparing, pendingAttachment == nil, isConversationPresented {
                restoreComposerAttachments()
            }
        }
#if os(iOS)
        .background {
            ConversationControlGestureGuard(regions: controlGestureRegions)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        // A conversation is a focused destination, not another root tab.
        // Keeping the system tab bar visible steals the composer's safe area
        // and produces a second navigation surface below the write bar.
        .toolbar(.hidden, for: .tabBar)
#endif
        .environment(
            \.nexusMediaPlaybackCoordinator,
            mediaPlaybackCoordinator
        )
        .environment(\.conversationControlGestureRegions, controlGestureRegions)
        .environment(\.nexusAudioPlaybackSession, audioPlaybackSession)
        .environment(\.composerMediaPreviewAccess, store.composerMediaPreviewAccess)
    }

    private var timelineTopBar: some View {
        Group {
            if accessoryMachine.surface == .emojiFull {
                // Keep the hidden timeline's safe area while the separate
                // full-height browser owns the only active composer.
                Color.clear.frame(height: timelineClearance.top)
            } else {
                conversationTopChrome
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: ConversationTimelineChromeGeometryKey.self,
                    value: ConversationTimelineChromeGeometry(
                        topBar: geometry.frame(in: .named("conversation-chrome-layout"))
                    )
                )
            }
            .allowsHitTesting(false)
        }
    }

    private var timelineBottomBar: some View {
        Group {
            if accessoryMachine.surface == .emojiFull {
                Color.clear.frame(height: timelineClearance.bottom)
            } else {
                conversationBottomChrome
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: ConversationTimelineChromeGeometryKey.self,
                    value: ConversationTimelineChromeGeometry(
                        bottomBar: geometry.frame(in: .named("conversation-chrome-layout"))
                    )
                )
            }
            .allowsHitTesting(false)
        }
    }

    public var body: some View {
        conversationSurface
        .onAppear {
            captureScenePhase = scenePhase
            isConversationPresented = true
            messageHaptics.prepare()
            seedTimelineMotionIfPossible()
            store.activatePresentation()
            restoreComposerAttachments()
            installPreviewAttachmentIfRequested()
            markVisibleIncomingRead(timelineMessageFrames)
            if accessoryMachine.surface == .attachment {
                showsAttachmentPicker = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            captureScenePhase = phase
            if phase == .inactive {
                cancelPendingCapturePress()
                if composerVoiceRecorder.isRecording {
                    cancelCaptureForInterruption()
                }
                return
            }
            if phase == .background {
                cancelCaptureForInterruption()
                return
            }
            guard phase == .active else { return }
            // Frames may not emit a new preference after foregrounding, so
            // explicitly reconsider the last materialized viewport snapshot.
            markVisibleIncomingRead(timelineMessageFrames)
        }
        .onChange(of: composerVoiceRecorder.isRecording) {
            oldValue,
            newValue in
            guard oldValue, !newValue else { return }
            reconcileUnexpectedVoiceStop()
        }
        .onChange(of: conversationIsLocallyObscured) { _, isObscured in
            guard !isObscured else { return }
            markVisibleIncomingRead(timelineMessageFrames)
        }
        .onChange(of: store.messageIdentities) {
            previousIdentifiers,
            identifiers in
            registerNewUnseenIncomingMessages(
                previousIdentifiers: previousIdentifiers,
                currentIdentifiers: identifiers
            )
            messageSelection.reconcile(with: store.messages)
            unseenMessages.reconcile(
                availableMessageIDs: Set(store.messages.map(\.id))
            )
            reconcileTimelineMotion(with: identifiers)
        }
        .onChange(of: store.phase) { _, phase in
            installPreviewAttachmentIfRequested()
            guard phase == .empty, store.messages.isEmpty else { return }
            hasSeededTimelineMotion = true
        }
        .onChange(of: store.isRevoked) { _, revoked in
            guard revoked else { return }
            // The shell also revokes inaccessible chats while they are closed.
            if let chatID = store.messages.first?.chatID,
               audioPlaybackSession?.current?.destination.chatID == chatID
            {
                audioPlaybackSession?.close()
            }
        }
        .onChange(of: timelineScrollPositionID) { _, _ in
            publishRestorationAnchorIfNeeded()
        }
        .onChange(of: isTimelineNearBottom) { _, _ in
            publishRestorationAnchorIfNeeded()
        }
        .onDisappear {
            isConversationPresented = false
            timelineFrameCoalescer.cancel()
            chromeMeasurementCoalescer.cancel()
            accessoryPresentationTask?.cancel()
            accessoryPresentationTask = nil
            composerFocusTask?.cancel()
            composerFocusTask = nil
            releaseKeyboardTimelineAnchor()
            initialPositionCommitTask?.cancel()
            initialPositionCommitTask = nil
            initialHistoryTask?.cancel()
            initialHistoryTask = nil
            replyHistoryTask?.cancel()
            replyHistoryTask = nil
            if let audioPlaybackSession {
                audioPlaybackSession.conversationDidDisappear()
            } else {
                mediaPlaybackCoordinator.stopAll()
            }
            store.persistDraftNow()
            store.deactivatePresentation()
            if !store.isPreparingSend { persistComposerAttachments() }
            attachmentSendTask?.cancel()
            attachmentSendTask = nil
            discardAllComposerAttachments()
            attachmentImportTask?.cancel()
            attachmentImportTask = nil
            captureHoldTask?.cancel()
            captureHoldTask = nil
            invalidateVoiceCaptureStart()
            if composerVoiceRecorder.isRecording
                || composerVoiceRecorder.isPreparing
            {
                composerVoiceRecorder.cancel()
            }
            _ = captureMachine.cancel()
            captureDragState.reset()
            finishVoiceAfterStart = false
            accessoryMachine.dismiss()
            wideAreaBackTranslation = 0
            wideAreaBackCrossedThreshold = false
            latchedBackControlExclusion = nil
        }
#if canImport(PhotosUI)
        .photosPicker(
            isPresented: $showsPhotoPicker,
            selection: $photoSelection,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: photoSelection) { _, selection in
            guard let selection else { return }
            attachmentImportTask?.cancel()
            attachmentImportTask = Task { await importPhoto(selection) }
        }
#endif
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false,
            onCompletion: importDocument
        )
        .sheet(
            isPresented: $showsAttachmentPicker,
            onDismiss: finishAttachmentPickerDismissal
        ) {
            // Own the presentation container independently of the embedded
            // Photos controller so its grid stays inside our header and rail.
            NavigationStack {
                Group {
#if canImport(PhotosUI)
                    ConversationAttachmentPicker(
                        capabilities: capabilities,
                        copy: copy,
                        selectPhoto: { item in
                            photoSelection = item
                            showsAttachmentPicker = false
                        },
                        chooseDocument: { chooseAttachmentDestination(.document) },
                        chooseVoice: { chooseAttachmentDestination(.voice) },
                        chooseVideoNote: { chooseAttachmentDestination(.videoNote) },
                        selectPhotos: { items in
                            showsAttachmentPicker = false
                            attachmentImportTask?.cancel()
                            attachmentImportTask = Task { await importPhotos(items) }
                        },
                        chooseCamera: { chooseAttachmentDestination(.camera) }
                    )
#else
                    AttachmentPickerSheet(
                        capabilities: capabilities,
                        copy: copy,
                        choosePhoto: { chooseAttachmentDestination(.photos) },
                        chooseDocument: { chooseAttachmentDestination(.document) },
                        chooseVoice: { chooseAttachmentDestination(.voice) },
                        chooseVideoNote: { chooseAttachmentDestination(.videoNote) }
                    )
#endif
                }
#if os(iOS)
                .toolbar(.hidden, for: .navigationBar)
#endif
            }
            .presentationDetents(dynamicTypeSize.isAccessibilitySize
                ? [.large]
                : [.fraction(0.66), .large])
            .presentationDragIndicator(.visible)
#if os(iOS)
            .presentationCornerRadius(NexusConversationMetric.emojiPanelRadius)
            .presentationBackground(.regularMaterial)
#endif
        }
        .sheet(item: $inspectedAttachment) { attachment in
            SelectedAttachmentInspectionSheet(attachment: attachment, copy: copy) { replacement in
                guard isConversationPresented, !store.isRevoked,
                      !attachmentPreparation.owns(attachment.id) else {
                    AttachmentDraftStager.discard(replacement)
                    return
                }
                var items = [pendingAttachment].compactMap { $0 } + queuedComposerAttachments
                guard let index = items.firstIndex(where: { $0.id == attachment.id }) else {
                    AttachmentDraftStager.discard(replacement)
                    return
                }
                items[index] = replacement
                replaceComposerQueue(items)
            }
                .environment(\.composerMediaPreviewAccess, store.composerMediaPreviewAccess)
                .presentationDetents([.large])
        }
#if canImport(UIKit)
        .fullScreenCover(isPresented: $showsCamera) {
            ConversationCameraCaptureView(capabilities: capabilities, copy: copy) { attachment in
                showsCamera = false
                if let attachment { installPendingAttachment(attachment) }
            }
            .ignoresSafeArea()
        }
#endif
        .sheet(isPresented: $showsVoiceRecorder) {
            VoiceRecordingSheet(copy: copy) { draft in
                showsVoiceRecorder = false
                guard let draft else { return }
                installPendingAttachment(PendingFileAttachment(
                    kind: .voice,
                    fileURL: draft.fileURL,
                    mimeType: "audio/mp4",
                    fileName: draft.fileURL.lastPathComponent,
                    byteCount: AttachmentDraftStager.fileByteCount(draft.fileURL),
                    durationSeconds: draft.durationSeconds,
                    waveformSamples: draft.waveformSamples
                ))
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingMessage) { message in
            MessageEditSheet(
                message: message,
                copy: copy,
                save: { text in
                    store.edit(message, text: text)
                    editingMessage = nil
                }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsMessageSearch) {
            MessageSearchSheet(
                store: store,
                query: $searchText,
                copy: copy,
                select: { message in
                    store.selectSearchResult(message)
                    requestMessageFocus(message.id)
                    showsMessageSearch = false
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { store.forwardingMessage != nil },
            set: { if !$0 { store.cancelForward() } }
        )) {
            ForwardMessageSheet(store: store, copy: copy)
                .interactiveDismissDisabled(store.isForwarding)
                .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
                .presentationDragIndicator(.visible)
#if os(iOS)
                .presentationCornerRadius(NexusRadius.panel)
#endif
        }
        .confirmationDialog(copy("Камера для видеосообщения", "Video message camera"),
                            isPresented: $showsVideoNoteCameraChoice, titleVisibility: .visible) {
            Button(copy("Фронтальная камера", "Front camera")) { beginVideoNoteFromPicker(camera: .front) }
            Button(copy("Основная камера", "Back camera")) { beginVideoNoteFromPicker(camera: .back) }
            Button(copy("Отмена", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(
            copy("Удалить сообщение?", "Delete message?"),
            isPresented: Binding(
                get: { deletingMessage != nil },
                set: { if !$0 { deletingMessage = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let message = deletingMessage {
                if store.canDeleteForEveryone(message) {
                    Button(
                        copy("Удалить у всех", "Delete for everyone"),
                        role: .destructive
                    ) {
                        deletingMessage = nil
                        deleteMessage(message, scope: .forEveryone)
                    }
                }
                Button(
                    copy("Удалить только у меня", "Delete only for me"),
                    role: .destructive
                ) {
                    deletingMessage = nil
                    deleteMessage(message, scope: .onlyForMe)
                }
            }
            Button(copy("Отмена", "Cancel"), role: .cancel) {
                deletingMessage = nil
            }
        }
        .confirmationDialog(
            copy(
                "Удалить выбранные сообщения?",
                "Delete selected messages?"
            ),
            isPresented: $showsSelectionDeleteConfirmation,
            titleVisibility: .visible
        ) {
            if !selectedMessages.isEmpty,
               selectedMessages.allSatisfy({ store.canDeleteForEveryone($0) })
            {
                Button(
                    copy("Удалить у всех", "Delete for everyone"),
                    role: .destructive
                ) {
                    deleteSelectedMessages(scope: .forEveryone)
                }
            }
            Button(
                copy("Удалить только у меня", "Delete only for me"),
                role: .destructive
            ) {
                deleteSelectedMessages(scope: .onlyForMe)
            }
            Button(copy("Отмена", "Cancel"), role: .cancel) {}
        }
        .alert(
            copy("Не удалось начать звонок", "Unable to start call"),
            isPresented: Binding(
                get: { callErrorMessage != nil },
                set: { if !$0 { callErrorMessage = nil } }
            )
        ) {
            Button(copy("Понятно", "OK"), role: .cancel) {
                callErrorMessage = nil
            }
        } message: {
            Text(callErrorMessage ?? "")
        }
    }

    private var conversationTopChrome: some View {
        Group {
            if messageSelection.isActive {
                selectionHeader
            } else {
                VStack(spacing: 0) {
                    header
                    pinnedMessageBanner
                }
            }
        }
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.sendPolicy
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: messageSelection.isActive
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: currentPinnedMessage?.id
        )
        .background(Color.clear.allowsHitTesting(false))
    }

    private var conversationBottomChrome: some View {
        VStack(spacing: 0) {
            if messageSelection.isActive {
                selectionActionBar
            } else if store.sendPolicy == .allowed {
                composer
            } else {
                readOnlyComposerStatus
            }

            if !messageSelection.isActive,
               store.sendPolicy == .allowed,
               accessoryMachine.surface == .emojiCompact
            {
                emojiPicker
                    .padding(.top, 8)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom)
                                .combined(with: .opacity)
                    )
            }
        }
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.sendPolicy
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: messageSelection.isActive
        )
        .background {
            GeometryReader { geometry in
                Color.clear
                    .allowsHitTesting(false)
                    .onChange(of: geometry.size.height, initial: true) {
                        _, height in
                        submitChromeMeasurement(.bottomChromeHeight(height))
                    }
            }
        }
        .background(Color.clear.allowsHitTesting(false))
    }

    private var fullEmojiSurface: some View {
        VStack(spacing: 0) {
            if messageSelection.isActive {
                selectionHeader
                Spacer(minLength: 0)
                selectionActionBar
            } else if store.sendPolicy == .allowed {
                composer
                emojiPicker
                    .padding(.top, 8)
            } else {
                Spacer(minLength: 0)
                readOnlyComposerStatus
            }
        }
    }

    private var conversationBackground: some View {
        Group {
            if colorScheme == .dark {
                LinearGradient(
                    colors: [
                        Color(red: 0.012, green: 0.009, blue: 0.020),
                        Color(red: 0.025, green: 0.014, blue: 0.040),
                        Color(red: 0.008, green: 0.012, blue: 0.028),
                    ],
                    startPoint: .top,
                    endPoint: .bottomTrailing
                )
            } else {
                // Structured Figma node 6802:20408, Theme=Light, Type=Default.
                // This preserves the three independent radial bases instead of
                // approximating them with a single diagonal gradient.
                FigmaConversationBackground()
            }
        }
    }

    private func completeVideoNoteCapture(_ draft: RecordedVideoNoteDraft?) {
        showsVideoNoteRecorder = false
        videoNoteCaptureCommand = .none
        videoNoteUsesHandsFreeControls = false
        captureDragState.reset()
        _ = captureMachine.cancel()
        guard let draft else { return }
        captureHaptics.play(.completed)
        installPendingAttachment(PendingFileAttachment(
            kind: .videoNote,
            fileURL: draft.fileURL,
            mimeType: "video/quicktime",
            fileName: draft.fileURL.lastPathComponent,
            byteCount: AttachmentDraftStager.fileByteCount(draft.fileURL),
            durationSeconds: draft.durationSeconds
        ))
    }

    private var isCaptureLocked: Bool {
        captureDragState.isLocked
    }

    private var captureCancelProgress: CGFloat {
        CGFloat(captureDragState.cancelProgress)
    }

    private var videoNoteCaptureIsLocked: Bool {
        videoNoteUsesHandsFreeControls || isCaptureLocked
    }

    private var videoNoteCaptureLockProgress: Double {
        videoNoteCaptureIsLocked ? 1 : captureDragState.lockProgress
    }

    private func lockVideoNoteCapture() {
        guard captureMachine.phase == .recording(.videoNote) else { return }
        handleCaptureDragMilestone(captureDragState.lock())
    }

    private func messageContextOverlay(for message: Message) -> some View {
        let metadata = store.actionMetadata(for: message)
        let isPending = message.messageID.map {
            store.pendingActionMessageIDs.contains($0)
        } ?? false

        return MessageContextOverlay(
            message: message,
            sourceFrame: timelineMessageFrames[message.id],
            metadata: metadata,
            exportPayload: store.exportPayload(for: message),
            replyPreview: replyPreview(for: message),
            canReact: store.canUpdateReaction(to: message),
            capabilities: NexusMessageContextCapabilities(
                canReply: store.canReply(to: message),
                canCopy: store.exportPayload(for: message) != nil,
                canEdit: store.canEdit(message),
                canPin: store.canPin(message),
                canForward: store.canForward(message),
                canDelete: message.messageID != nil,
                canSelect: message.messageID != nil
            ),
            isActionPending: isPending,
            copy: copy,
            dismiss: { dismissMessageContext() },
            retry: { dismissMessageContext { retryMessage(message) } },
            reply: {
                dismissMessageContext {
                    store.beginReply(to: message)
                }
            },
            edit: {
                dismissMessageContext {
                    editingMessage = message
                }
            },
            react: { emoji in
                dismissMessageContext {
                    toggleReaction(emoji, on: message)
                }
            },
            togglePin: {
                dismissMessageContext {
                    store.togglePin(message)
                }
            },
            forward: {
                dismissMessageContext {
                    store.beginForward(message)
                }
            },
            delete: {
                dismissMessageContext {
                    deletingMessage = message
                }
            },
            select: {
                dismissMessageContext {
                    beginSelection(with: message)
                }
            }
        )
    }

    private func toggleReaction(_ emoji: String, on message: Message) {
        let isAdding = !store.actionMetadata(for: message).reactions
            .contains { $0.emoji == emoji && $0.isMine }
        if isAdding {
            reactionBurstMessageID = message.id
            reactionBurstEmoji = emoji
            reactionBurstGeneration &+= 1
        }
        store.toggleReaction(emoji, on: message)
    }

    private func presentMessageContext(_ message: Message) {
        guard contextMessage?.clientMessageID != message.clientMessageID else {
            return
        }
        withAnimation(
            NexusLiquidMotion.present(reduceMotion: reduceMotion)
        ) {
            contextMessage = message
        }
    }

    private func dismissMessageContext(
        then action: @escaping @MainActor () -> Void = {}
    ) {
        guard contextMessage != nil else {
            action()
            return
        }
        guard !reduceMotion else {
            contextMessage = nil
            action()
            return
        }
        withAnimation(
            .easeOut(duration: 0.18),
            completionCriteria: .logicallyComplete
        ) {
            contextMessage = nil
        } completion: {
            action()
        }
    }

    private var selectedMessages: [Message] {
        messageSelection.messages(from: store.messages)
    }

    private var selectionExportText: String? {
        let messages = selectedMessages
        guard !messages.isEmpty else { return nil }
        let payloads = messages.compactMap { store.exportPayload(for: $0) }
        guard payloads.count == messages.count else { return nil }
        let value = payloads.map(\.text).joined(separator: "\n\n")
        return value.isEmpty ? nil : value
    }

    private func beginSelection(with message: Message) {
        accessoryMachine.dismiss()
        isComposerFocused = false
        messageSelection.begin(with: message)
    }

    private func deleteSelectedMessages(scope: MessageDeletionScope) {
        let messages = selectedMessages
        messageSelection.cancel()
        withAnimation(
            reduceMotion ? nil : .easeOut(duration: 0.2)
        ) {
            for message in messages {
                store.delete(message, scope: scope)
            }
        }
    }

    private func deleteMessage(
        _ message: Message,
        scope: MessageDeletionScope
    ) {
        withAnimation(
            reduceMotion ? nil : .easeOut(duration: 0.2)
        ) {
            store.delete(message, scope: scope)
        }
    }

    private var selectionHeader: some View {
        HStack(spacing: 8) {
            Button {
                guard !selectedMessages.isEmpty else { return }
                showsSelectionDeleteConfirmation = true
            } label: {
                NexusLiquidCapsule {
                    Text(copy("Удалить", "Delete"))
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NexusColor.danger)
                        .frame(minWidth: 75, minHeight: 44)
                        .padding(.horizontal, 8)
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .disabled(selectedMessages.isEmpty)

            Spacer(minLength: 0)

            NexusLiquidCapsule {
                Text(copy(
                    "Выбрано: \(messageSelection.count)",
                    "\(messageSelection.count) Selected"
                ))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(NexusColor.textPrimary)
                .frame(minWidth: 77, minHeight: 44)
                .padding(.horizontal, 8)
            }
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            Button {
                messageSelection.cancel()
            } label: {
                NexusLiquidCapsule {
                    Text(copy("Отмена", "Cancel"))
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(minWidth: 57, minHeight: 44)
                        .padding(.horizontal, 8)
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
        }
        .padding(.horizontal, 16)
        .frame(height: NexusConversationMetric.toolbarHeight)
    }

    private func selectionControl(for message: Message) -> some View {
        Button {
            messageSelection.toggle(message)
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.95), lineWidth: 1.5)
                    .frame(width: 22, height: 22)
                if messageSelection.contains(message) {
                    Circle()
                        .fill(NexusColor.electricBlue)
                        .frame(width: 22, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 34, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(messageSelection.contains(message)
            ? copy("Снять выбор", "Deselect message")
            : copy("Выбрать сообщение", "Select message"))
    }

    private var selectionActionBar: some View {
        HStack(spacing: 0) {
            selectionBarButton(
                systemName: "trash",
                label: copy("Удалить", "Delete"),
                isDestructive: true,
                enabled: !selectedMessages.isEmpty
            ) {
                showsSelectionDeleteConfirmation = true
            }

            Spacer(minLength: 0)

            if let selectionExportText {
                ShareLink(item: selectionExportText) {
                    selectionBarGlyph(
                        systemName: "square.and.arrow.up",
                        isDestructive: false
                    )
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Поделиться", "Share"))
            } else {
                selectionBarGlyph(
                    systemName: "square.and.arrow.up",
                    isDestructive: false
                )
                .opacity(0.35)
                .accessibilityHidden(true)
            }

            Spacer(minLength: 0)

            selectionBarButton(
                systemName: "arrowshape.turn.up.right",
                label: copy("Переслать", "Forward"),
                isDestructive: false,
                enabled: !selectedMessages.isEmpty
                    && selectedMessages.allSatisfy { store.canForward($0) }
            ) {
                let messages = selectedMessages
                messageSelection.cancel()
                store.beginForward(messages)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
        .frame(height: NexusConversationMetric.writeBarHeight, alignment: .top)
    }

    private func selectionBarButton(
        systemName: String,
        label: String,
        isDestructive: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            selectionBarGlyph(
                systemName: systemName,
                isDestructive: isDestructive
            )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private func selectionBarGlyph(
        systemName: String,
        isDestructive: Bool
    ) -> some View {
        NexusLiquidOrb {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isDestructive
                    ? NexusColor.danger : NexusColor.textPrimary)
                .frame(width: 42, height: 42)
                .contentShape(Circle())
        }
    }

    private var header: some View {
        GeometryReader { proxy in
            ZStack {
                headerIdentity
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(
                        maxWidth: min(
                            NexusConversationMetric.toolbarTitleMaximumWidth,
                            max(
                                104,
                                proxy.size.width - 2 * (
                                    NexusConversationMetric.toolbarHorizontalInset
                                        + NexusConversationMetric.toolbarControlSize
                                        + NexusConversationMetric
                                            .toolbarTitleSideClearance
                                )
                            )
                        )
                    )
                    .layoutPriority(1)
            }
            .frame(
                width: proxy.size.width,
                height: NexusConversationMetric.toolbarContentHeight
            )
            .overlay(alignment: .leading) {
                headerBackButton
                    .frame(
                        width: NexusConversationMetric.toolbarControlSize,
                        height: NexusConversationMetric.toolbarControlSize
                    )
                    .padding(
                        .leading,
                        NexusConversationMetric.toolbarHorizontalInset
                    )
            }
            .overlay(alignment: .trailing) {
                headerProfileAndActions
                    .frame(
                        width: NexusConversationMetric.toolbarControlSize,
                        height: NexusConversationMetric.toolbarControlSize
                    )
                    .padding(
                        .trailing,
                        NexusConversationMetric.toolbarHorizontalInset
                    )
            }
            .padding(.top, NexusConversationMetric.toolbarTopInset)
        }
        .frame(height: NexusConversationMetric.toolbarHeight)
        .background(Color.clear.allowsHitTesting(false))
    }

    private var headerBackButton: some View {
        Button { dismiss() } label: {
            NexusLiquidOrb {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(NexusColor.textPrimary)
                    .frame(
                        width: NexusConversationMetric.toolbarControlSize,
                        height: NexusConversationMetric.toolbarControlSize
                    )
                    .contentShape(Circle())
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(copy("Назад", "Back"))
        .accessibilityIdentifier("conversation-back-button")
    }

    @ViewBuilder
    private var headerProfileAndActions: some View {
        if profileAction != nil {
            Menu {
                conversationHeaderMenu
            } label: {
                headerAvatar
            } primaryAction: {
                profileAction?()
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(headerProfileAccessibilityLabel)
            .accessibilityHint(copy(
                "Нажмите для профиля, удерживайте для действий чата",
                "Tap for profile, hold for chat actions"
            ))
        } else {
            Menu {
                conversationHeaderMenu
            } label: {
                headerAvatar
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("Действия чата", "Chat actions"))
        }
    }

    @ViewBuilder
    private var conversationHeaderMenu: some View {
        if callAction != nil {
            Button {
                startCall(video: false)
            } label: {
                Label(copy("Аудиозвонок", "Audio call"), systemImage: "phone.fill")
            }
            .disabled(isStartingCall)
            Button {
                startCall(video: true)
            } label: {
                Label(copy("Видеозвонок", "Video call"), systemImage: "video.fill")
            }
            .disabled(isStartingCall)
            Divider()
        }
        Button {
            showsMessageSearch = true
        } label: {
            Label(
                copy("Поиск сообщений", "Search messages"),
                systemImage: "magnifyingglass"
            )
        }
        Button(action: store.refresh) {
            Label(copy("Обновить чат", "Refresh chat"), systemImage: "arrow.clockwise")
        }
        .disabled(store.isRefreshing)
    }

    @ViewBuilder
    private var headerIdentity: some View {
        if profileAction != nil {
            Button {
                profileAction?()
            } label: {
                headerIdentityLabel
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(headerProfileAccessibilityLabel)
            .accessibilityHint(copy(
                "Показывает сведения, медиа и общие группы",
                "Shows details, media, and mutual groups"
            ))
        } else {
            headerIdentityLabel
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var headerProfileAccessibilityLabel: String {
        guard let subtitle, !subtitle.isEmpty else {
            return copy(
                "\(title), открыть профиль",
                "\(title), open profile"
            )
        }
        return copy(
            "\(title), \(subtitle), открыть профиль",
            "\(title), \(subtitle), open profile"
        )
    }

    private var headerIdentityLabel: some View {
        NexusLiquidCapsule {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    if store.sendPolicy == .secretRequiresE2EE {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(NexusColor.textPrimary)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(NexusConversationTypography.toolbarTitle)
                        .foregroundStyle(NexusColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .frame(height: NexusConversationMetric.toolbarTitleLineHeight)
                if let subtitle, !subtitle.isEmpty {
                    ConversationLiveSubtitle(subtitle: subtitle)
                        .font(NexusConversationTypography.toolbarSubtitle)
                        .frame(height: NexusConversationMetric.toolbarSubtitleLineHeight)
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .padding(
                .horizontal,
                NexusConversationMetric.toolbarTitleHorizontalInset
            )
            .padding(.vertical, NexusConversationMetric.toolbarTitleVerticalInset)
            .frame(height: NexusConversationMetric.toolbarContentHeight)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                conversationChromeMaterialTint,
                in: Capsule(style: .continuous)
            )
        }
        .contentShape(Capsule(style: .continuous))
    }

    private var conversationChromeMaterialTint: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.16)
            : Color.black.opacity(0.045)
    }

    /// A bounded tint belongs to the input surface itself. It improves text
    /// contrast over bright wallpapers without recreating a full-width tray
    /// behind the independent glass controls.
    private var composerChromeMaterialTint: Color {
        if reduceTransparency {
            return colorScheme == .dark
                ? Color.black.opacity(0.34)
                : Color.black.opacity(0.08)
        }
        return colorScheme == .dark
            ? Color.black.opacity(0.22)
            : Color.black.opacity(0.075)
    }

    private var subtitleColor: Color {
        let kind = ConversationLiveStatusPolicy.kind(for: subtitle)
        if kind == .online
            || kind == .typing
            || kind == .recordingVoice
        {
            return NexusColor.electricBlue
        }
        return NexusColor.textSecondary
    }

    private func headerActionButton(
        systemName: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            headerActionGlyph(systemName: systemName)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private func headerActionGlyph(systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(NexusColor.textPrimary)
            .frame(
                width: NexusControlMetric.minimumTouch,
                height: NexusControlMetric.minimumTouch
            )
            .contentShape(Circle())
    }

    private var headerAvatar: some View {
        NexusLiquidOrb {
            ZStack {
                Circle().fill(Color.primary.opacity(0.12))
                if let avatarURL {
                    NexusRemoteImage(
                        url: avatarURL,
                        transaction: Transaction(
                            animation: reduceMotion ? nil : NexusMotion.quick
                        ),
                        targetSize: CGSize(
                            width: NexusConversationMetric.toolbarAvatarSize,
                            height: NexusConversationMetric.toolbarAvatarSize
                        )
                    ) { phase in
                        switch phase {
                        case let .success(image):
                            image.resizable().scaledToFill()
                        case .empty:
                            ProgressView().tint(NexusColor.loadingIndicator)
                                .controlSize(.mini)
                                .tint(NexusColor.loadingIndicator)
                        case .failure:
                            Image(systemName: "person.crop.circle.fill")
                                .foregroundStyle(NexusColor.textPrimary)
                        }
                    }
                    .clipShape(Circle())
                } else {
                    Image(systemName: store.displaysSenderIdentity
                        ? "person.2.fill"
                        : "person.crop.circle.fill")
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(NexusColor.textPrimary)
                }
            }
            .frame(
                width: NexusConversationMetric.toolbarAvatarSize,
                height: NexusConversationMetric.toolbarAvatarSize
            )
            .padding(3)
        }
        .frame(
            width: NexusConversationMetric.toolbarControlSize,
            height: NexusConversationMetric.toolbarControlSize
        )
        .contentShape(Circle())
    }

    private func startCall(video: Bool) {
        guard let callAction, !isStartingCall else { return }
        isStartingCall = true
        Task { @MainActor in
            defer { isStartingCall = false }
            do {
                try await callAction(video)
            } catch {
                callErrorMessage = copy(
                    "Проверьте соединение, разрешения и доступность собеседника.",
                    "Check your connection, permissions, and peer availability."
                )
            }
        }
    }

    @ViewBuilder
    private var pinnedMessageBanner: some View {
        if let message = currentPinnedMessage {
            Button {
                messageHaptics.play(.navigation)
                requestMessageFocus(message.id)
            } label: {
                HStack(spacing: 10) {
                    Capsule(style: .continuous)
                        .fill(NexusColor.electricBlue)
                        .frame(width: 3, height: 32)

                    Image(systemName: "pin.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NexusColor.electricBlue)
                        .frame(width: 20, height: 32)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(copy(
                                "Закреплённое сообщение",
                                "Pinned message"
                            ))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NexusColor.electricBlue)
                            .lineLimit(1)

                            if pinnedMessageCount > 1 {
                                Text("· \(pinnedMessageCount)")
                                    .font(.caption2.monospacedDigit().weight(
                                        .semibold
                                    ))
                                    .foregroundStyle(NexusColor.textSecondary)
                                    .contentTransition(
                                        reduceMotion
                                            ? .identity : .numericText()
                                    )
                            }
                        }
                        Text(pinnedMessagePreview(message))
                            .font(.caption)
                            .foregroundStyle(NexusColor.textPrimary.opacity(0.84))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NexusColor.textSecondary)
                        .frame(width: 24, height: 32)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .frame(
                    minHeight: max(46, scaledPinnedBannerHeight - 5)
                )
                .background(
                    conversationChromeMaterialTint,
                    in: RoundedRectangle(
                        cornerRadius: NexusRadius.compact,
                        style: .continuous
                    )
                )
                .contentShape(RoundedRectangle(
                    cornerRadius: NexusRadius.compact,
                    style: .continuous
                ))
            }
            .buttonStyle(NexusLiquidPressStyle())
            .padding(.horizontal, 8)
            .padding(.top, 5)
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onChange(
                            of: geometry.size.height,
                            initial: true
                        ) { _, height in
                            submitChromeMeasurement(.pinnedHeight(height))
                        }
                }
            }
            .transition(
                reduceMotion
                    ? .opacity
                    : .move(edge: .top)
                        .combined(with: .opacity)
                        .combined(with: .scale(scale: 0.985))
            )
            .accessibilityIdentifier("pinned-message-banner")
            .accessibilityLabel(
                pinnedMessageCount > 1
                    ? copy(
                        "Закреплённых сообщений: \(pinnedMessageCount). "
                            + pinnedMessagePreview(message),
                        "Pinned messages: \(pinnedMessageCount). "
                            + pinnedMessagePreview(message)
                    )
                    : copy(
                        "Закреплённое сообщение. "
                            + pinnedMessagePreview(message),
                        "Pinned message. "
                            + pinnedMessagePreview(message)
                    )
            )
            .accessibilityHint(copy(
                "Перейти к закреплённому сообщению",
                "Jump to the pinned message"
            ))
        }
    }

    private var currentPinnedMessage: Message? {
        store.messages.last { store.isPinned($0) }
    }

    private var pinnedMessageCount: Int {
        store.messages.reduce(into: 0) { count, message in
            if store.isPinned(message) { count += 1 }
        }
    }

    private func pinnedMessagePreview(_ message: Message) -> String {
        switch message.content {
        case let .text(text), let .system(text):
            return text
        case let .media(caption, attachments):
            let trimmed = caption?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
            return attachments.first?.fileName ?? copy("Медиа", "Media")
        case .deleted:
            return copy("Сообщение удалено", "Message deleted")
        case .unsupported:
            return copy(
                "Неподдерживаемое сообщение",
                "Unsupported message"
            )
        }
    }

    @ViewBuilder
    private var timeline: some View {
        switch store.phase {
        case .idle where store.messages.isEmpty,
             .loading where store.messages.isEmpty:
            stateView(
                icon: "ellipsis.bubble.fill",
                title: copy("Загружаем сообщения…", "Loading messages…"),
                showsProgress: true
            )
        case let .failed(message) where store.messages.isEmpty:
            stateView(
                icon: "exclamationmark.arrow.triangle.2.circlepath",
                title: message,
                actionTitle: copy("Повторить", "Try again"),
                action: store.refresh
            )
        case .empty where store.messages.isEmpty:
            emptyConversationState
        default:
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        // Native safe-area bars already reserve their chrome.
                        // Only the small reading margin belongs to the stack.
                        Color.clear
                            .frame(height: timelineContentTopPadding)
                            .animation(
                                reduceMotion ? nil : NexusMotion.quick,
                                value: timelineTopClearance
                            )
                            .allowsHitTesting(false)

                        if store.hasMore {
                            Button(action: store.loadEarlier) {
                                if store.isLoadingEarlier {
                                    ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
                                } else {
                                    Text(copy(
                                        "Загрузить предыдущие",
                                        "Load earlier messages"
                                    ))
                                    .font(.caption.weight(.semibold))
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(NexusColor.cyan)
                            .frame(minHeight: NexusControlMetric.minimumTouch)
                            .onAppear {
                                guard !store.isLoadingEarlier else { return }
                                store.loadEarlier()
                            }
                        }
                        ForEach(
                            Array(store.messages.enumerated()),
                            id: \.element.id
                        ) { index, message in
                            let previous = index > 0
                                ? store.messages[index - 1] : nil
                            let groupPresentation =
                                ConversationMessageGrouping.standard
                                    .presentation(
                                        at: index,
                                        in: store.messages
                                    )
                                ?? ConversationMessageGroupPresentation(
                                    position: .single,
                                    spacingBefore: 0,
                                    showsSenderName: !message.isOutgoing,
                                    showsAvatar: !message.isOutgoing,
                                    showsTail: true
                                )
                            let beginsGroup =
                                groupPresentation.position.beginsGroup

                            // One lazy child per message keeps height estimation
                            // stable when date/unread separators appear.
                            VStack(spacing: 0) {
                                if previous == nil || !Calendar.current.isDate(
                                    previous?.createdAt ?? message.createdAt,
                                    inSameDayAs: message.createdAt
                                ) {
                                    ConversationDateSeparator(
                                        date: message.createdAt,
                                        copy: copy
                                    )
                                    .padding(.vertical, 10)
                                }

                                if unseenMessages.firstMessageID == message.id {
                                    ConversationUnreadSeparator(
                                        count: unseenMessages.count,
                                        copy: copy
                                    )
                                    .transition(
                                        reduceMotion
                                            ? .opacity
                                            : .move(edge: .bottom)
                                                .combined(with: .opacity)
                                    )
                                }

                                let metadata = store.actionMetadata(for: message)
                                let replyPresentation = replyPresentation(
                                    for: message
                                )
                                HStack(alignment: .bottom, spacing: 2) {
                                    if messageSelection.isActive {
                                        selectionControl(for: message)
                                            .transition(.opacity)
                                    }
                                    SwipeToReplyBubble(
                                            enabled: !messageSelection.isActive
                                                && store.canReply(to: message),
                                            reply: { store.beginReply(to: message) }
                                        ) {
                                            MessageBubble(
                                                store: store,
                                                message: message,
                                                conversationTitle: title,
                                                senderPresentation: store
                                                    .senderPresentation(for: message),
                                                showsSenderIdentity: store
                                                    .displaysSenderIdentity,
                                                metadata: metadata,
                                                beginsGroup: beginsGroup,
                                                showsSenderNameInGroup:
                                                    groupPresentation.showsSenderName,
                                                showsAvatarInGroup:
                                                    groupPresentation.showsAvatar,
                                                showsTail:
                                                    groupPresentation.showsTail,
                                                replyPreview:
                                                    replyPresentation?.preview,
                                                replyAuthor:
                                                    replyPresentation?.author,
                                                replyThumbnailURL:
                                                    replyPresentation?.thumbnailURL,
                                                replyCanOpen:
                                                    replyPresentation?.canOpen == true,
                                                isHighlighted:
                                                    highlightedMessageID == message.id,
                                                isContextPresented:
                                                    contextMessage?.clientMessageID
                                                        == message.clientMessageID,
                                                canReply: store.canReply(to: message),
                                                canEdit: store.canEdit(message),
                                                canReact: store.canUpdateReaction(to: message),
                                                canPin: store.canPin(message),
                                                canForward: store.canForward(message),
                                                exportPayload: store.exportPayload(
                                                    for: message
                                                ),
                                                isActionPending: message.messageID.map {
                                                    store.pendingActionMessageIDs.contains($0)
                                                } ?? false,
                                                copy: copy,
                                                retry: { retryMessage(message) },
                                                openReply: {
                                                    openReply(replyPresentation)
                                                },
                                                reply: {
                                                    store.beginReply(to: message)
                                                },
                                                edit: { editingMessage = message },
                                                react: {
                                                    toggleReaction($0, on: message)
                                                },
                                                togglePin: {
                                                    store.togglePin(message)
                                                },
                                                forward: {
                                                    store.beginForward(message)
                                                },
                                                delete: { deletingMessage = message },
                                                presentContext: {
                                                    guard !messageSelection.isActive else {
                                                        return
                                                    }
                                                    presentMessageContext(message)
                                                },
                                                reactionBurstEmoji:
                                                    reactionBurstMessageID == message.id
                                                        ? reactionBurstEmoji : nil,
                                                reactionBurstGeneration:
                                                    reactionBurstGeneration
                                            )
                                            .onTapGesture {
                                                guard messageSelection.isActive else {
                                                    return
                                                }
                                                messageSelection.toggle(message)
                                            }
                                    }
                                    .frame(
                                        maxWidth: .infinity,
                                        alignment: message.isOutgoing
                                            ? .trailing : .leading
                                    )
                                }
                                .padding(
                                    .horizontal,
                                    NexusConversationMetric.messageHorizontalInset
                                )
                                .frame(
                                    maxWidth: .infinity,
                                    alignment: message.isOutgoing
                                        ? .trailing : .leading
                                )
                                // Telegram keeps consecutive bubbles visually joined:
                                // one point inside a group, a compact four point break
                                // before the next sender/day group.
                                .padding(
                                    .bottom,
                                    groupPresentation.position.endsGroup
                                        ? NexusConversationMetric.messageSectionSpacing
                                        : NexusConversationMetric.messageGroupSpacing
                                )
                                .background {
                                    ConversationTimelineFrameReporter(
                                        messageID: message.id,
                                        generation:
                                            reportingTimelineGeometryGeneration
                                    ) { messageID, frame, generation in
                                        timelineFrameCoalescer.submit(
                                            messageID: messageID,
                                            frame: frame,
                                            generation: generation
                                        ) { generation, snapshot in
                                            applyTimelineFrameSnapshot(
                                                snapshot,
                                                generation: generation
                                            )
                                        }
                                    }
                                }
                                .modifier(
                                    TimelineMessageInsertionMotion(
                                        isOutgoing: message.isOutgoing,
                                        animatesInsertion:
                                            shouldAnimateTimelineInsertion(message)
                                    )
                                )
                                .transition(.asymmetric(
                                    insertion: .identity,
                                    removal: TimelineMessageRemovalEffect.transition(
                                        reduceMotion: reduceMotion
                                    )
                                ))
                                .id(message.id)
                            }
                        }
                        Color.clear
                            .frame(height: timelineContentBottomPadding)
                            .animation(
                                reduceMotion ? nil : NexusMotion.quick,
                                value: timelineBottomClearance
                            )
                            .allowsHitTesting(false)
                        Color.clear
                            .frame(height: 1)
                            .allowsHitTesting(false)
                            .id("timeline-bottom")
                    }
                    .padding(.vertical, 3)
                    .background {
                        // The final lazy row may be unmounted while reading
                        // older history. Measure the whole stack so the bottom
                        // distance remains current even when that row is gone.
                        GeometryReader { geometry in
                            let bottomY = geometry.frame(
                                in: .named("conversation-timeline")
                            ).maxY
                            Color.clear
                                .allowsHitTesting(false)
                                .onChange(of: bottomY, initial: true) {
                                    _, value in
                                    submitChromeMeasurement(
                                        .timelineBottomY(value)
                                    )
                                }
                        }
                    }
                }
                .coordinateSpace(name: "conversation-timeline")
                .background {
                    GeometryReader { geometry in
                        Color.clear
                            .preference(
                                key: ConversationTimelineChromeGeometryKey.self,
                                value: ConversationTimelineChromeGeometry(
                                    viewport: geometry.frame(in: .named("conversation-chrome-layout"))
                                )
                            )
                            .onChange(
                                of: reportingTimelineGeometryGeneration,
                                initial: true
                            ) { _, generation in
                                receiveTimelineGeometryPulse(
                                    generation: generation
                                )
                            }
                    }
                }
                .scrollIndicators(.hidden)
                .modifier(ConversationScrollEdgeStyle())
                .modifier(ConversationTimelineEdgeFade(
                    viewportHeight: timelineViewportHeight,
                    topClearance: timelineTopClearance,
                    bottomClearance: timelineBottomClearance
                ))
                .scrollDismissesKeyboard(.interactively)
                .modifier(ConversationScrollActivity { scrolling in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        isTimelineScrolling = scrolling
                    }
                })
                .modifier(ConversationTimelineScrollAnchor())
                .onChange(of: store.messages.last?.id) { _, newID in
                    guard let newID,
                          let newest = store.messages.last,
                          newest.id == newID
                    else { return }
                    if hasCommittedInitialTimelinePosition,
                       isTimelineNearBottom || newest.isOutgoing
                    {
                        releaseKeyboardTimelineAnchor()
                        keyboardPinsTimelineToBottom = isComposerFocused
                        withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                            unseenMessages.markCaughtUp()
                            proxy.scrollTo("timeline-bottom", anchor: .bottom)
                        }
                    }
                    resolveInitialTimelinePosition(proxy)
                }
                .onChange(of: requestedMessageID) { _, value in
                    guard let value else { return }
                    if let position = latestTimelineReadingAnchor, position.messageID != value {
                        returnReadingPositions.append(position)
                        if returnReadingPositions.count > 20 { returnReadingPositions.removeFirst() }
                    }
                    releaseKeyboardTimelineAnchor()
                    withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                        proxy.scrollTo(value, anchor: .center)
                    }
                    requestedMessageID = nil
                }
                .onChange(of: store.messageIdentities) { _, _ in
                    resolveInitialTimelinePosition(proxy)
                }
                .onChange(of: store.phase) { _, _ in
                    resolveInitialTimelinePosition(proxy)
                }
                .onChange(of: isComposerFocused) { _, focused in
                    guard focused, hasCommittedInitialTimelinePosition else {
                        return
                    }
                    keyboardAnchorTask?.cancel()
                    keyboardPinsTimelineToBottom = isTimelineNearBottom
                    if !keyboardPinsTimelineToBottom {
                        // Use the last settled row snapshot, before native
                        // keyboard avoidance changes the scroll viewport.
                        keyboardReadingAnchor =
                            ConversationKeyboardReadingAnchor.capture(
                                frames: timelineMessageFrames,
                                viewportHeight: timelineViewportHeight,
                                topClearance: timelineTopClearance,
                                bottomClearance: timelineBottomClearance
                            ) ?? latestTimelineReadingAnchor
                        restoreKeyboardReadingAnchor(proxy)
                        return
                    }
                    keyboardReadingAnchor = nil
                    keyboardAnchorTask = Task { @MainActor in
                        // Let the keyboard publish its safe-area transition,
                        // then keep the existing bottom anchor in view. The
                        // timeline stays mounted and its header is unaffected.
                        try? await Task.sleep(for: .milliseconds(90))
                        guard !Task.isCancelled,
                              isComposerFocused,
                              keyboardPinsTimelineToBottom
                        else {
                            return
                        }
                        withAnimation(
                            reduceMotion
                                ? nil : .easeOut(duration: 0.24)
                        ) {
                            unseenMessages.markCaughtUp()
                            proxy.scrollTo(
                                "timeline-bottom",
                                anchor: .bottom
                            )
                        }
                        keyboardAnchorTask = nil
                    }
                }
                .onChange(of: timelineViewportHeight) { _, _ in
                    if keyboardReadingAnchor != nil {
                        restoreKeyboardReadingAnchor(proxy)
                        return
                    }
                    guard isComposerFocused,
                          keyboardPinsTimelineToBottom,
                          hasCommittedInitialTimelinePosition
                    else { return }
                    keyboardAnchorTask?.cancel()
                    keyboardAnchorTask = Task { @MainActor in
                        await Task.yield()
                        guard !Task.isCancelled,
                              isComposerFocused,
                              keyboardPinsTimelineToBottom
                        else {
                            return
                        }
                        withAnimation(
                            reduceMotion
                                ? nil : .easeOut(duration: 0.24)
                        ) {
                            unseenMessages.markCaughtUp()
                            proxy.scrollTo(
                                "timeline-bottom",
                                anchor: .bottom
                            )
                        }
                        keyboardAnchorTask = nil
                    }
                }
                .onAppear {
                    resolveInitialTimelinePosition(proxy)
                }
                .overlay(alignment: .top) {
                    if isTimelineScrolling, let position = latestTimelineReadingAnchor,
                       let message = store.message(clientMessageIDRawValue: position.messageID) {
                        Text(message.createdAt.formatted(.dateTime.day().month(.wide)))
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, timelineTopClearance + 6)
                            .allowsHitTesting(false).accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let position = returnReadingPositions.last {
                        Button {
                            _ = returnReadingPositions.popLast()
                            releaseKeyboardTimelineAnchor()
                            withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                                proxy.scrollTo(position.messageID, anchor: UnitPoint(
                                    x: 0.5, y: position.normalizedAnchor(in: timelineViewportHeight,
                                                                       topInset: timelineTopClearance,
                                                                       bottomInset: timelineBottomClearance)
                                ))
                            }
                        } label: {
                            NexusLiquidOrb {
                                Image(systemName: "arrow.uturn.backward")
                                    .frame(width: 46, height: 46)
                            }
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .padding(.leading, 16).padding(.bottom, timelineBottomClearance + 12)
                        .accessibilityLabel(copy("Вернуться к месту чтения", "Return to reading position"))
                        .accessibilityIdentifier("conversation-return-to-reading")
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Group {
                        if !isTimelineNearBottom {
                            Button {
                                messageHaptics.play(.navigation)
                                releaseKeyboardTimelineAnchor()
                                keyboardPinsTimelineToBottom = isComposerFocused
                                withAnimation(
                                    reduceMotion ? nil : NexusMotion.quick
                                ) {
                                    unseenMessages.markCaughtUp()
                                    proxy.scrollTo(
                                        "timeline-bottom",
                                        anchor: .bottom
                                    )
                                }
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    NexusLiquidOrb(isInteractive: true) {
                                        Image(systemName: "arrow.down")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(NexusColor.textPrimary)
                                            .frame(width: 46, height: 46)
                                    }

                                    if !unseenMessages.isEmpty {
                                        Text(unseenMessages.count > 99
                                            ? "99+"
                                            : unseenMessages.count.formatted())
                                            .font(.system(
                                                size: 10,
                                                weight: .bold
                                            ).monospacedDigit())
                                            .foregroundStyle(
                                                NexusColor.unreadBadgeText
                                            )
                                            .padding(.horizontal, 5)
                                            .frame(
                                                minWidth: 19,
                                                minHeight: 19
                                            )
                                            .background(
                                                NexusColor.unreadBadge,
                                                in: Capsule()
                                            )
                                            .overlay {
                                                Capsule().stroke(
                                                    Color.white.opacity(0.72),
                                                    lineWidth: 1
                                                )
                                            }
                                            .offset(x: 5, y: -4)
                                            .contentTransition(
                                                reduceMotion
                                                    ? .identity : .numericText()
                                            )
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                            .buttonStyle(NexusLiquidPressStyle())
                            .padding(.trailing, 16)
                            .padding(
                                .bottom,
                                timelineBottomClearance + 10
                            )
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .scale(
                                        scale: 0.86,
                                        anchor: .bottomTrailing
                                    ).combined(with: .opacity)
                            )
                            .accessibilityIdentifier(
                                "conversation-scroll-to-bottom"
                            )
                            .accessibilityLabel(
                                unseenMessages.isEmpty
                                    ? copy(
                                        "Перейти к последнему сообщению",
                                        "Jump to the latest message"
                                    )
                                    : copy(
                                        "Новых сообщений: \(unseenMessages.count)",
                                        "New messages: \(unseenMessages.count)"
                                    )
                            )
                            .accessibilityHint(copy(
                                "Перейти к последнему сообщению",
                                "Jump to the latest message"
                            ))
                        }
                    }
                    .animation(
                        reduceMotion ? nil : NexusMotion.quick,
                        value: isTimelineNearBottom
                    )
                    .animation(
                        reduceMotion ? nil : NexusMotion.quick,
                        value: unseenMessages.count
                    )
                }
            }
        }
    }

    private func seedTimelineMotionIfPossible() {
        guard !hasSeededTimelineMotion else { return }
        guard !store.messages.isEmpty || store.phase == .empty else { return }
        knownTimelineMessageIDs = Set(store.messages.map(\.clientMessageID))
        hasSeededTimelineMotion = true
    }

    private func registerNewUnseenIncomingMessages(
        previousIdentifiers: [ClientMessageID],
        currentIdentifiers: [ClientMessageID]
    ) {
        guard !isTimelineNearBottom,
              !previousIdentifiers.isEmpty
        else { return }

        let previousSet = Set(previousIdentifiers)
        guard let firstExistingAnchor = currentIdentifiers.firstIndex(
            where: previousSet.contains
        ) else { return }
        // Pagination inserts rows before the first previously loaded message.
        // Any new identity at or after that anchor belongs to the current
        // timeline even when its wall clock differs from the server clock.
        let appendedSet = Set(
            currentIdentifiers[firstExistingAnchor...]
                .filter { !previousSet.contains($0) }
        )
        guard !appendedSet.isEmpty else { return }

        let appendedIncoming = store.messages
            .filter {
                appendedSet.contains($0.clientMessageID)
                    && !$0.isOutgoing
                    && $0.deliveryState != .deleted
            }
            .sorted(by: timelineMessageIsEarlier)
        guard !appendedIncoming.isEmpty else { return }

        withAnimation(reduceMotion ? nil : NexusMotion.quick) {
            for message in appendedIncoming {
                unseenMessages.register(
                    messageID: message.id,
                    isIncoming: true,
                    isNearBottom: false
                )
            }
        }
    }

    private func reconcileTimelineMotion(
        with identifiers: [ClientMessageID]
    ) {
        guard hasSeededTimelineMotion else {
            guard !identifiers.isEmpty else { return }
            knownTimelineMessageIDs = Set(identifiers)
            hasSeededTimelineMotion = true
            return
        }
        knownTimelineMessageIDs = Set(identifiers)
    }

    private func shouldAnimateTimelineInsertion(_ message: Message) -> Bool {
        guard hasSeededTimelineMotion,
              !knownTimelineMessageIDs.contains(message.clientMessageID)
        else { return false }
        // Loading an older page can insert dozens of rows at once. Animate
        // only rows at/after the first known row. This is sequence-position
        // based, so clock skew cannot suppress a live insertion.
        guard let firstKnownIndex = store.messages.firstIndex(where: {
            knownTimelineMessageIDs.contains($0.clientMessageID)
        }), let messageIndex = store.messages.firstIndex(where: {
            $0.clientMessageID == message.clientMessageID
        }) else { return true }
        return messageIndex >= firstKnownIndex
    }

    private var timelineTopClearance: CGFloat {
        if ConversationTimelineEdgeLayout.usesNativeBars,
           let measured = timelineChromeGeometry.clearance {
            return measured.top
        }
        return timelineClearance.top
    }

    private var timelineBottomClearance: CGFloat {
        if ConversationTimelineEdgeLayout.usesNativeBars,
           let measured = timelineChromeGeometry.clearance {
            return measured.bottom
        }
        return timelineClearance.bottom
    }

    private var timelineReadingMargin: CGFloat {
        reduceTransparency || conversationContrast == .increased
            ? 0 : ConversationTimelineFadeBands.featherLength
    }

    private var timelineContentTopPadding: CGFloat {
        ConversationTimelineEdgeLayout.contentPadding(
            chrome: timelineClearance.top,
            usesNativeBars: ConversationTimelineEdgeLayout.usesNativeBars,
            edgeMargin: timelineReadingMargin
        )
    }

    private var timelineContentBottomPadding: CGFloat {
        ConversationTimelineEdgeLayout.contentPadding(
            chrome: timelineClearance.bottom,
            usesNativeBars: ConversationTimelineEdgeLayout.usesNativeBars,
            edgeMargin: timelineReadingMargin
        )
    }

    private var timelineChromeBottomComponents: [CGFloat] {
        if let measuredBottomChromeHeight {
            return [measuredBottomChromeHeight]
        }
        // Used only until the first geometry report. The system already owns
        // the home-indicator and keyboard safe areas around this viewport.
        let compactHeight = NexusControlMetric.minimumTouch
            + NexusConversationMetric.writeBarTopInset
        if messageSelection.isActive {
            return [compactHeight]
        }
        return [
            compactHeight,
            composerExpansionClearance,
            replyPanelClearance,
            pendingAttachment == nil ? 0 : 60,
            composerVoiceRecorder.isRecording || showsDraftCounter ? 20 : 0,
            accessoryMachine.surface == .emojiCompact
                ? compactEmojiHeight + 8 : 0,
        ]
    }

    private var timelineClearance: ConversationTimelineClearance {
        ConversationPresentation.timelineClearance(
            topComponents: [
                NexusConversationMetric.toolbarHeight,
                currentPinnedMessage == nil
                    ? 0
                    : max(
                        scaledPinnedBannerHeight,
                        measuredPinnedBannerHeight
                    ),
            ],
            // The native keyboard safe area shrinks the viewport. Only the
            // overlaid chrome needs additional space in the scroll content.
            bottomComponents: timelineChromeBottomComponents
        )
    }

    private func resolveInitialTimelinePosition(
        _ proxy: ScrollViewProxy
    ) {
        guard !hasCommittedInitialTimelinePosition,
              initialPositionCommitTask == nil,
              initialHistoryTask == nil,
              !initialGeometryGate.isAwaitingFreshGeometry
        else { return }

        if let initialMessageID = pendingInitialMessageID {
            switch ConversationInitialMessageTargetPolicy.resolve(
                initialMessageID,
                messages: store.messages,
                phase: store.phase
            ) {
            case .waitingForInitialPage:
                return
            case let .target(clientMessageID):
                pendingInitialMessageID = nil
                performInitialTimelineScroll(
                    to: clientMessageID,
                    intent: .directMessage,
                    proxy: proxy
                )
                return
            case .bottom:
                if loadInitialHistoryIfNeeded(initialMessageID, proxy: proxy) { return }
                pendingInitialMessageID = nil
                pendingInitialUnreadCount = 0
                performInitialTimelineBottomCommit(proxy)
                return
            }
        }

        if let restorationAnchor = pendingRestorationAnchor {
            switch ConversationRestorationAnchorPolicy.resolve(
                restorationAnchor,
                messages: store.messages,
                phase: store.phase
            ) {
            case .waitingForInitialPage:
                return
            case let .target(clientMessageID):
                pendingRestorationAnchor = nil
                performInitialTimelineScroll(
                    to: clientMessageID,
                    intent: .restoredReadingPosition,
                    proxy: proxy
                )
                return
            case .bottom:
                if case let .serverMessageID(identifier) = restorationAnchor,
                   loadInitialHistoryIfNeeded(identifier, proxy: proxy) { return }
                pendingRestorationAnchor = nil
                pendingInitialUnreadCount = 0
                performInitialTimelineBottomCommit(proxy)
                return
            }
        }

        if pendingInitialUnreadCount > 0 {
            if let plan = ConversationInitialUnreadPlan.resolve(
                messages: store.messages,
                unreadCount: pendingInitialUnreadCount
            ) {
                var seeded = ConversationUnseenMessagesState()
                for messageID in plan.unreadMessageIDs {
                    seeded.register(
                        messageID: messageID,
                        isIncoming: true,
                        isNearBottom: false
                    )
                }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    unseenMessages = seeded
                    isTimelineNearBottom = false
                }
                pendingInitialUnreadCount = 0
                performInitialTimelineScroll(
                    to: plan.targetMessageID,
                    intent: .unreadSeam,
                    proxy: proxy
                )
                return
            }

            // Keep receipts blocked while the unread page is still loading.
            guard !store.messages.isEmpty || store.phase == .empty
            else { return }
            pendingInitialUnreadCount = 0
        }

        hasCommittedInitialTimelinePosition = true
        markVisibleIncomingRead(
            timelineMessageFrames,
            generation: timelineMessageFrameGeneration
        )
    }

    private func loadInitialHistoryIfNeeded(_ identifier: String, proxy: ScrollViewProxy) -> Bool {
        guard isConversationPresented,
              ConversationRestorationAnchorPolicy.isValidIdentifier(identifier),
              attemptedInitialHistoryIDs.insert(identifier).inserted else { return false }
        initialHistoryTask = Task { @MainActor in
            _ = await store.loadMessageWindow(messageID: MessageID(identifier))
            guard !Task.isCancelled, isConversationPresented, !store.isRevoked else { return }
            initialHistoryTask = nil
            // Message installation precedes the next layout pass. Existing
            // initial-position geometry gating still owns the actual scroll.
            await Task.yield()
            resolveInitialTimelinePosition(proxy)
        }
        return true
    }

    private func performInitialTimelineScroll(
        to messageID: String,
        intent: ConversationInitialTimelineScrollIntent,
        proxy: ScrollViewProxy
    ) {
        let generation = beginInitialTimelineGeometryRefresh()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(messageID, anchor: intent.anchor)
        }
        publishFreshTimelineGeometry(afterScrollGeneration: generation)
    }

    private func performInitialTimelineBottomCommit(
        _ proxy: ScrollViewProxy
    ) {
        let generation = beginInitialTimelineGeometryRefresh()
        clearsRestorationAnchorAfterInitialGeometry = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            unseenMessages.markCaughtUp()
            isTimelineNearBottom = true
            proxy.scrollTo("timeline-bottom", anchor: .bottom)
        }
        publishFreshTimelineGeometry(afterScrollGeneration: generation)
    }

    private func beginInitialTimelineGeometryRefresh() -> UInt64 {
        initialPositionCommitTask?.cancel()
        initialPositionCommitTask = nil
        let generation = initialGeometryGate.beginProgrammaticScroll()
        timelineFrameCoalescer.reset(to: generation)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            timelineMessageFrames = [:]
            timelineMessageFrameGeneration = nil
            timelineBottomY = .greatestFiniteMagnitude
        }
        return generation
    }

    private func publishFreshTimelineGeometry(
        afterScrollGeneration generation: UInt64
    ) {
        initialPositionCommitTask = Task { @MainActor in
            // Yield only to publish a new reporter identity after ScrollView
            // has received the command. This never commits receipts: a row
            // reporter must still emit geometry tagged with this generation.
            await Task.yield()
            guard !Task.isCancelled,
                  initialGeometryGate.publishReporter(
                      afterScrollGeneration: generation
                  )
            else { return }
            reportingTimelineGeometryGeneration = generation
            initialPositionCommitTask = nil
        }
    }

    private func receiveTimelineGeometryPulse(
        generation: UInt64
    ) {
        let admission = initialGeometryGate.receive(
            snapshotGeneration: generation
        )
        guard admission == .firstFresh else { return }
        // This pulse carries no message frames. It can unblock an empty/no-op
        // layout, but cannot acknowledge a pre-scroll or invisible message.
        hasCommittedInitialTimelinePosition = true
        if clearsRestorationAnchorAfterInitialGeometry {
            clearsRestorationAnchorAfterInitialGeometry = false
            publishRestorationAnchorIfNeeded()
        }
    }

    private func publishRestorationAnchorIfNeeded() {
        guard hasCommittedInitialTimelinePosition,
              isConversationPresented
        else { return }
        let next: ConversationRestorationAnchor?
        if isTimelineNearBottom {
            next = nil
        } else {
            guard let timelineScrollPositionID,
                  let message = store.message(
                      clientMessageIDRawValue: timelineScrollPositionID
                  )
            else { return }
            next = ConversationRestorationAnchorPolicy.captured(
                from: message,
                isNearBottom: false
            )
        }
        guard next != lastPublishedRestorationAnchor else { return }
        lastPublishedRestorationAnchor = next
        restorationAnchorChanged(next)
    }

    private func updateTimelineBottomState() {
        guard timelineViewportHeight > 0,
              timelineBottomY.isFinite,
              timelineBottomY < .greatestFiniteMagnitude
        else { return }
        let nativeBottomInset = ConversationTimelineEdgeLayout.usesNativeBars
            ? timelineBottomClearance : 0
        let nearBottom = timelineBottomY <= timelineViewportHeight - nativeBottomInset + 96
        if isTimelineNearBottom != nearBottom {
            isTimelineNearBottom = nearBottom
        }
        if hasCommittedInitialTimelinePosition,
           nearBottom,
           !unseenMessages.isEmpty
        {
            withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                unseenMessages.markCaughtUp()
            }
        }
    }

    private var wideAreaBackGesture: some Gesture {
        DragGesture(
            minimumDistance:
                ConversationWideAreaBackGesturePolicy.minimumDragDistance,
            coordinateSpace: .global
        )
        .updating($backGestureStartsInControl) { value, excluded, _ in
            if excluded == nil {
                excluded = controlGestureRegions.contains(value.startLocation)
            }
        }
        .onChanged { value in
            latchedBackControlExclusion = backGestureStartsInControl
                ?? controlGestureRegions.contains(value.startLocation)
            guard latchedBackControlExclusion != true else {
                wideAreaBackTranslation = 0
                wideAreaBackCrossedThreshold = false
                return
            }
            if abs(value.translation.height) > abs(value.translation.width) {
                // A deliberate history scroll overrides keyboard pinning.
                // Geometry changes alone must not clear this flag because
                // the keyboard itself briefly moves the bottom marker.
                releaseKeyboardTimelineAnchor()
            }
            let translation =
                ConversationWideAreaBackGesturePolicy.interactiveOffset(
                    startLocation: value.startLocation,
                    translation: value.translation,
                    isEnabled: permitsWideAreaBackGesture
                )
            wideAreaBackTranslation = translation

            let crossed =
                ConversationWideAreaBackGesturePolicy.hasCrossedThreshold(
                    interactiveOffset: translation
                )
            if crossed, !wideAreaBackCrossedThreshold {
                messageHaptics.play(.dismissThreshold)
            }
            wideAreaBackCrossedThreshold = crossed
        }
        .onEnded { value in
            // Slider editing can finish before this parent callback. Keep the
            // starting control ownership, rather than reading isSeeking here.
            let excluded = latchedBackControlExclusion
                ?? controlGestureRegions.contains(value.startLocation)
            defer { latchedBackControlExclusion = nil }
            let shouldDismiss =
                ConversationWideAreaBackGesturePolicy.shouldDismiss(
                startLocation: value.startLocation,
                translation: value.translation,
                predictedEndTranslation: value.predictedEndTranslation,
                isEnabled: permitsWideAreaBackGesture && !excluded
            )
            if shouldDismiss {
                if !wideAreaBackCrossedThreshold {
                    messageHaptics.play(.navigation)
                }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    wideAreaBackTranslation = 0
                }
                dismiss()
            } else {
                withAnimation(
                    reduceMotion
                        ? nil
                        : .spring(response: 0.28, dampingFraction: 0.88)
                ) {
                    wideAreaBackTranslation = 0
                }
            }
            wideAreaBackCrossedThreshold = false
        }
    }

    private var wideAreaBackProgress: CGFloat {
        ConversationWideAreaBackGesturePolicy.progress(
            interactiveOffset: wideAreaBackTranslation
        )
    }

    private var wideAreaBackScale: CGFloat {
        1 - wideAreaBackProgress * 0.012
    }

    private var wideAreaBackOpacity: Double {
        Double(1 - wideAreaBackProgress * 0.08)
    }

    private var permitsWideAreaBackGesture: Bool {
        !conversationIsLocallyObscured
            && !messageSelection.isActive
            && accessoryMachine.surface != .emojiFull
    }

    /// Geometry preferences are emitted only by materialized LazyVStack rows.
    /// Requiring a meaningful intersection with the unobscured viewport keeps
    /// read receipts behind what the user could actually see, rather than the
    /// newest message merely present in the loaded model.
    private func applyTimelineFrameSnapshot(
        _ frames: [String: CGRect],
        generation: UInt64
    ) {
        let admission = initialGeometryGate.receive(
            snapshotGeneration: generation
        )
        guard admission != .stale else { return }
        if ConversationTimelineFrameSnapshot.materiallyDiffers(
            frames,
            from: timelineMessageFrames
        ) || timelineMessageFrameGeneration != generation {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                timelineMessageFrames = frames
                timelineMessageFrameGeneration = generation
            }
        }

        if admission == .firstFresh {
            hasCommittedInitialTimelinePosition = true
            updateTimelineBottomState()
            if clearsRestorationAnchorAfterInitialGeometry {
                clearsRestorationAnchorAfterInitialGeometry = false
                publishRestorationAnchorIfNeeded()
            }
        }

        if keyboardReadingAnchor == nil {
            // Interactive dismissal can keep FocusState true until after the
            // final drag geometry. Track current rows whenever no keyboard
            // transition owns the anchor, regardless of field focus.
            latestTimelineReadingAnchor = ConversationKeyboardReadingAnchor.capture(
                frames: frames,
                viewportHeight: timelineViewportHeight,
                topClearance: timelineTopClearance,
                bottomClearance: timelineBottomClearance
            )
            // Read-only restoration tracking: a scrollPosition binding also
            // repositions the lazy stack on resize, competing with the
            // explicit ScrollViewReader command.
            timelineScrollPositionID = latestTimelineReadingAnchor?.messageID
        }

        // Even an epsilon-equivalent snapshot can be the one that crosses the
        // visibility boundary, so read gating always evaluates the freshest
        // coalesced geometry rather than only committed SwiftUI state.
        markVisibleIncomingRead(frames, generation: generation)
    }

    private func markVisibleIncomingRead(
        _ frames: [String: CGRect],
        generation: UInt64? = nil
    ) {
        let snapshotGeneration = generation
            ?? timelineMessageFrameGeneration
        guard hasCommittedInitialTimelinePosition,
              initialGeometryGate.permitsRead(
                  snapshotGeneration: snapshotGeneration
              ),
              ConversationReadVisibilityGate.permitsRead(
            isConversationPresented: isConversationPresented,
            isSceneActive: scenePhase == .active,
            isObscured: conversationIsLocallyObscured
                || ConversationPlatformOcclusion.hasPresentedSurface
        ), timelineViewportHeight > 0,
           !ConversationTimelineEdgeLayout.usesNativeBars
            || timelineChromeGeometry.clearance != nil else { return }
        let readableBands = ConversationTimelineFadeBands(
            height: timelineViewportHeight,
            topClearance: timelineTopClearance,
            bottomClearance: timelineBottomClearance,
            feather: timelineReadingMargin
        )
        let visibleIncoming = frames.compactMap { id, frame -> Message? in
            guard readableBands.containsReadablePortion(of: frame),
                  let message = store.message(
                      clientMessageIDRawValue: id
                  ),
                  !message.isOutgoing,
                  message.messageID != nil
            else { return nil }
            return message
        }
        guard let latest = visibleIncoming.max(by: timelineMessageIsEarlier)
        else { return }
        store.markIncomingRead(through: latest)
    }

    private var conversationIsLocallyObscured: Bool {
        !conversationHostIsVisible
            || accessoryMachine.surface == .emojiFull
            || showsAttachmentPicker
            || inspectedAttachment != nil
            || showsVoiceRecorder
            || showsVideoNoteRecorder
            || editingMessage != nil
            || showsMessageSearch
            || store.forwardingMessage != nil
            || deletingMessage != nil
            || showsSelectionDeleteConfirmation
            || callErrorMessage != nil
            || contextMessage != nil
            || photoPickerIsPresented
            || showsFileImporter
    }

    private var photoPickerIsPresented: Bool {
        #if canImport(PhotosUI)
        showsPhotoPicker
        #else
        false
        #endif
    }

    private func timelineMessageIsEarlier(_ lhs: Message, _ rhs: Message)
        -> Bool
    {
        if let left = lhs.sequence, let right = rhs.sequence, left != right {
            return left < right
        }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id < rhs.id
    }

    private func replyPreview(for message: Message) -> String? {
        replyPresentation(for: message)?.preview
    }

    private func replyPresentation(
        for message: Message
    ) -> ConversationReplyPresentation? {
        guard let replyID = message.replyToMessageID else { return nil }
        guard let source = store.message(serverMessageID: replyID) else {
            return ConversationReplyPresentation(
                author: copy("Ответ", "Reply"),
                preview: copy("Исходное сообщение", "Original message"),
                thumbnailURL: nil,
                mediaSystemImage: nil,
                targetMessageID: nil,
                serverTargetID: replyID
            )
        }
        return replyPresentation(forSource: source)
    }

    private func replyPresentation(
        forSource source: Message
    ) -> ConversationReplyPresentation {
        let preview: String
        let thumbnailURL: URL?
        let mediaSystemImage: String?
        switch source.content {
        case let .text(text), let .system(text):
            preview = text
            thumbnailURL = nil
            mediaSystemImage = nil
        case let .media(caption, attachments):
            let trimmedCaption = caption?.trimmingCharacters(
                in: .whitespacesAndNewlines
            ) ?? ""
            if !trimmedCaption.isEmpty {
                preview = trimmedCaption
            } else if let attachment = attachments.first {
                preview = replyMediaPreview(for: attachment)
            } else {
                preview = copy("Медиа", "Media")
            }
            thumbnailURL = attachments.first(where: {
                !$0.isProtected
                    && !$0.isViewOnce
                    && [.photo, .video, .videoNote, .gif, .sticker]
                        .contains($0.kind)
            }).flatMap {
                $0.thumbnailURL
                    ?? $0.posterURL
                    ?? $0.remoteURL
            }
            mediaSystemImage = thumbnailURL == nil
                ? attachments.first.map {
                    replyMediaSystemImage(for: $0.kind)
                }
                : nil
        case .deleted:
            preview = copy("Сообщение удалено", "Message deleted")
            thumbnailURL = nil
            mediaSystemImage = nil
        case .unsupported:
            preview = copy("Сообщение", "Message")
            thumbnailURL = nil
            mediaSystemImage = nil
        }
        let snapshotName = source.senderDisplayName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let directoryName = store.senderPresentation(for: source)?
            .displayName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let author = source.isOutgoing
            ? copy("Вы", "You")
            : [snapshotName, directoryName]
                .compactMap { $0 }
                .first(where: { !$0.isEmpty })
                ?? copy("Участник", "Member")

        return ConversationReplyPresentation(
            author: author,
            preview: preview,
            thumbnailURL: thumbnailURL,
            mediaSystemImage: mediaSystemImage,
            targetMessageID: source.id,
            serverTargetID: source.messageID
        )
    }

    private func replyMediaSystemImage(for kind: MediaKind) -> String {
        switch kind {
        case .photo: "photo.fill"
        case .video, .videoNote: "video.fill"
        case .voice, .audio: "waveform"
        case .document: "doc.fill"
        case .contact: "person.crop.circle.fill"
        case .location: "location.fill"
        case .poll: "chart.bar.fill"
        case .checklist: "checklist"
        case .sticker: "face.smiling.fill"
        case .gif: "sparkles.rectangle.stack.fill"
        case .unknown: "paperclip"
        }
    }

    private func replyMediaPreview(
        for attachment: MediaAttachment
    ) -> String {
        switch attachment.kind {
        case .photo:
            return copy("Фото", "Photo")
        case .video:
            return copy("Видео", "Video")
        case .videoNote:
            return copy("Видеосообщение", "Video message")
        case .voice:
            return copy("Голосовое сообщение", "Voice message")
        case .audio:
            return attachment.fileName ?? copy("Аудио", "Audio")
        case .document:
            return attachment.fileName ?? copy("Файл", "File")
        case .contact:
            return copy("Контакт", "Contact")
        case .location:
            return copy("Геопозиция", "Location")
        case .poll:
            return copy("Опрос", "Poll")
        case .checklist:
            return copy("Чек-лист", "Checklist")
        case .sticker:
            return copy("Стикер", "Sticker")
        case .gif:
            return "GIF"
        case .unknown:
            return attachment.fileName ?? copy("Медиа", "Media")
        }
    }

    private func openReply(_ presentation: ConversationReplyPresentation?) {
        replyHistoryTask?.cancel()
        if let target = presentation?.targetMessageID {
            requestMessageFocus(target)
        } else if let serverID = presentation?.serverTargetID {
            replyHistoryTask = Task { @MainActor in
                let message = await store.loadMessageWindow(messageID: serverID)
                guard !Task.isCancelled, isConversationPresented, !store.isRevoked,
                      let message else { return }
                await Task.yield()
                requestMessageFocus(message.clientMessageID.rawValue)
            }
        }
    }

    private func requestMessageFocus(_ messageID: String) {
        requestedMessageID = messageID
        highlightedMessageID = messageID

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.15))
            guard highlightedMessageID == messageID else { return }
            withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                highlightedMessageID = nil
            }
        }
    }

    private var emptyConversationState: some View {
        let isSavedMessages = ConversationEmptyStatePresentation.isSavedMessages(
            chatKind: chatKind,
            title: title
        )

        return GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 12) {
                    Image(systemName: isSavedMessages
                        ? "bookmark.fill"
                        : "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 42, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(NexusColor.textSecondary)
                        .accessibilityHidden(true)
                    Text(isSavedMessages
                        ? copy("Сохраняйте важное", "Keep what matters")
                        : copy(
                            "Начните разговор с текстового сообщения",
                            "Start with a text message"
                        ))
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text(isSavedMessages
                        ? copy(
                            "Отправляйте сюда сообщения, файлы и заметки — они всегда будут под рукой.",
                            "Send messages, files, and notes here to keep them close."
                        )
                        : copy(
                            "Напишите первое сообщение — оно появится здесь.",
                            "Write the first message and it will appear here."
                        ))
                        .font(.subheadline)
                        .foregroundStyle(NexusColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 310)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: max(
                    0,
                    geometry.size.height
                        - (ConversationTimelineEdgeLayout.usesNativeBars ? 0 : timelineTopClearance)
                        - (ConversationTimelineEdgeLayout.usesNativeBars ? 0 : timelineBottomClearance)
                ))
                .padding(.top, ConversationTimelineEdgeLayout.usesNativeBars ? 0 : timelineTopClearance)
                .padding(.bottom, ConversationTimelineEdgeLayout.usesNativeBars ? 0 : timelineBottomClearance)
            }
            .scrollIndicators(.hidden)
            .modifier(ConversationScrollEdgeStyle())
        }
        .nexusEntrance(offset: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(
            isSavedMessages
                ? "conversation-empty-saved-messages"
                : "conversation-empty"
        )
    }

    private func stateView(
        icon: String,
        title: String,
        showsProgress: Bool = false,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: NexusSpacing.md) {
            Spacer(minLength: 20)
            if showsProgress {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.large)
                    .tint(NexusColor.loadingIndicator)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(NexusColor.textSecondary)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(NexusColor.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .tint(NexusColor.textPrimary)
            }
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(NexusSpacing.lg)
    }

    private var readOnlyComposerStatus: some View {
        NexusLiquidPanel(cornerRadius: NexusRadius.control) {
            Label(
                sendPolicyCopy,
                systemImage: sendPolicySystemImage
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(NexusColor.warning)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NexusSpacing.md)
            .padding(.vertical, NexusSpacing.sm)
        }
        .padding(.horizontal, NexusSpacing.md)
        .padding(.bottom, NexusSpacing.sm)
        .transition(NexusMotion.presentationTransition(
            reduceMotion: reduceMotion
        ))
        .accessibilityElement(children: .combine)
    }

    private var composer: some View {
        VStack(
            alignment: .leading,
            spacing: NexusConversationMetric.writeBarAccessorySpacing
        ) {
            ConversationOutboxStatus(
                notice: .resolve(connectivity: store.connectivity, outbox: store.outbox),
                copy: copy
            )
            .padding(.horizontal, NexusConversationMetric.writeBarHorizontalInset)

            if let pendingAttachment {
                PendingAttachmentRow(
                    attachment: pendingAttachment,
                    isPreparing: attachmentPreparation.owns(pendingAttachment.id),
                    inspect: inspectPendingAttachment,
                    remove: discardPendingAttachment,
                    copy: copy
                )
                .padding(
                    .horizontal,
                    NexusConversationMetric.writeBarHorizontalInset
                )
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
                if !queuedComposerAttachments.isEmpty {
                    ComposerAttachmentQueueView(
                        attachments: [pendingAttachment] + queuedComposerAttachments,
                        isEnabled: !isSendingAttachmentBatch && !store.isPreparingSend,
                        copy: copy,
                        inspect: { inspectedAttachment = $0 },
                        move: { from, to in
                            var items = [pendingAttachment] + queuedComposerAttachments
                            let moved = items.remove(at: from)
                            items.insert(moved, at: to)
                            replaceComposerQueue(items)
                        },
                        remove: { index in
                            var items = [pendingAttachment] + queuedComposerAttachments
                            items.remove(at: index)
                            replaceComposerQueue(items)
                        }
                    )
                    .padding(.horizontal, NexusConversationMetric.writeBarHorizontalInset)
                }
            }

            NexusLiquidContainer(spacing: NexusConversationMetric.writeBarSpacing) {
                HStack(
                    alignment: .bottom,
                    spacing: NexusConversationMetric.writeBarSpacing
                ) {
                    Button {
                        presentAttachmentPicker()
                    } label: {
                        NexusLiquidOrb {
                            Group {
                                if isImportingAttachment {
                                    ProgressView().tint(NexusColor.loadingIndicator)
                                        .controlSize(.small)
                                        .transition(.opacity)
                                } else {
                                    ComposerReferenceSymbol(kind: .paperclip)
                                        .fill(colorScheme == .dark ? Color.white : Color(white: 0.10))
                                        .frame(width: 36, height: 36)
                                        .transition(.opacity)
                                }
                            }
                            .animation(
                                NexusLiquidMotion.morph(
                                    reduceMotion: reduceMotion
                                ),
                                value: isImportingAttachment
                            )
                            .frame(
                                width: NexusConversationMetric.writeBarControlSize,
                                height: NexusConversationMetric.writeBarControlSize
                            )
                            .contentShape(Circle())
                        }
                        .frame(
                            width: NexusControlMetric.minimumTouch,
                            height: NexusControlMetric.minimumTouch
                        )
                        .contentShape(Circle())
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .fixedSize()
                    .foregroundStyle(NexusColor.textPrimary)
                    .disabled(
                        isImportingAttachment
                            || !store.sendPolicy.allowsPlaintext
                            || composerVoiceRecorder.isRecording
                            || composerVoiceRecorder.isPreparing
                            || captureMachine.phase != .idle
                    )
                    .accessibilityLabel(copy(
                        "Добавить вложение",
                        "Add attachment"
                    ))
                    .accessibilityIdentifier("composer-attachment-button")

                    if composerVoiceRecorder.isRecording
                        || captureMachine.phase == .recording(.voice)
                    {
                        activeVoiceCapture
                            .transition(.opacity)
                    } else {
                        NexusLiquidSurface(
                            shape: RoundedRectangle(
                                cornerRadius:
                                    NexusConversationMetric.writeBarFieldRadius,
                                style: .continuous
                            )
                        ) {
                            VStack(spacing: 0) {
                                if let replyTarget = store.replyTarget {
                                    let presentation = replyPresentation(
                                        forSource: replyTarget
                                    )
                                    ReplyComposerPanel(
                                        author: presentation.author,
                                        preview: presentation.preview,
                                        thumbnailURL:
                                            presentation.thumbnailURL,
                                        mediaSystemImage:
                                            presentation.mediaSystemImage,
                                        minimumHeight: scaledReplyPanelHeight,
                                        copy: copy,
                                        cancel: store.cancelReply
                                    )
                                    .background {
                                        GeometryReader { geometry in
                                            Color.clear
                                                .onChange(
                                                    of: geometry.size.height,
                                                    initial: true
                                                ) { _, height in
                                                    submitChromeMeasurement(
                                                        .replyHeight(height)
                                                    )
                                                }
                                        }
                                    }
                                    .transition(
                                        reduceMotion
                                            ? .opacity
                                            : .move(edge: .bottom)
                                                .combined(with: .opacity)
                                    )
                                }

                            HStack(alignment: .bottom, spacing: 0) {
                                composerEditableField
                                .font(.body)
                                .submitLabel(.send)
                                .padding(.leading, 6)
                                .padding(
                                    .top,
                                    NexusConversationMetric
                                        .writeBarTextTopInset
                                )
                                .padding(
                                    .bottom,
                                    NexusConversationMetric
                                        .writeBarTextBottomInset
                                )
                                .fixedSize(
                                    horizontal: false,
                                    vertical: true
                                )
                                .onSubmit(sendComposerContent)
                                    .disabled(!store.sendPolicy.allowsPlaintext || isSendingAttachmentBatch)
                                .accessibilityIdentifier(
                                    "message-composer-field"
                                )

                                Button {
                                    toggleEmojiPicker()
                                } label: {
                                    Group {
                                        if accessoryMachine.surface.isEmoji {
                                            Image(systemName: "keyboard")
                                                .font(.system(size: 20, weight: .regular))
                                        } else {
                                            ComposerReferenceSymbol(kind: .sticker)
                                                .fill(colorScheme == .dark ? Color(white: 0.78) : Color(white: 0.38))
                                                .frame(width: 40, height: 40)
                                        }
                                    }
                                        .foregroundStyle(NexusColor.textSecondary)
                                        .contentTransition(.opacity)
                                        .rotationEffect(.degrees(
                                            accessoryMachine.surface.isEmoji
                                                && !reduceMotion ? -6 : 0
                                        ))
                                        .frame(
                                            width: NexusControlMetric
                                                .minimumTouch,
                                            height: NexusControlMetric
                                                .minimumTouch
                                        )
                                        .contentShape(Circle())
                                }
                                .buttonStyle(NexusLiquidPressStyle())
                                .disabled(!store.sendPolicy.allowsPlaintext)
                                .accessibilityLabel(copy(
                                    accessoryMachine.surface.isEmoji
                                        ? "Открыть клавиатуру"
                                        : "Открыть эмодзи",
                                    accessoryMachine.surface.isEmoji
                                        ? "Open keyboard"
                                        : "Open emoji"
                                ))
                                .accessibilityIdentifier("composer-accessory-toggle")

                                if showsComposerSendButton {
                                    sendButton
                                        .transition(reduceMotion
                                            ? .opacity
                                            : .scale(scale: 0.78)
                                                .combined(with: .opacity))
                                }
                            }
                            .padding(.horizontal, 3)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: scaledComposerCompactHeight,
                                alignment: .bottom
                            )
                            .fixedSize(horizontal: false, vertical: true)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear
                                        .onChange(
                                            of: geometry.size.height,
                                            initial: true
                                        ) { _, height in
                                            submitChromeMeasurement(
                                                .composerHeight(height)
                                            )
                                    }
                                }
                            }
                            }
                            .background(
                                composerChromeMaterialTint,
                                in: RoundedRectangle(
                                    cornerRadius:
                                        NexusConversationMetric.writeBarFieldRadius,
                                    style: .continuous
                                )
                            )
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier(
                            "message-composer-surface"
                        )
                        .transition(.opacity)
                        .animation(
                            NexusLiquidMotion.morph(
                                reduceMotion: reduceMotion
                            ),
                            value: composerVisualLineCount
                        )
                    }

                    if !showsComposerSendButton {
                        if isCaptureLocked,
                           composerVoiceRecorder.isRecording
                        {
                            lockedVoiceFinishButton
                                .transition(reduceMotion
                                    ? .opacity
                                    : .scale(scale: 0.72)
                                        .combined(with: .opacity))
                        } else {
                            captureButton
                                .transition(reduceMotion
                                    ? .opacity
                                    : .scale(scale: 0.72)
                                        .combined(with: .opacity))
                        }
                    }
                }
            }
            .padding(
                .horizontal,
                NexusConversationMetric.writeBarHorizontalInset
            )
            .padding(.top, NexusConversationMetric.writeBarTopInset)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("message-composer-bar")
            .animation(
                reduceMotion ? nil : NexusMotion.quick,
                value: showsComposerSendButton
            )
            .animation(
                reduceMotion ? nil : NexusMotion.quick,
                value: captureMachine.mode
            )
            .animation(
                NexusLiquidMotion.morph(reduceMotion: reduceMotion),
                value: composerVoiceRecorder.isRecording
            )
            .animation(
                NexusLiquidMotion.morph(reduceMotion: reduceMotion),
                value: isCaptureLocked
            )

            if composerVoiceRecorder.isRecording || showsDraftCounter {
                HStack(spacing: NexusSpacing.xs) {
                    if composerVoiceRecorder.isRecording {
                        voiceCaptureGuidance
                            .padding(
                                .leading,
                                NexusConversationMetric
                                    .writeBarHorizontalInset
                            )
                            .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                    if showsDraftCounter {
                        Text(
                            "\(store.draftUnicodeScalarCount.formatted()) / "
                                + "\(MessagingLimits.maximumTextUnicodeScalars.formatted())"
                        )
                        .contentTransition(
                            reduceMotion ? .identity : .numericText()
                        )
                        .animation(
                            reduceMotion ? nil : NexusMotion.quick,
                            value: store.draftUnicodeScalarCount
                        )
                        .foregroundStyle(
                            store.isDraftOverLimit
                                ? NexusColor.danger : NexusColor.textSecondary
                        )
                        .accessibilityLabel(copy(
                            "Длина сообщения: \(store.draftUnicodeScalarCount) из \(MessagingLimits.maximumTextUnicodeScalars)",
                            "Message length: \(store.draftUnicodeScalarCount) of \(MessagingLimits.maximumTextUnicodeScalars)"
                        ))
                    }
                }
                .font(.caption2.monospacedDigit().weight(.medium))
                .padding(.horizontal, 12)
            }
        }
        // The wallpaper must remain visible between the independent glass
        // controls. A full-width material/gradient here creates the dark
        // "tray" seen in the regression screenshot and prevents native glass
        // from refracting the actual conversation beneath it.
        .background(Color.clear.allowsHitTesting(false))
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.9),
            value: store.replyTarget != nil
        )
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.9),
            value: pendingAttachment?.id
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: showsDraftCounter
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: composerVoiceRecorder.isRecording
        )
        .onChange(of: isComposerFocused) { _, focused in
            if !focused {
                keyboardPinsTimelineToBottom = false
                // Preserve an older reading anchor through keyboard dismissal
                // too. A manual drag already cancels it explicitly.
                if keyboardReadingAnchor == nil {
                    keyboardAnchorTask?.cancel()
                    keyboardAnchorTask = nil
                }
            }
            guard focused, accessoryMachine.surface.isEmoji else { return }
            withAnimation(accessoryAnimation) {
                accessoryMachine.dismiss()
            }
        }
        .onChange(of: store.replyTarget?.clientMessageID) { _, messageID in
            guard messageID == nil else { return }
            measuredReplyPanelHeight = scaledReplyPanelHeight
        }
    }

    private func restoreKeyboardReadingAnchor(_ proxy: ScrollViewProxy) {
        guard let anchor = keyboardReadingAnchor,
              hasCommittedInitialTimelinePosition
        else {
            return
        }
        keyboardAnchorTask?.cancel()
        keyboardAnchorTask = Task { @MainActor in
            // Preferences describe the new viewport. Let that layout commit
            // before requesting an exact row position from ScrollViewReader.
            await Task.yield()
            guard !Task.isCancelled, isConversationPresented,
                  keyboardReadingAnchor == anchor,
                  store.message(clientMessageIDRawValue: anchor.messageID) != nil
            else {
                return
            }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            transaction.animation = nil
            withTransaction(transaction) {
                proxy.scrollTo(
                    anchor.messageID,
                    anchor: UnitPoint(
                        x: 0.5,
                        y: anchor.normalizedAnchor(
                            in: timelineViewportHeight,
                            topInset: ConversationTimelineEdgeLayout.usesNativeBars
                                ? timelineTopClearance : 0,
                            bottomInset: ConversationTimelineEdgeLayout.usesNativeBars
                                ? timelineBottomClearance : 0
                        )
                    )
                )
            }
            keyboardAnchorTask = nil
        }
    }

    private func releaseKeyboardTimelineAnchor() {
        keyboardPinsTimelineToBottom = false
        keyboardReadingAnchor = nil
        keyboardAnchorTask?.cancel()
        keyboardAnchorTask = nil
    }

    @ViewBuilder
    private var composerEditableField: some View {
#if canImport(UIKit)
        ComposerTextInput(
            text: store.draft,
            currentText: { store.draft },
            didEdit: { store.draft = $0 },
            selection: $composerSelection,
            selectionRevision: composerSelectionRevision,
            isFocused: Binding(get: { isComposerFocused }, set: { isComposerFocused = $0 }),
            placeholder: copy("Сообщение", "Message"),
            isEnabled: store.sendPolicy.allowsPlaintext && !isSendingAttachmentBatch,
            maximumLines: NexusConversationMetric.writeBarMaximumVisibleLines,
            committer: composerInputCommitter,
            submit: sendComposerContent
        )
#else
        TextField(copy("Сообщение", "Message"), text: $store.draft, axis: .vertical)
            .lineLimit(1...NexusConversationMetric.writeBarMaximumVisibleLines)
            .focused($isComposerFocused)
#endif
    }

    @ViewBuilder
    private var emojiPicker: some View {
        NexusEmojiPickerPanel(
            isExpanded: accessoryMachine.surface == .emojiFull,
            specialMedia: store.specialMedia,
            requestedKind: requestedPickerKind,
            copy: copy,
            select: { emoji in
                guard store.sendPolicy.allowsPlaintext else { return }
                let edit = ComposerTextEditing.replace(store.draft, selection: composerSelection, with: emoji)
                composerSelection = edit.selection
                composerSelectionRevision &+= 1
                store.draft = edit.text
            },
            selectGIF: { item in
                store.sendGIF(item)
            },
            selectSticker: { item in
                store.sendSticker(item)
            },
            deleteBackward: {
                guard !store.draft.isEmpty else { return }
                let edit = ComposerTextEditing.deleteBackward(store.draft, selection: composerSelection)
                composerSelection = edit.selection
                composerSelectionRevision &+= 1
                store.draft = edit.text
            },
            expand: {
                withAnimation(accessoryAnimation) {
                    accessoryMachine.expandEmoji()
                }
            },
            collapse: {
                withAnimation(accessoryAnimation) {
                    accessoryMachine.collapseEmoji()
                }
            },
            dismiss: {
                withAnimation(accessoryAnimation) {
                    accessoryMachine.dismiss()
                }
                requestedPickerKind = nil
                store.cancelPendingGIFRecovery()
            }
        )
        .frame(
            height: accessoryMachine.surface == .emojiFull
                ? nil : compactEmojiHeight
        )
        .frame(maxHeight: accessoryMachine.surface == .emojiFull
            ? .infinity : compactEmojiHeight)
    }

    private var compactEmojiHeight: CGFloat {
        min(max(200, composerKeyboardHeight), max(180, emojiAvailableHeight * 0.58))
    }

    private func toggleEmojiPicker() {
        if !accessoryMachine.surface.isEmoji {
            emojiAvailableHeight = max(320, timelineViewportHeight + (isComposerFocused ? composerKeyboardHeight : 0))
        }
        let effect = withAnimation(accessoryAnimation) {
            accessoryMachine.toggleEmoji()
        }
        handleAccessoryEffect(effect)
    }

    private func presentAttachmentPicker() {
        attachmentDestination = nil
        accessoryPresentationTask?.cancel()
        composerFocusTask?.cancel()
        composerFocusTask = nil
        let effect = withAnimation(accessoryAnimation) {
            accessoryMachine.presentAttachment()
        }
        handleAccessoryEffect(effect)
        accessoryPresentationTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled,
                  isConversationPresented,
                  conversationHostIsVisible,
                  captureScenePhase == .active,
                  accessoryMachine.surface == .attachment
            else { return }
            accessoryPresentationTask = nil
            showsAttachmentPicker = true
        }
    }

    private func chooseAttachmentDestination(_ destination: ConversationAttachmentDestination) {
        guard attachmentDestination == nil else { return }
        attachmentDestination = destination
        showsAttachmentPicker = false
    }

    /// Wait for the gallery's native dismissal before presenting the next
    /// picker or recorder; two sheets must never compete for presentation.
    private func finishAttachmentPickerDismissal() {
        accessoryMachine.dismiss()
        let destination = attachmentDestination
        attachmentDestination = nil
        guard isConversationPresented, conversationHostIsVisible,
              captureScenePhase == .active, let destination else { return }
        switch destination {
        case .photos:
#if canImport(PhotosUI)
            showsPhotoPicker = true
#endif
        case .camera:
            showsCamera = true
        case .document:
            showsFileImporter = true
        case .voice:
            showsVoiceRecorder = true
        case .videoNote:
            showsVideoNoteCameraChoice = true
        }
    }

    private func beginVideoNoteFromPicker(camera: VideoNoteCameraPosition) {
        guard isConversationPresented, !store.isRevoked else { return }
        preferredVideoNoteCamera = camera
        videoNoteCaptureCommand = .none
        videoNoteUsesHandsFreeControls = true
        showsVideoNoteRecorder = true
    }

    private var accessoryAnimation: Animation? {
        NexusLiquidMotion.present(reduceMotion: reduceMotion)
    }

    private func retryMessage(_ message: Message) {
        store.retry(message)
        guard store.pendingExpiredGIFRecoveryID
                == message.clientMessageID
        else { return }
        requestedPickerKind = .gif
        if !accessoryMachine.surface.isEmoji {
            toggleEmojiPicker()
        }
    }

    private func handleAccessoryEffect(_ effect: ComposerAccessoryEffect) {
        switch effect {
        case .none:
            break
        case .dismissKeyboard:
            composerFocusTask?.cancel()
            composerFocusTask = nil
            isComposerFocused = false
            // The native safe-area bar can retain the text input's responder
            // after FocusState clears. Resign it only for this explicit
            // keyboard-to-accessory transition, never during layout updates.
#if canImport(UIKit)
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .filter { $0.activationState == .foregroundActive }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)?
                .endEditing(true)
#elseif canImport(AppKit)
            NSApp.keyWindow?.makeFirstResponder(nil)
#endif
        case .focusKeyboard:
            accessoryPresentationTask?.cancel()
            accessoryPresentationTask = nil
            composerFocusTask?.cancel()
            composerFocusTask = Task { @MainActor in
                await Task.yield()
                guard !Task.isCancelled,
                      isConversationPresented,
                      conversationHostIsVisible,
                      captureScenePhase == .active,
                      accessoryMachine.surface == .none,
                      !showsAttachmentPicker,
                      !showsVideoNoteRecorder
                else { return }
                composerFocusTask = nil
                isComposerFocused = true
            }
        }
    }

    private var showsDraftCounter: Bool {
        store.draftUnicodeScalarCount
            >= Int(Double(MessagingLimits.maximumTextUnicodeScalars) * 0.9)
    }

    /// TextField owns its intrinsic height. This stable bucket starts the
    /// surrounding motion and provides a clearance fallback until the single
    /// direct geometry reporter publishes the exact compact/multiline height.
    /// No PreferenceKey participates in the timeline layout cycle.
    private var composerVisualLineCount: Int {
        ConversationComposerLayoutPolicy.visualLineCount(
            for: store.draft,
            maximumLines:
                NexusConversationMetric.writeBarMaximumVisibleLines
        )
    }

    private var composerExpansionClearance: CGFloat {
        guard !composerVoiceRecorder.isRecording else { return 0 }
        let fallbackHeight =
            ConversationComposerLayoutPolicy.fieldHeight(
                visualLineCount: composerVisualLineCount,
                compactHeight: scaledComposerCompactHeight,
                lineStep: scaledComposerLineStep,
                maximumHeight: scaledComposerMaximumHeight
            )
        return max(
            0,
            max(measuredComposerFieldHeight, fallbackHeight)
                - NexusConversationMetric.writeBarContentHeight
        )
    }

    private var replyPanelClearance: CGFloat {
        guard store.replyTarget != nil else { return 0 }
        return max(scaledReplyPanelHeight, measuredReplyPanelHeight)
    }

    private func submitChromeMeasurement(
        _ sample: ConversationChromeMeasurementSample
    ) {
        chromeMeasurementCoalescer.submit(sample) { snapshot in
            if let height = snapshot.bottomChromeHeight {
                let normalized = (height * 2).rounded() / 2
                if abs(normalized - (measuredBottomChromeHeight ?? 0)) > 0.5 {
                    measuredBottomChromeHeight = normalized
                }
            }
            if let height = snapshot.composerHeight {
                updateMeasuredComposerHeight(height)
            }
            if let height = snapshot.replyHeight {
                updateMeasuredReplyPanelHeight(height)
            }
            if let height = snapshot.pinnedHeight {
                updateMeasuredPinnedBannerHeight(height)
            }
            if let bottomY = snapshot.timelineBottomY,
               abs(bottomY - timelineBottomY) > 0.5
            {
                timelineBottomY = bottomY
                updateTimelineBottomState()
            }
        }
    }

    private func updateMeasuredComposerHeight(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let normalized = (height * 2).rounded() / 2
        guard abs(normalized - measuredComposerFieldHeight) > 0.5
        else { return }
        measuredComposerFieldHeight = normalized
    }

    private func updateMeasuredReplyPanelHeight(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let normalized = (height * 2).rounded() / 2
        guard abs(normalized - measuredReplyPanelHeight) > 0.5
        else { return }
        measuredReplyPanelHeight = normalized
    }

    private func updateMeasuredPinnedBannerHeight(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let normalized = (height * 2).rounded() / 2
        guard abs(normalized - measuredPinnedBannerHeight) > 0.5
        else { return }
        measuredPinnedBannerHeight = normalized
    }

    private var showsComposerSendButton: Bool {
        pendingAttachment != nil
            || !store.draft.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty
    }

    private var sendButton: some View {
        Button(action: sendComposerContent) {
            ZStack {
                Capsule(style: .continuous).fill(NexusColor.electricBlue)
                if store.isPreparingSend {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                        .transition(.opacity)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .scale(scale: 0.78).combined(with: .opacity)
                        )
                }
            }
            .animation(
                NexusLiquidMotion.morph(reduceMotion: reduceMotion),
                value: store.isPreparingSend
            )
            .frame(width: 44, height: 36)
            // Share the capture button's layout and touch frame. Centering the
            // compact capsule keeps its visual position stable during a morph.
            .frame(
                width: NexusControlMetric.minimumTouch,
                height: NexusControlMetric.minimumTouch
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .fixedSize()
        .disabled(!canSendComposerContent)
        .opacity(store.isPreparingSend || canSendComposerContent ? 1 : 0.42)
        .matchedGeometryEffect(
            id: "composer-primary-action",
            in: composerActionNamespace,
            isSource: showsComposerSendButton
        )
        .accessibilityLabel(copy("Отправить", "Send"))
        .accessibilityValue(store.isPreparingSend
            ? copy("Подготовка сообщения", "Preparing message") : "")
        .accessibilityIdentifier("composer-send-button")
    }

    private var lockedVoiceFinishButton: some View {
        Button {
            captureHaptics.prepareForCapture()
            captureDragState.reset()
            handleCaptureEffect(captureMachine.pressEnded())
        } label: {
            NexusLiquidOrb(isInteractive: true) {
                ZStack {
                    Circle().fill(NexusColor.electricBlue)
                    Image(systemName: "stop.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(
                    width: NexusConversationMetric.writeBarControlSize,
                    height: NexusConversationMetric.writeBarControlSize
                )
            }
            .frame(
                width: NexusControlMetric.minimumTouch,
                height: NexusControlMetric.minimumTouch
            )
            .contentShape(Circle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(copy("Завершить запись", "Finish recording"))
        .accessibilityHint(copy(
            "Останавливает запись для проверки перед отправкой",
            "Stops recording for review before sending"
        ))
        .accessibilityIdentifier("composer-capture-finish")
    }

    private var captureButton: some View {
        let isVoice = captureMachine.mode == .voice
        let isRecording = captureMachine.phase
            == .recording(captureMachine.mode)
        return NexusPulseHalo(
            isActive: isRecording,
            color: NexusColor.danger,
            lineWidth: 1.5,
            scale: 1.16
        ) {
            NexusLiquidOrb(isInteractive: true) {
                ZStack {
                    if isRecording {
                        Circle()
                            .fill(NexusColor.danger.opacity(0.16))
                        Circle()
                            .stroke(
                                NexusColor.danger.opacity(0.42),
                                lineWidth: 1.5
                            )
                            .padding(2)
                    }
                    Group {
                        if isVoice {
                            ComposerReferenceSymbol(kind: .microphone)
                                .fill(isRecording ? NexusColor.danger :
                                    (colorScheme == .dark ? Color.white : Color(white: 0.10)))
                                .frame(width: 36, height: 36)
                        } else {
                            Image(systemName: "video")
                                .font(.system(size: 20, weight: .regular))
                        }
                    }
                        .foregroundStyle(
                            isRecording
                                ? NexusColor.danger : NexusColor.textPrimary
                        )
                        .contentTransition(.opacity)
                }
                .frame(
                    width: NexusConversationMetric.writeBarControlSize,
                    height: NexusConversationMetric.writeBarControlSize
                )
            }
        }
        .frame(
            width: NexusControlMetric.minimumTouch,
            height: NexusControlMetric.minimumTouch
        )
        .matchedGeometryEffect(
            id: "composer-primary-action",
            in: composerActionNamespace,
            isSource: !showsComposerSendButton
        )
        .contentShape(Circle())
        .scaleEffect(
            isRecording
                ? 1.06 : (captureMachine.phase == .pressing ? 0.91 : 1)
        )
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: captureMachine.phase
        )
        .overlay(alignment: .bottom) {
            if isVoice, isRecording, !isCaptureLocked {
                VStack(spacing: 7) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 13, weight: .semibold))
                    ZStack(alignment: .bottom) {
                        Capsule().fill(NexusColor.electricBlue.opacity(0.15))
                        Capsule().fill(NexusColor.electricBlue)
                            .frame(height: max(2, 22 * CGFloat(captureDragState.lockProgress)))
                    }
                    .frame(width: 3, height: 22)
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(NexusColor.electricBlue)
                .frame(width: 36, height: 76)
                .background(.regularMaterial, in: Capsule())
                .offset(y: -54)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .gesture(captureGesture)
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(captureAccessibilityLabel)
        .accessibilityValue(captureAccessibilityValue)
        .accessibilityHint(captureAccessibilityHint)
        .accessibilityIdentifier("composer-capture-button")
        .accessibilityAction {
            switch captureMachine.phase {
            case .recording:
                captureDragState.reset()
                handleCaptureEffect(captureMachine.pressEnded())
            case .idle, .pressing:
                captureMachine.pressBegan()
                handleCaptureEffect(captureMachine.pressEnded())
            }
        }
        .accessibilityAction(named: Text(copy(
            isRecording
                ? "Завершить запись"
                : (isVoice
                    ? "Записать голосовое сообщение" : "Записать видеокружок"),
            isRecording
                ? "Finish recording"
                : (isVoice
                    ? "Record voice message" : "Record video message")
        ))) {
            accessibilityToggleCapture()
        }
        .accessibilityActions {
            if isVoice, isRecording, !isCaptureLocked {
                Button(copy("Зафиксировать запись", "Lock recording")) {
                    handleCaptureDragMilestone(captureDragState.lock())
                }
            }
        }
    }

    private var captureGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let beganPress = captureMachine.phase == .idle
                if beganPress {
                    captureHaptics.prepareForCapture()
                    captureDragState.begin()
                    _ = captureMachine.pressBegan()
                }

                let milestone = captureDragState.update(
                    horizontalTranslation: value.translation.width,
                    verticalTranslation: value.translation.height,
                    commitsMilestones: isCaptureRecording
                )
                handleCaptureDragMilestone(milestone)

                guard beganPress else { return }
                captureHoldTask?.cancel()
                captureHoldTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(
                        ComposerCaptureDragState
                            .holdRecognitionMilliseconds
                    ))
                    guard !Task.isCancelled else { return }
                    guard scenePhase == .active else {
                        cancelPendingCapturePress()
                        return
                    }
                    guard store.replyTarget == nil else {
                        _ = captureMachine.cancel()
                        captureDragState.reset()
                        captureHaptics.play(.failed)
                        store.presentLocalError(copy(
                            "Нельзя прикрепить медиа к ответу",
                            "Media cannot be attached to a reply"
                        ))
                        return
                    }
                    guard !store.isPreparingSend, !isImportingAttachment else {
                        _ = captureMachine.cancel()
                        captureDragState.reset()
                        captureHaptics.play(.failed)
                        return
                    }
                    let effect = captureMachine.holdRecognized(
                        sendPolicy: store.sendPolicy,
                        capabilities: capabilities
                    )
                    handleCaptureEffect(effect)
                    if case .beginRecording = effect {
                        handleCaptureDragMilestone(
                            captureDragState.activate()
                        )
                    }
                }
            }
            .onEnded { _ in
                captureHoldTask?.cancel()
                captureHoldTask = nil
                guard !isCaptureLocked else {
                    return
                }
                handleCaptureEffect(captureMachine.pressEnded(
                    cancelRecording: captureDragState.isCancelArmed,
                    allowModeChange: captureDragState.isTap
                ))
                captureDragState.reset()
            }
    }

    private var activeVoiceCapture: some View {
        NexusLiquidCapsule {
            HStack(spacing: 9) {
                if isCaptureLocked {
                    Button {
                        captureHaptics.prepareForCapture()
                        captureDragState.reset()
                        handleCaptureEffect(captureMachine.cancel())
                    } label: {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(NexusColor.danger)
                            .frame(
                                width: NexusControlMetric.minimumTouch,
                                height: NexusControlMetric.minimumTouch
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel(copy(
                        "Отменить запись",
                        "Cancel recording"
                    ))
                    .accessibilityIdentifier("composer-capture-cancel")
                }

                CaptureLiveIndicator(
                    isRecording: true,
                    animates: !reduceMotion
                )

                Text(Self.captureDuration(
                    composerVoiceRecorder.elapsedSeconds
                ))
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(NexusColor.textPrimary)
                .fixedSize()
                .contentTransition(
                    reduceMotion ? .identity : .numericText()
                )

                CaptureWaveformView(
                    samples: composerVoiceRecorder.waveformSamples,
                    barCount: 30,
                    tint: captureDragState.isCancelArmed
                        ? NexusColor.danger : NexusColor.electricBlue,
                    isActive: !composerVoiceRecorder.isPaused
                )
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .offset(x: -captureCancelProgress * 6)

                if isCaptureLocked {
                    Button {
                        if composerVoiceRecorder.isPaused {
                            _ = composerVoiceRecorder.resume(audioFocus: mediaPlaybackCoordinator)
                        } else { composerVoiceRecorder.pause() }
                    } label: {
                        Image(systemName: composerVoiceRecorder.isPaused ? "mic.fill" : "pause.fill")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel(copy(composerVoiceRecorder.isPaused ? "Продолжить запись" : "Пауза",
                                             composerVoiceRecorder.isPaused ? "Resume recording" : "Pause"))
                    .accessibilityIdentifier("composer-voice-pause")
                }

                if captureDragState.isCancelArmed {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NexusColor.danger)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .scale(scale: 0.72)
                                    .combined(with: .opacity)
                        )
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, isCaptureLocked ? 2 : NexusSpacing.sm)
            .padding(.trailing, NexusSpacing.sm)
            .frame(
                maxWidth: .infinity,
                minHeight: scaledComposerCompactHeight
            )
        }
        .overlay {
            Capsule(style: .continuous)
                .stroke(
                    captureDragState.isCancelArmed
                        ? NexusColor.danger.opacity(0.48)
                        : NexusColor.electricBlue.opacity(0.20),
                    lineWidth: 1
                )
        }
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: captureDragState.isCancelArmed
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(copy("Идёт запись голоса", "Recording voice"))
        .accessibilityValue(
            Self.captureDuration(composerVoiceRecorder.elapsedSeconds)
                + ", "
                + (isCaptureLocked
                    ? copy("запись зафиксирована", "recording locked")
                    : copy("удерживайте кнопку", "keep holding"))
        )
        .accessibilityIdentifier("voice-recording-active")
    }

    @ViewBuilder
    private var voiceCaptureGuidance: some View {
        if isCaptureLocked {
            Label(
                copy(
                    "Зафиксировано · остановите для прослушивания",
                    "Locked · stop to review"
                ),
                systemImage: "lock.fill"
            )
            .foregroundStyle(NexusColor.textPrimary)
        } else if captureDragState.isCancelArmed {
            Label(
                copy(
                    "Отпустите, чтобы удалить",
                    "Release to delete"
                ),
                systemImage: "trash.fill"
            )
            .foregroundStyle(NexusColor.danger)
        } else {
            Label(
                copy(
                    "Влево — отмена · вверх — фиксация",
                    "Left to cancel · up to lock"
                ),
                systemImage: captureDragState.axis == .vertical
                    ? "lock.fill" : "chevron.left.2"
            )
            .foregroundStyle(NexusColor.textSecondary)
        }
    }

    private func handleCaptureEffect(_ effect: ComposerCaptureEffect) {
        switch effect {
        case .none:
            break
        case .modeChanged:
            captureDragState.reset()
            captureHaptics.play(.modeChanged)
        case let .beginRecording(mode):
            willBeginAudioRecording()
            mediaPlaybackCoordinator.stopAll()
            captureHaptics.play(.holdRecognized)
            switch mode {
            case .voice:
                finishVoiceAfterStart = false
                invalidateVoiceCaptureStart()
                let generation = voiceCaptureStartGeneration
                voiceCaptureStartTask = Task { @MainActor in
                    await composerVoiceRecorder.start(audioFocus: mediaPlaybackCoordinator)
                    guard generation == voiceCaptureStartGeneration else {
                        return
                    }
                    voiceCaptureStartTask = nil
                    guard !Task.isCancelled else { return }
                    guard composerVoiceRecorder.isRecording else {
                        reconcileUnexpectedVoiceStop()
                        return
                    }
                    // A permission alert temporarily marks the scene inactive,
                    // and its completion can beat SwiftUI's `.active` update.
                    // Give that transition one short settling window, while
                    // backgrounding still cancels immediately in onChange.
                    if captureScenePhase != .active {
                        do {
                            try await Task.sleep(for: .milliseconds(600))
                        } catch {
                            return
                        }
                        guard generation == voiceCaptureStartGeneration,
                              !Task.isCancelled
                        else { return }
                        guard captureScenePhase == .active else {
                            cancelCaptureForInterruption()
                            return
                        }
                    }
                    guard captureMachine.phase == .recording(.voice) else {
                        if finishVoiceAfterStart {
                            finishVoiceCapture()
                        } else {
                            composerVoiceRecorder.cancel()
                        }
                        return
                    }
                }
            case .videoNote:
                videoNoteCaptureCommand = .none
                videoNoteUsesHandsFreeControls = false
                showsVideoNoteRecorder = true
            }
        case let .finishRecording(mode):
            captureDragState.reset()
            switch mode {
            case .voice:
                if composerVoiceRecorder.isRecording {
                    finishVoiceCapture()
                } else {
                    finishVoiceAfterStart = true
                }
            case .videoNote:
                videoNoteCaptureCommand = .finish
            }
        case let .cancelRecording(mode):
            let crossedCancelThreshold = captureDragState.isCancelArmed
            switch mode {
            case .voice:
                finishVoiceAfterStart = false
                invalidateVoiceCaptureStart()
                composerVoiceRecorder.cancel()
            case .videoNote:
                videoNoteCaptureCommand = .cancel
            }
            captureDragState.reset()
            if !crossedCancelThreshold {
                captureHaptics.play(.cancelled)
            }
        case let .blocked(reason):
            captureDragState.reset()
            captureHaptics.play(.failed)
            let message = switch reason {
            case .sendingNotAllowed:
                sendPolicyCopy
            case .transportUnavailable(.videoNote):
                copy(
                    "Видеосообщения сейчас недоступны",
                    "Video messages are currently unavailable"
                )
            case .transportUnavailable(.voice):
                copy(
                    "Голосовые сообщения сейчас недоступны",
                    "Voice messages are currently unavailable"
                )
            }
            store.presentLocalError(message)
        }
    }

    private func finishVoiceCapture() {
        captureDragState.reset()
        finishVoiceAfterStart = false
        guard let draft = composerVoiceRecorder.finish() else {
            if composerVoiceRecorder.errorMessage != nil {
                captureHaptics.play(.failed)
            }
            return
        }
        installPendingAttachment(PendingFileAttachment(
            kind: .voice,
            fileURL: draft.fileURL,
            mimeType: "audio/mp4",
            fileName: draft.fileURL.lastPathComponent,
            byteCount: AttachmentDraftStager.fileByteCount(draft.fileURL),
            durationSeconds: draft.durationSeconds,
            waveformSamples: draft.waveformSamples
        ))
        captureHaptics.play(.completed)
    }

    private var isCaptureRecording: Bool {
        if case .recording = captureMachine.phase { return true }
        return false
    }

    private func handleCaptureDragMilestone(
        _ milestone: ComposerCaptureDragMilestone?
    ) {
        guard let milestone else { return }
        switch milestone {
        case .cancelArmed:
            captureHaptics.play(.cancelThresholdEntered)
        case .cancelDisarmed:
            captureHaptics.play(.cancelThresholdExited)
        case .locked:
            captureHaptics.play(.locked)
        }
    }

    private func invalidateVoiceCaptureStart() {
        voiceCaptureStartGeneration &+= 1
        voiceCaptureStartTask?.cancel()
        voiceCaptureStartTask = nil
    }

    private func cancelPendingCapturePress() {
        captureHoldTask?.cancel()
        captureHoldTask = nil
        guard captureMachine.phase == .pressing else { return }
        _ = captureMachine.cancel()
        captureDragState.reset()
    }

    private func reconcileUnexpectedVoiceStop() {
        if let draft = composerVoiceRecorder.consumeCompletedDraft() {
            finishVoiceAfterStart = false
            invalidateVoiceCaptureStart()
            _ = captureMachine.cancel()
            captureDragState.reset()
            installPendingAttachment(PendingFileAttachment(
                kind: .voice, fileURL: draft.fileURL, mimeType: "audio/mp4",
                fileName: draft.fileURL.lastPathComponent,
                byteCount: AttachmentDraftStager.fileByteCount(draft.fileURL),
                durationSeconds: draft.durationSeconds, waveformSamples: draft.waveformSamples
            ))
            return
        }
        guard captureMachine.phase == .recording(.voice),
              let error = composerVoiceRecorder.errorMessage
        else { return }
        finishVoiceAfterStart = false
        invalidateVoiceCaptureStart()
        _ = captureMachine.cancel()
        captureDragState.reset()
        store.presentLocalError(error)
        captureHaptics.play(.failed)
    }

    private func cancelCaptureForInterruption() {
        captureHoldTask?.cancel()
        captureHoldTask = nil
        invalidateVoiceCaptureStart()
        finishVoiceAfterStart = false
        if composerVoiceRecorder.isRecording
            || composerVoiceRecorder.isPreparing
        {
            composerVoiceRecorder.preserveInterruptedRecording()
            reconcileUnexpectedVoiceStop()
        }
        if showsVideoNoteRecorder {
            videoNoteCaptureCommand = .cancel
        }
        _ = captureMachine.cancel()
        captureDragState.reset()
    }

    private var captureAccessibilityLabel: String {
        if captureMachine.phase == .recording(.voice) {
            return copy("Идёт запись голоса", "Recording voice")
        }
        if captureMachine.phase == .recording(.videoNote) {
            return copy("Идёт запись видеокружка", "Recording video message")
        }
        return captureMachine.mode == .voice
            ? copy("Голосовое сообщение", "Voice message")
            : copy("Видеокружок", "Video message")
    }

    private var captureAccessibilityValue: String {
        if captureMachine.phase == .recording(.voice) {
            return Self.captureDuration(composerVoiceRecorder.elapsedSeconds)
                + ", "
                + (isCaptureLocked
                    ? copy("запись зафиксирована", "recording locked")
                    : copy("идёт запись", "recording"))
        }
        return captureMachine.mode == .voice
            ? copy("Выбран режим голоса", "Voice mode selected")
            : copy("Выбран режим видеокружка", "Video mode selected")
    }

    private var captureAccessibilityHint: String {
        if isCaptureRecording {
            return copy(
                "Отпустите, чтобы завершить; влево — отмена; вверх — фиксация",
                "Release to finish; left to cancel; up to lock"
            )
        }
        return copy(
            "Нажмите для смены режима, удерживайте для записи",
            "Tap to switch mode, hold to record"
        )
    }

    private static func captureDuration(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var canSendComposerContent: Bool {
        guard !isImportingAttachment else { return false }
        if pendingAttachment != nil {
            return !store.isPreparingSend
                && !store.isRevoked
                && attachmentPreparation.attachmentID == nil
                && store.sendPolicy.allowsPlaintext
                && !store.isDraftOverLimit
        }
        return store.canSend
    }

    private func messagePreview(_ message: Message) -> String {
        switch message.content {
        case let .text(text), let .system(text): text
        case let .media(caption, attachments):
            caption?.isEmpty == false
                ? caption!
                : attachments.first?.fileName ?? copy("Медиа", "Media")
        case .deleted: copy("Сообщение удалено", "Message deleted")
        case .unsupported: copy("Сообщение", "Message")
        }
    }

    private func sendComposerContent() {
        composerInputCommitter.commit()
        if pendingAttachment != nil,
           store.isSavingComposerMediaDraft || store.isRestoringComposerMediaDraft {
            guard attachmentSendTask == nil else { return }
            attachmentSendTask = Task { @MainActor in
                let ready = await store.awaitComposerMediaDraftPersistence()
                attachmentSendTask = nil
                guard ready, !Task.isCancelled, isConversationPresented else { return }
                sendComposerContent()
            }
            return
        }
        guard canSendComposerContent else { return }
        messageHaptics.play(.messageSent)
        guard let pendingAttachment else {
            store.send()
            return
        }
        isSendingAttachmentBatch = !queuedComposerAttachments.isEmpty
        let draft = MessagingFileAttachmentDraft(
            kind: pendingAttachment.kind,
            localFileURL: pendingAttachment.fileURL,
            mimeType: pendingAttachment.mimeType,
            fileName: pendingAttachment.fileName,
            caption: store.draft,
            width: pendingAttachment.width,
            height: pendingAttachment.height,
            durationSeconds: pendingAttachment.durationSeconds,
            waveformSamples: pendingAttachment.waveformSamples
        )
        let attachmentID = pendingAttachment.id
        let sentComposerDraftID = composerMediaDraftID
        let remainingAfterSend = queuedComposerAttachments
        guard attachmentPreparation.begin(attachmentID) else { return }
        store.sendComposerAttachment(.file(draft)) { outcome in
            if outcome == .enqueued {
                if remainingAfterSend.isEmpty {
                    store.clearComposerMediaDraft(id: sentComposerDraftID)
                }
            }
            let disposition = attachmentPreparation.resolve(
                outcome,
                attachmentID: attachmentID,
                currentAttachmentID: self.pendingAttachment?.id,
                isPresented: isConversationPresented
            )
            if disposition == .finishComposer
                || (outcome == .cancelled
                    && self.pendingAttachment?.id == attachmentID)
            {
                self.pendingAttachment = queuedComposerAttachments.isEmpty
                    ? nil : queuedComposerAttachments.removeFirst()
                if outcome == .enqueued, self.pendingAttachment != nil {
                    persistComposerAttachments()
                }
                if outcome == .enqueued, isSendingAttachmentBatch, self.pendingAttachment != nil {
                    Task { @MainActor in
                        await Task.yield()
                        guard isConversationPresented, !store.isRevoked else {
                            isSendingAttachmentBatch = false
                            return
                        }
                        sendComposerContent()
                    }
                } else {
                    isSendingAttachmentBatch = false
                }
            }
            if outcome != .enqueued { isSendingAttachmentBatch = false }
            return disposition
        }
    }

    private func installPreviewAttachmentIfRequested() {
#if DEBUG && targetEnvironment(simulator)
        guard !hasInstalledPreviewAttachment, pendingAttachment == nil,
              store.phase == .ready || store.phase == .empty
        else { return }
        hasInstalledPreviewAttachment = true
        do {
            guard let attachment = try SelectedAttachmentPreviewFixture.makeIfRequested() else {
                return
            }
            installPendingAttachment(attachment)
            store.draft = "Подпись к вложению"
        } catch {
            store.presentLocalError(AttachmentDraftStager.errorCopy(error))
        }
#endif
    }

    private func inspectPendingAttachment() {
        guard let pendingAttachment,
              !attachmentPreparation.owns(pendingAttachment.id)
        else { return }
        isComposerFocused = false
        mediaPlaybackCoordinator.stopAll()
        inspectedAttachment = pendingAttachment
    }

    private func discardPendingAttachment() {
        guard let pendingAttachment else { return }
        attachmentPreparation.selectionRemoved(
            pendingAttachment.id,
            conversationClosed: !isConversationPresented
        )
        self.pendingAttachment = queuedComposerAttachments.isEmpty
            ? nil : queuedComposerAttachments.removeFirst()
        if !attachmentPreparation.owns(pendingAttachment.id) {
            AttachmentDraftStager.discard(pendingAttachment)
        }
        if isConversationPresented { persistComposerAttachments() }
    }

    private func discardAllComposerAttachments() {
        isSendingAttachmentBatch = false
        for attachment in queuedComposerAttachments { AttachmentDraftStager.discard(attachment) }
        queuedComposerAttachments = []
        discardPendingAttachment()
    }

    private func replaceComposerQueue(_ attachments: [PendingFileAttachment]) {
        let retained = Set(attachments.map { $0.fileURL.standardizedFileURL })
        for old in ([pendingAttachment].compactMap { $0 } + queuedComposerAttachments)
            where !retained.contains(old.fileURL.standardizedFileURL)
                && !attachmentPreparation.owns(old.id) {
            AttachmentDraftStager.discard(old)
        }
        store.composerAttachmentSelectionDidChange()
        pendingAttachment = attachments.first
        queuedComposerAttachments = Array(attachments.dropFirst())
        persistComposerAttachments()
    }

    private func installPendingAttachment(_ attachment: PendingFileAttachment) {
        for queued in queuedComposerAttachments { AttachmentDraftStager.discard(queued) }
        queuedComposerAttachments = []
        store.composerAttachmentSelectionDidChange()
        attachmentPreparation.selectionReplaced()
        if let current = pendingAttachment,
           !attachmentPreparation.owns(current.id),
           current.fileURL.standardizedFileURL
            != attachment.fileURL.standardizedFileURL
        {
            AttachmentDraftStager.discard(current)
        }
        pendingAttachment = attachment
        persistComposerAttachments()
    }

    private func restoreComposerAttachments() {
        guard pendingAttachment == nil, !store.isPreparingSend else { return }
        let generation = composerMediaGeneration
        store.restoreComposerMediaDraft { saved in
            guard let saved, isConversationPresented, !store.isRevoked,
                  composerMediaGeneration == generation, pendingAttachment == nil else { return }
            composerMediaDraftID = saved.id
            let items = saved.attachments.map(Self.pendingComposerAttachment)
            pendingAttachment = items.first
            queuedComposerAttachments = Array(items.dropFirst())
        }
    }

    private func persistComposerAttachments(_ explicitItems: [PendingFileAttachment]? = nil,
                                           excludingPreparing: Bool = false) {
        guard store.supportsComposerMediaDraftPersistence, !store.isRevoked else { return }
        let items = (explicitItems ?? ([pendingAttachment].compactMap { $0 } + queuedComposerAttachments))
            .filter { !excludingPreparing || !attachmentPreparation.owns($0.id) }
        let generation = UUID()
        composerMediaGeneration = generation
        guard !items.isEmpty else {
            store.clearComposerMediaDraft(id: composerMediaDraftID)
            return
        }
        let id = UUID()
        composerMediaDraftID = id
        let snapshot = items.enumerated().map { index, item in
            MessagingFileAttachmentDraft(
                kind: item.kind, localFileURL: item.fileURL, mimeType: item.mimeType,
                fileName: item.fileName, caption: index == 0 ? store.draft : "",
                width: item.width, height: item.height, durationSeconds: item.durationSeconds,
                waveformSamples: item.waveformSamples
            )
        }
        store.persistComposerMediaDraft(snapshot, id: id) { saved in
            guard let saved, isConversationPresented, !store.isRevoked,
                  composerMediaGeneration == generation, !store.isPreparingSend else { return }
            let restored = saved.attachments.map(Self.pendingComposerAttachment)
            pendingAttachment = restored.first
            queuedComposerAttachments = Array(restored.dropFirst())
            for old in items { AttachmentDraftStager.discard(old) }
        }
    }

    private static func pendingComposerAttachment(_ draft: MessagingFileAttachmentDraft) -> PendingFileAttachment {
        PendingFileAttachment(kind: draft.kind, fileURL: draft.localFileURL,
                              mimeType: draft.mimeType, fileName: draft.fileName,
                              byteCount: AttachmentDraftStager.fileByteCount(draft.localFileURL),
                              width: draft.width, height: draft.height,
                              durationSeconds: draft.durationSeconds, waveformSamples: draft.waveformSamples)
    }

    private func accessibilityToggleCapture() {
        switch captureMachine.phase {
        case .recording:
            handleCaptureEffect(captureMachine.pressEnded())
        case .idle:
            captureMachine.pressBegan()
            handleCaptureEffect(captureMachine.holdRecognized(
                sendPolicy: store.sendPolicy,
                capabilities: capabilities
            ))
        case .pressing:
            handleCaptureEffect(captureMachine.holdRecognized(
                sendPolicy: store.sendPolicy,
                capabilities: capabilities
            ))
        }
    }

#if canImport(PhotosUI)
    @MainActor
    private func importPhotos(_ selections: [PhotosPickerItem]) async {
        isImportingAttachment = true
        var staged: [PendingFileAttachment] = []
        defer {
            for unclaimed in staged { AttachmentDraftStager.discard(unclaimed) }
            isImportingAttachment = false
        }
        do {
            for selection in selections.prefix(10) {
                try Task.checkCancellation()
                guard let transfer = try await selection.loadTransferable(type: StagedPhotoPickerAttachment.self)
                else { throw AttachmentImportError.unreadable }
                staged.append(transfer.draft)
                try Task.checkCancellation()
            }
            guard isConversationPresented, !store.isRevoked else { return }
            replaceComposerQueue(staged)
            staged = []
        } catch {
            guard !Task.isCancelled else { return }
            store.presentLocalError(AttachmentDraftStager.errorCopy(error))
        }
    }

    @MainActor
    private func importPhoto(_ selection: PhotosPickerItem) async {
        isImportingAttachment = true
        var unclaimedDraft: PendingFileAttachment?
        defer {
            if let unclaimedDraft {
                AttachmentDraftStager.discard(unclaimedDraft)
            }
            isImportingAttachment = false
            photoSelection = nil
        }
        do {
            guard let transfer = try await selection.loadTransferable(
                type: StagedPhotoPickerAttachment.self
            ) else {
                throw AttachmentImportError.unreadable
            }
            let staged = transfer.draft
            unclaimedDraft = staged
            try Task.checkCancellation()
            installPendingAttachment(staged)
            unclaimedDraft = nil
        } catch {
            guard !Task.isCancelled else { return }
            store.presentLocalError(AttachmentDraftStager.errorCopy(error))
        }
    }
#endif

    private func importDocument(_ result: Result<[URL], any Error>) {
        guard case let .success(urls) = result, let source = urls.first else {
            if case let .failure(error) = result {
                store.presentLocalError(AttachmentDraftStager.errorCopy(error))
            }
            return
        }
        isImportingAttachment = true
        attachmentImportTask?.cancel()
        attachmentImportTask = Task { @MainActor in
            var unclaimedDraft: PendingFileAttachment?
            defer {
                if let unclaimedDraft {
                    AttachmentDraftStager.discard(unclaimedDraft)
                }
                isImportingAttachment = false
            }
            do {
                let staged = try await Task.detached(
                    priority: .userInitiated
                ) {
                    try AttachmentDraftStager.stageDocument(from: source)
                }.value
                unclaimedDraft = staged
                try Task.checkCancellation()
                installPendingAttachment(staged)
                unclaimedDraft = nil
            } catch {
                guard !Task.isCancelled else { return }
                store.presentLocalError(AttachmentDraftStager.errorCopy(error))
            }
        }
    }

    private var sendPolicyCopy: String {
        switch store.sendPolicy {
        case .allowed:
            ""
        case .secretRequiresE2EE:
            copy(
                "Отправка в этом секретном чате сейчас недоступна",
                "Sending in this secret chat is currently unavailable"
            )
        case .channelRoleRequired:
            copy(
                "Публиковать в этом канале может только владелец или администратор.",
                "Only an owner or administrator can post in this channel."
            )
        case .unverifiedChatKind:
            copy(
                "Тип этого чата не подтверждён сервером. Отправка недоступна.",
                "This chat type is not verified by the server. Sending is unavailable."
            )
        case .groupMembershipRequired:
            copy(
                "Ваша роль в группе не подтверждает право отправки.",
                "Your group role does not currently allow sending."
            )
        }
    }

    private var sendPolicySystemImage: String {
        switch store.sendPolicy {
        case .allowed:
            "checkmark.shield.fill"
        case .secretRequiresE2EE:
            "lock.shield.fill"
        case .channelRoleRequired:
            "person.badge.key.fill"
        case .unverifiedChatKind:
            "exclamationmark.shield.fill"
        case .groupMembershipRequired:
            "person.crop.circle.badge.exclamationmark"
        }
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? ru : en
    }
}

enum ConversationEmptyStatePresentation {
    static func isSavedMessages(
        chatKind: ChatKind,
        title: String
    ) -> Bool {
        if chatKind == .saved { return true }
        let normalizedTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: nil
            )
            .lowercased()
        return [
            "saved messages",
            "saved message",
            "избранное",
            "сохраненные сообщения",
            "сохранённые сообщения",
        ].contains(normalizedTitle)
    }
}

private struct ConversationWallpaper: View {
    let accountID: String?

    var body: some View {
        // Aspect-fill images may report a size wider than their proposal.
        // Keep the decorative artwork out of the conversation's size choice.
        GeometryReader { geometry in
            NexusLiveChatBackground(accountID: accountID)
                .frame(
                    width: geometry.size.width,
                    height: geometry.size.height
                )
                .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea()
    }
}

/// Reconstructs the exact affine radial paint bases exported for Figma node
/// `6802:20408`. A regular SwiftUI `RadialGradient` is circular and cannot
/// represent these independently oriented handles.
private struct FigmaConversationBackground: View {
    var body: some View {
        ZStack {
            Color(
                red: 0.5725490451,
                green: 0.7176470757,
                blue: 0.5333333611
            )

            FigmaAffineRadialGradient(
                center: CGPoint(x: 0, y: 0),
                firstHandle: CGPoint(x: 0.1306666712, y: 0.6465517311),
                secondHandle: CGPoint(x: -0.6412527838, y: 0.0276402066),
                color: Color(
                    red: 0.8392156959,
                    green: 0.8470588326,
                    blue: 0.5882353187
                )
            )
            .blendMode(.lighten)

            FigmaAffineRadialGradient(
                center: CGPoint(x: 0.9999998666, y: 0.9999998739),
                firstHandle: CGPoint(x: 0.9999999531, y: 0.3516009429),
                secondHandle: CGPoint(x: 1.5774577327, y: 0.9999998903),
                color: Color(
                    red: 0.8588235378,
                    green: 0.8666666746,
                    blue: 0.7450980544
                )
            )

            FigmaAffineRadialGradient(
                center: CGPoint(x: 0.0000001434, y: 0.9999999541),
                firstHandle: CGPoint(x: 0.4986666832, y: 0.4729064085),
                secondHandle: CGPoint(x: 0.4694245979, y: 1.0947193092),
                color: Color(
                    red: 0.4705882370,
                    green: 0.6392157078,
                    blue: 0.5372549295
                )
            )
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct FigmaAffineRadialGradient: View {
    let center: CGPoint
    let firstHandle: CGPoint
    let secondHandle: CGPoint
    let color: Color

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: true) { context, size in
            let origin = CGPoint(
                x: center.x * size.width,
                y: center.y * size.height
            )
            let firstAxis = CGVector(
                dx: (firstHandle.x - center.x) * size.width,
                dy: (firstHandle.y - center.y) * size.height
            )
            let secondAxis = CGVector(
                dx: (secondHandle.x - center.x) * size.width,
                dy: (secondHandle.y - center.y) * size.height
            )
            var transformed = context
            transformed.concatenate(CGAffineTransform(
                a: firstAxis.dx,
                b: firstAxis.dy,
                c: secondAxis.dx,
                d: secondAxis.dy,
                tx: origin.x,
                ty: origin.y
            ))
            transformed.fill(
                Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: color, location: 0),
                        .init(color: color.opacity(0), location: 1),
                    ]),
                    center: .zero,
                    startRadius: 0,
                    endRadius: 1
                )
            )
        }
        .allowsHitTesting(false)
    }
}

private struct ConversationLiveSubtitle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let subtitle: String

    private var kind: ConversationLiveStatusKind {
        ConversationLiveStatusPolicy.kind(for: subtitle)
    }

    private var baseText: String {
        guard kind == .typing || kind == .recordingVoice else {
            return subtitle
        }
        return subtitle.trimmingCharacters(
            in: CharacterSet(charactersIn: " .…")
        )
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(baseText)

            switch kind {
            case .typing:
                ConversationTypingDots(reduceMotion: reduceMotion)
            case .recordingVoice:
                ConversationRecordingWave(reduceMotion: reduceMotion)
            case .regular, .online:
                EmptyView()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subtitle)
    }
}

private struct ConversationTypingDots: View {
    let reduceMotion: Bool

    var body: some View {
        Group {
            if reduceMotion {
                dots(activeIndex: nil)
            } else {
                PhaseAnimator([0, 1, 2]) { index in
                    dots(activeIndex: index)
                } animation: { _ in
                    .easeInOut(duration: 0.30)
                }
            }
        }
        .frame(width: 18, height: 10)
        .accessibilityHidden(true)
    }

    private func dots(activeIndex: Int?) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(NexusColor.electricBlue)
                    .frame(width: 3, height: 3)
                    .offset(y: activeIndex == index ? -2 : 0)
                    .opacity(activeIndex == nil || activeIndex == index
                        ? 1 : 0.46)
            }
        }
    }
}

private struct ConversationRecordingWave: View {
    let reduceMotion: Bool

    var body: some View {
        Group {
            if reduceMotion {
                bars(expanded: false)
            } else {
                PhaseAnimator([false, true]) { expanded in
                    bars(expanded: expanded)
                } animation: { _ in
                    .easeInOut(duration: 0.44)
                }
            }
        }
        .frame(width: 19, height: 10)
        .accessibilityHidden(true)
    }

    private func bars(expanded: Bool) -> some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule(style: .continuous)
                    .fill(NexusColor.electricBlue)
                    .frame(
                        width: 2,
                        height: barHeight(
                            at: index,
                            expanded: expanded
                        )
                    )
            }
        }
    }

    private func barHeight(at index: Int, expanded: Bool) -> CGFloat {
        let compact: [CGFloat] = [4, 7, 5, 8]
        let tall: [CGFloat] = [8, 4, 9, 5]
        return (expanded ? tall : compact)[index]
    }
}

private struct ConversationDateSeparator: View {
    @Environment(\.locale) private var locale
    let date: Date
    let copy: (String, String) -> String

    var body: some View {
        NexusLiquidCapsule {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(NexusColor.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .frame(minHeight: 28)
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
    }

    private var label: String {
        if Calendar.current.isDateInToday(date) {
            return copy("Сегодня", "Today")
        }
        if Calendar.current.isDateInYesterday(date) {
            return copy("Вчера", "Yesterday")
        }
        return date.formatted(.dateTime.day().month(.wide).locale(locale))
    }
}

private struct ConversationUnreadSeparator: View {
    let count: Int
    let copy: (String, String) -> String

    var body: some View {
        HStack(spacing: 10) {
            separatorLine
            NexusLiquidCapsule {
                Text(copy("Непрочитанные · \(count)", "Unread · \(count)"))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(NexusColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
            }
            .layoutPriority(1)
            separatorLine
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("conversation-unread-separator")
    }

    private var separatorLine: some View {
        Capsule(style: .continuous)
            .fill(NexusColor.textSecondary.opacity(0.25))
            .frame(maxWidth: .infinity)
            .frame(height: 1)
    }
}

/// SwiftUI can ask an `HStack` child for its unconstrained ideal width before
/// it distributes the real row width. A flexible frame only clamps the
/// reported size in that pass, allowing text and backgrounds to paint outside
/// the frame. This layout gives message content a finite proposal up front, so
/// wrapping, media sizing, the bubble shape and its footer all share one width.
private struct MessageWidthCappedLayout: Layout {
    let maximumWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let proposedWidth = min(
            maximumWidth,
            max(1, proposal.width ?? maximumWidth)
        )
        let size = subview.sizeThatFits(ProposedViewSize(
            width: proposedWidth,
            height: proposal.height
        ))
        return CGSize(
            width: min(size.width, proposedWidth),
            height: size.height
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(
                width: bounds.width,
                height: bounds.height
            )
        )
    }
}

private struct MessageBubble: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: MessagingStore
    let message: Message
    let conversationTitle: String
    let senderPresentation: MessageSenderPresentation?
    let showsSenderIdentity: Bool
    let metadata: MessageActionMetadata
    let beginsGroup: Bool
    let showsSenderNameInGroup: Bool
    let showsAvatarInGroup: Bool
    let showsTail: Bool
    let replyPreview: String?
    let replyAuthor: String?
    let replyThumbnailURL: URL?
    let replyCanOpen: Bool
    let isHighlighted: Bool
    let isContextPresented: Bool
    let canReply: Bool
    let canEdit: Bool
    let canReact: Bool
    let canPin: Bool
    let canForward: Bool
    let exportPayload: MessageExportPayload?
    let isActionPending: Bool
    let copy: (String, String) -> String
    let retry: () -> Void
    let openReply: () -> Void
    let reply: () -> Void
    let edit: () -> Void
    let react: (String) -> Void
    let togglePin: () -> Void
    let forward: () -> Void
    let delete: () -> Void
    let presentContext: () -> Void
    let reactionBurstEmoji: String?
    let reactionBurstGeneration: UInt64

    @State private var isPressingForContext = false
    @State private var haptics = MessageInteractionHapticEngine()

    private var reactions: [MessageReaction] { metadata.reactions }

    var body: some View {
        VStack(spacing: reactions.isEmpty ? 0 : -16) {
            HStack(
                alignment: .bottom,
                spacing: NexusConversationMetric.messageBubbleSpacing
            ) {
                if messageSupportsSenderIdentity {
                    senderAvatar
                        .opacity(showsAvatarInGroup ? 1 : 0)
                        .accessibilityHidden(!showsAvatarInGroup)
                }
                if message.isOutgoing {
                    Spacer(
                        minLength: NexusConversationMetric
                            .messageOppositeSideMinimumInset
                    )
                }
                messageSurface
                if !message.isOutgoing {
                    Spacer(minLength: messageSupportsSenderIdentity
                        ? NexusConversationMetric.groupIncomingTrailingInset
                        : NexusConversationMetric
                            .messageOppositeSideMinimumInset)
                }
            }

            if !reactions.isEmpty {
                HStack(
                    spacing: NexusConversationMetric.messageBubbleSpacing
                ) {
                    if messageSupportsSenderIdentity {
                        Color.clear
                            .frame(
                                width: NexusConversationMetric
                                    .groupSenderAvatarSize
                            )
                            .accessibilityHidden(true)
                    }
                    if message.isOutgoing {
                        Spacer(
                            minLength: NexusConversationMetric
                                .messageOppositeSideMinimumInset
                        )
                    }
                    ReactionBar(
                        reactions: reactions,
                        isOutgoing: message.isOutgoing,
                        isToggleEnabled: canReact,
                        palette: reactionBarPalette,
                        onToggle: { reaction in
                            guard canReact else { return }
                            react(reaction.emoji)
                        },
                        onLongPress: { _ in presentContext() },
                        burstEmoji: reactionBurstEmoji,
                        burstGeneration: reactionBurstGeneration
                    )
                    .frame(
                        maxWidth:
                            NexusConversationMetric.messageMaximumWidth
                    )
                    if !message.isOutgoing {
                        Spacer(minLength: messageSupportsSenderIdentity
                            ? NexusConversationMetric
                                .groupIncomingTrailingInset
                            : NexusConversationMetric
                                .messageOppositeSideMinimumInset)
                    }
                }
            }
        }
        .padding(
            .leading,
            messageSupportsSenderIdentity
                ? NexusConversationMetric.groupSenderLeadingInset
                : 0
        )
        .frame(
            maxWidth: .infinity,
            alignment: message.isOutgoing ? .trailing : .leading
        )
        .animation(messageMotion, value: reactions)
        .animation(messageMotion, value: message.deliveryState.rawValue)
        .animation(messageMotion, value: isActionPending)
        .nexusLifted(
            isPressingForContext || isContextPresented,
            scale: 1.014,
            offset: -3
        )
        .onLongPressGesture(
            minimumDuration: 0.32,
            maximumDistance: 18,
            perform: {
                isPressingForContext = false
                haptics.play(.contextOpened)
                presentContext()
            },
            onPressingChanged: { isPressing in
                isPressingForContext = isPressing
            }
        )
        .accessibilityAction(
            named: Text(copy("Действия сообщения", "Message actions")),
            presentContext
        )
        .environment(\.nexusAudioPlaybackDestination, NexusAudioPlaybackDestination(
            accountID: message.accountID,
            chatID: message.chatID,
            messageID: message.messageID,
            clientMessageID: message.clientMessageID,
            chatTitle: conversationTitle
        ))
        .environment(\.conversationAudioPlaylist, { session, item in
            ConversationAudioPlaylist.configure(session: session, store: store, startingAt: item)
        })
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var messageSurface: some View {
        if let videoNote = standaloneVideoNoteAttachment {
            standaloneVideoNote(videoNote)
                .environment(\.nexusMessageIsOutgoing, message.isOutgoing)
        } else if let sticker = standaloneStickerAttachment {
            standaloneSticker(sticker)
                .environment(\.nexusMessageIsOutgoing, message.isOutgoing)
        } else {
            regularMessageSurface
                .offset(
                    x: message.isOutgoing
                        ? -NexusConversationMetric
                            .messageRegularSurfaceEdgeOffset
                        : NexusConversationMetric
                            .messageRegularSurfaceEdgeOffset
                )
        }
    }

    private var regularMessageSurface: some View {
        MessageWidthCappedLayout(
            maximumWidth: NexusConversationMetric.messageMaximumWidth
                - regularSurfaceLeadingInset
                - regularSurfaceTrailingInset
        ) {
            VStack(alignment: .leading, spacing: 4) {
                if messageSupportsSenderIdentity,
                   showsSenderNameInGroup
                {
                    senderIdentity
                }
                if metadata.isForwarded {
                    ForwardedMessageHeader(
                        prefix: copy(
                            "Пересланное сообщение",
                            "Forwarded message"
                        ),
                        accentColor: palette.replyAccent,
                        secondaryColor: palette.secondaryText
                    )
                }
                if let replyPreview {
                    ReplyPreviewView(
                        author: replyAuthor ?? copy("Ответ", "Reply"),
                        preview: replyPreview,
                        thumbnailURL: replyThumbnailURL,
                        accentColor: palette.replyAccent,
                        authorColor: palette.replyAccent,
                        textColor: palette.secondaryText,
                        thumbnailPlaceholderColor:
                            palette.reactionBackground,
                        thumbnailIconColor: palette.secondaryText,
                        backgroundColor:
                            palette.replyBackground(for: messageDirection),
                        accessibilityHint: copy(
                            "Открыть исходное сообщение",
                            "Open original message"
                        ),
                        onTap: replyCanOpen ? openReply : nil
                    )
                }
                messageContentAndFooter
            }
        }
        .environment(\.nexusMessageIsOutgoing, message.isOutgoing)
        .padding(.leading, regularSurfaceLeadingInset)
        .padding(.trailing, regularSurfaceTrailingInset)
        .padding(.top, regularSurfaceTopInset)
        .padding(.bottom, regularSurfaceBottomInset)
        .background { bubbleBackground }
        .clipShape(bubbleShape)
        .overlay {
            if isHighlighted {
                bubbleShape
                    .fill(palette.accent.opacity(0.13))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            bubbleShape.stroke(
                palette.separatorBackground,
                lineWidth: 0.5
            )
        }
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.12 : 0.065),
            radius: 1,
            x: 0,
            y: 1
        )
        .animation(messageMotion, value: isHighlighted)
        .overlay(alignment: .bottomLeading) {
            if isActionPending {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.mini)
                    .padding(5)
                    .background(.ultraThinMaterial, in: Circle())
                    .offset(y: 13)
            }
        }
    }

    private var standaloneVideoNoteAttachment: MediaAttachment? {
        guard metadata.structuredContent == nil,
              !metadata.isForwarded,
              replyPreview == nil,
              let attachment = ConversationPresentation
                .standaloneCircularVideoNote(in: message.content)
        else { return nil }
        return attachment
    }

    private var usesEdgeToEdgeMedia: Bool {
        guard metadata.structuredContent == nil,
              !metadata.isForwarded,
              replyPreview == nil,
              !showsSenderNameInGroup,
              case let .media(_, attachments) = message.content,
              !attachments.isEmpty
        else { return false }

        return attachments.allSatisfy {
            !$0.isProtected
                && !$0.isViewOnce
                && [.photo, .video, .videoNote, .gif].contains($0.kind)
        }
    }

    private var regularSurfaceHorizontalInset: CGFloat {
        usesEdgeToEdgeMedia
            ? 3
            : NexusConversationMetric.messageContentHorizontalInset
    }

    private var regularSurfaceLeadingInset: CGFloat {
        regularSurfaceHorizontalInset
            + (!message.isOutgoing && showsTail
                ? NexusMessageMetrics.tailWidth
                : 0)
    }

    private var regularSurfaceTrailingInset: CGFloat {
        regularSurfaceHorizontalInset
            + (message.isOutgoing && showsTail
                ? NexusMessageMetrics.tailWidth
                : 0)
    }

    private var regularSurfaceTopInset: CGFloat {
        usesEdgeToEdgeMedia
            ? 3
            : NexusConversationMetric.messageContentTopInset
    }

    private var regularSurfaceBottomInset: CGFloat {
        usesEdgeToEdgeMedia
            ? 4
            : NexusConversationMetric.messageContentBottomInset
    }

    private var standaloneStickerAttachment: MediaAttachment? {
        guard metadata.structuredContent == nil,
              !metadata.isForwarded,
              replyPreview == nil,
              let attachment = ConversationPresentation
                .standaloneSticker(in: message.content)
        else { return nil }
        return attachment
    }

    private var videoNoteLayout: ConversationCircularVideoNoteLayout {
        ConversationPresentation.circularVideoNoteLayout(
            containerWidth: NexusConversationMetric.referenceWidth,
            isOutgoing: message.isOutgoing
        )
    }

    private func standaloneVideoNote(
        _ attachment: MediaAttachment
    ) -> some View {
        ZStack {
            // Keeps the video-note silhouette stable while the real backend
            // media resource is being resolved. MediaMessageContent still owns
            // preparation, retry and playback; this is presentation only.
            Circle()
                .fill(colorScheme == .dark
                    ? Color.black.opacity(0.28)
                    : Color.primary.opacity(0.06))

            MediaMessageContent(
                store: store,
                caption: nil,
                attachments: [attachment],
                viewerTitle: conversationTitle,
                messageDate: message.createdAt,
                canDelete: message.messageID != nil,
                delete: delete,
                copy: copy
            )
        }
        .frame(
            width: videoNoteLayout.diameter,
            height: videoNoteLayout.diameter
        )
        .clipShape(Circle())
        .overlay {
            Circle().stroke(Color.white.opacity(0.86), lineWidth: 1)
        }
        .overlay(alignment: .bottomLeading) {
            videoNoteDurationBadge(attachment.duration)
                .offset(x: message.isOutgoing ? 2 : 20, y: 1)
        }
        .overlay(alignment: .bottomTrailing) {
            videoNoteFooter
                .offset(x: message.isOutgoing ? -2 : -20, y: 1)
        }
        .overlay(alignment: .bottomLeading) {
            if isActionPending {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.mini)
                    .tint(.white)
                    .padding(5)
                    .background(Color.black.opacity(0.58), in: Circle())
                    .offset(x: 2, y: -24)
            }
        }
        .contentShape(Circle())
        // Standard bubbles begin two points from the screen edge. The circular
        // media reference begins at eight, so its renderer owns six more.
        .padding(
            .horizontal,
            max(
                0,
                videoNoteLayout.edgeInset
                    - NexusConversationMetric.messageHorizontalInset
            )
        )
    }

    private func standaloneSticker(
        _ attachment: MediaAttachment
    ) -> some View {
        MediaMessageContent(
            store: store,
            caption: nil,
            attachments: [attachment],
            viewerTitle: conversationTitle,
            messageDate: message.createdAt,
            canDelete: message.messageID != nil,
            delete: delete,
            copy: copy
        )
        .frame(width: 184, height: 184)
        .overlay(alignment: .bottomTrailing) {
            videoNoteFooter
                .offset(x: -2, y: -2)
        }
        .overlay(alignment: .bottomLeading) {
            if isActionPending {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.mini)
                    .tint(.white)
                    .padding(5)
                    .background(Color.black.opacity(0.58), in: Circle())
                    .offset(x: 2, y: -2)
            }
        }
        .contentShape(Rectangle())
        .padding(
            .horizontal,
            max(
                0,
                ConversationPresentation.circularVideoNoteLayout(
                    containerWidth: NexusConversationMetric.referenceWidth,
                    isOutgoing: message.isOutgoing
                ).edgeInset - NexusConversationMetric.messageHorizontalInset
            )
        )
    }

    private func videoNoteDurationBadge(_ duration: Duration?) -> some View {
        HStack(spacing: 3) {
            Text(videoNoteDuration(duration))
                .monospacedDigit()
            Circle()
                .fill(Color.white.opacity(0.86))
                .frame(width: 3, height: 3)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 5)
        .frame(height: 17)
        .background(Color.black.opacity(0.40), in: Capsule())
        .accessibilityLabel(copy(
            "Длительность " + videoNoteDuration(duration),
            "Duration " + videoNoteDuration(duration)
        ))
    }

    private var videoNoteFooter: some View {
        HStack(spacing: 2) {
            Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                .monospacedDigit()
            if message.isOutgoing {
                deliveryState
            }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 5)
        .frame(minHeight: 17)
        .background(Color.black.opacity(0.40), in: Capsule())
    }

    private func videoNoteDuration(_ duration: Duration?) -> String {
        let totalSeconds = max(0, Int(duration?.components.seconds ?? 0))
        return String(
            format: "%d:%02d",
            totalSeconds / 60,
            totalSeconds % 60
        )
    }

    private var senderIdentity: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(senderDisplayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(senderAccent)
                .lineLimit(1)
            if let badge = senderBadge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(senderBadgeAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        senderBadgeAccent.opacity(0.12),
                        in: Capsule()
                    )
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(senderAccessibilityLabel)
    }

    private var senderAvatar: some View {
        ZStack {
            Circle().fill(senderAccent.opacity(0.17))
            NexusRemoteImage(
                url: senderPresentation?.avatarURL,
                targetSize: CGSize(
                    width: NexusConversationMetric.groupSenderAvatarSize,
                    height: NexusConversationMetric.groupSenderAvatarSize
                )
            ) { phase in
                switch phase {
                case let .success(image):
                    image.resizable().scaledToFill()
                case .empty, .failure:
                    Text(senderInitials)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(senderAccent)
                }
            }
        }
        .frame(
            width: NexusConversationMetric.groupSenderAvatarSize,
            height: NexusConversationMetric.groupSenderAvatarSize
        )
        .clipShape(Circle())
        .accessibilityLabel(senderDisplayName)
    }

    private var senderDisplayName: String {
        if let value = senderPresentation?.displayName?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty
        {
            return value
        }
        return copy("Участник", "Member")
    }

    private var senderInitials: String {
        let words = senderDisplayName.split(separator: " ").prefix(2)
        let value = words.compactMap(\.first).map(String.init).joined()
        return value.isEmpty ? "N" : value.uppercased()
    }

    private var senderBadge: String? {
        if let custom = senderPresentation?.customTitle,
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return custom
        }
        switch senderPresentation?.role {
        case .owner: return copy("владелец", "owner")
        case .admin: return copy("админ", "admin")
        default: return nil
        }
    }

    private var senderAccessibilityLabel: String {
        guard let senderBadge else { return senderDisplayName }
        return "\(senderDisplayName), \(senderBadge)"
    }

    private var senderAccent: Color {
        let colors: [Color] = [
            NexusColor.electricBlue,
            Color(red: 0.50, green: 0.34, blue: 0.96),
            Color(red: 0.02, green: 0.58, blue: 0.52),
            Color(red: 0.91, green: 0.39, blue: 0.22),
            Color(red: 0.86, green: 0.28, blue: 0.55),
            Color(red: 0.12, green: 0.56, blue: 0.72),
        ]
        var hash: UInt64 = 1_469_598_103_934_665_603
        for scalar in message.senderID.rawValue.unicodeScalars {
            hash ^= UInt64(scalar.value)
            hash &*= 1_099_511_628_211
        }
        return colors[Int(hash % UInt64(colors.count))]
    }

    private var senderBadgeAccent: Color {
        // Figma's Owner role variant is RGB 203/48/224. Other verified roles
        // use the regular group accent until the API exposes a role color.
        senderPresentation?.role == .owner
            ? Color(red: 203 / 255, green: 48 / 255, blue: 224 / 255)
            : senderAccent
    }

    @ViewBuilder
    private var messageContentAndFooter: some View {
        if case let .text(text) = message.content,
           !metadata.isForwarded,
           replyPreview == nil,
           metadata.structuredContent == nil,
           MessageLinkPresentation.first(in: text) == nil
        {
            MessageTextWithMetadata(text: text) {
                messageText(text)
            } metadata: {
                footer
            }
        } else if usesMediaOverlayFooter {
            content
                .overlay(alignment: .bottomTrailing) {
                    mediaOverlayFooter
                        .padding(6)
                }
        } else {
            content
            footer.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func messageText(_ text: String) -> some View {
        MessageTextAndLinkPreview(
            text: text,
            textColor: messageTextColor,
            accent: palette.accent,
            background: palette.replyBackground(for: messageDirection),
            font: NexusConversationTypography.message
        )
            .lineSpacing(1)
    }

    private var footer: some View {
        HStack(spacing: 2) {
            if metadata.isPinned {
                Image(systemName: "pin.fill")
                    .accessibilityLabel(copy("Закреплено", "Pinned"))
            }
            if message.editedAt != nil {
                Text(copy("изм.", "edited"))
            }
            MessageMetaView(
                timestamp: message.createdAt,
                deliveryState: message.deliveryState,
                isOutgoing: message.isOutgoing,
                timestampColor: footerColor,
                statusColor: footerColor,
                readStatusColor: readReceiptColor,
                errorColor: NexusColor.danger,
                labels: deliveryStatusLabels,
                onRetry: retry
            )
        }
        .font(NexusConversationTypography.metadata)
        .foregroundStyle(footerColor)
        .fixedSize(horizontal: true, vertical: true)
        .padding(.horizontal, usesEdgeToEdgeMedia ? 7 : 0)
    }

    private var mediaOverlayFooter: some View {
        HStack(spacing: 3) {
            if metadata.isPinned {
                Image(systemName: "pin.fill")
                    .accessibilityLabel(copy("Закреплено", "Pinned"))
            }
            if message.editedAt != nil {
                Text(copy("изм.", "edited"))
            }
            MessageMetaView(
                timestamp: message.createdAt,
                deliveryState: message.deliveryState,
                isOutgoing: message.isOutgoing,
                timestampColor: .white,
                statusColor: .white.opacity(0.90),
                readStatusColor: palette.accent,
                errorColor: NexusColor.danger,
                labels: deliveryStatusLabels,
                onRetry: retry
            )
        }
        .font(.caption2)
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .frame(minHeight: 19)
        .background(Color.black.opacity(0.46), in: Capsule())
    }

    private var usesMediaOverlayFooter: Bool {
        guard metadata.structuredContent == nil,
              !metadata.isForwarded,
              replyPreview == nil,
              case let .media(caption, attachments) = message.content,
              caption?.trimmingCharacters(
                in: .whitespacesAndNewlines
              ).isEmpty != false,
              !attachments.isEmpty
        else { return false }

        return attachments.allSatisfy {
            !$0.isProtected
                && !$0.isViewOnce
                && [.photo, .video, .gif].contains($0.kind)
        }
    }

    private var messageTextColor: Color {
        palette.primaryText(for: messageDirection)
    }

    private var footerColor: Color {
        palette.metadataText
    }

    private var outgoingAccent: Color {
        palette.replyAccent
    }

    private var messageMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88)
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        palette.bubble(for: messageDirection)
    }

    private var bubbleShape: NexusMessageBubbleShape {
        NexusMessageBubbleShape(
            direction: messageDirection,
            groupPosition: NexusMessageGroupPosition(
                beginsGroup: beginsGroup,
                endsGroup: showsTail
            ),
            layoutDirection: layoutDirection,
            connectedCornerRadius: 8
        )
    }

    private var messageSupportsSenderIdentity: Bool {
        guard showsSenderIdentity, !message.isOutgoing else { return false }
        switch message.content {
        case .text, .media:
            return true
        case .system, .deleted, .unsupported:
            return false
        }
    }

    private var messageDirection: NexusMessageBubbleDirection {
        message.isOutgoing ? .outgoing : .incoming
    }

    private var palette: NexusMessagePalette {
        .resolved(
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        )
    }

    private var reactionBarPalette: ReactionBarPalette {
        ReactionBarPalette(
            foreground: palette.primaryText(for: messageDirection),
            selectedForeground: palette.accent,
            background: palette.reactionBackground,
            selectedBackground: palette.reactionSelectedBackground,
            border: palette.separatorBackground,
            selectedBorder: palette.accent.opacity(0.36)
        )
    }

    @ViewBuilder
    private var content: some View {
        if let structured = metadata.structuredContent {
            StructuredMessageContent(content: structured, copy: copy)
        } else {
            switch message.content {
            case let .text(text):
                messageText(text)
            case let .system(text):
                Label(text, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(NexusColor.textSecondary)
            case .deleted:
                Label(
                    copy("Сообщение удалено", "Message deleted"),
                    systemImage: "trash"
                )
                .font(.footnote.italic())
                .foregroundStyle(NexusColor.textSecondary)
            case let .unsupported(type):
                unsupported(type)
            case let .media(caption, attachments):
                MediaMessageContent(
                    store: store,
                    caption: caption,
                    attachments: attachments,
                    viewerTitle: conversationTitle,
                    messageDate: message.createdAt,
                    canDelete: message.messageID != nil,
                    delete: delete,
                    copy: copy
                )
            }
        }
    }

    private func unsupported(_ type: String) -> some View {
        Button(action: store.refresh) {
            HStack(spacing: 8) {
                Image(systemName: unsupportedIcon(type))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NexusColor.electricBlue)
                    .frame(width: 28, height: 28)
                    .background(
                        NexusColor.electricBlue.opacity(0.13),
                        in: Circle()
                    )
                Text(unsupportedTitle(type))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(messageTextColor)
                    .lineLimit(1)
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(message.isOutgoing
                        ? outgoingAccent : NexusColor.electricBlue)
            }
        }
        .buttonStyle(.plain)
        .disabled(store.isRefreshing)
        .accessibilityHint(copy(
            "Повторно загружает историю чата",
            "Reloads chat history"
        ))
    }

    private func unsupportedTitle(_ type: String) -> String {
        switch ConversationPresentation.unavailableContentKind(for: type) {
        case .media:
            copy("Медиа", "Media")
        case .audio:
            copy("Аудио", "Audio")
        case .message:
            copy("Сообщение", "Message")
        }
    }

    private func unsupportedIcon(_ type: String) -> String {
        switch ConversationPresentation.unavailableContentKind(for: type) {
        case .media: "photo"
        case .audio: "waveform"
        case .message: "doc.text"
        }
    }

    @ViewBuilder
    private var deliveryState: some View {
        MessageDeliveryStatusView(
            state: message.deliveryState,
            tintColor: footerColor,
            readTintColor: readReceiptColor,
            errorColor: NexusColor.danger,
            labels: deliveryStatusLabels,
            onRetry: retry
        )
    }

    private var deliveryStatusLabels: MessageDeliveryStatusLabels {
        MessageDeliveryStatusLabels(
            pending: copy("В очереди", "Queued"),
            sending: copy("Отправляется", "Sending"),
            sent: copy("Отправлено", "Sent"),
            delivered: copy("Доставлено", "Delivered"),
            read: copy("Прочитано", "Read"),
            retry: copy("Повторить отправку", "Retry send")
        )
    }

    private var readReceiptColor: Color {
        palette.accent
    }
}

private enum MessageContextLayout {
    static let horizontalInset: CGFloat = 16
    static let bottomInset: CGFloat = 34
    static let maximumWidth: CGFloat = 354
    static let quickReactionWidth: CGFloat = 44
}

private struct MessageContextOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    let message: Message
    let sourceFrame: CGRect?
    let metadata: MessageActionMetadata
    let exportPayload: MessageExportPayload?
    let replyPreview: String?
    let canReact: Bool
    let capabilities: NexusMessageContextCapabilities
    let isActionPending: Bool
    let copy: (String, String) -> String
    let dismiss: () -> Void
    let retry: () -> Void
    let reply: () -> Void
    let edit: () -> Void
    let react: (String) -> Void
    let togglePin: () -> Void
    let forward: () -> Void
    let delete: () -> Void
    let select: () -> Void

    @State private var showsExtendedReactions = false
    @State private var measuredPanelHeight: CGFloat = 430
    @State private var showsTextSelection = false
    @State private var haptics = MessageInteractionHapticEngine()

    private let quickReactions = ["👍", "❤️", "🔥", "🥰", "👏", "😁"]
    private let extendedReactions = ["😂", "😮", "😢", "🎉", "🤔", "👋"]

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(
                0,
                geometry.size.width
                    - (MessageContextLayout.horizontalInset * 2)
            )
            let contextWidth = min(
                MessageContextLayout.maximumWidth,
                availableWidth
            )

            ZStack {
                backdrop
                    .ignoresSafeArea()
                    .onTapGesture(perform: dismiss)

                positionedPanel(
                    width: contextWidth,
                    availableHeight: geometry.size.height,
                    globalOriginY: geometry.frame(in: .global).minY
                )
            }
        }
        .animation(
            reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88),
            value: isActionPending
        )
        .animation(
            reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.86),
            value: showsExtendedReactions
        )
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, dismiss)
        .sheet(isPresented: $showsTextSelection) {
            NavigationStack {
                ScrollView {
                    Text(exportPayload?.text ?? "")
                        .font(.body).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
                .navigationTitle(copy("Текст сообщения", "Message text"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(copy("Готово", "Done")) { showsTextSelection = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private func positionedPanel(
        width: CGFloat,
        availableHeight: CGFloat,
        globalOriginY: CGFloat
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize
            || verticalSizeClass == .compact
            || availableHeight < 620
        {
            ScrollView(.vertical) {
                panel(width: width)
                    .frame(
                        maxWidth: .infinity,
                        alignment: message.isOutgoing
                            ? .trailing : .leading
                    )
                    .padding(
                        .horizontal,
                        MessageContextLayout.horizontalInset
                    )
                    .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom)
            .safeAreaPadding(.top, 8)
            .safeAreaPadding(
                .bottom,
                MessageContextLayout.bottomInset
            )
        } else {
            panel(width: width)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: message.isOutgoing
                        ? .topTrailing : .topLeading
                )
                .padding(
                    .horizontal,
                    MessageContextLayout.horizontalInset
                )
                .padding(.top, max(8, min(
                    (sourceFrame.map { $0.minY - globalOriginY }
                        ?? (availableHeight - measuredPanelHeight)) - (canReact ? 59 : 0),
                    availableHeight - measuredPanelHeight - MessageContextLayout.bottomInset
                )))
        }
    }

    private func panel(width: CGFloat) -> some View {
        NexusLiquidContainer(spacing: 7) {
            VStack(
                alignment: message.isOutgoing ? .trailing : .leading,
                spacing: 7
            ) {
                if canReact {
                    reactionStrip(width: width)
                    if showsExtendedReactions {
                        extendedReactionStrip
                            .transition(.opacity.combined(
                                with: .scale(scale: 0.96)
                            ))
                    }
                }
                preview
                    .accessibilityIdentifier("message-context-preview")
                actionMenu
            }
        }
        .frame(
            width: width,
            alignment: message.isOutgoing ? .trailing : .leading
        )
        .background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                    if height > 0 { measuredPanelHeight = height }
                }
            }
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        if reduceTransparency {
            Color.black.opacity(colorScheme == .dark ? 0.82 : 0.58)
        } else {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(colorScheme == .dark ? 0.42 : 0.22))
        }
    }

    private func reactionStrip(width: CGFloat) -> some View {
        NexusLiquidSurface(
            shape: Capsule(style: .continuous),
            isInteractive: true
        ) {
            HStack(spacing: 0) {
                ForEach(
                    Array(quickReactions.prefix(max(1, Int((width - 8) / 44) - 1)).enumerated()),
                    id: \.element
                ) { index, emoji in
                    Button {
                        haptics.play(reactionHapticEvent(for: emoji))
                        react(emoji)
                    } label: {
                        Text(emoji)
                            .font(.system(size: 22))
                            .frame(
                                width: MessageContextLayout.quickReactionWidth,
                                height: NexusControlMetric.minimumTouch
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .disabled(!canReact)
                    .nexusStaggeredEntrance(index: index, offset: 5)
                }
                Button {
                    withAnimation(
                        reduceMotion
                            ? nil
                            : .spring(response: 0.25, dampingFraction: 0.86)
                    ) {
                        showsExtendedReactions.toggle()
                    }
                } label: {
                    Image(systemName: showsExtendedReactions
                        ? "chevron.up" : "chevron.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .frame(
                            width: NexusControlMetric.minimumTouch,
                            height: NexusControlMetric.minimumTouch
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy(
                    showsExtendedReactions
                        ? "Скрыть реакции" : "Показать больше реакций",
                    showsExtendedReactions
                        ? "Hide reactions" : "Show more reactions"
                ))
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .frame(
                maxWidth: .infinity,
                minHeight: NexusControlMetric.regularHeight,
                maxHeight: NexusControlMetric.regularHeight
            )
        }
        .overlay {
            Capsule().stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
        }
        .nexusEntrance(offset: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("message-context-reactions")
    }

    private var extendedReactionStrip: some View {
        NexusLiquidSurface(
            shape: Capsule(style: .continuous),
            isInteractive: true
        ) {
            ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(
                    Array((quickReactions + extendedReactions).enumerated()),
                    id: \.element
                ) { index, emoji in
                    Button {
                        haptics.play(reactionHapticEvent(for: emoji))
                        react(emoji)
                    } label: {
                        Text(emoji)
                            .font(.system(size: 22))
                            .frame(
                                width: NexusControlMetric.minimumTouch,
                                height: NexusControlMetric.minimumTouch
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .disabled(!canReact)
                    .nexusStaggeredEntrance(index: index, offset: 5)
                }
            }
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .frame(
                maxWidth: .infinity,
                minHeight: NexusControlMetric.regularHeight,
                maxHeight: NexusControlMetric.regularHeight
            )
        }
        .overlay {
            Capsule().stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
        }
        .nexusEntrance(offset: 6, delay: 0.025)
        .accessibilityElement(children: .contain)
    }

    private func reactionHapticEvent(
        for emoji: String
    ) -> MessageInteractionHapticEvent {
        guard let reaction = metadata.reactions.first(where: {
            $0.emoji == emoji
        }) else {
            return .reactionAdded
        }
        return MessageInteractionHapticPolicy.reactionToggle(
            for: reaction
        )
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 4) {
            if metadata.isForwarded {
                Label(
                    copy("Пересланное сообщение", "Forwarded message"),
                    systemImage: "arrowshape.turn.up.right.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(previewAccent)
            }
            if let replyPreview {
                HStack(spacing: 6) {
                    Capsule()
                        .fill(previewAccent)
                        .frame(width: 3, height: 26)
                    Text(replyPreview)
                        .font(.caption)
                        .foregroundStyle(previewSecondary)
                        .lineLimit(2)
                }
            }
            if let previewIcon {
                Label { previewMessageText } icon: {
                    Image(systemName: previewIcon).foregroundStyle(previewAccent)
                }
                previewMetadata.frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                MessageTextWithMetadata(text: previewText) {
                    previewMessageText
                } metadata: {
                    previewMetadata
                }
            }
        }
        .padding(
            .leading,
            11 + (message.isOutgoing ? 0 : NexusMessageMetrics.tailWidth)
        )
        .padding(
            .trailing,
            11 + (message.isOutgoing ? NexusMessageMetrics.tailWidth : 0)
        )
        .padding(.vertical, NexusMessageMetrics.contentVerticalPadding)
        .frame(maxWidth: NexusMessageMetrics.maximumBubbleWidth, alignment: .leading)
        .background { previewBackground }
        .clipShape(previewShape)
        .overlay {
            previewShape
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.18), radius: 18, y: 8)
        .nexusEntrance(offset: 9, delay: 0.035)
    }

    private var previewMessageText: some View {
        Text(previewText)
            .font(NexusConversationTypography.message)
            .foregroundStyle(previewPalette.primaryText(for: previewDirection))
            .lineSpacing(1)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 8)
            .multilineTextAlignment(.leading)
    }

    private var previewMetadata: some View {
        HStack(spacing: 2) {
            if metadata.isPinned { Image(systemName: "pin.fill") }
            if message.editedAt != nil { Text(copy("изм.", "edited")) }
            MessageMetaView(
                timestamp: message.createdAt,
                deliveryState: message.deliveryState,
                isOutgoing: message.isOutgoing,
                timestampColor: previewSecondary,
                statusColor: previewSecondary,
                readStatusColor: previewPalette.accent,
                errorColor: NexusColor.danger,
                labels: MessageDeliveryStatusLabels(
                    pending: copy("В очереди", "Queued"),
                    sending: copy("Отправляется", "Sending"),
                    sent: copy("Отправлено", "Sent"),
                    delivered: copy("Доставлено", "Delivered"),
                    read: copy("Прочитано", "Read"),
                    retry: copy("Повторить отправку", "Retry send")
                ),
                onRetry: retry
            )
        }
        .font(.caption2)
        .foregroundStyle(previewSecondary)
    }

    private var actionMenu: some View {
        NexusLiquidSurface(
            shape: RoundedRectangle(
                cornerRadius: NexusRadius.panel,
                style: .continuous
            ),
            isInteractive: true
        ) {
            VStack(spacing: 0) {
                ForEach(capabilities.orderedActions) { action in
                    if action == .select { menuDivider }
                    contextAction(for: action)
                }
                if let exportPayload, !exportPayload.text.isEmpty {
                    menuDivider
                    contextAction(copy("Выделить текст", "Select text"), systemName: "text.cursor") {
                        showsTextSelection = true
                    }
                }
            }
            .padding(.vertical, NexusSpacing.xs)
            .frame(width: 252)
        }
        .overlay {
            RoundedRectangle(
                cornerRadius: NexusRadius.panel,
                style: .continuous
            )
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
        }
        .nexusEntrance(offset: 11, delay: 0.06)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("message-context-action-menu")
    }

    @ViewBuilder
    private func contextAction(
        for kind: NexusMessageContextAction
    ) -> some View {
        switch kind {
        case .reply:
            contextAction(
                copy("Ответить", "Reply"),
                systemName: "arrowshape.turn.up.left",
                action: reply
            )
        case .copy:
#if canImport(UIKit) || canImport(AppKit)
            if let exportPayload {
                contextAction(
                    copy("Скопировать", "Copy"),
                    systemName: "doc.on.doc"
                ) {
                    NativeMessageClipboard.write(exportPayload.text)
                    dismiss()
                }
            }
#endif
        case .edit:
            contextAction(
                copy("Изменить", "Edit"),
                systemName: "square.and.pencil",
                disabled: isActionPending,
                action: edit
            )
        case .pin:
            contextAction(
                metadata.isPinned
                    ? copy("Открепить", "Unpin")
                    : copy("Закрепить", "Pin"),
                systemName: metadata.isPinned ? "pin.slash" : "pin",
                disabled: isActionPending,
                action: togglePin
            )
        case .forward:
            contextAction(
                copy("Переслать", "Forward"),
                systemName: "arrowshape.turn.up.right",
                disabled: isActionPending,
                action: forward
            )
        case .delete:
            contextAction(
                copy("Удалить", "Delete"),
                systemName: "trash",
                isDestructive: true,
                disabled: isActionPending,
                action: delete
            )
        case .select:
            contextAction(
                copy("Выбрать", "Select"),
                systemName: "checkmark.circle",
                action: select
            )
        }
    }

    private func contextAction(
        _ title: String,
        systemName: String,
        isDestructive: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            contextActionLabel(
                title,
                systemName: systemName,
                isDestructive: isDestructive
            )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: disabled
        )
    }

    private func contextActionLabel(
        _ title: String,
        systemName: String,
        isDestructive: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.body)
            Spacer(minLength: 12)
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 24)
        }
        .foregroundStyle(isDestructive ? NexusColor.danger : NexusColor.textPrimary)
        .padding(.horizontal, NexusSpacing.md)
        .frame(minHeight: NexusControlMetric.minimumTouch)
        .contentShape(Rectangle())
    }

    private var menuDivider: some View {
        Divider()
            .padding(.leading, NexusSpacing.md)
    }

    @ViewBuilder
    private var previewBackground: some View {
        Rectangle().fill(previewPalette.bubble(for: previewDirection))
    }

    private var previewPalette: NexusMessagePalette {
        .resolved(colorScheme: colorScheme, contrast: colorSchemeContrast)
    }

    private var previewDirection: NexusMessageBubbleDirection {
        message.isOutgoing ? .outgoing : .incoming
    }

    private var previewAccent: Color { previewPalette.replyAccent }
    private var previewSecondary: Color { previewPalette.metadataText }

    private var previewText: String {
        switch message.content {
        case let .text(text), let .system(text):
            return text
        case let .media(caption, attachments):
            if let caption, !caption.isEmpty { return caption }
            return attachments.first?.fileName
                ?? copy("Медиа", "Media")
        case .deleted:
            return copy("Сообщение удалено", "Message deleted")
        case let .unsupported(type):
            return type
        }
    }

    private var previewShape: NexusMessageBubbleShape {
        NexusMessageBubbleShape(
            direction: message.isOutgoing ? .outgoing : .incoming,
            groupPosition: .single,
            layoutDirection: layoutDirection,
            connectedCornerRadius: 8
        )
    }

    private var previewIcon: String? {
        switch message.content {
        case .text:
            nil
        case .system:
            "info.circle"
        case let .media(_, attachments):
            switch attachments.first?.kind {
            case .photo, .gif, .sticker: "photo"
            case .video, .videoNote: "video"
            case .voice, .audio: "waveform"
            case .document: "doc"
            default: "paperclip"
            }
        case .deleted:
            "trash"
        case .unsupported:
            "lock.doc"
        }
    }
}

private struct SwipeToReplyBubble<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conversationControlGestureRegions) private var controlGestureRegions

    let enabled: Bool
    let reply: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragOffset: CGFloat = 0
    @State private var crossedThreshold = false
    @State private var hasEmittedThresholdHaptic = false
    @State private var haptics = MessageInteractionHapticEngine()
    @GestureState private var gestureStartsInControl: Bool?
    @State private var latchedControlExclusion: Bool?

    var body: some View {
        ZStack(alignment: replyIconAlignment) {
            Image(systemName: "arrowshape.turn.up.left")
                .font(.system(size: 15, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(
                    crossedThreshold
                        ? NexusColor.electricBlue : NexusColor.textPrimary
                )
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle().stroke(
                        Color.primary.opacity(crossedThreshold ? 0.20 : 0.10),
                        lineWidth: 0.6
                    )
                }
                .shadow(color: Color.black.opacity(0.16), radius: 7, y: 3)
                .scaleEffect(0.78 + 0.22 * replyRevealProgress)
                .opacity(replyRevealProgress)
                .rotationEffect(.degrees(
                    reduceMotion ? 0 : -8 * (1 - replyRevealProgress)
                ))
                .animation(
                    reduceMotion
                        ? nil
                        : .spring(response: 0.2, dampingFraction: 0.82),
                    value: crossedThreshold
                )
                .accessibilityHidden(true)
            content()
                .offset(x: dragOffset)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(
                minimumDistance:
                    ConversationSwipeToReplyPolicy.minimumDragDistance,
                coordinateSpace: .global
            )
                .updating($gestureStartsInControl) { value, excluded, _ in
                    if excluded == nil {
                        excluded = controlGestureRegions?.contains(value.startLocation) ?? false
                    }
                }
                .onChanged { value in
                    latchedControlExclusion = gestureStartsInControl
                        ?? controlGestureRegions?.contains(value.startLocation) ?? false
                    guard latchedControlExclusion != true else {
                        dragOffset = 0
                        crossedThreshold = false
                        return
                    }
                    dragOffset = elasticReplyOffset(
                        for: value.translation
                    )
                    let isOverThreshold =
                        ConversationSwipeToReplyPolicy.shouldReply(
                            for: value.translation,
                            isEnabled: enabled
                        )
                    if isOverThreshold, !hasEmittedThresholdHaptic {
                        hasEmittedThresholdHaptic = true
                        haptics.play(.replyTriggered)
                    }
                    crossedThreshold = isOverThreshold
                }
                .onEnded { value in
                    let excluded = latchedControlExclusion
                        ?? controlGestureRegions?.contains(value.startLocation) ?? false
                    defer { latchedControlExclusion = nil }
                    let shouldReply =
                        ConversationSwipeToReplyPolicy.shouldReply(
                            for: value.translation,
                            isEnabled: enabled && !excluded
                        )

                    withAnimation(
                        reduceMotion
                            ? nil
                            : .spring(
                                response: 0.26,
                                dampingFraction: 0.84
                            )
                    ) {
                        dragOffset = 0
                        crossedThreshold = false
                    }
                    hasEmittedThresholdHaptic = false

                    guard enabled,
                          shouldReply
                    else { return }
                    reply()
                }
        )
    }

    private let replyIconAlignment: Alignment = .trailing

    private var replyRevealProgress: CGFloat {
        let distance = max(0, abs(dragOffset) - 8)
        return min(
            1,
            distance / ConversationSwipeToReplyPolicy.triggerDistance
        )
    }

    private func elasticReplyOffset(for translation: CGSize) -> CGFloat {
        let policyOffset = ConversationSwipeToReplyPolicy.dragOffset(
            for: translation,
            isEnabled: enabled
        )
        guard policyOffset < 0 else { return 0 }

        let amount = min(
            abs(translation.width),
            ConversationSwipeToReplyPolicy.maximumOffset * 4
        )
        let trigger = ConversationSwipeToReplyPolicy.triggerDistance
        guard amount > trigger else { return -amount }

        let resisted = trigger + (amount - trigger) * 0.28
        return -min(
            ConversationSwipeToReplyPolicy.maximumOffset,
            resisted
        )
    }

}

private struct ReplyComposerPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var titleFontSize: CGFloat = 13
    @ScaledMetric(relativeTo: .subheadline) private var previewFontSize: CGFloat = 15

    let author: String
    let preview: String
    let thumbnailURL: URL?
    let mediaSystemImage: String?
    let minimumHeight: CGFloat
    let copy: (String, String) -> String
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Capsule(style: .continuous)
                .fill(accentColor)
                .frame(width: 3, height: 40)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(replyTitle)
                    .font(.system(size: titleFontSize, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                Text(preview)
                    .font(.system(size: previewFontSize, weight: .regular))
                    .foregroundStyle(previewTextColor)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.leading)
                    .truncationMode(.tail)
                    .contentTransition(
                        reduceMotion ? .identity : .opacity
                    )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            replyMediaPreview

            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(NexusColor.textSecondary)
                    .frame(
                        width: NexusControlMetric.minimumTouch,
                        height: NexusControlMetric.minimumTouch
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(copy(
                "Отменить ответ",
                "Cancel reply"
            ))
        }
        .padding(.leading, 10)
        .padding(.trailing, 1)
        .padding(.top, 5)
        .padding(.bottom, 3)
        .frame(minHeight: minimumHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(
                    contrast == .increased ? 0.22 : 0.11
                ))
                .frame(height: 0.5)
                .padding(.leading, 13)
                .padding(.trailing, NexusControlMetric.minimumTouch)
                .accessibilityHidden(true)
        }
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: preview
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reply-composer-panel")
    }

    @ViewBuilder
    private var replyMediaPreview: some View {
        if let thumbnailURL {
            NexusRemoteImage(
                url: thumbnailURL,
                targetSize: CGSize(width: 36, height: 36)
            ) { phase in
                switch phase {
                case let .success(image):
                    image
                        .resizable()
                        .scaledToFill()
                case .empty, .failure:
                    mediaPlaceholder(systemImage: "photo")
                }
            }
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
        } else if let mediaSystemImage {
            mediaPlaceholder(systemImage: mediaSystemImage)
                .frame(width: 36, height: 36)
                .clipShape(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .accessibilityHidden(true)
        }
    }

    private func mediaPlaceholder(systemImage: String) -> some View {
        accentColor.opacity(colorScheme == .dark ? 0.20 : 0.14)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
    }

    private var accentColor: Color {
        if contrast == .increased, colorScheme == .light {
            return Color(red: 0.00, green: 0.22, blue: 0.58)
        }
        return NexusColor.electricBlue
    }

    private var previewTextColor: Color {
        NexusColor.textPrimary.opacity(
            contrast == .increased ? 1 : (colorScheme == .dark ? 0.88 : 0.80)
        )
    }

    private var replyTitle: String {
        let cleanedAuthor = author.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !cleanedAuthor.isEmpty else {
            return copy("В ответ", "Reply")
        }
        return copy(
            "В ответ — \(cleanedAuthor)",
            "Replying to \(cleanedAuthor)"
        )
    }
}

private struct MessageEditSheet: View {
    let message: Message
    let copy: (String, String) -> String
    let save: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(
        message: Message,
        copy: @escaping (String, String) -> String,
        save: @escaping (String) -> Void
    ) {
        self.message = message
        self.copy = copy
        self.save = save
        if case let .text(value) = message.content {
            _text = State(initialValue: value)
        } else {
            _text = State(initialValue: "")
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NexusAmbientBackground()
                VStack(alignment: .leading, spacing: NexusSpacing.sm) {
                    TextField(
                        copy("Сообщение", "Message"),
                        text: $text,
                        axis: .vertical
                    )
                    .lineLimit(3...10)
                    .padding(NexusSpacing.md)
                    .background(
                        Color.primary.opacity(0.07),
                        in: RoundedRectangle(
                            cornerRadius: NexusRadius.control,
                            style: .continuous
                        )
                    )
                    Text(
                        "\(text.unicodeScalars.count.formatted()) / "
                            + "\(MessagingLimits.maximumTextUnicodeScalars.formatted())"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isValid
                        ? NexusColor.textSecondary : NexusColor.danger)
                    Spacer(minLength: 0)
                }
                .padding(NexusSpacing.md)
            }
            .navigationTitle(copy("Изменить", "Edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Отмена", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Готово", "Done")) { save(text) }
                        .disabled(!isValid)
                }
            }
        }
    }

    private var isValid: Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalized.isEmpty
            && text.unicodeScalars.count
                <= MessagingLimits.maximumTextUnicodeScalars
    }
}

private struct MessageSearchSheet: View {
    @Bindable var store: MessagingStore
    @Binding var query: String
    let copy: (String, String) -> String
    let select: (Message) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                NexusAmbientBackground()
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView(
                        copy("Поиск сообщений", "Search messages"),
                        systemImage: "magnifyingglass",
                        description: Text(copy(
                            "Введите текст из сообщения",
                            "Enter text from a message"
                        ))
                    )
                } else if store.searchResults.isEmpty && !store.isSearching {
                    ContentUnavailableView.search(text: query)
                } else {
                    List(store.searchResults) { message in
                        Button { select(message) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                ConversationHighlightedSearchText(
                                    text: preview(message),
                                    query: query
                                )
                                    .font(.body)
                                    .foregroundStyle(NexusColor.textPrimary)
                                    .lineLimit(3)
                                Text(message.createdAt.formatted(
                                    date: .abbreviated,
                                    time: .shortened
                                ))
                                .font(.caption)
                                .foregroundStyle(NexusColor.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.primary.opacity(0.045))
                    }
                    .scrollContentBackground(.hidden)
                }
                if store.isSearching {
                    ProgressView().tint(NexusColor.loadingIndicator)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, NexusSpacing.sm)
                }
            }
            .navigationTitle(copy("Поиск", "Search"))
            .searchable(
                text: $query,
                placement: .automatic,
                prompt: copy("Сообщения", "Messages")
            )
            .onChange(of: query) { _, value in
                store.scheduleSearch(value)
            }
            .onAppear { store.scheduleSearch(query) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Готово", "Done")) { dismiss() }
                }
            }
        }
    }

    private func preview(_ message: Message) -> String {
        switch message.content {
        case let .text(text), let .system(text): text
        case let .media(caption, attachments):
            caption?.isEmpty == false
                ? caption!
                : attachments.first?.fileName ?? copy("Медиа", "Media")
        case .deleted: copy("Сообщение удалено", "Message deleted")
        case .unsupported: copy("Сообщение", "Message")
        }
    }
}

private struct ConversationHighlightedSearchText: View {
    let text: String
    let query: String

    var body: some View {
        Text(attributedText)
            .accessibilityLabel(text)
    }

    private var attributedText: AttributedString {
        var value = AttributedString()
        for segment in ConversationSearchHighlightPolicy.segments(
            in: text,
            matching: query
        ) {
            var part = AttributedString(segment.text)
            if segment.isMatch {
                part.foregroundColor = NexusColor.electricBlue
                part.backgroundColor = NexusColor.electricBlue.opacity(0.14)
                part.font = .body.weight(.semibold)
            }
            value.append(part)
        }
        return value
    }
}

private struct StructuredMessageContent: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let content: MessageStructuredContent
    let copy: (String, String) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: NexusSpacing.xs) {
            switch content {
            case let .contact(contact):
                contactCard(contact)
            case let .location(location):
                locationCard(location)
            case let .poll(poll):
                header(icon: "chart.bar.fill", title: poll.question)
                VStack(spacing: 0) {
                    ForEach(Array(poll.options.enumerated()), id: \.offset) {
                        index, option in
                        HStack(alignment: .center, spacing: 9) {
                            Circle()
                                .stroke(structuredAccent.opacity(0.76), lineWidth: 1.2)
                                .frame(width: 18, height: 18)
                            Text(option)
                                .font(.subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 39)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(index + 1). \(option)")
                        if index < poll.options.count - 1 {
                            Divider().padding(.leading, 27)
                        }
                    }
                }
                switch poll.presentationMode {
                case .readOnly:
                    Label(
                        copy(
                            "Только просмотр",
                            "View only"
                        ),
                        systemImage: "eye"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(structuredSecondary)
                }
            case let .checklist(checklist):
                header(icon: "checklist", title: checklist.title)
                ForEach(
                    Array(checklist.items.prefix(12).enumerated()),
                    id: \.offset
                ) { _, item in
                    Label {
                        Text(item.text)
                            .font(.subheadline)
                            .strikethrough(item.isCompleted)
                    } icon: {
                        Image(systemName: item.isCompleted
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.isCompleted
                                             ? structuredAccent
                                             : structuredSecondary)
                    }
                }
            }
        }
        .frame(maxWidth: 280, alignment: .leading)
    }

    private func contactCard(_ contact: MessageContactCard) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(structuredAccent)
                    Text(contactInitials(contact.displayName))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 1) {
                    Text(contact.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(structuredAccent)
                        .lineLimit(1)
                    Text(contactSubtitle(contact))
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(contactSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 58)

            Rectangle()
                .fill(contactDivider)
                .frame(height: 1)

            HStack(spacing: 0) {
                Text(copy("СООБЩЕНИЕ", "MESSAGE"))
                    .frame(maxWidth: .infinity)
                Rectangle()
                    .fill(contactDivider)
                    .frame(width: 1, height: 18)
                Text(copy("ДОБАВИТЬ", "ADD"))
                    .frame(maxWidth: .infinity)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(structuredAccent)
            .frame(height: 38)
        }
        .frame(width: 237, height: 97)
        .background(
            contactPanelBackground,
            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(structuredAccent)
                .frame(width: 3)
        }
        .padding(.leading, 4)
        .frame(width: 248, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            contact.displayName + ", " + contactSubtitle(contact)
        )
    }

    private func locationCard(_ location: MessageLocationCard) -> some View {
        Link(destination: mapURL(location)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    Map(
                        initialPosition: .region(mapRegion(location)),
                        interactionModes: []
                    ) {
                        Marker(
                            location.name ?? copy("Геопозиция", "Location"),
                            coordinate: CLLocationCoordinate2D(
                                latitude: location.latitude,
                                longitude: location.longitude
                            )
                        )
                        .tint(Color(red: 0, green: 139 / 255, blue: 1))
                    }
                    .mapStyle(.standard(pointsOfInterest: .excludingAll))
                    .allowsHitTesting(false)

                    Label(
                        location.isLive
                            ? copy("Живая геопозиция", "Live location")
                            : copy("Открыть в Картах", "Open in Maps"),
                        systemImage: location.isLive
                            ? "location.fill.viewfinder" : "map.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 27)
                    .background(Color.black.opacity(0.48), in: Capsule())
                    .padding(7)
                }
                .frame(width: 248, height: 132)
                .clipShape(RoundedRectangle(
                    cornerRadius: 13,
                    style: .continuous
                ))

                if location.name != nil || location.address != nil {
                    VStack(alignment: .leading, spacing: 1) {
                        if let name = location.name {
                            Text(name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(structuredAccent)
                        }
                        if let address = location.address {
                            Text(address)
                                .font(.caption)
                                .foregroundStyle(structuredSecondary)
                        }
                    }
                    .lineLimit(2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            location.name
                ?? location.address
                ?? copy("Геопозиция", "Location")
        )
        .accessibilityHint(copy("Открыть в Картах", "Open in Maps"))
    }

    private func contactInitials(_ name: String) -> String {
        let value = name.split(separator: " ")
            .prefix(2)
            .compactMap(\.first)
            .map(String.init)
            .joined()
        return value.isEmpty ? "N" : value.uppercased()
    }

    private func contactSubtitle(_ contact: MessageContactCard) -> String {
        contact.phones.first
            ?? contact.emails.first
            ?? copy("Контакт", "Contact")
    }

    private func header(icon: String, title: String) -> some View {
        Label {
            Text(title)
                .font(.subheadline.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon).foregroundStyle(structuredAccent)
        }
    }

    private var structuredAccent: Color {
        structuredPalette.accent
    }

    private var structuredSecondary: Color {
        structuredPalette.secondaryText
    }

    private var contactPanelBackground: Color {
        structuredPalette.reactionBackground
    }

    private var contactDivider: Color {
        structuredPalette.separatorBackground
    }

    private var contactSecondary: Color {
        structuredPalette.secondaryText
    }

    private var structuredPalette: NexusMessagePalette {
        .resolved(
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        )
    }

    private func mapURL(_ location: MessageLocationCard) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        components.path = "/"
        let coordinate = "\(location.latitude),\(location.longitude)"
        components.queryItems = [
            URLQueryItem(name: "ll", value: coordinate),
            URLQueryItem(
                name: "q",
                value: location.name ?? location.address ?? coordinate
            ),
        ]
        return components.url ?? URL(string: "https://maps.apple.com")!
    }

    private func mapRegion(
        _ location: MessageLocationCard
    ) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: location.latitude,
                longitude: location.longitude
            ),
            span: MKCoordinateSpan(
                latitudeDelta: 0.008,
                longitudeDelta: 0.008
            )
        )
    }
}

#if canImport(UIKit) || canImport(AppKit)
private enum NativeMessageClipboard {
    static func write(_ value: String) {
#if canImport(UIKit)
        UIPasteboard.general.string = value
#elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
#endif
    }
}
#endif

private enum NexusPickerKind: String, CaseIterable, Identifiable {
    case gif
    case stickers
    case emoji

    var id: String { rawValue }
}

private struct NexusEmojiPickerPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("nexus.messaging.recentEmoji")
    private var storedRecentEmoji = ""
    @State private var emojiQuery = ""
    @State private var category = EmojiCategory.recent
    @State private var kind = NexusPickerKind.emoji
    @State private var gifSection = GIFPickerSection.online
    @State private var stickerSection = StickerPickerSection.online

    let isExpanded: Bool
    let specialMedia: SpecialMediaStore?
    let requestedKind: NexusPickerKind?
    let copy: (String, String) -> String
    let select: (String) -> Void
    let selectGIF: (GIFSearchItem) -> Void
    let selectSticker: (StickerItem) -> Void
    let deleteBackward: () -> Void
    let expand: () -> Void
    let collapse: () -> Void
    let dismiss: () -> Void

    var body: some View {
        NexusLiquidPanel(cornerRadius: NexusConversationMetric.emojiPanelRadius) {
            VStack(spacing: 0) {
                Group {
                    if kind == .emoji {
                        categoryStrip
                    } else {
                        specialMediaHeader
                    }
                }
                .nexusStaggeredEntrance(index: 0, offset: 7)

                searchBar
                    .nexusStaggeredEntrance(index: 1, offset: 8)
                specialMediaRecoveryNotice
                    .nexusStaggeredEntrance(index: 2, offset: 8)
                specialMediaSectionPicker
                    .nexusStaggeredEntrance(index: 2, offset: 8)
                pickerContent
                    .nexusStaggeredEntrance(index: 3, offset: 10)
                pickerToolbar
                    .nexusStaggeredEntrance(index: 4, offset: 10)
            }
            .padding(.horizontal, NexusConversationMetric.emojiPanelHorizontalInset)
            .padding(.top, 10)
        }
        .padding(.horizontal, 0.5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(copy("Панель медиа и эмодзи", "Media and emoji panel"))
        .accessibilityAction(named: Text(isExpanded
            ? copy("Свернуть панель", "Collapse panel")
            : copy("Развернуть панель", "Expand panel")
        )) {
            isExpanded ? collapse() : expand()
        }
        .accessibilityAction(named: Text(copy("Закрыть", "Close"))) {
            dismiss()
        }
        .onAppear {
            if let requestedKind { kind = requestedKind }
        }
        .onChange(of: requestedKind) { _, requestedKind in
            if let requestedKind { kind = requestedKind }
        }
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(EmojiCategory.allCases) { item in
                    Button {
                        withAnimation(
                            reduceMotion
                                ? nil
                                : .spring(response: 0.24, dampingFraction: 0.88)
                        ) {
                            category = item
                        }
                    } label: {
                        Text(item.symbol)
                            .font(.system(size: 21))
                            .frame(width: 37, height: 44)
                            .background(
                                item == category
                                    ? Color.primary.opacity(0.09) : Color.clear,
                                in: Circle()
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.label(copy: copy))
                    .accessibilityAddTraits(
                        item == category ? .isSelected : []
                    )
                }
            }
        }
        .frame(height: NexusConversationMetric.emojiCategoryHeight)
        .contentShape(Rectangle())
        .simultaneousGesture(panelGesture)
    }

    private var specialMediaHeader: some View {
        HStack(spacing: 10) {
            if kind == .gif, showsKlipyAttribution {
                Image("PoweredByKlipy")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 126, maxHeight: 25)
                    .accessibilityLabel("Powered by KLIPY")
            } else {
                Text(headerTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NexusColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isLoadingSpecialMedia {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.small)
                    .tint(NexusColor.loadingIndicator)
                    .accessibilityLabel(copy("Загрузка", "Loading"))
            }
        }
        .frame(height: NexusConversationMetric.emojiCategoryHeight)
        .contentShape(Rectangle())
        .simultaneousGesture(panelGesture)
    }

    @ViewBuilder
    private var specialMediaSectionPicker: some View {
        switch kind {
        case .gif:
            if let projection = currentGIFProjection,
               currentQuery.isEmpty,
               projection.sections.count > 1
            {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(projection.sections) { option in
                            Button {
                                withAnimation(
                                    reduceMotion ? nil : NexusMotion.quick
                                ) {
                                    gifSection = option.section
                                }
                            } label: {
                                pickerSectionLabel(
                                    title: gifSectionTitle(option.section),
                                    count: option.itemCount,
                                    isSelected: projection.activeSection
                                        == option.section
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "\(gifSectionTitle(option.section)), "
                                    + "\(option.itemCount)"
                            )
                            .accessibilityAddTraits(
                                projection.activeSection == option.section
                                    ? .isSelected : []
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 42)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(copy(
                    "Разделы библиотеки GIF",
                    "GIF library sections"
                ))
            }
        case .stickers:
            if let projection = currentStickerProjection,
               currentQuery.isEmpty,
               projection.sections.count > 1
            {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(projection.sections) { option in
                            let title = stickerSectionTitle(
                                option.section,
                                packTitle: option.packTitle
                            )
                            Button {
                                withAnimation(
                                    reduceMotion ? nil : NexusMotion.quick
                                ) {
                                    stickerSection = option.section
                                }
                            } label: {
                                pickerSectionLabel(
                                    title: title,
                                    count: option.itemCount,
                                    isSelected: projection.activeSection
                                        == option.section
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "\(title), \(option.itemCount)"
                            )
                            .accessibilityAddTraits(
                                projection.activeSection == option.section
                                    ? .isSelected : []
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 42)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(copy(
                    "Разделы библиотеки стикеров",
                    "Sticker library sections"
                ))
            }
        case .emoji:
            EmptyView()
        }
    }

    @ViewBuilder
    private var specialMediaRecoveryNotice: some View {
        if kind == .gif,
           specialMedia?.gifLibrarySendPreparation == .itemUnavailable
        {
            Label(
                copy(
                    "GIF удалён из библиотеки",
                    "GIF was removed from the library"
                ),
                systemImage: "arrow.clockwise"
            )
            .font(.caption)
            .foregroundStyle(NexusColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .accessibilityLabel(copy(
                "GIF больше недоступен. Библиотека обновлена",
                "GIF is no longer available. Library refreshed"
            ))
        }
    }

    private func pickerSectionLabel(
        title: String,
        count: Int,
        isSelected: Bool
    ) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .lineLimit(1)
            Text("\(count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(NexusColor.textSecondary)
        }
        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
        .foregroundStyle(isSelected ? Color.primary : NexusColor.textSecondary)
        .padding(.horizontal, 11)
        .frame(minHeight: 32)
        .background(
            isSelected ? Color.primary.opacity(0.10) : Color.primary.opacity(0.045),
            in: Capsule()
        )
        .contentShape(Capsule())
    }

    private var panelGesture: some Gesture {
        DragGesture(minimumDistance: 22)
            .onEnded { value in
                switch ComposerAccessoryGesturePolicy.action(
                    horizontal: value.translation.width,
                    vertical: value.translation.height,
                    isExpanded: isExpanded
                ) {
                case .none:
                    break
                case .expand:
                    expand()
                case .collapse:
                    collapse()
                case .dismiss:
                    dismiss()
                }
            }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
            TextField(searchPlaceholder, text: searchBinding)
                .font(.system(size: 17))
            if !currentQuery.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                        searchBinding.wrappedValue = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copy("Очистить поиск", "Clear search"))
            }
        }
        .foregroundStyle(NexusColor.textSecondary)
        .padding(.horizontal, 12)
        .frame(height: NexusConversationMetric.emojiSearchHeight)
        .background(Color.primary.opacity(0.055), in: Capsule())
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: currentQuery.isEmpty
        )
    }

    @ViewBuilder
    private var pickerContent: some View {
        switch kind {
        case .emoji:
            emojiContent
        case .gif:
            gifContent
        case .stickers:
            stickerContent
        }
    }

    private var emojiContent: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: 4),
                            count: 8
                        ),
                        spacing: 7
                    ) {
                        ForEach(filteredEmoji, id: \.self) { emoji in
                            Button {
                                rememberEmoji(emoji)
                                select(emoji)
                            } label: {
                                Text(emoji)
                                    .font(.system(size: isExpanded ? 28 : 27))
                                    .frame(minWidth: 40, minHeight: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(NexusLiquidPressStyle())
                            .accessibilityLabel(copy(
                                "Вставить эмодзи \(emoji)",
                                "Insert emoji \(emoji)"
                            ))
                        }
                    }
                    .padding(.vertical, 3)
                } header: {
                    Text(sectionTitle)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(NexusColor.textSecondary)
                        .textCase(.uppercase)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: NexusConversationMetric.emojiSectionHeaderHeight
                        )
                        .background(.clear)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .animation(reduceMotion ? nil : NexusMotion.quick, value: category)
        .animation(reduceMotion ? nil : NexusMotion.quick, value: emojiQuery)
    }

    @ViewBuilder
    private var gifContent: some View {
        if let specialMedia, let projection = currentGIFProjection {
            if projection.usesServerResults {
                switch specialMedia.gifPhase {
                case .idle, .loading:
                    if projection.items.isEmpty {
                        loadingState
                    } else {
                        gifGrid(specialMedia, projection: projection)
                    }
                case .empty:
                    emptyState(copy("GIF не найдены", "No GIFs found"))
                case let .unavailable(reason):
                    unavailableState(
                        reason ?? copy(
                            "GIF сейчас недоступны",
                            "GIFs are unavailable"
                        )
                    )
                case .restricted:
                    unavailableState(copy(
                        "GIF недоступны в защищённом чате",
                        "GIFs are unavailable in an encrypted chat"
                    ))
                case let .failed(message):
                    failureState(message) { specialMedia.refreshGIFStatus() }
                case .ready:
                    gifGrid(specialMedia, projection: projection)
                }
            } else if projection.items.isEmpty {
                emptyState(copy(
                    "В этом разделе пока нет GIF",
                    "There are no GIFs in this section"
                ))
            } else {
                VStack(spacing: 0) {
                    if specialMedia.gifLibrarySendPreparation == .failed {
                        Label(
                            copy(
                                "Не удалось обновить GIF. Нажмите ещё раз",
                                "Could not refresh GIF. Tap it again"
                            ),
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption)
                        .foregroundStyle(NexusColor.textSecondary)
                        .padding(.vertical, 5)
                        .accessibilityLabel(copy(
                            "Не удалось подготовить GIF. Повторите отправку",
                            "Could not prepare GIF. Try sending it again"
                        ))
                    }
                    gifGrid(specialMedia, projection: projection)
                }
            }
        } else {
            unavailableState(copy("GIF не настроены", "GIFs are not configured"))
        }
    }

    private func gifGrid(
        _ specialMedia: SpecialMediaStore,
        projection: GIFPickerProjection
    ) -> some View {
        ScrollView {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 7),
                    GridItem(.flexible(), spacing: 7),
                ],
                spacing: 7
            ) {
                ForEach(projection.items) { item in
                    Button {
                        if projection.usesServerResults {
                            selectGIF(item)
                            dismiss()
                        } else {
                            Task { @MainActor in
                                do {
                                    let refreshed = try await specialMedia
                                        .prepareGIFForSending(
                                            item,
                                            from: projection.activeSection
                                        )
                                    selectGIF(refreshed)
                                    dismiss()
                                } catch {
                                    // The store exposes a localized retry
                                    // state; the persisted token is discarded.
                                }
                            }
                        }
                    } label: {
                        let previewURL = specialMedia.gifPreviewURL(for: item)
                        NexusRemoteImage(
                            url: previewURL,
                            targetSize: CGSize(width: 256, height: 180)
                        ) { phase in
                            switch phase {
                            case let .success(image):
                                image.resizable().scaledToFill()
                            case .failure:
                                mediaPlaceholder("photo.badge.exclamationmark")
                                    .onAppear {
                                        specialMedia
                                            .retryGIFPreviewAfterFailure(item)
                                    }
                            case .empty:
                                if item.document != nil,
                                   previewURL == nil
                                {
                                    mediaPlaceholder("clock")
                                } else {
                                        mediaPlaceholder("sparkles")
                                            .overlay(ProgressView().tint(
                                            NexusColor.loadingIndicator
                                        ))
                                }
                            }
                        }
                        .frame(minHeight: 112, maxHeight: isExpanded ? 180 : 132)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            if specialMedia.gifLibrarySendPreparation
                                == .reselecting(itemID: item.id)
                            {
                                ZStack {
                                    Color.black.opacity(0.24)
                                    ProgressView().tint(.white)
                                }
                                .clipShape(RoundedRectangle(
                                    cornerRadius: 12,
                                    style: .continuous
                                ))
                                .accessibilityLabel(copy(
                                    "Подготовка GIF",
                                    "Preparing GIF"
                                ))
                            }
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .disabled(specialMedia.isReselectingLibraryGIF)
                    .accessibilityLabel(item.title.isEmpty
                        ? copy("Отправить GIF", "Send GIF")
                        : copy("Отправить GIF: \(item.title)", "Send GIF: \(item.title)"))
                    .onAppear {
                        specialMedia.prepareGIFPreview(item)
                        guard projection.allowsPagination,
                              item.id == projection.items.last?.id
                        else { return }
                        specialMedia.loadMoreGIFs()
                    }
                }
            }
            .padding(.vertical, 7)
            if projection.allowsPagination,
               specialMedia.isLoadingMoreGIFs
            {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .tint(NexusColor.loadingIndicator)
                    .padding(.bottom, 8)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var stickerContent: some View {
        if let specialMedia, let projection = currentStickerProjection {
            if projection.usesServerResults {
                switch specialMedia.stickerPhase {
                case .idle, .loading:
                    if projection.items.isEmpty {
                        loadingState
                    } else {
                        stickerGrid(specialMedia, projection: projection)
                    }
                case .empty:
                    emptyState(copy("Стикеры не найдены", "No stickers found"))
                case .unavailable:
                    unavailableState(copy(
                        "Стикеры сейчас недоступны",
                        "Stickers are unavailable"
                    ))
                case .restricted:
                    unavailableState(copy(
                        "Стикеры недоступны в защищённом чате",
                        "Stickers are unavailable in an encrypted chat"
                    ))
                case let .failed(message):
                    failureState(message) {
                        specialMedia.updateStickerQuery(
                            specialMedia.stickerQuery
                        )
                    }
                case .ready:
                    stickerGrid(specialMedia, projection: projection)
                }
            } else if projection.items.isEmpty {
                emptyState(copy(
                    "В этом разделе пока нет стикеров",
                    "There are no stickers in this section"
                ))
            } else {
                stickerGrid(specialMedia, projection: projection)
            }
        } else {
            unavailableState(copy(
                "Стикеры не настроены",
                "Stickers are not configured"
            ))
        }
    }

    private func stickerGrid(
        _ specialMedia: SpecialMediaStore,
        projection: StickerPickerProjection
    ) -> some View {
        ScrollView {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: isExpanded ? 4 : 3
                ),
                spacing: 8
            ) {
                ForEach(projection.items) { item in
                    Button {
                        selectSticker(item)
                        dismiss()
                    } label: {
                        let previewURL = specialMedia.stickerPreviewURL(
                            for: item
                        )
                        NexusRemoteImage(
                            url: previewURL,
                            targetSize: CGSize(width: 180, height: 180)
                        ) { phase in
                            switch phase {
                            case let .success(image):
                                image.resizable().scaledToFit()
                            case .failure:
                                mediaPlaceholder("face.smiling.inverse")
                                    .onAppear {
                                        specialMedia
                                            .retryStickerPreviewAfterFailure(
                                                item
                                            )
                                    }
                            case .empty:
                                if item.document != nil,
                                   previewURL == nil
                                {
                                    mediaPlaceholder("clock")
                                } else {
                                        mediaPlaceholder("face.smiling")
                                            .overlay(ProgressView().tint(
                                            NexusColor.loadingIndicator
                                        ))
                                }
                            }
                        }
                        .frame(minHeight: 78, maxHeight: isExpanded ? 112 : 94)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel(copy(
                        "Отправить стикер \(item.emoji ?? "")",
                        "Send sticker \(item.emoji ?? "")"
                    ))
                    .onAppear {
                        specialMedia.prepareStickerPreview(item)
                        guard projection.allowsPagination,
                              item.id == projection.items.last?.id
                        else { return }
                        specialMedia.loadMoreStickers()
                    }
                }
            }
            .padding(.vertical, 7)
            if projection.allowsPagination,
               specialMedia.isLoadingMoreStickers
            {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .tint(NexusColor.loadingIndicator)
                    .padding(.bottom, 8)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            ProgressView().tint(NexusColor.loadingIndicator)
            Text(copy("Загрузка…", "Loading…"))
                .font(.footnote)
                .foregroundStyle(NexusColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyState(_ message: String) -> some View {
        stateLabel(message, systemName: "magnifyingglass")
    }

    private func unavailableState(_ message: String) -> some View {
        stateLabel(message, systemName: "exclamationmark.circle")
    }

    private func failureState(
        _ message: String,
        retry: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 10) {
            stateLabel(message, systemName: "wifi.exclamationmark")
            Button(copy("Повторить", "Retry"), action: retry)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stateLabel(
        _ message: String,
        systemName: String
    ) -> some View {
        ContentUnavailableView {
            Label(message, systemImage: systemName)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func mediaPlaceholder(_ systemName: String) -> some View {
        ZStack {
            Color.primary.opacity(0.055)
            Image(systemName: systemName)
                .font(.title2)
                .foregroundStyle(NexusColor.textSecondary)
        }
    }

    private var pickerToolbar: some View {
        HStack(spacing: 8) {
            NexusLiquidOrb {
                Image(systemName: kind == .emoji ? "globe" : "sparkles")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
            }
            .accessibilityHidden(true)

            NexusLiquidCapsule {
                HStack(spacing: 0) {
                    if specialMedia?.isPlainSpecialMediaAllowed == true {
                        pickerModeButton(.gif, title: copy("GIF", "GIF"))
                        pickerModeButton(
                            .stickers,
                            title: copy("Стикеры", "Stickers")
                        )
                    }
                    pickerModeButton(.emoji, title: copy("Эмодзи", "Emoji"))
                }
                .padding(3)
            }

            Button(action: kind == .emoji ? deleteBackward : dismiss) {
                NexusLiquidOrb {
                    Image(systemName: kind == .emoji
                        ? "delete.left" : "keyboard.chevron.compact.down")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(kind == .emoji
                ? copy("Удалить символ", "Delete character")
                : copy("Закрыть панель", "Close panel"))
        }
        .frame(height: 64)
        .padding(.bottom, 2)
    }

    private func pickerModeButton(
        _ target: NexusPickerKind,
        title: String
    ) -> some View {
        let available = target == .emoji
            || specialMedia?.isPlainSpecialMediaAllowed == true
        return Button {
            guard available else { return }
            withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                kind = target
            }
        } label: {
            Text(title)
                .font(.system(
                    size: 15,
                    weight: kind == target ? .semibold : .medium
                ))
                .foregroundStyle(available
                    ? Color.primary : NexusColor.textSecondary.opacity(0.65))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    kind == target ? Color.primary.opacity(0.10) : Color.clear,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityAddTraits(kind == target ? .isSelected : [])
        .accessibilityHint(available
            ? "" : copy("Недоступно в этом чате", "Unavailable in this chat"))
    }

    private var searchBinding: Binding<String> {
        Binding(
            get: { currentQuery },
            set: { value in
                switch kind {
                case .emoji:
                    emojiQuery = value
                case .gif:
                    specialMedia?.updateGIFQuery(value)
                case .stickers:
                    specialMedia?.updateStickerQuery(value)
                }
            }
        )
    }

    private var currentQuery: String {
        switch kind {
        case .emoji: emojiQuery
        case .gif: specialMedia?.gifQuery ?? ""
        case .stickers: specialMedia?.stickerQuery ?? ""
        }
    }

    private var currentGIFProjection: GIFPickerProjection? {
        specialMedia?.gifPickerProjection(selectedSection: gifSection)
    }

    private var currentStickerProjection: StickerPickerProjection? {
        specialMedia?.stickerPickerProjection(
            selectedSection: stickerSection
        )
    }

    private var searchPlaceholder: String {
        switch kind {
        case .emoji: copy("Поиск эмодзи", "Search emoji")
        case .gif: copy("Поиск GIF", "Search GIFs")
        case .stickers: copy("Поиск стикеров", "Search stickers")
        }
    }

    private var headerTitle: String {
        switch kind {
        case .emoji:
            return category.label(copy: copy)
        case .gif:
            guard let projection = currentGIFProjection else {
                return copy("GIF", "GIF")
            }
            switch projection.activeSection {
            case .online:
                return specialMedia?.gifAttribution ?? copy("GIF", "GIF")
            case .favorites:
                return copy("Избранные GIF", "Favorite GIFs")
            case .recent:
                return copy("Недавние GIF", "Recent GIFs")
            }
        case .stickers:
            guard let projection = currentStickerProjection else {
                return copy("Стикеры", "Stickers")
            }
            return stickerSectionTitle(
                projection.activeSection,
                packTitle: projection.sections.first(where: {
                    $0.section == projection.activeSection
                })?.packTitle
            )
        }
    }

    private var showsKlipyAttribution: Bool {
        guard let specialMedia,
              let projection = currentGIFProjection,
              projection.usesServerResults
        else { return false }
        if projection.items.contains(where: \.isKlipy) { return true }
        return projection.items.isEmpty
            && specialMedia.gifStatus?.attribution == "Powered by KLIPY"
            && (specialMedia.gifStatus?.source == .klipy
                || specialMedia.gifStatus?.onlineProvider == .klipy)
    }

    private var isLoadingSpecialMedia: Bool {
        guard let specialMedia else { return false }
        switch kind {
        case .gif:
            return specialMedia.gifPhase == .loading
                || specialMedia.isLoadingMoreGIFs
                || specialMedia.isReselectingLibraryGIF
        case .stickers:
            return specialMedia.stickerPhase == .loading
                || specialMedia.isLoadingMoreStickers
        case .emoji:
            return false
        }
    }

    private func gifSectionTitle(_ section: GIFPickerSection) -> String {
        switch section {
        case .online: copy("В сети", "Online")
        case .favorites: copy("Избранное", "Favorites")
        case .recent: copy("Недавние", "Recent")
        }
    }

    private func stickerSectionTitle(
        _ section: StickerPickerSection,
        packTitle: String?
    ) -> String {
        switch section {
        case .online:
            copy("В сети", "Online")
        case .favorites:
            copy("Избранное", "Favorites")
        case .recent:
            copy("Недавние", "Recent")
        case .installedPack:
            packTitle ?? copy("Набор", "Pack")
        }
    }

    private var filteredEmoji: [String] {
        let normalized = emojiQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else {
            return category == .recent ? recentEmoji : category.emoji
        }
        let matches = EmojiCategory.allCases
            .filter { $0 != .recent }
            .flatMap(\.searchableEmoji)
        var seen = Set<String>()
        return matches.compactMap { emoji, keywords in
            guard keywords.localizedCaseInsensitiveContains(normalized),
                  seen.insert(emoji).inserted
            else { return nil }
            return emoji
        }
    }

    private var recentEmoji: [String] {
        let stored = storedRecentEmoji
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        return stored.isEmpty ? EmojiCategory.recent.emoji : stored
    }

    private func rememberEmoji(_ emoji: String) {
        var recent = recentEmoji
        recent.removeAll { $0 == emoji }
        recent.insert(emoji, at: 0)
        storedRecentEmoji = recent.prefix(32).joined(separator: " ")
    }

    private var sectionTitle: String {
        emojiQuery.isEmpty
            ? category.label(copy: copy) : copy("Результаты", "Results")
    }
}

private enum EmojiCategory: String, CaseIterable, Identifiable {
    case recent, faces, people, animals, food, activities, travel, objects
    case symbols, flags

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .recent: "🕘"
        case .faces: "😀"
        case .people: "👋"
        case .animals: "🐶"
        case .food: "🍔"
        case .activities: "⚽️"
        case .travel: "🚙"
        case .objects: "💡"
        case .symbols: "❤️"
        case .flags: "🏳️"
        }
    }

    func label(copy: (String, String) -> String) -> String {
        switch self {
        case .recent: copy("Недавно использованные", "Recently used")
        case .faces: copy("Эмоции", "Smileys & emotion")
        case .people: copy("Люди и жесты", "People & gestures")
        case .animals: copy("Животные и природа", "Animals & nature")
        case .food: copy("Еда и напитки", "Food & drink")
        case .activities: copy("Активности", "Activities")
        case .travel: copy("Путешествия и места", "Travel & places")
        case .objects: copy("Предметы", "Objects")
        case .symbols: copy("Символы", "Symbols")
        case .flags: copy("Флаги", "Flags")
        }
    }

    /// RGI Unicode sequences rendered by the operating system's emoji font.
    /// No third-party bitmap artwork or proprietary emoji pack ships in the
    /// application bundle.
    var emoji: [String] {
        switch self {
        case .recent:
            Self.list("""
                🫡 👀 🥲 😘 🐸 😱 🥳 😅 ✅ ⛔️ 🔥 ❤️ 👍 🙏 😂 🤔 👋 🎉 💯 🤍 🫶 😭 ✨
                """)
        case .faces:
            Self.list("""
                😀 😃 😄 😁 😆 😅 😂 🤣 🥲 🥹 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😙 😚
                😋 😛 😝 😜 🤪 🤨 🧐 🤓 😎 🥸 🤩 🥳 😏 😒 😞 😔 😟 😕 🙁 ☹️ 😣
                😖 😫 😩 🥺 😢 😭 😮‍💨 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🫣
                🤗 🫡 🤔 🫢 🤭 🤫 🤥 😶 😶‍🌫️ 😐 😑 😬 🫨 🫠 🙄 😯 😦 😧 😮 😲 🥱
                😴 🤤 😪 😵 😵‍💫 🫥 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕 🤑 🤠 😈 👿 👹 👺
                🤡 💩 👻 💀 ☠️ 👽 👾 🤖 🎃 😺 😸 😹 😻 😼 😽 🙀 😿 😾 🙈 🙉 🙊
                💋 💌 💘 💝 💖 💗 💓 💞 💕 💟 ❣️ 💔 ❤️‍🔥 ❤️‍🩹 ❤️ 🧡 💛 💚 💙 💜
                🤎 🖤 🤍 💯 💢 💥 💫 💦 💨 🕳️ 💬 👁️‍🗨️ 🗨️ 🗯️ 💭 💤
                """)
        case .people:
            Self.list("""
                👋 🤚 🖐️ ✋ 🖖 🫱 🫲 🫳 🫴 🫷 🫸 👌 🤌 🤏 ✌️ 🤞 🫰 🤟 🤘 🤙
                👈 👉 👆 👇 ☝️ 🫵 👍 👎 ✊ 👊 🤛 🤜 👏 🙌 🫶 👐 🤲 🤝 🙏 ✍️ 💅
                🤳 💪 🦾 🦿 🦵 🦶 👂 🦻 👃 🧠 🫀 🫁 🦷 🦴 👀 👁️ 👅 👄 🫦 👶
                🧒 👦 👧 🧑 👱 👨 🧔‍♂️ 🧔 👩 🧔‍♀️ 🧓 👴 👵 🙍 🙎 🙅 🙆 💁 🙋
                🧏 🙇 🤦 🤷 👮 🕵️ 💂 🥷 👷 🫅 🤴 👸 👳 👲 🧕 🤵 👰 🤰 🫃 🫄
                🤱 👼 🎅 🤶 🦸 🦹 🧙 🧚 🧛 🧜 🧝 🧞 🧟 💆 💇 🚶 🧍 🧎 🏃 💃
                🕺 🕴️ 👯 🧖 🧗 🤺 🏇 ⛷️ 🏂 🏌️ 🏄 🚣 🏊 ⛹️ 🏋️ 🚴 🚵 🤸 🤼
                🤽 🤾 🤹 🧘 🛀 🛌 👭 👫 👬 💏 💑 🗣️ 👤 👥 🫂 👣 🧑‍⚕️ 🧑‍🎓
                🧑‍🏫 🧑‍⚖️ 🧑‍🌾 🧑‍🍳 🧑‍🔧 🧑‍🏭 🧑‍💼 🧑‍🔬 🧑‍💻 🧑‍🎤 🧑‍🎨
                🧑‍✈️ 🧑‍🚀 🧑‍🚒
                """)
        case .animals:
            Self.list("""
                🐵 🐒 🦍 🦧 🐶 🐕 🦮 🐕‍🦺 🐩 🐺 🦊 🦝 🐱 🐈 🐈‍⬛ 🦁 🐯 🐅
                🐆 🐴 🫎 🫏 🐎 🦄 🦓 🦌 🦬 🐮 🐂 🐃 🐄 🐷 🐖 🐗 🐽 🐏 🐑
                🐐 🐪 🐫 🦙 🦒 🐘 🦣 🦏 🦛 🐭 🐁 🐀 🐹 🐰 🐇 🐿️ 🦫 🦔 🦇
                🐻 🐻‍❄️ 🐨 🐼 🦥 🦦 🦨 🦘 🦡 🐾 🦃 🐔 🐓 🐣 🐤 🐥 🐦 🐧
                🕊️ 🦅 🦆 🦢 🦉 🦤 🪶 🦩 🦚 🦜 🪽 🐦‍⬛ 🪿 🐦‍🔥 🐸 🐊 🐢 🦎
                🐍 🐲 🐉 🦕 🦖 🐳 🐋 🐬 🦭 🐟 🐠 🐡 🦈 🐙 🐚 🪸 🪼 🐌 🦋
                🐛 🐜 🐝 🪲 🐞 🦗 🪳 🕷️ 🕸️ 🦂 🦟 🪰 🪱 🦠 💐 🌸 💮 🪷 🏵️
                🌹 🥀 🌺 🌻 🌼 🌷 🪻 🌱 🪴 🌲 🌳 🌴 🌵 🌾 🌿 ☘️ 🍀 🍁 🍂 🍃
                🍄 🍄‍🟫 🪹 🪺 🪨 🌍 🌎 🌏 🌕 🌖 🌗 🌘 🌑 🌒 🌓 🌔 🌙 🌚 🌛
                🌜 ☀️ 🌝 🌞 ⭐️ 🌟 🌠 ☁️ ⛅️ ⛈️ 🌤️ 🌥️ 🌦️ 🌧️ 🌨️ 🌩️ 🌪️ 🌫️
                🌈 ☂️ ☔️ ⚡️ ❄️ ☃️ ⛄️ ☄️ 🔥 💧 🌊
                """)
        case .food:
            Self.list("""
                🍏 🍎 🍐 🍊 🍋 🍋‍🟩 🍌 🍉 🍇 🍓 🫐 🍈 🍒 🍑 🥭 🍍 🥥 🥝 🍅
                🍆 🥑 🫛 🥦 🥬 🥒 🌶️ 🫑 🌽 🥕 🫒 🧄 🧅 🥔 🍠 🫚 🫘 🥐 🥯
                🍞 🥖 🫓 🥨 🥞 🧇 🧀 🍖 🍗 🥩 🥓 🍔 🍟 🍕 🌭 🥪 🌮 🌯 🫔 🥙
                🧆 🥚 🍳 🥘 🍲 🫕 🥣 🥗 🍿 🧈 🧂 🥫 🍱 🍘 🍙 🍚 🍛 🍜 🍝
                🍢 🍣 🍤 🍥 🥮 🍡 🥟 🥠 🥡 🦀 🦞 🦐 🦑 🦪 🍦 🍧 🍨 🍩 🍪
                🎂 🍰 🧁 🥧 🍫 🍬 🍭 🍮 🍯 🍼 🥛 ☕️ 🫖 🍵 🍶 🍾 🍷 🍸 🍹 🍺
                🍻 🥂 🥃 🫗 🥤 🧋 🧃 🧉 🧊 🥢 🍽️ 🍴 🥄 🔪 🫙 🏺
                """)
        case .activities:
            Self.list("""
                ⚽️ 🏀 🏈 ⚾️ 🥎 🎾 🏐 🏉 🥏 🎱 🪀 🏓 🏸 🏒 🏑 🥍 🏏 🪃 🥅
                ⛳️ 🪁 🏹 🎣 🤿 🥊 🥋 🎽 🛹 🛼 🛷 ⛸️ 🥌 🎿 ⛷️ 🏂 🪂 🏋️ 🤼
                🤸 ⛹️ 🤺 🤾 🏌️ 🏇 🧘 🏄 🏊 🤽 🚣 🧗 🚵 🚴 🏆 🥇 🥈 🥉 🏅
                🎖️ 🏵️ 🎗️ 🎫 🎟️ 🎪 🤹 🎭 🩰 🎨 🎬 🎤 🎧 🎼 🎹 🥁 🪘 🪇 🎷
                🎺 🪗 🎸 🪕 🎻 🪈 🎲 ♟️ 🎯 🎳 🎮 🎰 🧩 🪄 🎉 🎊 🎈 🎁 🎀 🪅
                🪩 🎆 🎇 🧨 ✨ 🎑 🎄 🎋 🎍
                """)
        case .travel:
            Self.list("""
                🚗 🚕 🚙 🚌 🚎 🏎️ 🚓 🚑 🚒 🚐 🛻 🚚 🚛 🚜 🦯 🦽 🦼 🛴 🚲
                🛵 🏍️ 🛺 🚨 🚔 🚍 🚘 🚖 🛞 🚡 🚠 🚟 🚃 🚋 🚞 🚝 🚄 🚅 🚈
                🚂 🚆 🚇 🚊 🚉 ✈️ 🛫 🛬 🛩️ 💺 🛰️ 🚀 🛸 🚁 🛶 ⛵️ 🚤 🛥️ 🛳️
                ⛴️ 🚢 ⚓️ 🛟 ⛽️ 🚧 🚦 🚥 🗺️ 🗿 🗽 🗼 🏰 🏯 🏟️ 🎡 🎢 🎠 ⛲️
                ⛱️ 🏖️ 🏝️ 🏜️ 🌋 ⛰️ 🏔️ 🗻 🏕️ ⛺️ 🛖 🏠 🏡 🏘️ 🏚️ 🏗️ 🏭
                🏢 🏬 🏣 🏤 🏥 🏦 🏨 🏪 🏫 🏩 💒 🏛️ ⛪️ 🕌 🕍 🛕 🕋 ⛩️ 🛤️
                🛣️ 🗾 🎑 🏞️ 🌅 🌄 🌠 🎇 🎆 🌇 🌆 🏙️ 🌃 🌌 🌉 🌁
                """)
        case .objects:
            Self.list("""
                ⌚️ 📱 📲 💻 ⌨️ 🖥️ 🖨️ 🖱️ 🖲️ 🕹️ 🗜️ 💽 💾 💿 📀 📼 📷 📸
                📹 🎥 📽️ 🎞️ 📞 ☎️ 📟 📠 📺 📻 🎙️ 🎚️ 🎛️ 🧭 ⏱️ ⏲️ ⏰ 🕰️
                ⌛️ ⏳ 📡 🔋 🪫 🔌 💡 🔦 🕯️ 🪔 🧯 🛢️ 💸 💵 💴 💶 💷 🪙 💰 💳
                💎 ⚖️ 🪜 🧰 🪛 🔧 🔨 ⚒️ 🛠️ ⛏️ 🪚 🔩 ⚙️ 🪤 🧱 ⛓️ ⛓️‍💥 🧲 🔫
                💣 🧨 🪓 🔪 🗡️ ⚔️ 🛡️ 🚬 ⚰️ 🪦 ⚱️ 🏺 🔮 📿 🧿 🪬 💈 ⚗️ 🔭
                🔬 🕳️ 🩹 🩺 🩻 🩼 💊 💉 🩸 🧬 🦠 🧫 🧪 🌡️ 🧹 🪠 🧺 🧻 🚽
                🚿 🛁 🪥 🪒 🧼 🫧 🪥 🧽 🪣 🧴 🛎️ 🔑 🗝️ 🚪 🪑 🛋️ 🛏️ 🪞 🪟
                🧳 🛒 🎁 🎈 🎏 🎀 🪄 🪅 🪆 🧸 🪀 🪁 🧩 ♟️ 🃏 🀄️ 🎴 🎭 🖼️
                🎨 🧵 🪡 🧶 🪢 👓 🕶️ 🥽 🥼 🦺 👔 👕 👖 🧣 🧤 🧥 🧦 👗 👘
                🥻 🩱 🩲 🩳 👙 👚 🪭 👛 👜 👝 🛍️ 🎒 🩴 👞 👟 🥾 🥿 👠 👡
                🩰 👢 🪮 👑 👒 🎩 🎓 🧢 🪖 ⛑️ 📚 📖 🔖 🧾 📰 🗞️ 📓 📔 📒
                📕 📗 📘 📙 📑 🏷️ ✉️ 📧 📨 📩 📤 📥 📦 📫 📪 📬 📭 📮 🗳️
                ✏️ ✒️ 🖋️ 🖊️ 🖌️ 🖍️ 📝 💼 📁 📂 🗂️ 📅 📆 🗒️ 🗓️ 📇 📈 📉
                📊 📋 📌 📍 📎 🖇️ 📏 📐 ✂️ 🗃️ 🗄️ 🗑️ 🔒 🔓 🔏 🔐
                """)
        case .symbols:
            Self.list("""
                ❤️ 🧡 💛 💚 💙 💜 🤎 🖤 🤍 🩷 🩵 🩶 💔 ❣️ 💕 💞 💓 💗 💖
                💘 💝 💟 ❤️‍🔥 ❤️‍🩹 💯 💢 💥 💫 💦 💨 🕳️ 💣 💬 👁️‍🗨️ 🗨️ 🗯️
                💭 💤 🔥 ✨ ✅ ❌ ❎ ➕ ➖ ➗ ✖️ 🟰 ♾️ ‼️ ⁉️ ❓ ❔ ❕ ❗️ 〰️ ©️
                ®️ ™️ #️⃣ *️⃣ 0️⃣ 1️⃣ 2️⃣ 3️⃣ 4️⃣ 5️⃣ 6️⃣ 7️⃣ 8️⃣ 9️⃣ 🔟 🔴 🟠 🟡
                🟢 🔵 🟣 🟤 ⚫️ ⚪️ 🟥 🟧 🟨 🟩 🟦 🟪 🟫 ⬛️ ⬜️ ◼️ ◻️ ◾️ ◽️
                ▪️ ▫️ 🔶 🔷 🔸 🔹 🔺 🔻 💠 🔘 🔳 🔲 ▶️ ⏩ ⏭️ ⏯️ ◀️ ⏪ ⏮️
                🔼 ⏫ 🔽 ⏬ ⏸️ ⏹️ ⏺️ ⏏️ 🎦 🔅 🔆 📶 🛜 📳 📴 ♀️ ♂️ ⚧️ ✖️
                ➰ ➿ 〽️ ✳️ ✴️ ❇️ ♻️ ⚜️ 🔱 📛 🔰 ⭕️ ☑️ ✔️ ☺️ ☹️ ☠️ ☮️ ✝️
                ☪️ 🕉️ ☸️ ✡️ 🔯 🕎 ☯️ ☦️ 🛐 ⛎ ♈️ ♉️ ♊️ ♋️ ♌️ ♍️ ♎️ ♏️
                ♐️ ♑️ ♒️ ♓️ 🆔 ⚛️ ☢️ ☣️ 📴 📳 🈶 🈚️ 🈸 🈺 🈷️ ✴️ 🆚 🉑
                💮 🉐 ㊙️ ㊗️ 🈴 🈵 🈹 🈲 🅰️ 🅱️ 🆎 🆑 🅾️ 🆘 ❌ ⛔️ 📛 🚫
                💢 ♨️ 🚷 🚯 🚳 🚱 🔞 📵 🚭 ❗️ ❕ ❓ ❔ ‼️ ⁉️ 💯 🔅 🔆 ⚠️ 🚸
                🔱 ⚜️ 🔰 ♻️ ✅ 🈯️ 💹 ❇️ ✳️ ❎ 🌐 💠 Ⓜ️ 🌀 💤 🏧 🚾 ♿️ 🅿️
                🛗 🈳 🈂️ 🛂 🛃 🛄 🛅 🚹 🚺 🚼 ⚧️ 🚻 🚮 🎦 📶 🈁 🔣 ℹ️ 🔤
                🔡 🔠 🆖 🆗 🆙 🆒 🆕 🆓 0️⃣ 1️⃣ 2️⃣ 3️⃣ 4️⃣ 5️⃣ 6️⃣ 7️⃣ 8️⃣ 9️⃣
                🔟 🔢 #️⃣ *️⃣ ⏏️ ▶️ ⏸️ ⏯️ ⏹️ ⏺️ ⏭️ ⏮️ ⏩ ⏪ 🔀 🔁 🔂
                """)
        case .flags:
            Self.list("""
                🏳️ 🏴 🏁 🚩 🏳️‍🌈 🏳️‍⚧️ 🏴‍☠️ 🇺🇳 🇷🇺 🇺🇦 🇧🇾 🇰🇿 🇦🇲 🇦🇿 🇬🇪
                🇺🇿 🇰🇬 🇹🇯 🇹🇲 🇲🇩 🇩🇪 🇫🇷 🇮🇹 🇪🇸 🇵🇹 🇬🇧 🇮🇪 🇳🇱 🇧🇪 🇱🇺 🇨🇭
                🇦🇹 🇵🇱 🇨🇿 🇸🇰 🇭🇺 🇷🇴 🇧🇬 🇬🇷 🇹🇷 🇸🇪 🇳🇴 🇫🇮 🇩🇰 🇮🇸 🇪🇪 🇱🇻
                🇱🇹 🇷🇸 🇭🇷 🇸🇮 🇧🇦 🇲🇪 🇲🇰 🇦🇱 🇨🇾 🇲🇹 🇪🇺 🇺🇸 🇨🇦 🇲🇽 🇧🇷 🇦🇷
                🇨🇱 🇨🇴 🇵🇪 🇺🇾 🇵🇾 🇧🇴 🇻🇪 🇨🇷 🇵🇦 🇨🇺 🇩🇴 🇯🇲 🇯🇵 🇨🇳 🇰🇷 🇮🇳
                🇵🇰 🇧🇩 🇱🇰 🇳🇵 🇹🇭 🇻🇳 🇸🇬 🇲🇾 🇮🇩 🇵🇭 🇲🇳 🇭🇰 🇹🇼 🇦🇪 🇸🇦 🇶🇦
                🇮🇱 🇵🇸 🇯🇴 🇱🇧 🇮🇶 🇮🇷 🇪🇬 🇲🇦 🇩🇿 🇹🇳 🇿🇦 🇳🇬 🇰🇪 🇪🇹 🇬🇭 🇦🇺
                🇳🇿 🇫🇯 🇵🇬 🇦🇶
                """)
        }
    }

    var searchableEmoji: [(String, String)] {
        emoji.map {
            ($0, "\(rawValue) \(searchKeywords) \(Self.aliases[$0] ?? "") \($0)")
        }
    }

    private var searchKeywords: String {
        switch self {
        case .recent: "recent recently недавно последние"
        case .faces: "face smile emotion happy sad laugh cry лицо эмоции улыбка смех грусть слёзы сердце любовь"
        case .people: "people person hand gesture body job люди человек рука жест тело профессия"
        case .animals: "animal nature plant weather животное природа растение погода кот собака"
        case .food: "food drink fruit meal еда напиток фрукт кофе десерт"
        case .activities: "activity sport music game party активность спорт музыка игра праздник"
        case .travel: "travel car train plane place house поездка машина поезд самолёт место дом"
        case .objects: "object phone tool book clothes предмет телефон инструмент книга одежда"
        case .symbols: "symbol heart check warning number arrow символ сердце галочка предупреждение число стрелка"
        case .flags: "flag country флаг страна"
        }
    }

    private static let aliases: [String: String] = [
        "😂": "laughing смех смеюсь",
        "😭": "cry crying плач слёзы",
        "😍": "love eyes влюблён",
        "😘": "kiss поцелуй",
        "🤔": "thinking думаю мысль",
        "👍": "like yes хорошо да",
        "👎": "dislike no плохо нет",
        "🙏": "please thanks prayer спасибо пожалуйста молитва",
        "🔥": "fire hot огонь",
        "❤️": "heart love красное сердце любовь",
        "✅": "check done готово галочка",
        "❌": "cross cancel ошибка отмена",
        "🎉": "party celebration праздник поздравление",
        "🚗": "car машина автомобиль",
        "✈️": "plane flight самолёт полёт",
        "☕️": "coffee кофе",
        "🎁": "gift present подарок",
    ]

    private static func list(_ source: String) -> [String] {
        var seen = Set<String>()
        return source
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { seen.insert($0).inserted }
    }
}

private struct VoiceRecordingSheet: View {
    @Environment(\.nexusAudioFocus) private var audioFocus
    @State private var recorder = NativeVoiceRecorder()
    @State private var startTask: Task<Void, Never>?
    @State private var startGeneration: UInt64 = 0
    @State private var captureScenePhase = ScenePhase.active
    @State private var haptics = CaptureHapticEngine()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    let copy: (String, String) -> String
    let completion: (RecordedVoiceDraft?) -> Void

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(spacing: NexusSpacing.md) {
                    HStack(spacing: NexusSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(copy(
                            "Голосовое сообщение",
                            "Voice message"
                        ))
                        .font(.title3.bold())
                        Text(statusTitle)
                            .font(.subheadline)
                            .foregroundStyle(NexusColor.textSecondary)
                    }
                    Spacer(minLength: NexusSpacing.sm)
                    NexusLiquidCapsule {
                        HStack(spacing: 7) {
                            CaptureLiveIndicator(
                                isRecording: recorder.isRecording,
                                animates: !reduceMotion
                            )
                            Text(Self.duration(recorder.elapsedSeconds))
                                .font(
                                    .callout
                                        .monospacedDigit()
                                        .weight(.semibold)
                                )
                                .contentTransition(
                                    reduceMotion
                                        ? .identity : .numericText()
                                )
                        }
                        .padding(.horizontal, NexusSpacing.sm)
                        .frame(height: NexusControlMetric.minimumTouch)
                    }
                }

                NexusLiquidPanel(cornerRadius: NexusRadius.panel) {
                    waveform
                        .frame(height: 68)
                        .padding(NexusSpacing.md)
                }
                if let error = recorder.errorMessage {
                    Label(
                        error,
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(NexusColor.danger)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, NexusSpacing.md)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(
                        NexusColor.danger.opacity(0.09),
                        in: RoundedRectangle(
                            cornerRadius: NexusRadius.compact,
                            style: .continuous
                        )
                    )
                }
                HStack(spacing: NexusSpacing.xl) {
                    Button(action: { cancel(feedback: true) }) {
                        NexusLiquidOrb(isInteractive: true) {
                            Image(systemName: "xmark")
                                .font(.system(size: 18, weight: .semibold))
                                .frame(width: 54, height: 54)
                                .contentShape(Circle())
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityLabel(copy("Отмена", "Cancel"))

                    Button(action: toggleRecording) {
                        ZStack {
                            Circle()
                                .stroke(
                                    recorder.isRecording
                                        ? NexusColor.danger.opacity(0.24)
                                        : NexusColor.electricBlue.opacity(0.20),
                                    lineWidth: 8
                                )
                                .frame(width: 82, height: 82)
                            Circle()
                                .fill(
                                    recorder.isRecording
                                        ? NexusColor.danger
                                        : NexusColor.electricBlue
                                )
                                .frame(width: 66, height: 66)
                            if recorder.isPreparing {
                                ProgressView().tint(NexusColor.loadingIndicator)
                                    .controlSize(.regular)
                                    .tint(.white)
                            } else {
                                Image(systemName: recorder.isRecording
                                    ? "stop.fill" : "mic.fill")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                                .contentTransition(
                                    reduceMotion
                                        ? .identity
                                        : .symbolEffect(.replace)
                                )
                            }
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .disabled(recorder.isPreparing)
                    .accessibilityLabel(
                        recorder.isRecording
                            ? copy("Завершить запись", "Finish recording")
                            : copy("Начать запись", "Start recording")
                    )
                    .accessibilityIdentifier("voice-recorder-primary")

                    Button {
                        if recorder.isPaused { _ = recorder.resume(audioFocus: audioFocus) }
                        else { recorder.pause() }
                    } label: {
                        NexusLiquidOrb {
                            Image(systemName: recorder.isPaused ? "mic.fill" : "pause.fill")
                                .frame(width: 54, height: 54)
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .disabled(!recorder.isRecording)
                    .accessibilityLabel(copy(recorder.isPaused ? "Продолжить запись" : "Пауза",
                                             recorder.isPaused ? "Resume recording" : "Pause"))
                    }
                    Text(recorder.isRecording
                        ? copy(
                            "Говорите — нажмите стоп, когда закончите",
                            "Speak — tap stop when you are done"
                        )
                        : copy(
                            "Нажмите микрофон, чтобы начать",
                            "Tap the microphone to start"
                        ))
                    .font(.footnote)
                    .foregroundStyle(NexusColor.textSecondary)
                    .multilineTextAlignment(.center)
                }
                .padding(NexusSpacing.lg)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .interactiveDismissDisabled(
            recorder.isRecording || recorder.isPreparing
        )
        .accessibilityIdentifier("voice-recording-sheet")
        .onAppear {
            captureScenePhase = scenePhase
        }
        .onChange(of: recorder.isRecording) { oldValue, newValue in
            if oldValue, !newValue, let draft = recorder.consumeCompletedDraft() {
                completion(draft)
                dismiss()
                return
            }
            guard oldValue, !newValue, recorder.errorMessage != nil else {
                return
            }
            haptics.play(.failed)
        }
        .onChange(of: scenePhase) { _, phase in
            captureScenePhase = phase
            guard (phase == .background
                    && (recorder.isRecording || recorder.isPreparing))
                    || (phase == .inactive && recorder.isRecording)
            else { return }
            invalidateStart()
            recorder.preserveInterruptedRecording()
            if let draft = recorder.consumeCompletedDraft() {
                completion(draft)
                dismiss()
            }
        }
        .onDisappear {
            invalidateStart()
            if recorder.isRecording || recorder.isPreparing {
                recorder.cancel()
            }
        }
    }

    private var waveform: some View {
        CaptureWaveformView(
            samples: recorder.waveformSamples,
            barCount: 48,
            tint: recorder.isRecording
                ? NexusColor.electricBlue : NexusColor.textSecondary,
            isActive: recorder.isRecording && !recorder.isPaused
        )
    }

    private var canvas: Color {
        colorScheme == .dark ? .black : .white
    }

    private var statusTitle: String {
        if recorder.isPreparing {
            return copy("Подготавливаем микрофон…", "Preparing microphone…")
        }
        if recorder.isRecording {
            return copy("Запись", "Recording")
        }
        if recorder.errorMessage != nil {
            return copy("Не удалось начать", "Could not start")
        }
        return copy("Готово к записи", "Ready to record")
    }

    private func toggleRecording() {
        haptics.prepareForCapture()
        if recorder.isRecording {
            guard let value = recorder.finish() else {
                haptics.play(.failed)
                return
            }
            haptics.play(.completed)
            completion(value)
            dismiss()
            return
        }
        guard !recorder.isPreparing else { return }
        invalidateStart()
        let generation = startGeneration
        startTask = Task { @MainActor in
            await recorder.start(audioFocus: audioFocus)
            guard generation == startGeneration else { return }
            startTask = nil
            guard !Task.isCancelled else { return }
            if recorder.isRecording {
                if captureScenePhase != .active {
                    do {
                        try await Task.sleep(for: .milliseconds(600))
                    } catch {
                        return
                    }
                    guard generation == startGeneration,
                          !Task.isCancelled
                    else { return }
                    guard captureScenePhase == .active else {
                        cancel(feedback: false)
                        return
                    }
                }
                haptics.play(.holdRecognized)
            } else if recorder.errorMessage != nil {
                haptics.play(.failed)
            }
        }
    }

    private func cancel(feedback: Bool) {
        invalidateStart()
        if recorder.isRecording || recorder.isPreparing {
            recorder.cancel()
        }
        if feedback {
            haptics.play(.cancelled)
        }
        completion(nil)
        dismiss()
    }

    private func invalidateStart() {
        startGeneration &+= 1
        startTask?.cancel()
        startTask = nil
    }

    private static func duration(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct CaptureLiveIndicator: View {
    let isRecording: Bool
    let animates: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    (isRecording
                        ? NexusColor.danger : NexusColor.electricBlue)
                        .opacity(0.18)
                )
                .frame(width: 17, height: 17)
            Circle()
                .fill(
                    isRecording
                        ? NexusColor.danger : NexusColor.textSecondary
                )
                .frame(width: 8, height: 8)
                .symbolEffect(
                    .pulse,
                    options: .repeating,
                    isActive: isRecording && animates
                )
        }
        .accessibilityHidden(true)
    }
}

/// A Canvas keeps the live waveform to one drawing surface instead of
/// rebuilding dozens of Capsule views every 90 ms.
private struct CaptureWaveformView: View {
    let samples: [Double]
    let barCount: Int
    let tint: Color
    let isActive: Bool

    var body: some View {
        GeometryReader { _ in
            Canvas { context, size in
                let count = max(1, min(barCount, Int(max(0, size.width) / 4)))
                let slot = size.width / CGFloat(count)
                let lineWidth = max(1.5, min(3, slot * 0.46))
                let values = renderedSamples(count: count)

                for index in values.indices {
                    let height = max(
                        4,
                        min(
                            size.height,
                            size.height * CGFloat(values[index])
                        )
                    )
                    let x = (CGFloat(index) + 0.5) * slot
                    var path = Path()
                    path.move(to: CGPoint(
                        x: x,
                        y: (size.height - height) / 2
                    ))
                    path.addLine(to: CGPoint(
                        x: x,
                        y: (size.height + height) / 2
                    ))
                    context.stroke(
                        path,
                        with: .color(tint.opacity(isActive ? 0.92 : 0.30)),
                        style: StrokeStyle(
                            lineWidth: lineWidth,
                            lineCap: .round
                        )
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func renderedSamples(count: Int) -> [Double] {
        let live = Array(samples.suffix(count)).map {
            min(1, max(0.06, $0))
        }
        let missing = max(0, count - live.count)
        let idle = Array(repeating: 0.08, count: missing)
        return idle + live
    }
}

private enum VideoNoteCaptureCommand: Equatable {
    case none
    case finish
    case cancel
}

private enum VideoNoteAccessibilityFocus: Hashable {
    case status
    case finish
}

private enum VideoNotePresentationPhase: Equatable {
    case preparing
    case recording
    case locked
    case finishing
    case cancelling
    case failed
}

private struct VideoNoteRecordingSheet: View {
    @Environment(\.nexusAudioFocus) private var audioFocus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var accessibilityFocus:
        VideoNoteAccessibilityFocus?
    @State private var recorder = NativeVideoNoteRecorder()
    @State private var isFinishing = false
    @State private var hasStartedRecording = false
    @State private var pendingCommand = VideoNoteCaptureCommand.none
    @State private var didComplete = false
    @State private var captureScenePhase = ScenePhase.active
    let preferredCamera: VideoNoteCameraPosition
    let command: VideoNoteCaptureCommand
    let isLocked: Bool
    let isCancelArmed: Bool
    let cancelProgress: Double
    let lockProgress: Double
    let copy: (String, String) -> String
    let onLock: () -> Void
    let onCancelFeedback: () -> Void
    let completion: (RecordedVideoNoteDraft?) -> Void

    var body: some View {
        GeometryReader { proxy in
            let verticalChrome = proxy.safeAreaInsets.top
                + proxy.safeAreaInsets.bottom
                + NexusControlMetric.minimumTouch
                + 60
                + 100
            let diameter = min(
                326,
                max(
                    96,
                    min(
                        proxy.size.width - 64,
                        proxy.size.height - verticalChrome
                    )
                )
            )
            let compactHeight = diameter < 236
            ZStack {
                videoBackdrop.ignoresSafeArea()

                if dynamicTypeSize.isAccessibilitySize {
                    accessibilityVideoLayout(proxy: proxy)
                } else {
                    VStack(spacing: compactHeight
                        ? NexusSpacing.sm : NexusSpacing.md
                    ) {
                        recordingStatus
                            .padding(.top, max(
                                NexusSpacing.sm,
                                proxy.safeAreaInsets.top + 4
                            ))

                        Spacer(minLength: NexusSpacing.sm)

                        ZStack(alignment: .trailing) {
                            videoPreview(diameter: diameter)
                            lockRail
                                .offset(x: 22)
                        }

                        Spacer(minLength: NexusSpacing.sm)

                        recordingControls
                            .padding(.horizontal, 20)
                            .padding(.bottom, max(
                                NexusSpacing.md,
                                proxy.safeAreaInsets.bottom + 8
                            ))
                    }

                    videoErrorNotice
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, proxy.safeAreaInsets.top + 72)
                }
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("video-note-recording-overlay")
        .task {
            captureScenePhase = scenePhase
            accessibilityFocus = .status
            receive(command)
            guard pendingCommand != .cancel, !didComplete else { return }
            _ = recorder.selectCamera(preferredCamera)
            await recorder.start(audioFocus: audioFocus)
            guard !Task.isCancelled, !didComplete else { return }
            hasStartedRecording = recorder.isRecording
            if hasStartedRecording, captureScenePhase != .active {
                do {
                    try await Task.sleep(for: .milliseconds(600))
                } catch {
                    return
                }
                guard !Task.isCancelled, !didComplete else { return }
                guard captureScenePhase == .active else {
                    cancel(feedback: false)
                    return
                }
            }
            applyPendingCommand()
            accessibilityFocus = recorder.isRecording ? .finish : .status
        }
        .onChange(of: command) { _, newCommand in
            receive(newCommand)
        }
        .onChange(of: recorder.isRecording) { oldValue, newValue in
            guard oldValue, !newValue, hasStartedRecording else { return }
            if pendingCommand == .cancel {
                completeOnce(nil)
                return
            }
            guard !isFinishing,
                  let draft = recorder.consumeCompletedDraft()
            else { return }
            completeOnce(draft)
        }
        .onChange(of: presentationPhase) { _, phase in
            accessibilityFocus = switch phase {
            case .recording, .locked:
                .finish
            case .preparing, .finishing, .cancelling, .failed:
                .status
            }
        }
        .onChange(of: scenePhase) { _, phase in
            captureScenePhase = phase
            guard (phase == .background
                    && (recorder.isRecording || recorder.isPreparing))
                    || (phase == .inactive && recorder.isRecording)
            else { return }
            if recorder.isRecording { recorder.preserveInterruptedRecording() }
            else { cancel(feedback: false) }
        }
        .onDisappear {
            if recorder.isRecording || recorder.isPreparing {
                recorder.cancel()
            }
        }
    }

    @ViewBuilder
    private var videoBackdrop: some View {
        if reduceTransparency {
            Color.black.opacity(0.93)
        } else {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.12))
        }
    }

    private func accessibilityVideoLayout(
        proxy: GeometryProxy
    ) -> some View {
        let diameter = min(236, max(140, proxy.size.width - 96))
        return VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: NexusSpacing.md) {
                    recordingStatus
                    videoErrorNotice
                    ZStack(alignment: .trailing) {
                        videoPreview(diameter: diameter)
                        lockRail
                            .offset(x: 18)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, max(
                    NexusSpacing.sm,
                    proxy.safeAreaInsets.top + 4
                ))
                .padding(.bottom, NexusSpacing.md)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)

            recordingControls
                .padding(.horizontal, 20)
                .padding(.bottom, max(
                    NexusSpacing.md,
                    proxy.safeAreaInsets.bottom + 8
                ))
        }
    }

    @ViewBuilder
    private var videoErrorNotice: some View {
        if let error = recorder.errorMessage {
            Label(
                error,
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.footnote.weight(.semibold))
            .foregroundStyle(NexusColor.danger)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(
                .ultraThinMaterial,
                in: RoundedRectangle(
                    cornerRadius: NexusRadius.compact,
                    style: .continuous
                )
            )
        }
    }

    private func videoPreview(diameter: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.18))

            if let session = recorder.captureSession {
                NativeCameraPreview(session: session)
                    .clipShape(Circle())
            } else if recorder.isPreparing {
                ProgressView().controlSize(.large).tint(.white)
            } else {
                Image(systemName: "video.slash.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
            }

            Circle()
                .stroke(Color.white.opacity(0.16), lineWidth: 4)
                .padding(3)

            VideoNoteProgressRing(
                startedAt: recorder.recordingStartedAt,
                maximumDuration: TimeInterval(
                    recorder.maximumDurationSeconds
                ),
                isActive: recorder.isRecording
            )
                .padding(3)

            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
                .padding(9)
        }
        .frame(width: diameter, height: diameter)
        .shadow(
            color: NexusColor.electricBlue.opacity(
                recorder.isRecording ? 0.18 : 0.08
            ),
            radius: 24
        )
        .shadow(color: Color.black.opacity(0.22), radius: 18, y: 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(copy("Предпросмотр камеры", "Camera preview"))
        .accessibilityValue(videoPreviewAccessibilityValue)
        .accessibilityIdentifier("video-note-preview")
    }

    private var recordingStatus: some View {
        NexusLiquidCapsule {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: NexusSpacing.xs) {
                    HStack(spacing: NexusSpacing.sm) {
                        recordingStatusIndicator
                        Spacer(minLength: NexusSpacing.sm)
                        recordingStatusDuration
                    }
                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, NexusSpacing.md)
                .padding(.vertical, NexusSpacing.sm)
                .frame(maxWidth: 300)
            } else {
                HStack(spacing: 9) {
                    recordingStatusIndicator
                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                    Spacer(minLength: NexusSpacing.sm)
                    recordingStatusDuration
                }
                .padding(.horizontal, NexusSpacing.md)
                .frame(
                    maxWidth: 270,
                    minHeight: NexusControlMetric.minimumTouch
                )
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(statusTitle)
        .accessibilityValue(videoPreviewAccessibilityValue)
        .accessibilityFocused(
            $accessibilityFocus,
            equals: .status
        )
    }

    @ViewBuilder
    private var recordingStatusIndicator: some View {
        if presentationPhase == .preparing
            || presentationPhase == .finishing
            || presentationPhase == .cancelling
        {
            ProgressView().tint(NexusColor.loadingIndicator)
                .controlSize(.small)
                .tint(.white)
        } else {
            CaptureLiveIndicator(
                isRecording: recorder.isRecording,
                animates: !reduceMotion
            )
        }
    }

    private var recordingStatusDuration: some View {
        Text(Self.duration(recorder.elapsedSeconds))
            .font(.subheadline.monospacedDigit().weight(.semibold))
            .contentTransition(
                reduceMotion ? .identity : .numericText()
            )
    }

    private var lockRail: some View {
        Button(action: onLock) {
            NexusLiquidCapsule(isInteractive: true) {
                VStack(spacing: 7) {
                    Image(systemName: isLocked
                        ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .contentTransition(
                            reduceMotion ? .identity : .symbolEffect(.replace)
                        )

                    ZStack(alignment: .bottom) {
                        Capsule()
                            .fill(Color.white.opacity(0.16))
                            .frame(width: 3, height: 24)
                        Capsule()
                            .fill(NexusColor.electricBlue)
                            .frame(
                                width: 3,
                                height: CGFloat(max(
                                    2,
                                    24 * min(1, lockProgress)
                                ))
                            )
                    }

                    Image(systemName: isLocked
                        ? "checkmark" : "chevron.up")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(
                    isLocked ? NexusColor.electricBlue : Color.white
                )
                .frame(width: 44, height: 86)
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isLocked || !recorder.isRecording)
        .opacity(recorder.isRecording ? 1 : 0)
        .accessibilityHidden(!recorder.isRecording)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            isLocked
                ? copy("Запись зафиксирована", "Recording locked")
                : copy(
                    "Зафиксировать запись",
                    "Lock recording"
                )
        )
        .accessibilityHint(isLocked
            ? ""
            : copy(
                "Дважды коснитесь или проведите вверх",
                "Double-tap or slide up"
            )
        )
    }

    private var recordingControls: some View {
        VStack(spacing: NexusSpacing.sm) {
            if recorder.canAdjustZoom {
                HStack(spacing: 10) {
                    Image(systemName: "minus.magnifyingglass")
                    Slider(value: Binding(get: { Double(recorder.zoomFactor) },
                                          set: { _ = recorder.setZoomFactor(CGFloat($0)) }),
                           in: Double(recorder.supportedZoomRange.lowerBound)...Double(recorder.supportedZoomRange.upperBound))
                        .tint(.white)
                        .accessibilityLabel(copy("Приближение камеры", "Camera zoom"))
                    Text(String(format: "%.1f×", Double(recorder.zoomFactor)))
                        .font(.caption.monospacedDigit())
                }
                .frame(maxWidth: 300, minHeight: NexusControlMetric.minimumTouch)
                .accessibilityIdentifier("video-note-zoom")
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: NexusSpacing.sm) {
                    videoCaptureGuidance
                    HStack {
                        cancelVideoCaptureButton
                        Spacer(minLength: NexusSpacing.md)
                        finishVideoCaptureButton
                    }
                }
            } else {
                HStack(spacing: NexusSpacing.sm) {
                    cancelVideoCaptureButton
                    videoCaptureGuidance
                    finishVideoCaptureButton
                }
            }
        }
        .accessibilityIdentifier("video-note-controls")
    }

    private var cancelVideoCaptureButton: some View {
        Button(action: { cancel(feedback: true) }) {
            NexusLiquidOrb(isInteractive: true) {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 52, height: 52)
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(copy(
            "Отменить запись",
            "Cancel recording"
        ))
    }

    private var videoCaptureGuidance: some View {
        NexusLiquidCapsule {
            Label(
                controlGuidance,
                systemImage: controlGuidanceIcon
            )
            .font(.footnote.weight(.medium))
            .foregroundStyle(controlGuidanceColor)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            .minimumScaleFactor(0.82)
            .multilineTextAlignment(.center)
            .fixedSize(
                horizontal: false,
                vertical: dynamicTypeSize.isAccessibilitySize
            )
            .padding(.horizontal, NexusSpacing.sm)
            .padding(
                .vertical,
                dynamicTypeSize.isAccessibilitySize ? NexusSpacing.xs : 0
            )
            .offset(x: -CGFloat(min(1, cancelProgress)) * 4)
            .frame(
                maxWidth: .infinity,
                minHeight: NexusControlMetric.regularHeight
            )
        }
    }

    private var finishVideoCaptureButton: some View {
        Button(action: finish) {
            NexusLiquidOrb(isInteractive: true) {
                ZStack {
                    Circle().fill(
                        recorder.isRecording
                            ? NexusColor.electricBlue
                            : Color.white.opacity(0.08)
                    )
                    if isFinishing || pendingCommand == .cancel {
                        ProgressView().tint(NexusColor.loadingIndicator)
                            .controlSize(.regular)
                            .tint(.white)
                    } else if presentationPhase == .failed {
                        Image(systemName: "exclamationmark")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white.opacity(0.48))
                    } else {
                        Image(systemName: isLocked
                            ? "checkmark" : "stop.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(
                                reduceMotion
                                    ? .identity : .symbolEffect(.replace)
                            )
                    }
                }
                .frame(width: 60, height: 60)
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(!recorder.isRecording || isFinishing)
        .opacity(recorder.isRecording ? 1 : 0.46)
        .accessibilityLabel(copy(
            "Завершить видеокружок",
            "Finish video message"
        ))
        .accessibilityIdentifier("video-note-finish")
        .accessibilityFocused(
            $accessibilityFocus,
            equals: .finish
        )
    }

    private var controlGuidance: String {
        switch presentationPhase {
        case .preparing:
            return copy("Готовим камеру", "Preparing camera")
        case .finishing:
            return copy("Сохраняем", "Saving")
        case .cancelling:
            return copy("Отменяем", "Cancelling")
        case .failed:
            return copy("Камера недоступна", "Camera unavailable")
        case .recording, .locked:
            break
        }
        if isLocked {
            return copy("Запись зафиксирована", "Recording locked")
        }
        if isCancelArmed {
            return copy("Отпустите — удалить", "Release to delete")
        }
        return copy("Влево — отмена", "Slide left to cancel")
    }

    private var controlGuidanceIcon: String {
        switch presentationPhase {
        case .preparing:
            return "camera.fill"
        case .finishing:
            return "checkmark.circle"
        case .cancelling:
            return "xmark.circle"
        case .failed:
            return "exclamationmark.triangle.fill"
        case .recording, .locked:
            break
        }
        if isLocked { return "lock.fill" }
        if isCancelArmed { return "trash.fill" }
        return "chevron.left.2"
    }

    private var controlGuidanceColor: Color {
        if presentationPhase == .failed || isCancelArmed {
            return NexusColor.danger
        }
        if isLocked {
            return NexusColor.electricBlue
        }
        return .white
    }

    private var presentationPhase: VideoNotePresentationPhase {
        if pendingCommand == .cancel {
            return .cancelling
        }
        if recorder.errorMessage != nil {
            return .failed
        }
        if isFinishing {
            return .finishing
        }
        if recorder.isPreparing {
            return .preparing
        }
        if recorder.isRecording {
            return isLocked ? .locked : .recording
        }
        return .preparing
    }

    private var statusTitle: String {
        switch presentationPhase {
        case .preparing:
            return copy("Подготовка камеры", "Preparing camera")
        case .recording:
            return copy("Видеосообщение", "Video message")
        case .locked:
            return copy("Запись зафиксирована", "Recording locked")
        case .finishing:
            return copy("Сохраняем видеокружок", "Saving video message")
        case .cancelling:
            return copy("Отменяем запись", "Cancelling recording")
        case .failed:
            return copy("Не удалось начать", "Could not start")
        }
    }

    private var videoPreviewAccessibilityValue: String {
        let state = switch presentationPhase {
        case .preparing:
            copy("камера подготавливается", "preparing camera")
        case .recording:
            copy("идёт запись", "recording")
        case .locked:
            copy("запись зафиксирована", "recording locked")
        case .finishing:
            copy("запись сохраняется", "saving recording")
        case .cancelling:
            copy("запись отменяется", "cancelling recording")
        case .failed:
            copy("запись не началась", "recording did not start")
        }
        return Self.duration(recorder.elapsedSeconds) + ", " + state
    }

    private func finish() {
        guard !didComplete, !isFinishing else { return }
        guard recorder.isRecording else {
            if pendingCommand != .cancel {
                pendingCommand = .finish
            }
            return
        }
        pendingCommand = .none
        isFinishing = true
        Task { @MainActor in
            let draft = await recorder.finish()
            completeOnce(draft)
        }
    }

    private func cancel(feedback: Bool) {
        guard !didComplete, pendingCommand != .cancel else { return }
        pendingCommand = .cancel
        if feedback {
            onCancelFeedback()
        }
        let waitsForRecordingDelegate = recorder.isRecording
        if waitsForRecordingDelegate {
            hasStartedRecording = true
        }
        if waitsForRecordingDelegate || recorder.isPreparing {
            recorder.cancel()
        }
        if !waitsForRecordingDelegate {
            completeOnce(nil)
        }
    }

    private func receive(_ command: VideoNoteCaptureCommand) {
        switch command {
        case .none:
            break
        case .finish:
            guard pendingCommand != .cancel, !didComplete else { return }
            pendingCommand = .finish
            applyPendingCommand()
        case .cancel:
            cancel(feedback: false)
        }
    }

    private func applyPendingCommand() {
        switch pendingCommand {
        case .none:
            break
        case .finish:
            finish()
        case .cancel:
            cancel(feedback: false)
        }
    }

    private func completeOnce(_ draft: RecordedVideoNoteDraft?) {
        guard !didComplete else { return }
        didComplete = true
        completion(draft)
    }

    private static func duration(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct VideoNoteProgressRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let startedAt: Date?
    let maximumDuration: TimeInterval
    let isActive: Bool

    var body: some View {
        TimelineView(.animation(
            minimumInterval: reduceMotion ? 1 : 1.0 / 30.0,
            paused: !isActive
        )) { timeline in
            Circle()
                .trim(from: 0, to: progress(at: timeline.date))
                .stroke(
                    AngularGradient(
                        colors: [
                            NexusColor.electricBlue,
                            NexusColor.cyan,
                            NexusColor.electricBlue,
                        ],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func progress(at date: Date) -> Double {
        guard isActive, let startedAt, maximumDuration > 0 else { return 0 }
        return min(
            1,
            max(0, date.timeIntervalSince(startedAt) / maximumDuration)
        )
    }
}

#if canImport(UIKit)
private struct NativeCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: CameraPreviewView, context: Context) {
        _ = context
        if view.previewLayer.session !== session {
            view.previewLayer.session = session
        }
    }

    final class CameraPreviewView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}
#else
private struct NativeCameraPreview: View {
    let session: AVCaptureSession

    var body: some View {
        _ = session
        return Color.black
    }
}
#endif

private struct MediaMessageContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.nexusMessageIsOutgoing) private var isOutgoing
    @Bindable var store: MessagingStore
    let caption: String?
    let attachments: [MediaAttachment]
    let viewerTitle: String
    let messageDate: Date
    let canDelete: Bool
    let delete: () -> Void
    let copy: (String, String) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if ConversationPresentation.usesCompactMediaGrid(attachments) {
                GeometryReader { proxy in
                    let gridWidth = min(
                        NexusConversationMetric.messageMediaGridMaximumWidth,
                        max(1, proxy.size.width)
                    )

                    VStack(
                        alignment: .leading,
                        spacing: NexusConversationMetric.messageMediaGridSpacing
                    ) {
                        ForEach(
                            Array(compactGridRows.enumerated()),
                            id: \.offset
                        ) { _, row in
                            let rowSpacing = CGFloat(max(0, row.count - 1))
                                * NexusConversationMetric.messageMediaGridSpacing
                            let cellWidth = max(
                                1,
                                (gridWidth - rowSpacing) / CGFloat(row.count)
                            )

                            HStack(
                                spacing: NexusConversationMetric
                                    .messageMediaGridSpacing
                            ) {
                                ForEach(row, id: \.self) { index in
                                    MediaAttachmentCard(
                                        store: store,
                                        attachment: attachments[index],
                                        viewerTitle: viewerTitle,
                                        messageDate: messageDate,
                                        canDelete: canDelete,
                                        delete: delete,
                                        copy: copy,
                                        albumCellSize: CGSize(
                                            width: cellWidth,
                                            height: NexusConversationMetric
                                                .messageMediaGridCellHeight
                                        ),
                                        albumOverflowCount:
                                            index == compactGridRows.last?.last
                                                ? compactGridOverflowCount
                                                : 0
                                    )
                                    .transition(
                                        reduceMotion
                                            ? .opacity
                                            : .scale(scale: 0.96)
                                                .combined(with: .opacity)
                                    )
                                }
                            }
                        }
                    }
                    .frame(width: gridWidth, alignment: .leading)
                    .overlay(alignment: .topLeading) {
                        if attachments.count > 4 {
                            Label(
                                attachments.count.formatted(),
                                systemImage: "photo.on.rectangle.angled"
                            )
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 26)
                            .background(
                                Color.black.opacity(0.58),
                                in: Capsule(style: .continuous)
                            )
                            .overlay {
                                Capsule(style: .continuous)
                                    .stroke(
                                        Color.white.opacity(0.24),
                                        lineWidth: 0.5
                                    )
                            }
                            .padding(7)
                            .accessibilityLabel(copy(
                                "Фотографий: \(attachments.count)",
                                "Photos: \(attachments.count)"
                            ))
                        }
                    }
                }
                .frame(
                    maxWidth: NexusConversationMetric
                        .messageMediaGridMaximumWidth
                )
                .frame(height: compactGridHeight)
            } else {
                ForEach(attachments) { attachment in
                    MediaAttachmentCard(
                        store: store,
                        attachment: attachment,
                        viewerTitle: viewerTitle,
                        messageDate: messageDate,
                        canDelete: canDelete,
                        delete: delete,
                        copy: copy
                    )
                }
            }
            if let caption, !caption.isEmpty {
                MessageTextAndLinkPreview(
                    text: caption,
                    textColor: mediaPalette.primaryText(
                        for: mediaDirection
                    ),
                    accent: mediaPalette.accent,
                    background: mediaPalette.replyBackground(for: mediaDirection)
                )
                .padding(.horizontal, usesEdgeVisualLayout ? 7 : 0)
                .padding(.bottom, usesEdgeVisualLayout ? 2 : 0)
            }
        }
    }

    private var usesEdgeVisualLayout: Bool {
        !attachments.isEmpty && attachments.allSatisfy {
            !$0.isProtected
                && !$0.isViewOnce
                && [.photo, .video, .videoNote, .gif].contains($0.kind)
        }
    }

    private var mediaDirection: NexusMessageBubbleDirection {
        isOutgoing ? .outgoing : .incoming
    }

    private var mediaPalette: NexusMessagePalette {
        .resolved(
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        )
    }

    private var compactGridRows: [[Int]] {
        ConversationPresentation.compactMediaGridRows(
            attachmentCount: attachments.count
        )
    }

    private var compactGridHeight: CGFloat {
        let rowCount = compactGridRows.count
        guard rowCount > 0 else { return 0 }
        return CGFloat(rowCount)
            * NexusConversationMetric.messageMediaGridCellHeight
            + CGFloat(rowCount - 1)
                * NexusConversationMetric.messageMediaGridSpacing
    }

    private var compactGridOverflowCount: Int {
        max(0, attachments.count - compactGridRows.flatMap { $0 }.count)
    }
}

private extension OrdinaryMediaPreparationPhase {
    var motionIdentity: String {
        switch self {
        case .idle: "idle"
        case .loading: "loading"
        case .ready: "ready"
        case .failed: "failed"
        }
    }
}

/// Cross-fades only the media card payload. Keeping the animation below the
/// message row prevents image/video readiness from animating the whole chat.
private struct OrdinaryMediaPhaseMotion<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let phase: OrdinaryMediaPreparationPhase
    let content: Content

    init(
        phase: OrdinaryMediaPreparationPhase,
        @ViewBuilder content: () -> Content
    ) {
        self.phase = phase
        self.content = content()
    }

    var body: some View {
        ZStack {
            content
                .id(phase.motionIdentity)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .scale(scale: 0.985).combined(with: .opacity)
                )
        }
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: phase.motionIdentity
        )
    }
}

private struct MediaAttachmentCard: View {
    @Environment(\.nexusMessageIsOutgoing) private var isOutgoing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Bindable var store: MessagingStore
    let attachment: MediaAttachment
    let viewerTitle: String
    let messageDate: Date
    let canDelete: Bool
    let delete: () -> Void
    let copy: (String, String) -> String
    let albumCellSize: CGSize?
    let albumOverflowCount: Int

    @State private var requestedDocumentPreview = false
    @State private var previewDocument: OrdinaryDocumentPreview?
    @State private var imagePreview: OrdinaryImagePreview?
    @State private var gallerySelection: AssetID
    @Namespace private var mediaViewerTransitionNamespace

    init(
        store: MessagingStore,
        attachment: MediaAttachment,
        viewerTitle: String,
        messageDate: Date,
        canDelete: Bool,
        delete: @escaping () -> Void,
        copy: @escaping (String, String) -> String,
        albumCellSize: CGSize? = nil,
        albumOverflowCount: Int = 0
    ) {
        self.store = store
        self.attachment = attachment
        _gallerySelection = State(initialValue: attachment.assetID)
        self.viewerTitle = viewerTitle
        self.messageDate = messageDate
        self.canDelete = canDelete
        self.delete = delete
        self.copy = copy
        self.albumCellSize = albumCellSize
        self.albumOverflowCount = max(0, albumOverflowCount)
    }

    @ViewBuilder
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if attachment.isProtected || attachment.isViewOnce {
                    Label {
                        Text(attachment.isViewOnce
                            ? copy("Одноразовое медиа", "View-once media")
                            : copy("Защищённое медиа", "Protected media"))
                            .font(.subheadline.weight(.semibold))
                    } icon: {
                        Image(systemName: "lock.shield.fill")
                    }
                    .foregroundStyle(NexusColor.warning)
                    .padding(NexusSpacing.sm)
                } else {
                    switch attachment.kind {
                    case .photo, .sticker:
                        photo
                    case .gif:
                        if isVideoBackedGIF {
                            video
                        } else {
                            photo
                        }
                    case .video, .videoNote:
                        video
                    case .voice, .audio:
                        audio
                    case .document:
                        document
                    default:
                        generic(
                            icon: icon,
                            title: attachment.fileName ?? localizedKind
                        )
                    }
                }
            }
            if !attachment.isProtected, !attachment.isViewOnce,
               attachment.kind == .gif,
               let attribution = gifAttribution
            {
                if attachment.isKlipyReference {
                    Image("PoweredByKlipy")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 104, maxHeight: 22)
                        .accessibilityLabel("Powered by KLIPY")
                } else {
                    Text(attribution)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(NexusColor.textSecondary)
                        .lineLimit(1)
                        .accessibilityLabel(attribution)
                }
            }
        }
        .onAppear {
            guard !attachment.isProtected, !attachment.isViewOnce,
                  attachment.kind != .document
            else { return }
            store.prepareMedia(attachment)
            if isVideoBackedGIF {
                store.preparePoster(attachment)
            }
        }
        .ordinaryImagePreview(item: $imagePreview) { preview in
            photoGallery(preview)
            .nexusMediaZoomTransition(
                sourceID: attachment.assetID,
                namespace: mediaViewerTransitionNamespace
            )
        }
    }

    private var galleryPhotos: [MediaAttachment] {
        guard !store.isRevoked else { return [] }
        let photos = store.messages.flatMap { message -> [MediaAttachment] in
            guard case let .media(_, items) = message.content else { return [] }
            return items.filter { $0.kind == .photo && !$0.isProtected && !$0.isViewOnce }
        }
        guard let index = photos.firstIndex(where: { $0.assetID == attachment.assetID }) else { return [attachment] }
        let start = max(0, min(index - 49, photos.count - 100))
        return Array(photos[start..<min(photos.count, start + 100)])
    }

    @ViewBuilder
    private func photoGallery(_ initial: OrdinaryImagePreview) -> some View {
        if attachment.kind == .photo {
            ConversationMediaGallery(attachments: galleryPhotos, selection: $gallerySelection, copy: copy) { item, _ in
                Group {
                    if case let .ready(url) = store.mediaResourcePhase(for: item) {
                        OrdinaryImagePreviewSheet(
                            preview: OrdinaryImagePreview(url: url, title: viewerTitle,
                                date: galleryDate(for: item) ?? initial.date),
                            store: store, attachment: item,
                            canDelete: item.assetID == attachment.assetID && canDelete,
                            delete: delete, copy: copy,
                            failure: { store.mediaPlaybackFailed(item) }
                        )
                    } else if case .failed = store.mediaResourcePhase(for: item) {
                        VStack(spacing: 16) {
                            Text(copy("Не удалось загрузить фото", "Could not load photo"))
                            Button(copy("Повторить", "Retry")) { store.prepareMedia(item, forceRefresh: true) }
                        }
                        .foregroundStyle(.white)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .task(id: item.assetID) { store.prepareMedia(item) }
            }
        } else {
            OrdinaryImagePreviewSheet(preview: initial, store: store, attachment: attachment,
                                      canDelete: canDelete, delete: delete, copy: copy,
                                      failure: { store.mediaPlaybackFailed(attachment) })
        }
    }

    private func galleryDate(for item: MediaAttachment) -> Date? {
        store.messages.first { message in
            guard case let .media(_, items) = message.content else { return false }
            return items.contains { $0.assetID == item.assetID }
        }?.createdAt
    }

    private var photo: some View {
        let phase = store.mediaResourcePhase(for: attachment)
        return OrdinaryMediaPhaseMotion(phase: phase) {
            switch phase {
            case let .ready(url):
                Button {
                    gallerySelection = attachment.assetID
                    imagePreview = OrdinaryImagePreview(
                        url: url,
                        title: viewerTitle,
                        date: messageDate
                    )
                } label: {
                    photoSurface(url)
                        .nexusMediaTransitionSource(
                            sourceID: attachment.assetID,
                            namespace: mediaViewerTransitionNamespace
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copy(
                    "Открыть изображение",
                    "Open image"
                ))
            case .idle, .loading:
                mediaProgress(title: copy("Загружаем изображение…", "Loading image…"))
            case let .failed(message):
                mediaFailure(message)
            }
        }
    }

    @ViewBuilder
    private func photoSurface(_ url: URL) -> some View {
        if let albumCellSize {
            remotePhoto(url)
                .frame(
                    width: albumCellSize.width,
                    height: albumCellSize.height
                )
                .clipped()
                .clipShape(RoundedRectangle(
                    cornerRadius: 4,
                    style: .continuous
                ))
                .overlay {
                    if albumOverflowCount > 0 {
                        ZStack {
                            Color.black.opacity(0.48)
                            Text("+\(albumOverflowCount)")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                        }
                        .accessibilityLabel(
                            "\(albumOverflowCount) more attachments"
                        )
                    }
                }
        } else if attachment.kind == .sticker {
            remotePhoto(url)
                .frame(width: 184, height: 184)
        } else {
            remotePhoto(url)
                .frame(
                    minWidth: 180,
                    idealWidth: 250,
                    maxWidth: 290,
                    minHeight: 160,
                    maxHeight: 320
                )
                .clipShape(RoundedRectangle(
                    cornerRadius: 16,
                    style: .continuous
                ))
        }
    }

    @ViewBuilder
    private func remotePhoto(_ url: URL) -> some View {
        #if canImport(UIKit)
        if attachment.kind == .gif, attachment.isKlipyReference {
            NexusRemoteAnimatedImage(url: url, contentMode: .fill) { phase in
                switch phase {
                case .failure:
                    imageFailure
                case .loading:
                    imageProgress
                }
            }
        } else {
            ordinaryRemotePhoto(url)
        }
        #else
        ordinaryRemotePhoto(url)
        #endif
    }

    @ViewBuilder
    private func ordinaryRemotePhoto(_ url: URL) -> some View {
        NexusRemoteImage(
            url: url,
            transaction: Transaction(
                animation: reduceMotion ? nil : NexusMotion.quick
            ),
            targetSize: ConversationMediaDecodeSizing.photoTargetSize(
                kind: attachment.kind,
                albumCellSize: albumCellSize
            )
        ) { phase in
            switch phase {
            case let .success(image):
                if attachment.kind == .sticker {
                    image.resizable().scaledToFit()
                } else {
                    image.resizable().scaledToFill()
                }
            case .failure:
                imageFailure
            case .empty:
                imageProgress
            }
        }
    }

    private var imageFailure: some View {
        generic(
            icon: "photo.badge.exclamationmark",
            title: copy(
                "Не удалось загрузить изображение",
                "Could not load image"
            )
        )
        .onAppear { store.mediaPlaybackFailed(attachment) }
    }

    private var imageProgress: some View {
        ZStack {
            Color.primary.opacity(0.055)
            ProgressView().tint(NexusColor.loadingIndicator)
        }
    }

    private var gifAttribution: String? {
        if let value = attachment.attribution?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ), !value.isEmpty {
            return value
        }
        return attachment.isKlipyReference ? "Powered by KLIPY" : nil
    }

    private var video: some View {
        let phase = store.mediaResourcePhase(for: attachment)
        return OrdinaryMediaPhaseMotion(phase: phase) {
            switch phase {
            case let .ready(url):
                NativeVideoAttachment(
                    store: store,
                    attachment: attachment,
                    url: url,
                    posterTargetSize: ConversationMediaDecodeSizing
                        .loopingVideoPosterTargetSize(
                            albumCellSize: albumCellSize
                        ),
                    viewerTitle: viewerTitle,
                    messageDate: messageDate,
                    canDelete: canDelete,
                    delete: delete,
                    copy: copy,
                    failure: { store.mediaPlaybackFailed(attachment) }
                )
                .environment(\.nexusVideoNotePresentation,
                             attachment.kind == .videoNote)
                .environment(\.nexusLoopingSilentVideoPresentation,
                             attachment.kind == .gif)
                // A stable asset can receive a newer immutable media-document
                // revision without changing its playback URL. Recreate all
                // player/poster state at that boundary so a frame from the
                // losing revision cannot suppress the new poster.
                .id([
                    url.absoluteString,
                    attachment.documentID ?? attachment.document?.id ?? "",
                    String(
                        attachment.documentRevision
                            ?? attachment.document?.revision
                            ?? 0
                    ),
                ].joined(separator: "#"))
            case .idle, .loading:
                mediaProgress(title: copy("Готовим видео…", "Preparing video…"))
            case let .failed(message):
                mediaFailure(message)
            }
        }
    }

    /// Backend handoff 0035 may represent a GIF as an MP4 media document for
    /// efficient, looping playback. Treating that URL as a bitmap would show a
    /// permanent decode error even though the receipt itself is valid.
    private var isVideoBackedGIF: Bool {
        guard attachment.kind == .gif else { return false }
        if attachment.document?.primary?.mimeType
            .lowercased().hasPrefix("video/") == true
        {
            return true
        }
        if attachment.mimeType?.lowercased().hasPrefix("video/") == true {
            return true
        }
        return attachment.playbackURL?.pathExtension.lowercased() == "mp4"
            || attachment.remoteURL?.pathExtension.lowercased() == "mp4"
    }

    private var audio: some View {
        let phase = store.mediaResourcePhase(for: attachment)
        return OrdinaryMediaPhaseMotion(phase: phase) {
            switch phase {
            case let .ready(url):
                NativeAudioAttachment(
                    assetID: attachment.assetID,
                    documentRevision: attachment.documentRevision,
                    url: url,
                    waveformSamples: attachment.waveformSamples,
                    duration: attachment.duration,
                    isVoice: attachment.kind == .voice,
                    title: attachment.kind == .voice
                        ? copy("Голосовое сообщение", "Voice message")
                        : attachment.fileName
                            ?? copy("Аудио", "Audio"),
                    failure: { [weak store, attachment] in
                        store?.mediaPlaybackFailed(attachment)
                    }
                )
                .id(url)
                .disabled(store.isRevoked)
            case .idle, .loading:
                mediaProgress(title: copy("Готовим аудио…", "Preparing audio…"))
            case let .failed(message):
                mediaFailure(message)
            }
        }
    }

    private var document: some View {
        Button {
            requestedDocumentPreview = true
            if case let .ready(url) = store.documentResourcePhase(
                for: attachment
            ) {
                previewDocument = OrdinaryDocumentPreview(url: url)
            } else {
                store.prepareDocument(attachment)
            }
        } label: {
            ZStack(alignment: .trailing) {
                generic(
                    icon: "doc.fill",
                    title: attachment.fileName ?? copy("Документ", "Document")
                )
                if documentIsLoading {
                    ProgressView().tint(NexusColor.loadingIndicator)
                        .controlSize(.small)
                        .tint(mediaAccent)
                        .padding(.trailing, 4)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(documentIsLoading)
        .accessibilityHint(copy(
            "Скачать безопасную копию и открыть предпросмотр; поделиться можно в предпросмотре",
            "Download and preview a safe copy; sharing is available in the preview"
        ))
        .onChange(of: store.documentResourcePhase(for: attachment)) {
            _, value in
            guard requestedDocumentPreview, case let .ready(url) = value
            else { return }
            requestedDocumentPreview = false
            previewDocument = OrdinaryDocumentPreview(url: url)
        }
        .sheet(item: $previewDocument) { document in
            OrdinaryDocumentPreviewSheet(document: document, copy: copy)
        }
    }

    private var documentIsLoading: Bool {
        if case .loading = store.documentResourcePhase(for: attachment) {
            return true
        }
        return false
    }

    @ViewBuilder
    private func mediaProgress(title: String) -> some View {
        if mediaUsesVisualSkeleton {
            visualMediaFootprint {
                ZStack(alignment: .bottom) {
                    mediaVisualShape
                        .fill(Color.primary.opacity(
                            colorScheme == .dark ? 0.11 : 0.065
                        ))

                    ProgressView().tint(NexusColor.loadingIndicator)
                        .controlSize(.regular)
                        .tint(NexusColor.loadingIndicator)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Text(title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(NexusColor.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.bottom, 9)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: NexusSpacing.sm) {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.small)
                    .tint(NexusColor.loadingIndicator)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(NexusColor.textSecondary)
            }
            .frame(minHeight: 54)
        }
    }

    private var mediaUsesVisualSkeleton: Bool {
        [.photo, .video, .videoNote, .gif, .sticker]
            .contains(attachment.kind)
    }

    private var mediaVisualShape: AnyShape {
        if attachment.kind == .videoNote {
            return AnyShape(Circle())
        }
        return AnyShape(RoundedRectangle(
            cornerRadius: albumCellSize == nil
                ? (attachment.kind == .sticker ? 24 : 16)
                : 4,
            style: .continuous
        ))
    }

    @ViewBuilder
    private func visualMediaFootprint<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        if let albumCellSize {
            content()
                .frame(
                    width: albumCellSize.width,
                    height: albumCellSize.height
                )
                .clipShape(mediaVisualShape)
        } else if attachment.kind == .videoNote {
            content()
                .frame(width: 200, height: 200)
                .clipShape(Circle())
        } else if attachment.kind == .sticker {
            content()
                .frame(width: 184, height: 184)
                .clipShape(mediaVisualShape)
        } else {
            content()
                .frame(
                    minWidth: 190,
                    idealWidth: 250,
                    maxWidth: 290,
                    minHeight: 160,
                    idealHeight: 180,
                    maxHeight: 210
                )
                .clipShape(mediaVisualShape)
        }
    }

    @ViewBuilder
    private func mediaFailure(_: String) -> some View {
        if mediaUsesVisualSkeleton {
            Button { store.retryMedia(attachment) } label: {
                visualMediaFootprint {
                    ZStack {
                        mediaVisualShape
                            .fill(Color.primary.opacity(
                                colorScheme == .dark ? 0.12 : 0.075
                            ))
                        VStack(spacing: 7) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(NexusColor.warning)
                                .frame(width: 42, height: 42)
                                .background(
                                    NexusColor.warning.opacity(0.14),
                                    in: Circle()
                                )
                            Text(copy(
                                "Повторить загрузку",
                                "Retry loading"
                            ))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(NexusColor.textPrimary)
                            .lineLimit(1)
                        }
                    }
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(copy(
                "Медиа недоступно. Повторить загрузку",
                "Media unavailable. Retry loading"
            ))
            .accessibilityHint(copy(
                "Повторно загружает вложение",
                "Attempts to load the attachment again"
            ))
        } else {
            Button { store.retryMedia(attachment) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(NexusColor.warning)
                        .frame(width: 36, height: 36)
                        .background(
                            NexusColor.warning.opacity(0.14),
                            in: Circle()
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(copy(
                            "Медиа недоступно",
                            "Media unavailable"
                        ))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(NexusColor.textPrimary)

                        Text(copy(
                            "Нажмите, чтобы повторить",
                            "Tap to try again"
                        ))
                        .font(.caption)
                        .foregroundStyle(NexusColor.textSecondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(
                    minWidth: 198,
                    maxWidth: 220,
                    minHeight: 58,
                    alignment: .leading
                )
                .background(
                    Color.primary.opacity(0.07),
                    in: RoundedRectangle(
                        cornerRadius: 14,
                        style: .continuous
                    )
                )
                .overlay {
                    RoundedRectangle(
                        cornerRadius: 14,
                        style: .continuous
                    )
                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(copy(
                "Медиа недоступно. Повторить загрузку",
                "Media unavailable. Retry loading"
            ))
            .accessibilityHint(copy(
                "Повторно загружает вложение",
                "Attempts to load the attachment again"
            ))
        }
    }

    private func generic(icon: String, title: String) -> some View {
        HStack(spacing: NexusSpacing.sm) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(
                    mediaIconFill,
                    in: Circle()
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(mediaAccent)
                    .lineLimit(2)
                if let byteCount = attachment.byteCount {
                    Text(ByteCountFormatter.string(
                        fromByteCount: byteCount,
                        countStyle: .file
                    ))
                    .font(.caption)
                    .foregroundStyle(mediaSecondary)
                }
            }
        }
        .padding(.vertical, 3)
        .frame(minWidth: 184, maxWidth: 264, alignment: .leading)
    }

    private var mediaAccent: Color {
        mediaPalette.accent
    }

    private var mediaSecondary: Color {
        mediaPalette.secondaryText
    }

    private var mediaIconFill: Color {
        isOutgoing && colorScheme == .dark
            ? mediaPalette.reactionBackground
            : mediaAccent
    }

    private var mediaPalette: NexusMessagePalette {
        .resolved(
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        )
    }

    private var localizedKind: String {
        switch attachment.kind {
        case .contact: copy("Контакт", "Contact")
        case .location: copy("Геопозиция", "Location")
        case .poll: copy("Опрос", "Poll")
        case .checklist: copy("Список", "Checklist")
        default: copy("Вложение", "Attachment")
        }
    }

    private var icon: String {
        switch attachment.kind {
        case .contact: "person.crop.circle"
        case .location: "location.fill"
        case .poll: "chart.bar.fill"
        case .checklist: "checklist"
        default: "paperclip"
        }
    }
}

private struct NativeVideoAttachment: View {
    @Bindable var store: MessagingStore
    @State private var playbackURL: URL?
    @State private var playbackSession = InlineVideoPlaybackSession()
    @State private var didFail = false
    @State private var presentsViewer = false
    @State private var inlineSurfaceIsVisible = false
    @State private var preparationGeneration: UInt64 = 0
    @State private var playbackToken = MediaPlaybackCoordinator.Token()
    @Namespace private var mediaViewerTransitionNamespace
    @Environment(\.nexusVideoNotePresentation) private var isVideoNote
    @Environment(\.nexusLoopingSilentVideoPresentation)
    private var isLoopingSilentVideo
    @Environment(\.scenePhase) private var scenePhase
    let attachment: MediaAttachment
    let url: URL
    let posterTargetSize: CGSize
    let viewerTitle: String
    let messageDate: Date
    let canDelete: Bool
    let delete: () -> Void
    let copy: (String, String) -> String
    let failure: () -> Void

    init(
        store: MessagingStore,
        attachment: MediaAttachment,
        url: URL,
        posterTargetSize: CGSize,
        viewerTitle: String,
        messageDate: Date,
        canDelete: Bool,
        delete: @escaping () -> Void,
        copy: @escaping (String, String) -> String,
        failure: @escaping () -> Void
    ) {
        self.store = store
        self.attachment = attachment
        self.url = url
        self.posterTargetSize = posterTargetSize
        self.viewerTitle = viewerTitle
        self.messageDate = messageDate
        self.canDelete = canDelete
        self.delete = delete
        self.copy = copy
        self.failure = failure
    }

    var body: some View {
        content
            .nexusMediaTransitionSource(
                sourceID: attachment.assetID,
                namespace: mediaViewerTransitionNamespace
            )
            .frame(
                minWidth: isVideoNote ? 200 : 190,
                idealWidth: isVideoNote ? 200 : 260,
                maxWidth: isVideoNote ? 200 : 290,
                minHeight: isVideoNote ? 200 : 170,
                idealHeight: isVideoNote ? 200 : 210,
                maxHeight: isVideoNote ? 200 : .infinity
            )
            .clipShape(isVideoNote
                ? AnyShape(Circle())
                : AnyShape(RoundedRectangle(
                    cornerRadius: 16,
                    style: .continuous
                )))
            .task(id: url) {
                preparationGeneration &+= 1
                let generation = preparationGeneration
                if playbackSession.isPrepared(for: url),
                   let preparedURL = playbackSession.preparedURL
                {
                    guard generation == preparationGeneration else { return }
                    playbackURL = preparedURL
                    didFail = false
                    return
                }
                playbackSession.resetPreparation()
                playbackURL = nil
                didFail = false
                do {
                    let resolved = try await NexusPlaybackResourceResolver.shared
                        .playbackURL(for: url)
                    try Task.checkCancellation()
                    guard generation == preparationGeneration else { return }
                    playbackSession.prepare(
                        sourceURL: url,
                        playbackURL: resolved,
                        isMuted: isLoopingSilentVideo
                    )
                    playbackURL = resolved
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled,
                          generation == preparationGeneration
                    else { return }
                    didFail = true
                    failure()
                }
            }
            .onAppear {
                inlineSurfaceIsVisible = true
                synchronizePlaybackVisibility()
                playbackSession.setSceneActive(scenePhase == .active)
            }
            .onChange(of: scenePhase) { _, phase in
                playbackSession.setSceneActive(phase == .active)
            }
            .onDisappear {
                inlineSurfaceIsVisible = false
                preparationGeneration &+= 1
                synchronizePlaybackVisibility()
            }
            .onChange(of: presentsViewer) { _, _ in
                // `fullScreenCover` normally keeps its presenter mounted. The
                // explicit OR also makes the shared-player handoff safe if a
                // future container emits presenter `onDisappear` while the
                // expanded surface is active.
                synchronizePlaybackVisibility()
            }
            .ordinaryVideoPreview(isPresented: $presentsViewer) {
                if let playbackURL {
                    OrdinaryVideoPreviewSheet(
                        player: playbackSession.player,
                        playbackToken: playbackToken,
                        playbackURL: playbackURL,
                        title: viewerTitle,
                        date: messageDate,
                        store: store,
                        attachment: attachment,
                        canDelete: canDelete,
                        delete: delete,
                        copy: copy,
                        failure: failure
                    )
                    .nexusMediaZoomTransition(
                        sourceID: attachment.assetID,
                        namespace: mediaViewerTransitionNamespace
                    )
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if let playbackURL,
               playbackSession.isPrepared(for: url)
            {
                let player = playbackSession.player
                if isVideoNote {
                    PreparedVideoNoteAttachment(
                        player: player,
                        failure: failure
                    )
                } else if isLoopingSilentVideo {
                    PreparedLoopingVideoAttachment(
                        player: player,
                        posterTargetSize: posterTargetSize,
                        posterPhase: store.posterResourcePhase(
                            for: attachment
                        ),
                        posterFailure: {
                            store.posterPlaybackFailed(attachment)
                        },
                        autoplayEligibilityChanged: {
                            playbackSession
                                .setSilentLoopAutoplayEligible($0)
                        },
                        restartLoop: {
                            playbackSession.restartSilentLoopFromBeginning()
                        },
                        failure: failure
                    )
                } else {
                    ZStack(alignment: .topTrailing) {
                        PreparedVideoAttachment(
                            player: player,
                            playbackToken: playbackToken,
                            failure: failure
                        )
                        Button {
                            player.pause()
                            presentsViewer = true
                        } label: {
                            Image(systemName:
                                "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.ultraThinMaterial, in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        .accessibilityLabel(copy(
                            "Открыть видео",
                            "Open video"
                        ))
                    }
                    .id(playbackURL)
                }
            } else if didFail {
                ContentUnavailableView(
                    "Видео недоступно",
                    systemImage: "video.slash"
                )
            } else {
                ProgressView().tint(NexusColor.loadingIndicator)
            }
        }
    }

    private func synchronizePlaybackVisibility() {
        playbackSession.setVisible(
            inlineSurfaceIsVisible || presentsViewer
        )
    }

}

private struct NexusVideoNotePresentationKey: EnvironmentKey {
    static let defaultValue = false
}

private struct NexusLoopingSilentVideoPresentationKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var nexusVideoNotePresentation: Bool {
        get { self[NexusVideoNotePresentationKey.self] }
        set { self[NexusVideoNotePresentationKey.self] = newValue }
    }


    var nexusLoopingSilentVideoPresentation: Bool {
        get { self[NexusLoopingSilentVideoPresentationKey.self] }
        set { self[NexusLoopingSilentVideoPresentationKey.self] = newValue }
    }
}

private struct NexusMediaPlaybackCoordinatorKey: EnvironmentKey {
    static let defaultValue: MediaPlaybackCoordinator? = nil
}

private struct ConversationControlGestureRegionsKey: EnvironmentKey {
    static let defaultValue: ConversationControlGestureRegions? = nil
}

private extension EnvironmentValues {
    var conversationControlGestureRegions: ConversationControlGestureRegions? {
        get { self[ConversationControlGestureRegionsKey.self] }
        set { self[ConversationControlGestureRegionsKey.self] = newValue }
    }
}

private struct ConversationControlGestureRegion: ViewModifier {
    @Environment(\.conversationControlGestureRegions) private var regions
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .global)
                    Color.clear
                        .allowsHitTesting(false)
                        .onAppear { regions?.update(frame, for: id) }
                        .onChange(of: frame, initial: true) { _, frame in
                            regions?.update(frame, for: id)
                        }
                }
            }
            .onDisappear { regions?.remove(id) }
    }
}

private extension EnvironmentValues {
    var nexusMediaPlaybackCoordinator: MediaPlaybackCoordinator? {
        get { self[NexusMediaPlaybackCoordinatorKey.self] }
        set { self[NexusMediaPlaybackCoordinatorKey.self] = newValue }
    }
}

private struct PreparedVideoAttachment: View {
    @Environment(\.nexusMediaPlaybackCoordinator) private var playbackCoordinator
    let playbackToken: MediaPlaybackCoordinator.Token
    let player: AVPlayer
    let failure: () -> Void

    init(
        player: AVPlayer,
        playbackToken: MediaPlaybackCoordinator.Token,
        failure: @escaping () -> Void
    ) {
        self.player = player
        self.playbackToken = playbackToken
        self.failure = failure
    }

    var body: some View {
        VideoPlayer(player: player)
            .onDisappear(perform: teardownPlayback)
            .onReceive(
                player.publisher(for: \.timeControlStatus).removeDuplicates()
            ) { status in
                switch status {
                case .playing, .waitingToPlayAtSpecifiedRate:
                    playbackCoordinator?.activate(playbackToken) {
                        player.pause()
                    }
                case .paused:
                    playbackCoordinator?.deactivate(playbackToken)
                @unknown default:
                    break
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: .AVPlayerItemFailedToPlayToEndTime,
                object: player.currentItem
            )) { _ in reportFailure() }
            .onReceive(NotificationCenter.default.publisher(
                for: .AVPlayerItemNewErrorLogEntry,
                object: player.currentItem
            )) { _ in
                if player.currentItem?.error != nil { reportFailure() }
            }
    }

    private func teardownPlayback() {
        player.pause()
        playbackCoordinator?.deactivate(playbackToken)
    }

    private func reportFailure() {
        teardownPlayback()
        failure()
    }
}

/// Renders MP4-backed GIF documents as silent, looping animation. Reduce
/// Motion turns autoplay off and leaves an explicit play/pause target.
private struct PreparedLoopingVideoAttachment: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let player: AVPlayer
    let posterTargetSize: CGSize
    let posterPhase: OrdinaryMediaPreparationPhase
    let posterFailure: () -> Void
    let autoplayEligibilityChanged: (Bool) -> Void
    let restartLoop: () -> Void
    let failure: () -> Void
    @State private var isPlaying = false
    @State private var hasPresentedVideoFrame = false
    @State private var posterDidSettle = false
    @State private var isVisible = false

    var body: some View {
        ZStack {
            VideoPlayer(player: player)
                .allowsHitTesting(false)

            if !hasPresentedVideoFrame {
                posterLayer
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if reduceMotion, !isPlaying {
                Image(systemName: "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.black.opacity(0.42), in: Circle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard isVisible,
                  reduceMotion,
                  posterDidSettle,
                  player.currentItem != nil
            else { return }
            if isPlaying {
                player.pause()
            } else {
                player.play()
            }
            isPlaying.toggle()
        }
        .onAppear {
            isVisible = true
            player.isMuted = true
            player.actionAtItemEnd = .none
            if !posterDidSettle, !hasPresentedVideoFrame {
                synchronizePosterPhase(posterPhase)
            }
            synchronizeAutoplayEligibility()
        }
        .onDisappear {
            isVisible = false
            autoplayEligibilityChanged(false)
            isPlaying = false
        }
        .onReceive(
            player.publisher(for: \.timeControlStatus).removeDuplicates()
        ) { status in
            switch status {
            case .playing:
                guard posterDidSettle else {
                    // The player and poster resolve independently. Never let
                    // an early playback transition hide a poster that has not
                    // produced either decoded pixels or a terminal failure.
                    player.pause()
                    return
                }
                hasPresentedVideoFrame = true
                isPlaying = true
            case .paused:
                isPlaying = false
            case .waitingToPlayAtSpecifiedRate:
                break
            @unknown default:
                break
            }
        }
        .onChange(of: posterPhase) { _, newPhase in
            synchronizePosterPhase(newPhase)
        }
        .onChange(of: reduceMotion) { _, _ in
            synchronizeAutoplayEligibility()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem
        )) { _ in
            restartLoop()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .AVPlayerItemFailedToPlayToEndTime,
            object: player.currentItem
        )) { _ in failure() }
        .onReceive(NotificationCenter.default.publisher(
            for: .AVPlayerItemNewErrorLogEntry,
            object: player.currentItem
        )) { _ in
            if player.currentItem?.error != nil { failure() }
        }
        .accessibilityLabel("GIF")
        .accessibilityHint(reduceMotion
            ? (isPlaying
                ? "Нажмите, чтобы поставить на паузу"
                : "Нажмите, чтобы воспроизвести")
            : "Воспроизводится без звука")
    }

    @ViewBuilder
    private var posterLayer: some View {
        switch posterPhase {
        case let .ready(url):
            NexusRemoteImage(
                url: url,
                targetSize: posterTargetSize
            ) { phase in
                switch phase {
                case let .success(image):
                    image.resizable().scaledToFill()
                        .onAppear(perform: posterDecoded)
                case .empty:
                    loadingPoster
                case .failure:
                    Color.black.opacity(0.08)
                        .onAppear(perform: posterFailure)
                }
            }
        case .failed:
            Color.black.opacity(0.08)
                .onAppear(perform: posterTerminallyUnavailable)
        case .idle, .loading:
            loadingPoster
        }
    }

    private var loadingPoster: some View {
        ZStack {
            Color.black.opacity(0.08)
            ProgressView().tint(.white)
        }
    }

    private func synchronizePosterPhase(
        _ phase: OrdinaryMediaPreparationPhase
    ) {
        switch phase {
        case .failed:
            posterTerminallyUnavailable()
        case .idle, .loading, .ready:
            // `.ready` means the signed poster resource was resolved; actual
            // image decode still has to call `posterDecoded` below.
            posterDidSettle = false
            hasPresentedVideoFrame = false
            player.pause()
            isPlaying = false
        }
    }

    private func posterDecoded() {
        posterDidSettle = true
        synchronizeAutoplayEligibility()
    }

    private func posterTerminallyUnavailable() {
        posterDidSettle = true
        synchronizeAutoplayEligibility()
    }

    private func synchronizeAutoplayEligibility() {
        autoplayEligibilityChanged(
            isVisible && posterDidSettle && !reduceMotion
        )
    }
}

private struct PreparedVideoNoteAttachment: View {
    @Environment(\.nexusMediaPlaybackCoordinator) private var playbackCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    let player: AVPlayer
    @State private var isPlaying = false
    @State private var isBuffering = false
    @State private var isMuted = true
    @State private var hasChosenMutePreference = false
    @State private var progress = 0.0
    @State private var timeObserver: Any?
    @State private var playbackToken: MediaPlaybackCoordinator.Token
    let failure: () -> Void

    init(player: AVPlayer, failure: @escaping () -> Void) {
        self.player = player
        _playbackToken = State(initialValue: MediaPlaybackCoordinator.Token())
        self.failure = failure
    }

    var body: some View {
        ZStack {
            VideoPlayer(player: player)
                .aspectRatio(1, contentMode: .fill)
                // Native playback chrome is rectangular and can win the tap
                // arena. The circular parent owns playback; the dedicated
                // mute control below stays independently interactive.
                .allowsHitTesting(false)

            Circle()
                .fill(Color.black.opacity(isPlaying ? 0 : 0.18))
                .allowsHitTesting(false)

            if isBuffering {
                ProgressView()
                    .tint(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.black.opacity(0.34), in: Circle())
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else if !isPlaying {
                Image(systemName: "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.black.opacity(0.34), in: Circle())
                    .transition(
                        NexusMotion.popTransition(
                            reduceMotion: reduceMotion
                        )
                    )
                    .allowsHitTesting(false)
            }

            Button(action: togglePlayback) {
                Color.clear.contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(localized(
                isPlaying ? "Приостановить видеокружок" : "Воспроизвести видеокружок",
                isPlaying ? "Pause video note" : "Play video note"
            ))
            .accessibilityValue(isBuffering
                ? localized("Загрузка", "Buffering")
                : localized(isMuted ? "Без звука" : "Со звуком",
                            isMuted ? "Muted" : "Sound on")
                    + ", \(Int(progress * 100))%")
            .accessibilityIdentifier("message-video-note-play")

            VStack {
                Spacer(minLength: 0)
                Button {
                    hasChosenMutePreference = true
                    isMuted.toggle()
                    player.isMuted = isMuted
                } label: {
                    Image(systemName: isMuted
                        ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(
                            reduceMotion
                                ? .identity : .symbolEffect(.replace)
                        )
                        .frame(width: 25, height: 25)
                        .background(Color.black.opacity(0.40), in: Circle())
                        .frame(
                            width: NexusControlMetric.minimumTouch,
                            height: NexusControlMetric.minimumTouch
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localized(
                    isMuted ? "Включить звук" : "Выключить звук",
                    isMuted ? "Unmute" : "Mute"
                ))
                .accessibilityIdentifier("message-video-note-mute")
                .padding(.bottom, 6)
            }

            Circle()
                .stroke(Color.white.opacity(0.22), lineWidth: 3)
                .padding(4)
                .allowsHitTesting(false)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    Color.white.opacity(0.94),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(4)
                .allowsHitTesting(false)
                .animation(
                    reduceMotion ? nil : .linear(duration: 0.1),
                    value: progress
                )
        }
        .contentShape(Circle())
        .animation(reduceMotion ? nil : NexusMotion.quick, value: isPlaying)
        .animation(reduceMotion ? nil : NexusMotion.quick, value: isMuted)
        .onAppear {
            player.isMuted = isMuted
            beginObserving()
        }
        .onDisappear(perform: teardownPlayback)
        .onReceive(
            player.publisher(for: \.timeControlStatus).removeDuplicates()
        ) { status in
            switch status {
            case .playing, .waitingToPlayAtSpecifiedRate:
                playbackCoordinator?.activate(playbackToken) {
                    player.pause()
                    isPlaying = false
                    isBuffering = false
                }
                isPlaying = true
                isBuffering = status == .waitingToPlayAtSpecifiedRate
            case .paused:
                isPlaying = false
                isBuffering = false
                playbackCoordinator?.deactivate(playbackToken)
            @unknown default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem
        )) { _ in
            player.pause()
            player.seek(to: .zero)
            progress = 0
            isPlaying = false
            isBuffering = false
            playbackCoordinator?.deactivate(playbackToken)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .AVPlayerItemFailedToPlayToEndTime,
            object: player.currentItem
        )) { _ in
            isPlaying = false
            isBuffering = false
            playbackCoordinator?.deactivate(playbackToken)
            failure()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .AVPlayerItemNewErrorLogEntry,
            object: player.currentItem
        )) { _ in
            guard player.currentItem?.error != nil else { return }
            isPlaying = false
            isBuffering = false
            playbackCoordinator?.deactivate(playbackToken)
            failure()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("message-video-note")
    }

    private func togglePlayback() {
        if isPlaying {
            player.pause()
            playbackCoordinator?.deactivate(playbackToken)
            isPlaying = false
            isBuffering = false
        } else {
            guard player.currentItem != nil else { return }
            // This player does not autoplay. An explicit first play should
            // be audible, while later choices of the mute control persist.
            if !hasChosenMutePreference {
                isMuted = false
                player.isMuted = false
            }
            playbackCoordinator?.activate(playbackToken) {
                player.pause()
                isPlaying = false
                isBuffering = false
            }
            player.play()
            isPlaying = true
        }
    }

    private func beginObserving() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { time in
            Task { @MainActor in
                guard let duration = player.currentItem?.duration.seconds,
                      duration.isFinite, duration > 0,
                      time.seconds.isFinite
                else { return }
                progress = min(1, max(0, time.seconds / duration))
            }
        }
    }

    private func stopObserving() {
        guard let timeObserver else { return }
        player.removeTimeObserver(timeObserver)
        self.timeObserver = nil
    }

    private func teardownPlayback() {
        player.pause()
        isPlaying = false
        isBuffering = false
        playbackCoordinator?.deactivate(playbackToken)
        stopObserving()
    }

    private func localized(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}

private struct NativeAudioAttachment: View {
    @Environment(\.nexusAudioPlaybackSession) private var sharedSession
    @Environment(\.nexusAudioPlaybackDestination) private var destination
    @Environment(\.nexusMediaPlaybackCoordinator) private var playbackCoordinator
    @Environment(\.locale) private var locale
    @State private var playbackURL: URL?
    @State private var fallbackSession: NexusAudioPlaybackSession?
    @State private var didFail = false
    let assetID: AssetID
    let documentRevision: Int64?
    let url: URL
    let waveformSamples: [Double]
    let duration: Duration?
    let isVoice: Bool
    let title: String
    let failure: @MainActor () -> Void

    private var playbackItem: NexusAudioPlaybackItem? {
        guard let destination else { return nil }
        return NexusAudioPlaybackItem(
            destination: destination, assetID: assetID,
            documentRevision: documentRevision, title: title, isVoice: isVoice,
            durationSeconds: duration.map { Double($0.components.seconds) } ?? 0
        )
    }

    var body: some View {
        Group {
            if let playbackURL, let playbackItem,
               let session = sharedSession ?? fallbackSession
            {
                PreparedAudioAttachment(
                    session: session, item: playbackItem, url: playbackURL,
                    waveformSamples: waveformSamples, failure: failure
                )
            } else {
                HStack(spacing: NexusSpacing.sm) {
                    ProgressView().tint(NexusColor.loadingIndicator)
                        .controlSize(.small)
                    Text(didFail
                        ? localized("Аудио недоступно", "Audio unavailable")
                        : localized("Готовим аудио…", "Preparing audio…"))
                        .font(.caption)
                        .foregroundStyle(NexusColor.textSecondary)
                }
            }
        }
        .task(id: url) {
            playbackURL = nil
            didFail = false
            if sharedSession == nil, fallbackSession == nil, let destination {
                fallbackSession = NexusAudioPlaybackSession(
                    accountID: destination.accountID,
                    driver: AVFoundationAudioPlaybackDriver(),
                    coordinator: playbackCoordinator ?? MediaPlaybackCoordinator()
                )
            }
            do {
                playbackURL = try await NexusPlaybackResourceResolver.shared
                    .playbackURL(for: url)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                didFail = true
                failure()
            }
        }
        .onDisappear {
            // Legacy standalone previews keep their local lifetime. The real
            // app passes an account session, which survives row/navigation loss.
            fallbackSession?.close()
        }
    }

    private func localized(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }
}

private struct PreparedAudioAttachment: View {
    @Environment(\.conversationAudioPlaylist) private var configurePlaylist
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.locale) private var locale
    @Bindable var session: NexusAudioPlaybackSession
    @State private var isSeeking = false
    @State private var haptics = MessageInteractionHapticEngine()
    let item: NexusAudioPlaybackItem
    let url: URL
    let waveformSamples: [Double]
    let failure: @MainActor () -> Void

    private var isCurrent: Bool { session.isCurrent(item) }
    private var isPlaying: Bool { isCurrent && session.isPlaying }
    private var isBuffering: Bool { isCurrent && session.isBuffering }
    private var isVoice: Bool { item.isVoice }
    private var title: String { item.title }
    private var playbackRate: Float { isCurrent ? session.playbackRate : 1 }
    private var positionSeconds: Double {
        get { isCurrent ? session.positionSeconds : 0 }
        nonmutating set {
            guard session.prepare(item, url: url, failure: failure) else { return }
            session.setSeekPosition(newValue)
        }
    }

    var body: some View {
        HStack(spacing: isVoice ? 10 : 9) {
            playButton
            if isVoice {
                voiceDetails
            } else {
                audioDetails
            }
        }
        .padding(.vertical, isVoice ? 0 : 2)
        .modifier(ConversationControlGestureRegion())
        .animation(
            reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88),
            value: isPlaying
        )
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: playbackRate
        )
        .onChange(of: item, initial: true) { _, currentItem in
            session.refreshCurrentItem(currentItem, failure: failure)
        }
        .onDisappear {
            if isSeeking, isCurrent { session.seekChanged(false) }
            isSeeking = false
        }
    }

    private var playButton: some View {
        Button {
            togglePlayback()
        } label: {
            ZStack {
                if isVoice {
                    Circle().fill(playButtonFill)
                } else {
                    Circle()
                        .stroke(voiceInactiveColor.opacity(0.56), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: playbackProgress)
                        .stroke(
                            voiceAccentColor,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Circle().fill(playButtonFill).padding(4)
                }
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.headline)
                    .foregroundStyle(playButtonGlyph)
                    .contentTransition(
                        reduceMotion ? .identity : .symbolEffect(.replace)
                    )
            }
            .frame(
                width: isVoice ? 45 : 44,
                height: isVoice ? 45 : 44
            )
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(
            isPlaying
                ? localized("Пауза", "Pause")
                : localized("Воспроизвести", "Play")
        )
        .accessibilityIdentifier("message-audio-play")
        .accessibilityValue(isBuffering ? localized("Загрузка аудио", "Loading audio") : "")
    }

    private var voiceDetails: some View {
        HStack(alignment: .center, spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                seekableWaveform
                    .frame(minHeight: NexusControlMetric.minimumTouch)
                Text(isBuffering ? localized("Загрузка аудио…", "Loading audio…") : MessageAudioPresentation.timeLabel(
                    position: positionSeconds,
                    duration: totalDurationSeconds,
                    isPlaying: isPlaying
                ))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(voiceSecondaryColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(
                        reduceMotion ? .identity : .numericText()
                    )
                    .accessibilityIdentifier("message-audio-duration")
            }
            playbackRateButton
        }
        .frame(minWidth: 108, idealWidth: 204, maxWidth: 226)
    }

    private var audioDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: NexusSpacing.xs) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                playbackRateButton
            }

            seekableWaveform.frame(minHeight: NexusControlMetric.minimumTouch)

            if isBuffering {
                Text(localized("Загрузка аудио…", "Loading audio…"))
                    .font(.caption2)
                    .foregroundStyle(voiceSecondaryColor)
            }

            HStack {
                Text(Self.format(seconds: positionSeconds))
                    .contentTransition(
                        reduceMotion ? .identity : .numericText()
                    )
                Spacer(minLength: 0)
                Text(Self.format(seconds: totalDurationSeconds))
                    .contentTransition(
                        reduceMotion ? .identity : .numericText()
                    )
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(voiceSecondaryColor)
        }
        .frame(minWidth: 148, idealWidth: 204, maxWidth: 226)
    }

    private var seekableWaveform: some View {
        GeometryReader { geometry in
            ZStack {
                AudioWaveformProgress(
                    samples: waveformSamples,
                    progress: playbackProgress,
                    activeColor: voiceAccentColor,
                    inactiveColor: voiceInactiveColor
                )
                .frame(height: 28)
                .allowsHitTesting(false)
                VStack(spacing: 0) {
                    seekTouchExtension(width: geometry.size.width)
                    Slider(
                        value: Binding(
                            get: { positionSeconds },
                            set: { positionSeconds = $0 }
                        ),
                        in: 0...max(totalDurationSeconds, 0.01),
                        onEditingChanged: seekChanged
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .tint(.clear)
                    .opacity(0.015)
                    .accessibilityLabel(localized("Позиция воспроизведения", "Playback position"))
                    .accessibilityValue("\(Self.format(seconds: positionSeconds)) / \(Self.format(seconds: totalDurationSeconds))")
                    .accessibilityIdentifier("message-audio-seek")
                    seekTouchExtension(width: geometry.size.width)
                }
            }
        }
        .frame(height: NexusControlMetric.minimumTouch)
        .disabled(totalDurationSeconds <= 0)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("message-audio-seek-area")
    }

    /// The system slider keeps its native thumb tracking and adjustable AX
    /// semantics. Its intrinsic height is 31 pt on iOS; make the spare space
    /// above/below it respond too, without overlapping play or speed buttons.
    private func seekTouchExtension(width: CGFloat) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard width > 0, totalDurationSeconds > 0 else { return }
                    if !isSeeking { seekChanged(true) }
                    seekAt(x: value.location.x, width: width)
                }
                .onEnded { value in
                    guard width > 0, totalDurationSeconds > 0 else { return }
                    seekAt(x: value.location.x, width: width)
                    seekChanged(false)
                })
            .accessibilityHidden(true)
    }

    private func seekAt(x: CGFloat, width: CGFloat) {
        guard width.isFinite, width > 0, x.isFinite else { return }
        positionSeconds = min(1, max(0, Double(x / width))) * totalDurationSeconds
    }

    private var playbackRateButton: some View {
        Button(action: advancePlaybackRate) {
            Group {
                Text(Self.rateLabel(playbackRate))
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(voiceAccentColor)
                    .contentTransition(
                        reduceMotion ? .identity : .numericText()
                    )
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .background(
                        playbackRateBackground,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .fixedSize()
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(localized(
            "Скорость воспроизведения",
            "Playback speed"
        ))
        .accessibilityValue(Self.rateLabel(playbackRate))
        .accessibilityIdentifier("message-audio-rate")
    }

    private var voiceAccentColor: Color {
        voicePalette.accent
    }

    private var voiceInactiveColor: Color {
        voicePalette.separatorBackground.opacity(
            colorScheme == .dark ? 1 : 0.82
        )
    }

    private var voiceSecondaryColor: Color {
        voicePalette.metadataText
    }

    private var playButtonFill: Color {
        voicePalette.accent
    }

    private var playButtonGlyph: Color {
        .white
    }

    private var playbackRateBackground: Color {
        voicePalette.reactionBackground
    }

    private var voicePalette: NexusMessagePalette {
        .resolved(
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        )
    }

    private var totalDurationSeconds: Double {
        isCurrent ? session.durationSeconds : item.durationSeconds
    }

    private var playbackProgress: Double {
        guard totalDurationSeconds > 0 else { return 0 }
        return min(1, max(0, positionSeconds / totalDurationSeconds))
    }

    private func togglePlayback() {
        if isPlaying {
            session.pause()
        } else {
            configurePlaylist?(session, item)
            session.play(item, url: url, failure: failure)
        }
    }

    private func advancePlaybackRate() {
        guard session.prepare(item, url: url, failure: failure) else { return }
        haptics.play(.navigation)
        session.advancePlaybackRate()
    }

    private func seekChanged(_ editing: Bool) {
        guard session.prepare(item, url: url, failure: failure) else { return }
        isSeeking = editing
        session.seekChanged(editing)
    }

    private static func rateLabel(_ value: Float) -> String {
        if value.rounded() == value {
            return "\(Int(value))×"
        }
        return String(format: "%.1f×", value)
    }

    private static func format(seconds value: Double) -> String {
        MessageAudioPresentation.format(seconds: value)
    }

    private func localized(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru"
            ? russian : english
    }
}

private struct AudioWaveformProgress: View {
    let samples: [Double]
    let progress: Double
    let activeColor: Color
    let inactiveColor: Color

    var body: some View {
        Canvas { context, size in
            // Reduce bar count to the actual available width. Neither a
            // compact bubble nor large playback controls can overflow it.
            let count = max(1, min(32, Int(max(0, size.width) / 4)))
            let heights = MessageAudioPresentation.waveform(samples: samples, barCount: count)
            let slot = size.width / CGFloat(count)
            for (index, height) in heights.enumerated() {
                let barHeight = max(2, CGFloat(height) * size.height)
                let rect = CGRect(
                    x: CGFloat(index) * slot + slot * 0.18,
                    y: (size.height - barHeight) / 2,
                    width: max(1, slot * 0.64), height: barHeight
                )
                let heard = progress > 0
                    && Double(index + 1) / Double(count) <= progress
                context.fill(
                    Path(roundedRect: rect, cornerRadius: rect.width / 2),
                    with: .color(heard ? activeColor : inactiveColor)
                )
            }
        }
        .accessibilityHidden(true)
    }
}

private struct OrdinaryDocumentPreview: Identifiable, Equatable {
    let url: URL
    var id: URL { url }
}

private struct OrdinaryImagePreview: Identifiable, Equatable {
    let url: URL
    let title: String
    let date: Date
    var id: URL { url }
}

private struct OrdinaryImagePreviewSheet: View {
    let preview: OrdinaryImagePreview
    @Bindable var store: MessagingStore
    let attachment: MediaAttachment
    let canDelete: Bool
    let delete: () -> Void
    let copy: (String, String) -> String
    let failure: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settledScale: CGFloat = 1
    @GestureState private var liveScale: CGFloat = 1
    @State private var settledOffset: CGSize = .zero
    @GestureState private var liveOffset: CGSize = .zero
    @State private var didReportFailure = false
    @State private var dismissTranslation = CGSize.zero
    @State private var dismissGestureIsActive = false
    @State private var dismissThresholdWasCrossed = false
    @State private var haptics = MessageInteractionHapticEngine()

    private var scale: CGFloat {
        min(5, max(1, settledScale * liveScale))
    }

    private var offset: CGSize {
        guard scale > 1.01 else { return .zero }
        return CGSize(
            width: settledOffset.width + liveOffset.width,
            height: settledOffset.height + liveOffset.height
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let presentation = ConversationMediaDismissPolicy.presentation(
                for: dismissTranslation,
                containerHeight: geometry.size.height
            )

            ZStack {
                Color.black
                    .opacity(presentation.backdropOpacity)
                    .ignoresSafeArea()

                imageViewerContent
                    .scaleEffect(reduceMotion ? 1 : presentation.scale)
                    .offset(y: presentation.offsetY)
                    .clipShape(RoundedRectangle(
                        cornerRadius: reduceMotion
                            ? 0 : presentation.cornerRadius,
                        style: .continuous
                    ))
                    .shadow(
                        color: Color.black.opacity(
                            reduceMotion ? 0 : Double(presentation.progress) * 0.30
                        ),
                        radius: reduceMotion ? 0 : 24,
                        y: reduceMotion ? 0 : 12
                    )
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                dismissGesture(containerHeight: geometry.size.height)
            )
        }
        .presentationBackground(.clear)
        .accessibilityHint(copy(
            "Потяните вниз, чтобы закрыть",
            "Pull down to close"
        ))
    }

    private var imageViewerContent: some View {
        ZStack {
            NexusRemoteImage(
                url: preview.url,
                transaction: Transaction(
                    animation: reduceMotion ? nil : NexusMotion.quick
                )
            ) { phase in
                switch phase {
                case let .success(image):
                    image
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .offset(offset)
                        .contentShape(Rectangle())
                        .gesture(zoomGesture.simultaneously(with: panGesture))
                        .onTapGesture(count: 2, perform: toggleZoom)
                case .failure:
                    ContentUnavailableView(
                        copy("Изображение недоступно", "Image unavailable"),
                        systemImage: "photo.badge.exclamationmark"
                    )
                    .foregroundStyle(.white)
                    .onAppear {
                        guard !didReportFailure else { return }
                        didReportFailure = true
                        failure()
                    }
                case .empty:
                    ProgressView().controlSize(.large).tint(.white)
                }
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                OrdinaryMediaViewerHeader(
                    title: preview.title,
                    date: preview.date,
                    copy: copy,
                    close: { dismiss() }
                )

                Spacer(minLength: 0)

                OrdinaryMediaThumbnailRail(url: preview.url)

                OrdinaryMediaViewerActionBar(
                    store: store,
                    attachment: attachment,
                    previewURL: preview.url,
                    canDelete: canDelete,
                    copy: copy,
                    delete: {
                        dismiss()
                        delete()
                    }
                )
            }
            .foregroundStyle(.white)
        }
    }

    private func dismissGesture(
        containerHeight: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard scale <= 1.01 else { return }
                if !dismissGestureIsActive {
                    guard value.translation.height > 0,
                          value.translation.height
                            > abs(value.translation.width)
                                * ConversationMediaDismissPolicy
                                    .verticalDominance
                    else { return }
                    dismissGestureIsActive = true
                }

                dismissTranslation = CGSize(
                    width: 0,
                    height: max(0, value.translation.height)
                )
                let predicted = CGSize(
                    width: 0,
                    height: max(0, value.predictedEndTranslation.height)
                )
                let crossed = ConversationMediaDismissPolicy.shouldDismiss(
                    translation: dismissTranslation,
                    predictedEndTranslation: predicted
                )
                if crossed, !dismissThresholdWasCrossed {
                    dismissThresholdWasCrossed = true
                    haptics.play(.dismissThreshold)
                } else if !crossed {
                    dismissThresholdWasCrossed = false
                }
            }
            .onEnded { value in
                guard dismissGestureIsActive else { return }
                dismissGestureIsActive = false
                dismissThresholdWasCrossed = false
                let translation = CGSize(
                    width: 0,
                    height: max(0, value.translation.height)
                )
                let predicted = CGSize(
                    width: 0,
                    height: max(0, value.predictedEndTranslation.height)
                )
                if ConversationMediaDismissPolicy.shouldDismiss(
                    translation: translation,
                    predictedEndTranslation: predicted
                ) {
                    dismiss()
                } else {
                    withAnimation(
                        reduceMotion
                            ? nil
                            : .spring(
                                response: 0.34,
                                dampingFraction: 0.86
                            )
                    ) {
                        dismissTranslation = .zero
                    }
                }
            }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .updating($liveScale) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                settledScale = min(
                    5,
                    max(1, settledScale * value.magnification)
                )
                if settledScale <= 1.01 {
                    settledScale = 1
                    settledOffset = .zero
                }
            }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($liveOffset) { value, state, _ in
                guard scale > 1.01 else { return }
                state = value.translation
            }
            .onEnded { value in
                guard scale > 1.01 else {
                    settledOffset = .zero
                    return
                }
                settledOffset.width += value.translation.width
                settledOffset.height += value.translation.height
            }
    }

    private func toggleZoom() {
        withAnimation(reduceMotion ? nil : NexusMotion.standard) {
            if settledScale > 1.01 {
                settledScale = 1
                settledOffset = .zero
            } else {
                settledScale = 2.5
            }
        }
    }
}

/// Native, single-player full-screen video viewer for Figma `6971:29611`.
/// The same AVPlayer instance remains attached to the inline and expanded
/// surfaces, so opening the viewer never creates duplicate playback sessions.
private struct OrdinaryVideoPreviewSheet: View {
    let player: AVPlayer
    let playbackToken: MediaPlaybackCoordinator.Token
    let playbackURL: URL
    let title: String
    let date: Date
    @Bindable var store: MessagingStore
    let attachment: MediaAttachment
    let canDelete: Bool
    let delete: () -> Void
    let copy: (String, String) -> String
    let failure: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nexusMediaPlaybackCoordinator) private var playbackCoordinator
    @State private var isPlaying = false
    @State private var currentSeconds = 0.0
    @State private var durationSeconds = 0.0
    @State private var isSeeking = false
    @State private var timeObserver: Any?
    @State private var didReportFailure = false
    @State private var dismissTranslation = CGSize.zero
    @State private var dismissGestureIsActive = false
    @State private var dismissThresholdWasCrossed = false
    @State private var haptics = MessageInteractionHapticEngine()

    var body: some View {
        GeometryReader { geometry in
            let presentation = ConversationMediaDismissPolicy.presentation(
                for: dismissTranslation,
                containerHeight: geometry.size.height
            )

            ZStack {
                Color.black
                    .opacity(presentation.backdropOpacity)
                    .ignoresSafeArea()

                videoViewerContent
                    .scaleEffect(reduceMotion ? 1 : presentation.scale)
                    .offset(y: presentation.offsetY)
                    .clipShape(RoundedRectangle(
                        cornerRadius: reduceMotion
                            ? 0 : presentation.cornerRadius,
                        style: .continuous
                    ))
                    .shadow(
                        color: Color.black.opacity(
                            reduceMotion ? 0 : Double(presentation.progress) * 0.30
                        ),
                        radius: reduceMotion ? 0 : 24,
                        y: reduceMotion ? 0 : 12
                    )
            }
            .contentShape(Rectangle())
            .simultaneousGesture(dismissGesture)
        }
        .presentationBackground(.clear)
        .onAppear(perform: beginObserving)
        .onDisappear(perform: teardown)
        .onReceive(
            player.publisher(for: \.timeControlStatus).removeDuplicates()
        ) { status in
            isPlaying = status == .playing
            switch status {
            case .playing, .waitingToPlayAtSpecifiedRate:
                playbackCoordinator?.activate(playbackToken) {
                    player.pause()
                }
            case .paused:
                playbackCoordinator?.deactivate(playbackToken)
            @unknown default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .AVPlayerItemFailedToPlayToEndTime,
            object: player.currentItem
        )) { _ in reportFailureOnce() }
        .animation(reduceMotion ? nil : NexusMotion.quick, value: isPlaying)
        .accessibilityHint(copy(
            "Потяните вниз, чтобы закрыть",
            "Pull down to close"
        ))
    }

    private var videoViewerContent: some View {
        ZStack {
            VideoPlayer(player: player)
                .ignoresSafeArea()
                .accessibilityLabel(copy("Видео", "Video"))

            VStack(spacing: 0) {
                OrdinaryMediaViewerHeader(
                    title: title,
                    date: date,
                    copy: copy,
                    close: close
                )

                Spacer(minLength: 0)

                playbackControls

                Spacer(minLength: 0)

                OrdinaryMediaThumbnailRail(url: playbackURL)
                playbackSlider
                OrdinaryMediaViewerActionBar(
                    store: store,
                    attachment: attachment,
                    previewURL: playbackURL,
                    canDelete: canDelete,
                    copy: copy,
                    delete: {
                        close()
                        delete()
                    }
                )
            }
        }
    }

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if !dismissGestureIsActive {
                    guard value.translation.height > 0,
                          value.translation.height
                            > abs(value.translation.width)
                                * ConversationMediaDismissPolicy
                                    .verticalDominance
                    else { return }
                    dismissGestureIsActive = true
                }

                dismissTranslation = CGSize(
                    width: 0,
                    height: max(0, value.translation.height)
                )
                let predicted = CGSize(
                    width: 0,
                    height: max(0, value.predictedEndTranslation.height)
                )
                let crossed = ConversationMediaDismissPolicy.shouldDismiss(
                    translation: dismissTranslation,
                    predictedEndTranslation: predicted
                )
                if crossed, !dismissThresholdWasCrossed {
                    dismissThresholdWasCrossed = true
                    haptics.play(.dismissThreshold)
                } else if !crossed {
                    dismissThresholdWasCrossed = false
                }
            }
            .onEnded { value in
                guard dismissGestureIsActive else { return }
                dismissGestureIsActive = false
                dismissThresholdWasCrossed = false
                let translation = CGSize(
                    width: 0,
                    height: max(0, value.translation.height)
                )
                let predicted = CGSize(
                    width: 0,
                    height: max(0, value.predictedEndTranslation.height)
                )
                if ConversationMediaDismissPolicy.shouldDismiss(
                    translation: translation,
                    predictedEndTranslation: predicted
                ) {
                    close()
                } else {
                    withAnimation(
                        reduceMotion
                            ? nil
                            : .spring(
                                response: 0.34,
                                dampingFraction: 0.86
                            )
                    ) {
                        dismissTranslation = .zero
                    }
                }
            }
    }

    private var playbackControls: some View {
        HStack(spacing: 28) {
            mediaControlButton(size: 64) {
                Image(systemName: "gobackward.15")
                    .font(.system(size: 27, weight: .medium))
            } action: {
                seek(by: -15)
            }
            .accessibilityLabel(copy("Назад на 15 секунд", "Back 15 seconds"))

            mediaControlButton(size: 92) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 38, weight: .bold))
                    .contentTransition(reduceMotion
                        ? .identity : .symbolEffect(.replace))
            } action: {
                if isPlaying { player.pause() } else { player.play() }
            }
            .accessibilityLabel(isPlaying
                ? copy("Пауза", "Pause") : copy("Воспроизвести", "Play"))

            mediaControlButton(size: 64) {
                Image(systemName: "goforward.15")
                    .font(.system(size: 27, weight: .medium))
            } action: {
                seek(by: 15)
            }
            .accessibilityLabel(copy(
                "Вперёд на 15 секунд",
                "Forward 15 seconds"
            ))
        }
        .foregroundStyle(.white)
    }

    private func mediaControlButton<Label: View>(
        size: CGFloat,
        @ViewBuilder label: () -> Label,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            label()
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var playbackSlider: some View {
        HStack(spacing: 10) {
            Text(Self.duration(currentSeconds))
                .frame(width: 46, alignment: .leading)
            Slider(
                value: $currentSeconds,
                in: 0...max(0.1, durationSeconds),
                onEditingChanged: { editing in
                    isSeeking = editing
                    guard !editing else { return }
                    player.seek(
                        to: CMTime(
                            seconds: currentSeconds,
                            preferredTimescale: 600
                        ),
                        toleranceBefore: .zero,
                        toleranceAfter: .zero
                    )
                }
            )
            .tint(.white)
            Text("−" + Self.duration(max(0, durationSeconds - currentSeconds)))
                .frame(width: 46, alignment: .trailing)
        }
        .font(.system(size: 13, weight: .medium).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 42)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5)
        }
        .padding(.horizontal, 28)
        .frame(height: 58)
    }

    private func beginObserving() {
        guard timeObserver == nil else { return }
        updateDuration()
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { time in
            Task { @MainActor in
                guard !isSeeking else { return }
                if time.seconds.isFinite {
                    currentSeconds = max(0, time.seconds)
                }
                updateDuration()
            }
        }
    }

    private func updateDuration() {
        guard let value = player.currentItem?.duration.seconds,
              value.isFinite, value > 0
        else { return }
        durationSeconds = value
    }

    private func seek(by delta: Double) {
        updateDuration()
        let destination = min(
            durationSeconds,
            max(0, player.currentTime().seconds + delta)
        )
        player.seek(
            to: CMTime(seconds: destination, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    private func close() {
        player.pause()
        dismiss()
    }

    private func reportFailureOnce() {
        guard !didReportFailure else { return }
        didReportFailure = true
        failure()
    }

    private func teardown() {
        player.pause()
        playbackCoordinator?.deactivate(playbackToken)
        guard let timeObserver else { return }
        player.removeTimeObserver(timeObserver)
        self.timeObserver = nil
    }

    private static func duration(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

private struct OrdinaryMediaViewerHeader: View {
    let title: String
    let date: Date
    let copy: (String, String) -> String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            viewerButton(systemName: "chevron.left", action: close)
                .accessibilityLabel(copy("Закрыть", "Close"))

            Spacer(minLength: 0)

            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(height: 18)
                    .lineLimit(1)
                Text(date.formatted(
                    .dateTime.month(.abbreviated).day().hour().minute()
                ))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.62))
                .frame(height: 14)
                .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(height: 44)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            Menu {
                Button {
                    NativeMessageClipboard.write(title)
                } label: {
                    Label(copy("Скопировать название", "Copy title"),
                          systemImage: "doc.on.doc")
                }
                Button(action: close) {
                    Label(copy("Закрыть", "Close"), systemImage: "xmark")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("Ещё", "More"))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 54)
    }

    private func viewerButton(
        systemName: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

private struct OrdinaryMediaThumbnailRail: View {
    let url: URL

    var body: some View {
        NexusRemoteImage(
            url: url,
            targetSize: CGSize(width: 30, height: 30)
        ) { phase in
            switch phase {
            case let .success(image):
                image.resizable().scaledToFill()
            case .empty, .failure:
                Color.white.opacity(0.12)
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Color.white, lineWidth: 1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .accessibilityHidden(true)
    }
}

private struct OrdinaryMediaViewerActionBar: View {
    @Bindable var store: MessagingStore
    let attachment: MediaAttachment
    let previewURL: URL
    let canDelete: Bool
    let copy: (String, String) -> String
    let delete: () -> Void

    @State private var pendingSave = false
    @State private var saveStatus: String?

    private var localShareURL: URL? {
        guard case let .ready(url) = store.shareResourcePhase(
            for: attachment
        ) else { return nil }
        return try? OrdinaryMediaLocalFilePolicy.validateShareable(url)
    }

    var body: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                shareControl
                Spacer(minLength: 0)
                saveControl
                Spacer(minLength: 0)
                mediaActionButton(
                    systemName: "trash",
                    label: copy("Удалить", "Delete"),
                    isDestructive: true,
                    enabled: canDelete,
                    action: delete
                )
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)

            if let saveStatus {
                Text(saveStatus)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .offset(y: -38)
                    .transition(.opacity)
            }
        }
        .frame(height: 74, alignment: .top)
        .onChange(of: store.shareResourcePhase(for: attachment)) {
            _, phase in
            guard pendingSave, case let .ready(url) = phase else { return }
            pendingSave = false
            saveToPhotos(url)
        }
    }

    @ViewBuilder
    private var shareControl: some View {
        if let localShareURL {
            ShareLink(item: localShareURL) {
                mediaActionGlyph(systemName: "arrowshape.turn.up.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("Поделиться", "Share"))
        } else if case .loading = store.shareResourcePhase(for: attachment) {
            ProgressView().tint(NexusColor.loadingIndicator)
                .tint(.white)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
                .accessibilityLabel(copy(
                    "Готовим безопасную копию",
                    "Preparing a safe copy"
                ))
        } else {
            mediaActionButton(
                systemName: "arrowshape.turn.up.right",
                label: copy("Подготовить к отправке", "Prepare to share"),
                isDestructive: false,
                enabled: NexusMediaViewerPolicy.ordinary(
                    attachment: attachment
                ).canShare
            ) {
                store.prepareMediaForSharing(attachment)
            }
        }
    }

    @ViewBuilder
    private var saveControl: some View {
        if case .loading = store.shareResourcePhase(for: attachment),
           pendingSave
        {
            ProgressView().tint(NexusColor.loadingIndicator)
                .tint(.white)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
                .accessibilityLabel(copy("Сохраняем", "Saving"))
        } else {
            mediaActionButton(
                systemName: "square.and.arrow.down",
                label: copy("Сохранить", "Save"),
                isDestructive: false,
                enabled: NexusMediaViewerPolicy.ordinary(
                    attachment: attachment
                ).canSaveToPhotos
            ) {
                if let localShareURL {
                    saveToPhotos(localShareURL)
                } else {
                    pendingSave = true
                    store.prepareMediaForSharing(attachment)
                }
            }
        }
    }

    private func mediaActionButton(
        systemName: String,
        label: String,
        isDestructive: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            mediaActionGlyph(
                systemName: systemName,
                isDestructive: isDestructive
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private func mediaActionGlyph(
        systemName: String,
        isDestructive: Bool = false
    ) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(isDestructive ? Color.red : Color.white)
            .frame(width: 42, height: 42)
            .background(.ultraThinMaterial, in: Circle())
            .overlay {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.5)
            }
            .contentShape(Circle())
    }

    private func saveToPhotos(_ url: URL) {
        Task { @MainActor in
            do {
                try await NativePhotoLibrarySaver.save(
                    url: url,
                    kind: attachment.kind
                )
                saveStatus = copy("Сохранено", "Saved")
            } catch {
                saveStatus = copy(
                    "Не удалось сохранить",
                    "Could not save"
                )
            }
            try? await Task.sleep(for: .seconds(1.6))
            saveStatus = nil
        }
    }
}

private enum NativePhotoLibrarySaver {
    enum SaveError: Error { case unavailable, denied, unsupported }

    @MainActor
    static func save(url: URL, kind: MediaKind) async throws {
        _ = try OrdinaryMediaLocalFilePolicy.validateShareable(url)
#if canImport(Photos)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.denied
        }
        try await PHPhotoLibrary.shared().performChanges {
            switch kind {
            case .photo, .gif:
                guard PHAssetChangeRequest
                    .creationRequestForAssetFromImage(atFileURL: url) != nil
                else { return }
            case .video:
                guard PHAssetChangeRequest
                    .creationRequestForAssetFromVideo(atFileURL: url) != nil
                else { return }
            default:
                break
            }
        }
#else
        _ = kind
        throw SaveError.unavailable
#endif
    }
}

#if canImport(QuickLook) && canImport(UIKit)
private struct OrdinaryDocumentPreviewSheet: View {
    let document: OrdinaryDocumentPreview
    let copy: (String, String) -> String

    var body: some View {
        LocalAttachmentFilePreview(url: document.url, title: copy("Документ", "Document"))
    }
}
#else
private struct OrdinaryDocumentPreviewSheet: View {
    let document: OrdinaryDocumentPreview
    let copy: (String, String) -> String

    var body: some View {
        VStack(spacing: NexusSpacing.md) {
            Image(systemName: "doc.fill").font(.largeTitle)
            Text(document.url.lastPathComponent)
            ShareLink(item: document.url) {
                Label(copy("Поделиться", "Share"), systemImage: "square.and.arrow.up")
            }
        }
        .padding(NexusSpacing.lg)
    }
}
#endif

private struct NexusMediaTransitionSourceModifier<ID: Hashable>:
    ViewModifier
{
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sourceID: ID
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
#if os(iOS)
        if !reduceMotion {
            if #available(iOS 18.0, *) {
                content.matchedTransitionSource(
                    id: sourceID,
                    in: namespace
                )
            } else {
                content
            }
        } else {
            content
        }
#else
        content
#endif
    }
}

private struct NexusMediaZoomTransitionModifier<ID: Hashable>:
    ViewModifier
{
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sourceID: ID
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
#if os(iOS)
        if !reduceMotion {
            if #available(iOS 18.0, *) {
                content.navigationTransition(
                    .zoom(sourceID: sourceID, in: namespace)
                )
            } else {
                content
            }
        } else {
            content
        }
#else
        content
#endif
    }
}

private extension View {
    func nexusMediaTransitionSource<ID: Hashable>(
        sourceID: ID,
        namespace: Namespace.ID
    ) -> some View {
        modifier(NexusMediaTransitionSourceModifier(
            sourceID: sourceID,
            namespace: namespace
        ))
    }

    func nexusMediaZoomTransition<ID: Hashable>(
        sourceID: ID,
        namespace: Namespace.ID
    ) -> some View {
        modifier(NexusMediaZoomTransitionModifier(
            sourceID: sourceID,
            namespace: namespace
        ))
    }

    @ViewBuilder
    func videoNoteRecorderPresentation<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
#if os(macOS)
        sheet(isPresented: isPresented, content: content)
#else
        fullScreenCover(isPresented: isPresented, content: content)
#endif
    }

    @ViewBuilder
    func ordinaryImagePreview<Content: View>(
        item: Binding<OrdinaryImagePreview?>,
        @ViewBuilder content: @escaping (OrdinaryImagePreview) -> Content
    ) -> some View {
#if os(macOS)
        sheet(item: item, content: content)
#else
        fullScreenCover(item: item, content: content)
#endif
    }

    @ViewBuilder
    func ordinaryVideoPreview<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
#if os(macOS)
        sheet(isPresented: isPresented, content: content)
#else
        fullScreenCover(isPresented: isPresented, content: content)
#endif
    }

    @ViewBuilder
    func nexusPreviewStatusBarHidden() -> some View {
#if os(iOS)
        statusBarHidden(true)
#else
        self
#endif
    }
}
