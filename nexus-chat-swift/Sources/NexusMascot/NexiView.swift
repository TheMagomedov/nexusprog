import Foundation
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// SwiftUI host for Nexi's native, layered Core Animation puppet.
///
/// SwiftUI only updates lifecycle/configuration. Head, ears, face, arms, tail,
/// props and effects are interpolated by Core Animation on the render server.
public struct NexiView: View {
    @Environment(\.accessibilityDimFlashingLights)
    private var dimFlashingLights
    @Environment(\.accessibilityPlayAnimatedImages)
    private var playAnimatedImages
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var isVisible = false
    @State private var isInViewport = true
    @State private var lowPowerMode = ProcessInfo.processInfo
        .isLowPowerModeEnabled
    @State private var thermalConstrained = Self.currentThermalConstraint

    private let scene: NexiSceneID
    private let size: CGFloat
    private let accessibilityLabel: String?

    public init(
        scene: NexiSceneID,
        size: CGFloat = 184,
        accessibilityLabel: String? = nil
    ) {
        self.scene = scene
        self.size = max(72, size)
        self.accessibilityLabel = accessibilityLabel
    }

    @available(*, deprecated, message: "Use init(scene:size:)")
    public init(
        mood: NexiMood,
        size: CGFloat = 184,
        accessibilityLabel: String? = nil
    ) {
        self.init(
            scene: mood.scene,
            size: size,
            accessibilityLabel: accessibilityLabel
        )
    }

    public var body: some View {
        renderer
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: NexiViewportFramePreferenceKey.self,
                        value: proxy.frame(in: .global)
                    )
                }
            }
            .onPreferenceChange(
                NexiViewportFramePreferenceKey.self
            ) { frame in
                guard !frame.isNull, !frame.isInfinite else { return }
                isInViewport = frame.intersects(
                    Self.viewportBounds.insetBy(dx: -size, dy: -size)
                )
            }
            .onAppear {
                isVisible = true
                isInViewport = true
                refreshPowerState()
            }
            .onDisappear {
                isVisible = false
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: .NSProcessInfoPowerStateDidChange
                )
            ) { _ in
                refreshPowerState()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: ProcessInfo.thermalStateDidChangeNotification
                )
            ) { _ in
                refreshPowerState()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                accessibilityLabel ?? scene.accessibilityDescription
            )
            .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder
    private var renderer: some View {
        #if canImport(UIKit)
        NexiNativeHost(
            configuration: .init(
                scene: scene,
                playbackMode: playbackMode,
                suppressFlashing: dimFlashingLights
            ),
            accessibilityLabel:
                accessibilityLabel ?? scene.accessibilityDescription
        )
        #else
        Image(
            decorative: "NexiV4Neutral",
            bundle: .module
        )
        .resizable()
        .interpolation(.high)
        .antialiased(true)
        .scaledToFit()
        .padding(size * 0.035)
        #endif
    }

    private var playbackMode: NexiPlaybackMode {
        NexiPlaybackPolicy.mode(
            isVisible: isVisible && isInViewport,
            sceneIsActive: scenePhase == .active,
            reduceMotion: reduceMotion,
            playAnimatedImages: playAnimatedImages,
            lowPowerMode: lowPowerMode,
            thermalConstrained: thermalConstrained
        )
    }

    private func refreshPowerState() {
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        thermalConstrained = Self.currentThermalConstraint
    }

    private static var currentThermalConstraint: Bool {
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical:
            true
        case .nominal, .fair:
            false
        @unknown default:
            true
        }
    }

    private static var viewportBounds: CGRect {
        #if canImport(UIKit)
        UIScreen.main.bounds
        #elseif canImport(AppKit)
        NSScreen.main?.frame
            ?? CGRect(x: 0, y: 0, width: 1_024, height: 768)
        #else
        CGRect(x: 0, y: 0, width: 1_024, height: 768)
        #endif
    }
}

