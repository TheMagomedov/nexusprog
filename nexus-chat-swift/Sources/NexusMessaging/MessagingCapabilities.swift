import Foundation
import NexusDesignSystem
import NexusDomain

/// Fail-closed capability boundary. File-backed media is enabled only for the
/// exact two-step contract present in the legacy production client; structured
/// attachment schemas remain disabled until the backend advertises them.
public enum MessagingCapability: String, CaseIterable, Sendable {
    case text
    case photo
    case video
    case voice
    case videoNote
    case document
    case contact
    case location
    case poll
    case checklist
    case protectedMedia
}

public struct MessagingCapabilityPolicy: Equatable, Sendable {
    public let enabled: Set<MessagingCapability>

    public init(enabled: Set<MessagingCapability>) {
        self.enabled = enabled
    }

    public func allows(_ capability: MessagingCapability) -> Bool {
        enabled.contains(capability)
    }

    public static let verifiedFoundation = MessagingCapabilityPolicy(
        enabled: [.text, .photo, .video, .voice, .videoNote, .document]
    )
}

/// Stable order for the real attachment entry points rendered in the glass
/// hub. Unsupported actions are omitted rather than shown as successful demo
/// controls.
public enum ComposerAttachmentAction: String, CaseIterable, Identifiable,
    Sendable
{
    case gallery
    case camera
    case document
    case voice
    case videoNote

    public var id: String { rawValue }

    public var capability: MessagingCapability {
        switch self {
        case .gallery, .camera: .photo
        case .document: .document
        case .voice: .voice
        case .videoNote: .videoNote
        }
    }

    public static func available(
        in policy: MessagingCapabilityPolicy
    ) -> [ComposerAttachmentAction] {
        allCases.filter { action in
            if action == .gallery || action == .camera {
                return policy.allows(.photo) || policy.allows(.video)
            }
            return policy.allows(action.capability)
        }
    }
}

public enum NexusConversationAssets {
    /// Compatibility alias for callers that still reference the original
    /// messaging-owned asset constant.
    public static let darkWallpaper = NexusChatBackgroundAssets.darkDefault
}

/// The two capture affordances intentionally share one composer button. A tap
/// changes the selected mode; a deliberate hold starts recording. Keeping the
/// interaction as a small value-type state machine makes accidental taps and
/// unavailable transports fail closed before camera or microphone access is
/// requested.
public enum ComposerCaptureMode: String, Equatable, Sendable {
    case voice
    case videoNote

    public var capability: MessagingCapability {
        switch self {
        case .voice: .voice
        case .videoNote: .videoNote
        }
    }

    public var toggled: ComposerCaptureMode {
        self == .voice ? .videoNote : .voice
    }
}

public enum ComposerCapturePhase: Equatable, Sendable {
    case idle
    case pressing
    case recording(ComposerCaptureMode)
}

public enum ComposerCaptureBlockReason: Equatable, Sendable {
    case sendingNotAllowed
    case transportUnavailable(ComposerCaptureMode)
}

public enum ComposerCaptureEffect: Equatable, Sendable {
    case none
    case modeChanged(ComposerCaptureMode)
    case beginRecording(ComposerCaptureMode)
    case finishRecording(ComposerCaptureMode)
    case cancelRecording(ComposerCaptureMode)
    case blocked(ComposerCaptureBlockReason)
}

public struct ComposerCaptureStateMachine: Equatable, Sendable {
    public private(set) var mode: ComposerCaptureMode
    public private(set) var phase: ComposerCapturePhase = .idle

    public init(mode: ComposerCaptureMode = .voice) {
        self.mode = mode
    }

    @discardableResult
    public mutating func pressBegan() -> ComposerCaptureEffect {
        guard phase == .idle else { return .none }
        phase = .pressing
        return .none
    }

    @discardableResult
    public mutating func holdRecognized(
        sendPolicy: MessagingSendPolicy,
        capabilities: MessagingCapabilityPolicy
    ) -> ComposerCaptureEffect {
        guard phase == .pressing else { return .none }
        guard sendPolicy.allowsPlaintext else {
            phase = .idle
            return .blocked(.sendingNotAllowed)
        }
        guard capabilities.allows(mode.capability) else {
            let blockedMode = mode
            phase = .idle
            return .blocked(.transportUnavailable(blockedMode))
        }
        phase = .recording(mode)
        return .beginRecording(mode)
    }

