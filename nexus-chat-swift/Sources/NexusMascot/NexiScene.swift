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

/// Pure playback policy shared by the SwiftUI wrapper, native renderer and
/// tests. Closing any gate pauses the Core Animation tree at its current
/// playhead instead of restarting a loop later.
public enum NexiPlaybackPolicy {
    public static func shouldAnimate(
        isVisible: Bool,
        sceneIsActive: Bool,
        reduceMotion: Bool,
        playAnimatedImages: Bool,
        lowPowerMode: Bool,
        thermalConstrained: Bool = false
    ) -> Bool {
        isVisible
            && sceneIsActive
            && !reduceMotion
            && playAnimatedImages
            && !lowPowerMode
            && !thermalConstrained
    }
}

enum NexiAssetCatalog {
    static let atlasNames = [
        "NexiCharacterAtlas",
        "NexiFaceAtlas",
        "NexiHeadBase",
    ]

    static func resourceURL(named name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "png")
    }
}