/// Pure runtime bridge between semantic V3 direction and the clips available
/// in the current layered rig. Keeping this mapping outside the renderer makes
/// a missing/new behavior identifier harmless: every cue resolves to a valid
/// scene moment without reaching into UIKit or the animation layer tree.
enum NexiBehaviorClipResolver {
    static func resolve(
        _ event: NexiBehaviorEvent,
        in scene: NexiSceneDefinition
    ) -> NexiClipDefinition {
        if let story = NexiSceneCatalogV4.definition(
            for: event.behaviorID
        ) {
            return NexiPerformanceLibraryV4.clip(
                for: story,
                in: scene
            )
        }

        let suffix: String
        switch event.behaviorID.rawValue {
        case "micro.eyeScan", "micro.earListen", "micro.tailSettle",
             "micro.noseSniff":
            suffix = "earCuriosity"
        case "micro.sleepyBlink":
            suffix = scene.prop == .sleep ? "sleepyDream" : "earCuriosity"
        case "behavior.lookAround", "behavior.listenAndReact":
            suffix = "earCuriosity"
        case "behavior.stretch", "behavior.joyfulBounce":
            suffix = "joyfulBounce"
        case "behavior.friendlyWave":
            suffix = "friendlyWave"
        case "hero.paperPlaneChase", "hero.archiveDream",
             "hero.detectiveSearch", "hero.phoneDiscovery",
             "hero.noteAdventure", "hero.friendConstellation":
            suffix = primarySuffix(for: scene.prop)
        case "rare.tailSurprise":
            suffix = "joyfulBounce"
        case "rare.sparkleSneeze":
            suffix = "earCuriosity"
        case "rare.nexusSignature":
            suffix = "friendlyWave"
        case "rare.sleepwalking":
            suffix = scene.prop == .sleep ? "sleepyDream" : "earCuriosity"
        default:
            suffix = fallbackSuffix(
                for: event.eventClass,
                prop: scene.prop
            )
        }

        return scene.moments.first(where: {
            $0.clip.id.hasSuffix(".\(suffix)")
        })?.clip ?? scene.moments.first?.clip ?? scene.intro
    }

    private static func fallbackSuffix(
        for eventClass: NexiBehaviorEventClass,
        prop: NexiPropKind
    ) -> String {
        switch eventClass {
        case .micro:
            "earCuriosity"
        case .behavior:
            "joyfulBounce"
        case .hero:
            primarySuffix(for: prop)
        case .rare:
            "friendlyWave"
        }
    }

    private static func primarySuffix(for prop: NexiPropKind) -> String {
        switch prop {
        case .paperPlane: "watchPlane"
        case .phone: "phoneCheck"
        case .magnifier: "magnifierScan"
        case .sleep: "sleepyDream"
        case .note: "noteRead"
        case .chatBubbles: "connectBubbles"
        case .archiveBox: "sleepyDream"
        case .map, .telescope, .footprints, .idea: "magnifierScan"
        case .photoFrame, .wateringCan, .chatPlant,
             .star, .constellation: "connectBubbles"
        case .none: "earCuriosity"
        }
    }
}

/// Chooses one supported visual prop for every semantic V4 story.
///
/// This mapping is intentionally keyed by scene identity instead of inspecting
/// the unordered semantic `props` set. Several stories use more than one prop
/// in their storyboard, while the current renderer owns one prop socket. An
/// exhaustive switch makes that single visual choice stable, reviewable and
/// independent from the product surface's default prop.
enum NexiV4RuntimePropResolver {
    static func resolve(_ id: NexiV4SceneID) -> NexiPropKind {
        switch id {
        // Universal performances have no context-owned object. The sniff uses
        // the star sprite as the closest supported sparkle accent.
        case .earRadar, .pawGroom, .stretchAndShake, .tailAmbush:
            .none
        case .doubleSniff:
            .star

        // Empty inbox.
        case .foldFirstPlane, .boomerangPlane:
            .paperPlane
        case .emptyInboxPeek:
            .archiveBox
        case .messageRehearsal:
            .none

        // Empty archive.
        case .dustyBox, .fileItNeatly:
            .archiveBox
        case .tailPillowNap:
            .sleep
        case .forgottenStar:
            .star

        // Empty search.
        case .lensSweep:
            .magnifier
        case .disappearingClues:
            .footprints
        case .questionToIdea:
            .idea
        case .telescopeSurprise:
            .telescope

        // Empty recent search.
        case .cleanSlate:
            .photoFrame
        case .memoryBubbles:
            .chatBubbles
        case .oversizedMap, .rewindRibbon:
            .map

        // Calls and no-missed-calls stories all use the phone as their single
        // physical anchor; ring waves and checkmarks remain secondary cues.
        case .listenBothEars, .phantomBuzz, .helloRehearsal, .phoneJuggle,
             .allCaughtCheck, .catchTheRing, .tinyHeroPose, .zeroMissedDance:
            .phone

        // Empty conversation.
        case .typingBubble, .whisperBubble:
            .chatBubbles
        case .gentleLaunch, .planeLoop:
            .paperPlane

        // Empty saved messages.
        case .carefulBookmark, .noteTidy, .littleSecret:
            .note
        case .saveAStar:
            .star

        // Empty contacts.
        case .wavePractice:
            .none
        case .friendshipTokens, .paperFriendVisit:
            .chatBubbles
        case .emptyPhotoFrame:
            .photoFrame

        // Empty communities.
        case .bubbleOrbit, .bubbleConductor:
            .chatBubbles
        case .chatSprouts:
            .wateringCan
        case .nexusConstellation:
            .constellation
        }
    }

