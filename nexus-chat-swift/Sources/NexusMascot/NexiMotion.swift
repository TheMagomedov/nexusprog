import CoreGraphics
import Foundation

struct NexiMotionPose: Equatable, Sendable {
    let horizontalOffset: CGFloat
    let verticalOffset: CGFloat
    let rotationDegrees: Double
    let scale: CGFloat
}

struct NexiHeroFrameBlend: Equatable, Sendable {
    let base: Double
    let wave: Double
    let blink: Double

    static func normalized(
        wave requestedWave: Double,
        blink requestedBlink: Double
    ) -> NexiHeroFrameBlend {
        let blink = min(1, max(0, requestedBlink))
        let wave = min(1 - blink, max(0, requestedWave))
        return NexiHeroFrameBlend(
            base: 1 - wave - blink,
            wave: wave,
            blink: blink
        )
    }
}

enum NexiParticleEffect: Sendable {
    case bubbles
    case cameraFlash
    case confetti
    case paperPlane
    case question
    case sparkles
    case stars
}

extension NexiMood {
    var particleEffect: NexiParticleEffect {
        switch self {
        case .greeting, .success:
            .sparkles
        case .phone, .reading, .working:
            .bubbles
        case .thinking, .searching:
            .question
        case .camera:
            .cameraFlash
        case .sleeping:
            .stars
        case .celebrating:
            .confetti
        case .surprised, .privacy:
            .stars
        case .sending:
            .paperPlane
        case .exploring:
            .stars
        }
    }

    func motionPose(at seconds: TimeInterval) -> NexiMotionPose {
        let primary = sin(seconds * primaryFrequency)
        let secondary = sin(seconds * secondaryFrequency + 0.8)

        switch self {
        case .greeting:
            return .init(
                horizontalOffset: secondary * 1.4,
                verticalOffset: primary * 2.4,
                rotationDegrees: primary * 1.8,
                scale: 1 + CGFloat(secondary) * 0.008
            )
        case .success:
            return .init(
                horizontalOffset: 0,
                verticalOffset: -abs(primary) * 3.1,
                rotationDegrees: secondary * 1.1,
                scale: 1 + CGFloat(abs(primary)) * 0.012
            )
        case .phone, .reading, .working:
            return .init(
                horizontalOffset: secondary * 0.65,
                verticalOffset: primary * 1.5,
                rotationDegrees: primary * 0.65,
                scale: 1 + CGFloat(secondary) * 0.004
            )
        case .thinking, .searching, .exploring:
            return .init(
                horizontalOffset: primary * 1.1,
                verticalOffset: secondary * 1.8,
                rotationDegrees: secondary * 1.15,
                scale: 1 + CGFloat(primary) * 0.006
            )
        case .camera:
            let anticipation = max(0, sin(seconds * 1.4))
            return .init(
                horizontalOffset: secondary * 0.7,
                verticalOffset: primary * 1.2,
                rotationDegrees: primary * 0.8,
                scale: 1 - CGFloat(anticipation) * 0.009
            )
        case .sleeping:
            return .init(
                horizontalOffset: 0,
                verticalOffset: primary * 1.1,
                rotationDegrees: secondary * 0.35,
                scale: 1 + CGFloat(primary) * 0.006
            )
        case .celebrating:
            return .init(
                horizontalOffset: secondary * 1.8,
                verticalOffset: -abs(primary) * 2.8,
                rotationDegrees: primary * 1.7,
                scale: 1 + CGFloat(abs(secondary)) * 0.01
            )
        case .surprised:
            return .init(
                horizontalOffset: primary * 0.6,
                verticalOffset: secondary * 1.8,
                rotationDegrees: primary * 0.55,
                scale: 1 + CGFloat(abs(secondary)) * 0.009
            )
        case .privacy:
            return .init(
                horizontalOffset: secondary * 0.45,
                verticalOffset: primary * 1.15,
                rotationDegrees: secondary * 0.4,
                scale: 1 + CGFloat(primary) * 0.004
            )
        case .sending:
            return .init(
                horizontalOffset: secondary * 1.8,
                verticalOffset: primary * 1.5,
                rotationDegrees: secondary * 1.1,
                scale: 1 + CGFloat(primary) * 0.006
            )
        }
    }

    private var primaryFrequency: Double {
        switch self {
        case .sleeping, .privacy:
            1.25
        case .celebrating, .success:
            2.45
        case .sending, .greeting:
            1.9
        default:
            1.55
        }
    }

    private var secondaryFrequency: Double {
        primaryFrequency * 0.57
    }
}
