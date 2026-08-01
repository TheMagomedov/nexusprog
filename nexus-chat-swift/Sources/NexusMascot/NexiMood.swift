import Foundation

enum NexiRigFrame: String, CaseIterable, Sendable {
    case neutral = "NexiRigNeutral"
    case anticipation = "NexiRigAnticipation"
    case bounce = "NexiRigBounce"
    case blink = "NexiRigBlink"
    case waveMid = "NexiRigWaveMid"
    case waveHigh = "NexiRigWaveHigh"
}

enum NexiRigArtwork {
    static let resourceNames = NexiRigFrame.allCases.map(\.rawValue)

    static func resourceURL(for frame: NexiRigFrame) -> URL? {
        Bundle.module.url(
            forResource: frame.rawValue,
            withExtension: "png"
        )
    }

    static var hasBundledFrames: Bool {
        NexiRigFrame.allCases.allSatisfy {
            resourceURL(for: $0) != nil
        }
    }
}

/// The semantic appearances shipped with the NexusChat mascot.
///
/// Features should choose a mood by meaning rather than addressing an image
/// directly. This keeps the artwork replaceable when Nexi receives a layered
/// animation master in the future.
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

    /// A concise VoiceOver description. Screens may override this when the
    /// surrounding copy gives Nexi a more specific role.
    public var accessibilityDescription: String {
        switch self {
        case .greeting:
            "Nexi приветствует вас"
        case .success:
            "Nexi показывает, что всё готово"
        case .phone:
            "Nexi держит телефон"
        case .thinking:
            "Nexi задумался"
        case .reading:
            "Nexi читает"
        case .working:
            "Nexi работает за ноутбуком"
        case .searching:
            "Nexi ищет"
        case .camera:
            "Nexi фотографирует"
        case .sleeping:
            "Nexi спит"
        case .celebrating:
            "Nexi празднует"
        case .surprised:
            "Nexi удивлён"
        case .privacy:
            "Nexi напоминает о приватности"
        case .sending:
            "Nexi отправляет сообщение"
        case .exploring:
            "Nexi исследует"
        }
    }

    /// Every semantic state now shares one registered, transparent character
    /// rig. Personality comes from authored motion programs and contextual
    /// accents rather than circular avatar artwork.
    public var hasBundledArtwork: Bool {
        NexiRigArtwork.hasBundledFrames
    }
}

/// Pure animation gating shared by the renderer and unit tests.
///
/// Nexi never loops when it is off screen, the scene is inactive, the user
/// disabled animated images or motion, or the device entered Low Power Mode.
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

    /// Telegram-style mascot clips are authored on a 60 fps timeline. The
    /// renderer still stops entirely when any playback safety gate closes.
    public static let minimumFrameInterval: TimeInterval = 1.0 / 60.0
}
