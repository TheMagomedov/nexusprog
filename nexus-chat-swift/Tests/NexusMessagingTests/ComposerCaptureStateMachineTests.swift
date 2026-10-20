import NexusDomain
import Testing
@testable import NexusMessaging

@Suite("Composer capture state machine")
struct ComposerCaptureStateMachineTests {
    @Test("A short press toggles mic and camera without recording")
    func tapToggle() {
        var machine = ComposerCaptureStateMachine()

        #expect(machine.pressBegan() == .none)
        #expect(machine.phase == .pressing)
        #expect(machine.pressEnded() == .modeChanged(.videoNote))
        #expect(machine.mode == .videoNote)
        #expect(machine.phase == .idle)

        _ = machine.pressBegan()
        #expect(machine.pressEnded() == .modeChanged(.voice))
        #expect(machine.mode == .voice)
    }

    @Test("A hold starts and release finishes a verified voice recording")
    func verifiedVoiceHold() {
        var machine = ComposerCaptureStateMachine(mode: .voice)

        _ = machine.pressBegan()
        #expect(machine.holdRecognized(
            sendPolicy: .allowed,
            capabilities: .verifiedFoundation
        ) == .beginRecording(.voice))
        #expect(machine.phase == .recording(.voice))
        #expect(machine.pressEnded() == .finishRecording(.voice))
        #expect(machine.phase == .idle)
    }

    @Test("Dragging into cancel never produces a recording draft")
    func cancelRecording() {
        var machine = ComposerCaptureStateMachine(mode: .voice)
        _ = machine.pressBegan()
        _ = machine.holdRecognized(
            sendPolicy: .allowed,
            capabilities: .verifiedFoundation
        )

        #expect(machine.pressEnded(cancelRecording: true)
            == .cancelRecording(.voice))
        #expect(machine.phase == .idle)
    }

    @Test("Camera hold starts only when video-note transport is verified")
    func videoNoteCapabilityGate() {
        var machine = ComposerCaptureStateMachine(mode: .videoNote)
        _ = machine.pressBegan()

        #expect(machine.holdRecognized(
            sendPolicy: .allowed,
            capabilities: MessagingCapabilityPolicy(enabled: [.voice])
        ) == .blocked(.transportUnavailable(.videoNote)))
        #expect(machine.phase == .idle)
        #expect(machine.mode == .videoNote)

        _ = machine.pressBegan()
        #expect(machine.holdRecognized(
            sendPolicy: .allowed,
            capabilities: .verifiedFoundation
        ) == .beginRecording(.videoNote))
        #expect(machine.pressEnded() == .finishRecording(.videoNote))
    }

    @Test("Secret and read-only chats block capture before permissions")
    func sendPolicyGate() {
        for policy in [
            MessagingSendPolicy.secretRequiresE2EE,
            .channelRoleRequired,
        ] {
            var machine = ComposerCaptureStateMachine(mode: .voice)
            _ = machine.pressBegan()
            #expect(machine.holdRecognized(
                sendPolicy: policy,
                capabilities: .verifiedFoundation
            ) == .blocked(.sendingNotAllowed))
            #expect(machine.phase == .idle)
        }
    }

    @Test("A moved pre-hold touch does not accidentally switch capture mode")
    func movedTouchDoesNotToggleMode() {
        var machine = ComposerCaptureStateMachine(mode: .voice)
        var drag = ComposerCaptureDragState()

        drag.begin()
        _ = machine.pressBegan()
        _ = drag.update(
            horizontalTranslation: -20,
            verticalTranslation: 0,
            commitsMilestones: false
        )

        #expect(!drag.isTap)
        #expect(machine.pressEnded(allowModeChange: drag.isTap) == .none)
        #expect(machine.mode == .voice)
        #expect(machine.phase == .idle)
    }

    @Test("Returning to the origin after a quick drag is not a tap")
    func maximumTravelPreventsModeToggle() {
        var machine = ComposerCaptureStateMachine(mode: .voice)
        var drag = ComposerCaptureDragState()

        drag.begin()
        _ = machine.pressBegan()
        _ = drag.update(
            horizontalTranslation: -30,
            verticalTranslation: 0,
            commitsMilestones: false
        )
        _ = drag.update(
            horizontalTranslation: 0,
            verticalTranslation: 0,
            commitsMilestones: false
        )

        #expect(drag.maximumTravel == 30)
        #expect(!drag.isTap)
        #expect(machine.pressEnded(allowModeChange: drag.isTap) == .none)
        #expect(machine.mode == .voice)
    }

    @Test("An early upward drag locks when the hold is recognized")
    func earlyDragIsReevaluatedAtRecognition() {
        var drag = ComposerCaptureDragState()
        drag.begin()

        #expect(drag.update(
            horizontalTranslation: -4,
            verticalTranslation: -74,
            commitsMilestones: false
        ) == nil)
        #expect(drag.axis == .vertical)
        #expect(drag.lockProgress == 1)
        #expect(!drag.isLocked)

        #expect(drag.activate() == .locked)
        #expect(drag.isLocked)
        #expect(!drag.isCancelArmed)
    }

    @Test("The accessible lock action reaches the same locked state")
    func accessibleLockAction() {
        var drag = ComposerCaptureDragState()
        drag.begin()

        #expect(drag.lock() == .locked)
        #expect(drag.isLocked)
        #expect(drag.axis == .vertical)
        #expect(drag.lockProgress == 1)
        #expect(drag.lock() == nil)
    }

    @Test("Cancel threshold and hysteresis emit one milestone per crossing")
    func cancelThresholdHysteresis() {
        var drag = ComposerCaptureDragState()
        drag.begin()

        #expect(drag.update(
            horizontalTranslation: -71,
            verticalTranslation: -2,
            commitsMilestones: true
        ) == nil)
        #expect(!drag.isCancelArmed)
        #expect(drag.cancelProgress < 1)

        #expect(drag.update(
            horizontalTranslation: -72,
            verticalTranslation: -2,
            commitsMilestones: true
        ) == .cancelArmed)
        #expect(drag.isCancelArmed)
        #expect(drag.cancelProgress == 1)

        #expect(drag.update(
            horizontalTranslation: -78,
            verticalTranslation: -2,
            commitsMilestones: true
        ) == nil)
        #expect(drag.update(
            horizontalTranslation: -61,
            verticalTranslation: -2,
            commitsMilestones: true
        ) == nil)
        #expect(drag.isCancelArmed)
        #expect(drag.cancelProgress == 1)

        #expect(drag.update(
            horizontalTranslation: -60,
            verticalTranslation: -2,
            commitsMilestones: true
        ) == .cancelDisarmed)
        #expect(!drag.isCancelArmed)
    }

    @Test("A diagonal drag stays neutral until one axis clearly dominates")
    func diagonalAxisArbitration() {
        var diagonal = ComposerCaptureDragState()
        diagonal.begin()
        #expect(diagonal.update(
            horizontalTranslation: -90,
            verticalTranslation: -90,
            commitsMilestones: true
        ) == nil)
        #expect(diagonal.axis == .undecided)
        #expect(!diagonal.isCancelArmed)
        #expect(!diagonal.isLocked)

        var horizontal = ComposerCaptureDragState()
        horizontal.begin()
        #expect(horizontal.update(
            horizontalTranslation: -80,
            verticalTranslation: -30,
            commitsMilestones: true
        ) == .cancelArmed)
        #expect(horizontal.axis == .horizontal)

        var vertical = ComposerCaptureDragState()
        vertical.begin()
        #expect(vertical.update(
            horizontalTranslation: -28,
            verticalTranslation: -70,
            commitsMilestones: true
        ) == .locked)
        #expect(vertical.axis == .vertical)
    }
}