    /// Ends the active touch. Releasing before the hold threshold is the
    /// single-tap toggle. Releasing a recording finishes it unless the user
    /// dragged into the cancel target.
    @discardableResult
    public mutating func pressEnded(
        cancelRecording: Bool = false,
        allowModeChange: Bool = true
    ) -> ComposerCaptureEffect {
        switch phase {
        case .idle:
            return .none
        case .pressing:
            phase = .idle
            guard allowModeChange else { return .none }
            mode = mode.toggled
            return .modeChanged(mode)
        case let .recording(recordingMode):
            phase = .idle
            return cancelRecording
                ? .cancelRecording(recordingMode)
                : .finishRecording(recordingMode)
        }
    }

    @discardableResult
    public mutating func cancel() -> ComposerCaptureEffect {
        let effect: ComposerCaptureEffect
        if case let .recording(recordingMode) = phase {
            effect = .cancelRecording(recordingMode)
        } else {
            effect = .none
        }
        phase = .idle
        return effect
    }
}

/// Pure gesture state for the shared microphone / video-note control.
///
/// Tracking the drag before the hold timer fires is important: a user can move
/// to the lock or cancel target during the 280 ms recognition window and then
/// keep the finger still. Axis latching also prevents a diagonal gesture from
/// jumping between destructive cancel and recording lock.
public enum ComposerCaptureDragAxis: Equatable, Sendable {
    case undecided
    case horizontal
    case vertical
}

public enum ComposerCaptureDragMilestone: Equatable, Sendable {
    case cancelArmed
    case cancelDisarmed
    case locked
}

public struct ComposerCaptureDragState: Equatable, Sendable {
    public static let holdRecognitionMilliseconds = 280
    public static let tapSlop = 12.0
    public static let axisDecisionDistance = 12.0
    public static let axisDominance = 1.15
    public static let cancelDistance = 72.0
    public static let cancelDisarmDistance = 60.0
    public static let lockDistance = 68.0

    public private(set) var axis: ComposerCaptureDragAxis = .undecided
    public private(set) var cancelProgress = 0.0
    public private(set) var lockProgress = 0.0
    public private(set) var isCancelArmed = false
    public private(set) var isLocked = false
    public private(set) var horizontalTranslation = 0.0
    public private(set) var verticalTranslation = 0.0
    public private(set) var maximumTravel = 0.0

    public init() {}

    public var isTap: Bool {
        maximumTravel <= Self.tapSlop
    }

    public mutating func begin() {
        reset()
    }

    /// Stores every drag frame, including frames received before the hold is
    /// recognized. Milestones are committed only while recording is active.
    @discardableResult
    public mutating func update(
        horizontalTranslation: Double,
        verticalTranslation: Double,
        commitsMilestones: Bool
    ) -> ComposerCaptureDragMilestone? {
        self.horizontalTranslation = horizontalTranslation
        self.verticalTranslation = verticalTranslation
        maximumTravel = max(
            maximumTravel,
            hypot(horizontalTranslation, verticalTranslation)
        )
        guard !isLocked else { return nil }

        let leftward = max(0, -horizontalTranslation)
        let upward = max(0, -verticalTranslation)
        resolveAxis(leftward: leftward, upward: upward)
        updateProgress(leftward: leftward, upward: upward)
        guard commitsMilestones else { return nil }
        return commitMilestone(leftward: leftward, upward: upward)
    }

    /// Re-evaluates the last pre-hold translation at the exact moment the
    /// long press becomes a recording. This prevents a stationary early drag
    /// from being lost when SwiftUI emits no further `onChanged` callback.
    @discardableResult
    public mutating func activate() -> ComposerCaptureDragMilestone? {
        guard !isLocked else { return nil }
        return commitMilestone(
            leftward: max(0, -horizontalTranslation),
            upward: max(0, -verticalTranslation)
        )
    }

    public mutating func reset() {
        axis = .undecided
        cancelProgress = 0
        lockProgress = 0
        isCancelArmed = false
        isLocked = false
        horizontalTranslation = 0
        verticalTranslation = 0
        maximumTravel = 0
    }

    private mutating func resolveAxis(
        leftward: Double,
        upward: Double
    ) {
        guard axis == .undecided,
              max(leftward, upward) >= Self.axisDecisionDistance
        else { return }
        if leftward >= upward * Self.axisDominance {
            axis = .horizontal
        } else if upward >= leftward * Self.axisDominance {
            axis = .vertical
        }
    }

