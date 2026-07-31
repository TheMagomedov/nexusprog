import Foundation

enum NexiHeroArtwork {
    static let baseResourceName = "NexiHero"
    static let blinkResourceName = "NexiHeroBlink"
    static let waveResourceName = "NexiHeroWaveMid"
    static let resourceNames = [
        baseResourceName,
        blinkResourceName,
        waveResourceName,
    ]

    static var hasBundledFrames: Bool {
        resourceNames.allSatisfy {
            Bundle.module.url(forResource: $0, withExtension: "png") != nil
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

    /// The resource identifier used by the current bundled artwork.
    public var resourceName: String {
        switch self {
        case .greeting:
            "01_wave_256x256"
        case .success:
            "05_thumbs_up_256x256"
        case .phone:
            "07_with_phone_256x256"
        case .thinking:
            "08_thinking_256x256"
        case .reading:
            "13_reader_256x256"
        case .working:
            "15_laptop_256x256"
        case .searching:
            "17_detective_256x256"
        case .camera:
            "18_photographer_256x256"
        case .sleeping:
            "23_sleep_256x256"
        case .celebrating:
            "28_party_256x256"
        case .surprised:
            "03_surprised_256x256"
        case .privacy:
            "38_shh_256x256"
        case .sending:
            "40_paper_plane_256x256"
        case .exploring:
            "47_telescope_256x256"
        }
    }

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

    /// Returns whether the artwork for this mood is present in the package.
    /// This is useful for diagnostics and guards future asset migrations.
    public var hasBundledArtwork: Bool {
        Bundle.module.url(
            forResource: resourceName,
            withExtension: "png"
        ) != nil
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

    /// Nexi is deliberately capped below ProMotion refresh rate. Its idle
    /// motion stays fluid while leaving 120 Hz rendering budget to scrolling.
    public static let minimumFrameInterval: TimeInterval = 1.0 / 30.0
}
