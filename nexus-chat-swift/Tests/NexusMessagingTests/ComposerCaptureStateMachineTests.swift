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
}

@Suite("Composer accessory state machine")
struct ComposerAccessoryStateMachineTests {
    @Test("Attachment hub exposes only verified real actions in stable order")
    func attachmentActionsAreCapabilityBound() {
        #expect(ComposerAttachmentAction.available(
            in: .verifiedFoundation
        ) == [.gallery, .document, .voice, .videoNote])

        let restricted = MessagingCapabilityPolicy(
            enabled: [.text, .video, .document]
        )
        #expect(ComposerAttachmentAction.available(
            in: restricted
        ) == [.gallery, .document])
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