    private mutating func updateProgress(
        leftward: Double,
        upward: Double
    ) {
        switch axis {
        case .undecided:
            cancelProgress = 0
            lockProgress = 0
        case .horizontal:
            cancelProgress = isCancelArmed
                ? 1 : min(1, leftward / Self.cancelDistance)
            lockProgress = 0
        case .vertical:
            cancelProgress = 0
            lockProgress = min(1, upward / Self.lockDistance)
        }
    }

    private mutating func commitMilestone(
        leftward: Double,
        upward: Double
    ) -> ComposerCaptureDragMilestone? {
        switch axis {
        case .undecided:
            return nil
        case .vertical:
            guard upward >= Self.lockDistance else { return nil }
            isLocked = true
            isCancelArmed = false
            cancelProgress = 0
            lockProgress = 1
            return .locked
        case .horizontal:
            if !isCancelArmed, leftward >= Self.cancelDistance {
                isCancelArmed = true
                cancelProgress = 1
                return .cancelArmed
            }
            if isCancelArmed, leftward <= Self.cancelDisarmDistance {
                isCancelArmed = false
                cancelProgress = min(1, leftward / Self.cancelDistance)
                return .cancelDisarmed
            }
            return nil
        }
    }

    /// Locks capture without requiring a visual drag. This is used by the
    /// accessible lock action in the full-screen video-note recorder.
    @discardableResult
    public mutating func lock() -> ComposerCaptureDragMilestone? {
        guard !isLocked else { return nil }
        axis = .vertical
        isLocked = true
        isCancelArmed = false
        cancelProgress = 0
        lockProgress = 1
        return .locked
    }
}

/// Presentation-only state for the surfaces attached to the write bar.
///
/// The geometry comes from the structured Figma Chat Examples frames:
/// `6974:40673` (compact emoji), `6974:41463` (full emoji), and
/// `7016:16003`/`7016:16345` (attachment inspector/stacked). Keeping this
/// separate from `MessagingStore` prevents a transient sheet or drag offset
/// from leaking into a persisted message draft.
public enum ComposerAccessorySurface: Equatable, Sendable {
    case none
    case emojiCompact
    case emojiFull
    case attachment

    public var isEmoji: Bool {
        self == .emojiCompact || self == .emojiFull
    }
}

public enum ComposerAccessoryEffect: Equatable, Sendable {
    case none
    case dismissKeyboard
    case focusKeyboard
}

public struct ComposerAccessoryStateMachine: Equatable, Sendable {
    public private(set) var surface: ComposerAccessorySurface = .none

    public init(surface: ComposerAccessorySurface = .none) {
        self.surface = surface
    }

    @discardableResult
    public mutating func toggleEmoji() -> ComposerAccessoryEffect {
        if surface.isEmoji {
            surface = .none
            return .focusKeyboard
        }
        surface = .emojiCompact
        return .dismissKeyboard
    }

    @discardableResult
    public mutating func presentAttachment() -> ComposerAccessoryEffect {
        surface = .attachment
        return .dismissKeyboard
    }

    public mutating func expandEmoji() {
        guard surface == .emojiCompact else { return }
        surface = .emojiFull
    }

    public mutating func collapseEmoji() {
        guard surface == .emojiFull else { return }
        surface = .emojiCompact
    }

    public mutating func dismiss() {
        surface = .none
    }
}

public enum ComposerAccessoryDragAction: Equatable, Sendable {
    case none
    case expand
    case collapse
    case dismiss
}

/// Resolves only deliberate, vertically dominant drags. Horizontal movement
/// belongs to the category rail and must never dismiss or expand the panel.
public enum ComposerAccessoryGesturePolicy {
    public static let activationDistance = 44.0
    public static let verticalDominance = 1.4

    public static func action(
        horizontal: Double,
        vertical: Double,
        isExpanded: Bool
    ) -> ComposerAccessoryDragAction {
        guard abs(vertical) > abs(horizontal) * verticalDominance,
              abs(vertical) >= activationDistance
        else { return .none }
        if vertical < 0 {
            return isExpanded ? .none : .expand
        }
        return isExpanded ? .collapse : .dismiss
    }
}