@Suite("Composer accessory state machine")
struct ComposerAccessoryStateMachineTests {
    @Test("Attachment hub exposes only verified real actions in stable order")
    func attachmentActionsAreCapabilityBound() {
        #expect(ComposerAttachmentAction.available(
            in: .verifiedFoundation
        ) == [.gallery, .camera, .document, .voice, .videoNote])

        let restricted = MessagingCapabilityPolicy(
            enabled: [.text, .video, .document]
        )
        #expect(ComposerAttachmentAction.available(
            in: restricted
        ) == [.gallery, .camera, .document])
        #expect(
            NexusConversationAssets.darkWallpaper
                == "ChatWallpaperDarkDefault"
        )
    }

    @Test("Emoji button morphs compact selector back to the native keyboard")
    func emojiToggle() {
        var machine = ComposerAccessoryStateMachine()

        #expect(machine.toggleEmoji() == .dismissKeyboard)
        #expect(machine.surface == .emojiCompact)
        #expect(machine.toggleEmoji() == .focusKeyboard)
        #expect(machine.surface == .none)
    }

    @Test("Emoji expansion is bounded and reversible")
    func emojiExpansion() {
        var machine = ComposerAccessoryStateMachine()
        _ = machine.toggleEmoji()

        machine.expandEmoji()
        #expect(machine.surface == .emojiFull)
        machine.expandEmoji()
        #expect(machine.surface == .emojiFull)
        machine.collapseEmoji()
        #expect(machine.surface == .emojiCompact)
    }

    @Test("Attachment presentation closes every emoji surface")
    func attachmentExclusion() {
        var machine = ComposerAccessoryStateMachine()
        _ = machine.toggleEmoji()
        machine.expandEmoji()

        #expect(machine.presentAttachment() == .dismissKeyboard)
        #expect(machine.surface == .attachment)
        machine.dismiss()
        #expect(machine.surface == .none)
    }

    @Test("Horizontal category scrolling never changes panel presentation")
    func categoryScrollGestureSafety() {
        #expect(ComposerAccessoryGesturePolicy.action(
            horizontal: 120,
            vertical: 34,
            isExpanded: false
        ) == .none)
        #expect(ComposerAccessoryGesturePolicy.action(
            horizontal: 4,
            vertical: -43,
            isExpanded: false
        ) == .none)
    }

    @Test("Vertical drags expose deterministic accessible alternatives")
    func verticalPresentationGestures() {
        #expect(ComposerAccessoryGesturePolicy.action(
            horizontal: 3,
            vertical: -60,
            isExpanded: false
        ) == .expand)
        #expect(ComposerAccessoryGesturePolicy.action(
            horizontal: 2,
            vertical: 60,
            isExpanded: true
        ) == .collapse)
        #expect(ComposerAccessoryGesturePolicy.action(
            horizontal: 2,
            vertical: 60,
            isExpanded: false
        ) == .dismiss)
    }
}