    static func resolve(
        _ definition: NexiV4SceneDefinition
    ) -> NexiPropKind {
        resolve(definition.id)
    }

    /// Compatibility overload for the existing renderer call site. `fallback`
    /// is deliberately ignored: V4 scenes never inherit another context's prop.
    static func resolve(
        _ definition: NexiV4SceneDefinition,
        fallback _: NexiPropKind
    ) -> NexiPropKind {
        resolve(definition.id)
    }
}

/// Context authored per product surface. Values describe Nexi's baseline state
/// on that screen; the director still varies every individual performance.
enum NexiBehaviorRuntimeProfile {
    static func context(for scene: NexiSceneID) -> NexiBehaviorContext {
        switch scene {
        case .emptyInbox:
            NexiBehaviorContext(scene: scene, mood: .serene, energy: 0.64)
        case .emptyArchive:
            NexiBehaviorContext(scene: scene, mood: .sleepy, energy: 0.18)
        case .emptySearch:
            NexiBehaviorContext(scene: scene, mood: .curious, energy: 0.66)
        case .emptyRecentSearch:
            NexiBehaviorContext(scene: scene, mood: .curious, energy: 0.54)
        case .emptyCalls:
            NexiBehaviorContext(scene: scene, mood: .focused, energy: 0.68)
        case .noMissedCalls:
            NexiBehaviorContext(scene: scene, mood: .playful, energy: 0.76)
        case .emptyConversation:
            NexiBehaviorContext(scene: scene, mood: .playful, energy: 0.72)
        case .emptySavedMessages:
            NexiBehaviorContext(scene: scene, mood: .focused, energy: 0.56)
        case .emptyContacts:
            NexiBehaviorContext(scene: scene, mood: .curious, energy: 0.70)
        case .emptyCommunities:
            NexiBehaviorContext(scene: scene, mood: .playful, energy: 0.80)
        }
    }
}

/// Applies a resolved performance variation without mutating the authored clip
/// library. Mirroring reverses directional travel/rotation while keeping the
/// character artwork and text-bearing props readable.
enum NexiBehaviorMotionAdapter {
    static func adapt(
        _ clip: NexiClipDefinition,
        variation: NexiBehaviorVariation
    ) -> NexiClipDefinition {
        let speed = safe(
            variation.speed,
            fallback: 1,
            limits: 0.5...1.5
        )
        let amplitude = safe(
            variation.amplitude,
            fallback: 1,
            limits: 0.25...2
        )
        let direction = variation.isMirrored ? -1.0 : 1.0

        return NexiClipDefinition(
            id: clip.id,
            duration: clip.duration / speed,
            loop: clip.loop,
            transformTracks: clip.transformTracks.map { track in
                NexiTransformTrack(
                    node: track.node,
                    keyframes: track.keyframes.map { keyframe in
                        let value = keyframe.value
                        return NexiTransformKeyframe(
                            time: keyframe.time,
                            value: NexiTransformValue(
                                x: value.x * amplitude * direction,
                                y: value.y * amplitude,
                                rotationDegrees: value.rotationDegrees
                                    * amplitude * direction,
                                scaleX: 1 + (value.scaleX - 1) * amplitude,
                                scaleY: 1 + (value.scaleY - 1) * amplitude
                            ),
                            timing: keyframe.timing
                        )
                    }
                )
            },
            opacityTracks: clip.opacityTracks
        )
    }

    private static func safe(
        _ value: Double,
        fallback: Double,
        limits: ClosedRange<Double>
    ) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, limits.lowerBound), limits.upperBound)
    }
}

private struct NexiViewportFramePreferenceKey: PreferenceKey {
    static let defaultValue = CGRect.null

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

#if canImport(UIKit)
private struct NexiNativeHost: UIViewRepresentable {
    let configuration: NexiCharacterControl.Configuration
    let accessibilityLabel: String

    func makeUIView(context: Context) -> NexiCharacterControl {
        let view = NexiCharacterControl(frame: .zero)
        view.accessibilityLabel = accessibilityLabel
        view.apply(configuration)
        return view
    }

    func updateUIView(
        _ view: NexiCharacterControl,
        context: Context
    ) {
        view.accessibilityLabel = accessibilityLabel
        view.apply(configuration)
    }
}
#endif
