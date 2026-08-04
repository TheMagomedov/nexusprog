import Foundation

/// Product contexts where Nexi is allowed to appear.
///
/// Nexi intentionally belongs to empty/no-result surfaces only. Authentication,
/// settings, avatars and ordinary content screens use the Nexus brand or native
/// interface artwork instead.
public enum NexiSceneID: String, CaseIterable, Codable, Hashable, Sendable {
    case emptyInbox
    case emptyArchive
    case emptySearch
    case emptyRecentSearch
    case emptyCalls
    case noMissedCalls
    case emptyConversation
    case emptySavedMessages
    case emptyContacts
    case emptyCommunities

    public var accessibilityDescription: String {
        switch self {
        case .emptyInbox:
            "Nexi ждёт первое сообщение"
        case .emptyArchive:
            "Nexi отдыхает у пустого архива"
        case .emptySearch, .emptyRecentSearch:
            "Nexi ищет"
        case .emptyCalls:
            "Nexi проверяет телефон"
        case .noMissedCalls:
            "Nexi радуется, что звонки не пропущены"
        case .emptyConversation:
            "Nexi отправляет бумажный самолётик"
        case .emptySavedMessages:
            "Nexi бережно хранит заметки"
        case .emptyContacts:
            "Nexi ждёт новых друзей"
        case .emptyCommunities:
            "Nexi соединяет сообщества"
        }
    }
}

/// Compatibility bridge for feature code migrated in stages. New code should
/// use ``NexiSceneID`` so animation is selected by screen context, not by a
/// vague emotion.
@available(*, deprecated, message: "Use NexiSceneID")
public enum NexiMood: String, CaseIterable, Hashable, Sendable {
    case greeting
    case success
    case phone
    case thinking
    case reading
    case working
    case searching
    case camera
    case sleeping
    case celebrating
    case surprised
    case privacy
    case sending
    case exploring

    var scene: NexiSceneID {
        switch self {
        case .sleeping:
            .emptyArchive
        case .phone:
            .emptyCalls
        case .searching, .thinking, .exploring:
            .emptySearch
        case .reading:
            .emptySavedMessages
        case .sending:
            .emptyConversation
        case .greeting, .success, .working, .camera, .celebrating,
             .surprised, .privacy:
            .emptyInbox
        }
    }

    public var accessibilityDescription: String {
        scene.accessibilityDescription
    }
}

/// The native renderer distinguishes a lifecycle suspension from an explicit
/// accessibility preference. Backgrounding preserves the current playhead;
/// disabling motion immediately returns Nexi to the authored bind pose.
public enum NexiPlaybackMode: Equatable, Sendable {
    case playing
    case suspended
    case staticPose
}

/// Pure playback policy shared by the SwiftUI wrapper, native renderer and
/// tests.
public enum NexiPlaybackPolicy {
    public static func mode(
        isVisible: Bool,
        sceneIsActive: Bool,
        reduceMotion: Bool,
        playAnimatedImages: Bool,
        lowPowerMode: Bool,
        thermalConstrained: Bool = false
    ) -> NexiPlaybackMode {
        if reduceMotion
            || !playAnimatedImages
            || lowPowerMode
            || thermalConstrained
        {
            return .staticPose
        }
        if isVisible,
           sceneIsActive
        {
            return .playing
        }
        return .suspended
    }

    public static func shouldAnimate(
        isVisible: Bool,
        sceneIsActive: Bool,
        reduceMotion: Bool,
        playAnimatedImages: Bool,
        lowPowerMode: Bool,
        thermalConstrained: Bool = false
    ) -> Bool {
        mode(
            isVisible: isVisible,
            sceneIsActive: sceneIsActive,
            reduceMotion: reduceMotion,
            playAnimatedImages: playAnimatedImages,
            lowPowerMode: lowPowerMode,
            thermalConstrained: thermalConstrained
        ) == .playing
    }
}

/// Pure timing arithmetic used when a suspended action resumes. Keeping the
/// action's remainder ahead of the next idle delay prevents a newly selected
/// performance from replacing the still-visible one.
enum NexiActionSchedule {
    static func remainingDuration(
        pausedDuration: TimeInterval?,
        deadline: TimeInterval?,
        now: TimeInterval
    ) -> TimeInterval {
        let paused = positive(pausedDuration)
        let untilDeadline = deadline.flatMap { value -> TimeInterval? in
            guard value.isFinite, now.isFinite else { return nil }
            return max(0, value - now)
        } ?? 0
        return max(paused, untilDeadline)
    }

    static func delayBeforeNextMoment(
        idleDelay: TimeInterval,
        pausedDuration: TimeInterval?,
        deadline: TimeInterval?,
        now: TimeInterval
    ) -> TimeInterval {
        positive(idleDelay) + remainingDuration(
            pausedDuration: pausedDuration,
            deadline: deadline,
            now: now
        )
    }

    private static func positive(_ value: TimeInterval?) -> TimeInterval {
        guard let value, value.isFinite else { return 0 }
        return max(0, value)
    }
}

enum NexiAtlasResourceCatalog {
    /// Atlases reachable by the layered V4 runtime. The neutral render is a
    /// non-UIKit fallback and legacy atlases remain migration assets only.
    static let runtimeV4AtlasIDs: Set<NexiAtlasID> = [
        .v4Body,
        .v4Head,
        .v4ExpressionPaw,
        .v4PropFX,
    ]

    static func resourceName(for atlas: NexiAtlasID) -> String {
        switch atlas {
        case .character: "NexiCharacterAtlas"
        case .face: "NexiFaceAtlas"
        case .headBase: "NexiHeadBase"
        case .v4Body: "NexiV4BodyAtlas"
        case .v4Head: "NexiV4HeadAtlas"
        case .v4ExpressionPaw: "NexiV4ExpressionPawAtlas"
        case .v4PropFX: "NexiV4PropFXAtlas"
        case .v4Neutral: "NexiV4Neutral"
        }
    }
}

enum NexiAssetCatalog {
    static let atlasNames = NexiAtlasID.allCases.map(
        NexiAtlasResourceCatalog.resourceName
    )

    static func resourceURL(named name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "png")
    }
}
