import CoreGraphics
import Foundation

struct NexiMotionPose: Equatable, Sendable {
    let horizontalOffset: CGFloat
    let verticalOffset: CGFloat
    let rotationDegrees: Double
    let scaleX: CGFloat
    let scaleY: CGFloat

    static let identity = NexiMotionPose(
        horizontalOffset: 0,
        verticalOffset: 0,
        rotationDegrees: 0,
        scaleX: 1,
        scaleY: 1
    )

    static func interpolated(
        from: NexiMotionPose,
        to: NexiMotionPose,
        progress: Double
    ) -> NexiMotionPose {
        let value = CGFloat(NexiMotionCurve.soft(progress))
        return NexiMotionPose(
            horizontalOffset: from.horizontalOffset
                + (to.horizontalOffset - from.horizontalOffset) * value,
            verticalOffset: from.verticalOffset
                + (to.verticalOffset - from.verticalOffset) * value,
            rotationDegrees: from.rotationDegrees
                + (to.rotationDegrees - from.rotationDegrees) * Double(value),
            scaleX: from.scaleX + (to.scaleX - from.scaleX) * value,
            scaleY: from.scaleY + (to.scaleY - from.scaleY) * value
        )
    }
}

struct NexiRigFrameBlend: Equatable, Sendable {
    var neutral: Double
    var anticipation: Double
    var bounce: Double
    var blink: Double
    var waveMid: Double
    var waveHigh: Double

    static let neutral = single(.neutral)
    static let sleeping = single(.blink)

    var total: Double {
        neutral + anticipation + bounce + blink + waveMid + waveHigh
    }

    var dominantFrame: NexiRigFrame {
        let values: [(NexiRigFrame, Double)] = [
            (.neutral, neutral),
            (.anticipation, anticipation),
            (.bounce, bounce),
            (.blink, blink),
            (.waveMid, waveMid),
            (.waveHigh, waveHigh),
        ]
        return values.max { $0.1 < $1.1 }?.0 ?? .neutral
    }

    var transitionIntensity: Double {
        let dominantOpacity = [
            neutral,
            anticipation,
            bounce,
            blink,
            waveMid,
            waveHigh,
        ].max() ?? 1
        return min(1, max(0, (1 - dominantOpacity) * 2))
    }

    static func single(_ frame: NexiRigFrame) -> NexiRigFrameBlend {
        var blend = zero
        blend.set(frame, value: 1)
        return blend
    }

    static func transition(
        from: NexiRigFrame,
        to: NexiRigFrame,
        progress: Double
    ) -> NexiRigFrameBlend {
        guard from != to else { return single(from) }

        let value = NexiMotionCurve.soft(progress)
        var blend = zero
        blend.set(from, value: 1 - value)
        blend.set(to, value: value)
        return blend
    }

    private static let zero = NexiRigFrameBlend(
        neutral: 0,
        anticipation: 0,
        bounce: 0,
        blink: 0,
        waveMid: 0,
        waveHigh: 0
    )

    private mutating func set(_ frame: NexiRigFrame, value: Double) {
        switch frame {
        case .neutral:
            neutral = value
        case .anticipation:
            anticipation = value
        case .bounce:
            bounce = value
        case .blink:
            blink = value
        case .waveMid:
            waveMid = value
        case .waveHigh:
            waveHigh = value
        }
    }
}

struct NexiMotionSample: Equatable, Sendable {
    let pose: NexiMotionPose
    let frameBlend: NexiRigFrameBlend
    let effectIntensity: Double
}

enum NexiParticleEffect: Hashable, Sendable {
    case camera
    case confetti
    case exploring
    case greeting
    case paperPlane
    case phone
    case privacy
    case question
    case reading
    case searching
    case sleeping
    case success
    case surprised
    case working
}

private enum NexiMotionProgram {
    case bounce
    case calm
    case inspect
    case sleep
    case wave
}

private enum NexiMotionCurve {
    static func clamped(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    /// The dominant easing measured in Telegram's mascot TGS clips is close
    /// to cubic-bezier(0.333, 0, 0.667, 1). Smoothstep is its inexpensive,
    /// deterministic counterpart for the native raster rig.
    static func soft(_ value: Double) -> Double {
        let value = clamped(value)
        return value * value * (3 - 2 * value)
    }

    static func progress(
        _ value: Double,
        from start: Double,
        to end: Double
    ) -> Double {
        guard end > start else { return value >= end ? 1 : 0 }
        return clamped((value - start) / (end - start))
    }

    static func pulse(
        _ value: Double,
        from start: Double,
        peak: Double,
        to end: Double
    ) -> Double {
        if value <= peak {
            return soft(progress(value, from: start, to: peak))
        }
        return 1 - soft(progress(value, from: peak, to: end))
    }
}

extension NexiMood {
    var particleEffect: NexiParticleEffect {
        switch self {
        case .greeting:
            .greeting
        case .success:
            .success
        case .phone:
            .phone
        case .thinking:
            .question
        case .reading:
            .reading
        case .working:
            .working
        case .searching:
            .searching
        case .camera:
            .camera
        case .sleeping:
            .sleeping
        case .celebrating:
            .confetti
        case .surprised:
            .surprised
        case .privacy:
            .privacy
        case .sending:
            .paperPlane
        case .exploring:
            .exploring
        }
    }

    func motionSample(
        at seconds: TimeInterval,
        interactionProgress: Double = 1
    ) -> NexiMotionSample {
        if interactionProgress < 0.999 {
            return interactionSample(progress: interactionProgress)
        }

        let duration = motionProgram == .sleep ? 3.6 : 3
        let cycle = max(0, seconds)
            .truncatingRemainder(dividingBy: duration)

        switch motionProgram {
        case .bounce:
            return bounceSample(cycle: cycle)
        case .calm:
            return calmSample(cycle: cycle)
        case .inspect:
            return inspectSample(cycle: cycle)
        case .sleep:
            return sleepSample(cycle: cycle)
        case .wave:
            return waveSample(cycle: cycle)
        }
    }

    /// Retained as a small compatibility surface for presentation tests and
    /// any feature that only needs the outer pose.
    func motionPose(at seconds: TimeInterval) -> NexiMotionPose {
        motionSample(at: seconds).pose
    }

    private var motionProgram: NexiMotionProgram {
        switch self {
        case .greeting, .sending:
            .wave
        case .success, .camera, .celebrating, .surprised:
            .bounce
        case .thinking, .searching, .exploring:
            .inspect
        case .sleeping:
            .sleep
        case .phone, .reading, .working, .privacy:
            .calm
        }
    }

    private func waveSample(cycle: Double) -> NexiMotionSample {
        let frameBlend: NexiRigFrameBlend
        let pose: NexiMotionPose

        switch cycle {
        case ..<0.18:
            frameBlend = .neutral
            pose = idlePose(cycle: cycle)
        case ..<0.32:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.18,
                to: 0.32
            )
            frameBlend = .transition(
                from: .neutral,
                to: .anticipation,
                progress: progress
            )
            pose = .interpolated(
                from: .identity,
                to: anticipationPose,
                progress: progress
            )
        case ..<0.48:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.32,
                to: 0.48
            )
            frameBlend = .transition(
                from: .anticipation,
                to: .waveMid,
                progress: progress
            )
            pose = .interpolated(
                from: anticipationPose,
                to: waveLiftPose,
                progress: progress
            )
        case ..<0.62:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.48,
                to: 0.62
            )
            frameBlend = .transition(
                from: .waveMid,
                to: .waveHigh,
                progress: progress
            )
            pose = .interpolated(
                from: waveLiftPose,
                to: wavePeakPose,
                progress: progress
            )
        case ..<0.76:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.62,
                to: 0.76
            )
            frameBlend = .transition(
                from: .waveHigh,
                to: .waveMid,
                progress: progress
            )
            pose = .interpolated(
                from: wavePeakPose,
                to: waveReturnPose,
                progress: progress
            )
        case ..<0.90:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.76,
                to: 0.90
            )
            frameBlend = .transition(
                from: .waveMid,
                to: .waveHigh,
                progress: progress
            )
            pose = .interpolated(
                from: waveReturnPose,
                to: wavePeakPose,
                progress: progress
            )
        case ..<1.10:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.90,
                to: 1.10
            )
            frameBlend = .transition(
                from: .waveHigh,
                to: .neutral,
                progress: progress
            )
            pose = .interpolated(
                from: wavePeakPose,
                to: settlePose,
                progress: progress
            )
        default:
            let blink = NexiMotionCurve.pulse(
                cycle,
                from: 2.32,
                peak: 2.40,
                to: 2.50
            )
            frameBlend = blink > 0
                ? .transition(
                    from: .neutral,
                    to: .blink,
                    progress: blink
                )
                : .neutral
            pose = idlePose(cycle: cycle - 1.10)
        }

        return NexiMotionSample(
            pose: pose,
            frameBlend: frameBlend,
            effectIntensity: 0.18 + NexiMotionCurve.pulse(
                cycle,
                from: 0.18,
                peak: 0.62,
                to: 1.18
            ) * 0.82
        )
    }

    private func bounceSample(cycle: Double) -> NexiMotionSample {
        let frameBlend: NexiRigFrameBlend
        let pose: NexiMotionPose

        switch cycle {
        case ..<0.20:
            frameBlend = .neutral
            pose = idlePose(cycle: cycle)
        case ..<0.36:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.20,
                to: 0.36
            )
            frameBlend = .transition(
                from: .neutral,
                to: .anticipation,
                progress: progress
            )
            pose = .interpolated(
                from: .identity,
                to: anticipationPose,
                progress: progress
            )
        case ..<0.54:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.36,
                to: 0.54
            )
            frameBlend = .transition(
                from: .anticipation,
                to: .bounce,
                progress: progress
            )
            pose = .interpolated(
                from: anticipationPose,
                to: bouncePeakPose,
                progress: progress
            )
        case ..<0.76:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.54,
                to: 0.76
            )
            frameBlend = .transition(
                from: .bounce,
                to: .neutral,
                progress: progress
            )
            pose = .interpolated(
                from: bouncePeakPose,
                to: settlePose,
                progress: progress
            )
        default:
            let blink = NexiMotionCurve.pulse(
                cycle,
                from: 2.18,
                peak: 2.26,
                to: 2.36
            )
            frameBlend = blink > 0
                ? .transition(
                    from: .neutral,
                    to: .blink,
                    progress: blink
                )
                : .neutral
            pose = idlePose(cycle: cycle - 0.76)
        }

        return NexiMotionSample(
            pose: pose,
            frameBlend: frameBlend,
            effectIntensity: 0.14 + NexiMotionCurve.pulse(
                cycle,
                from: 0.18,
                peak: 0.54,
                to: 0.92
            ) * 0.86
        )
    }

    private func inspectSample(cycle: Double) -> NexiMotionSample {
        let frameBlend: NexiRigFrameBlend
        let pose: NexiMotionPose

        switch cycle {
        case ..<0.38:
            frameBlend = .neutral
            pose = idlePose(cycle: cycle)
        case ..<0.70:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 0.38,
                to: 0.70
            )
            frameBlend = .transition(
                from: .neutral,
                to: .anticipation,
                progress: progress
            )
            pose = .interpolated(
                from: .identity,
                to: inspectPose,
                progress: progress
            )
        case ..<1.18:
            frameBlend = .single(.anticipation)
            pose = inspectPose
        case ..<1.48:
            let progress = NexiMotionCurve.progress(
                cycle,
                from: 1.18,
                to: 1.48
            )
            frameBlend = .transition(
                from: .anticipation,
                to: .neutral,
                progress: progress
            )
            pose = .interpolated(
                from: inspectPose,
                to: settlePose,
                progress: progress
            )
        default:
            let blink = NexiMotionCurve.pulse(
                cycle,
                from: 2.35,
                peak: 2.43,
                to: 2.53
            )
            frameBlend = blink > 0
                ? .transition(
                    from: .neutral,
                    to: .blink,
                    progress: blink
                )
                : .neutral
            pose = idlePose(cycle: cycle - 1.48)
        }

        return NexiMotionSample(
            pose: pose,
            frameBlend: frameBlend,
            effectIntensity: 0.16 + NexiMotionCurve.pulse(
                cycle,
                from: 0.36,
                peak: 0.88,
                to: 1.56
            ) * 0.72
        )
    }

    private func calmSample(cycle: Double) -> NexiMotionSample {
        let blink = max(
            NexiMotionCurve.pulse(
                cycle,
                from: 1.64,
                peak: 1.72,
                to: 1.82
            ),
            NexiMotionCurve.pulse(
                cycle,
                from: 1.90,
                peak: 1.97,
                to: 2.05
            )
        )
        return NexiMotionSample(
            pose: idlePose(cycle: cycle),
            frameBlend: blink > 0
                ? .transition(
                    from: .neutral,
                    to: .blink,
                    progress: blink
                )
                : .neutral,
            effectIntensity: 0.28
        )
    }

    private func sleepSample(cycle: Double) -> NexiMotionSample {
        let breath = (1 - cos(cycle * .pi * 2 / 3.6)) * 0.5
        return NexiMotionSample(
            pose: NexiMotionPose(
                horizontalOffset: 0,
                verticalOffset: CGFloat(breath * 1.4),
                rotationDegrees: -0.35 + breath * 0.38,
                scaleX: 1 + CGFloat(breath) * 0.007,
                scaleY: 1 - CGFloat(breath) * 0.005
            ),
            frameBlend: .sleeping,
            effectIntensity: 0.34
        )
    }

    private func interactionSample(progress rawProgress: Double)
        -> NexiMotionSample
    {
        let progress = NexiMotionCurve.clamped(rawProgress)
        let frameBlend: NexiRigFrameBlend
        let pose: NexiMotionPose

        switch progress {
        case ..<0.16:
            let local = progress / 0.16
            frameBlend = .transition(
                from: .neutral,
                to: .anticipation,
                progress: local
            )
            pose = .interpolated(
                from: .identity,
                to: anticipationPose,
                progress: local
            )
        case ..<0.38:
            let local = (progress - 0.16) / 0.22
            frameBlend = .transition(
                from: .anticipation,
                to: .bounce,
                progress: local
            )
            pose = .interpolated(
                from: anticipationPose,
                to: bouncePeakPose,
                progress: local
            )
        case ..<0.58:
            let local = (progress - 0.38) / 0.20
            frameBlend = .transition(
                from: .bounce,
                to: .waveMid,
                progress: local
            )
            pose = .interpolated(
                from: bouncePeakPose,
                to: waveLiftPose,
                progress: local
            )
        case ..<0.76:
            let local = (progress - 0.58) / 0.18
            frameBlend = .transition(
                from: .waveMid,
                to: .waveHigh,
                progress: local
            )
            pose = .interpolated(
                from: waveLiftPose,
                to: wavePeakPose,
                progress: local
            )
        default:
            let local = (progress - 0.76) / 0.24
            frameBlend = .transition(
                from: .waveHigh,
                to: .neutral,
                progress: local
            )
            pose = .interpolated(
                from: wavePeakPose,
                to: .identity,
                progress: local
            )
        }

        return NexiMotionSample(
            pose: pose,
            frameBlend: frameBlend,
            effectIntensity: sin(progress * .pi)
        )
    }

    private func idlePose(cycle: Double) -> NexiMotionPose {
        let breath = (1 - cos(cycle * .pi * 2 / 2.8)) * 0.5
        let sway = sin(cycle * .pi * 2 / 3.7)
        return NexiMotionPose(
            horizontalOffset: CGFloat(sway * 0.42),
            verticalOffset: CGFloat(-breath * 0.72),
            rotationDegrees: sway * 0.28,
            scaleX: 1 + CGFloat(breath) * 0.003,
            scaleY: 1 + CGFloat(breath) * 0.006
        )
    }

    private var anticipationPose: NexiMotionPose {
        NexiMotionPose(
            horizontalOffset: 0,
            verticalOffset: 3.2,
            rotationDegrees: -1.1,
            scaleX: 1.025,
            scaleY: 0.955
        )
    }

    private var inspectPose: NexiMotionPose {
        NexiMotionPose(
            horizontalOffset: 1.4,
            verticalOffset: 1.4,
            rotationDegrees: 1.35,
            scaleX: 1.008,
            scaleY: 0.988
        )
    }

    private var bouncePeakPose: NexiMotionPose {
        NexiMotionPose(
            horizontalOffset: 0,
            verticalOffset: -8.6,
            rotationDegrees: 1.15,
            scaleX: 0.965,
            scaleY: 1.045
        )
    }

    private var waveLiftPose: NexiMotionPose {
        NexiMotionPose(
            horizontalOffset: -0.8,
            verticalOffset: -2.4,
            rotationDegrees: -1.25,
            scaleX: 0.99,
            scaleY: 1.018
        )
    }

    private var wavePeakPose: NexiMotionPose {
        NexiMotionPose(
            horizontalOffset: 0.9,
            verticalOffset: -3.8,
            rotationDegrees: 1.55,
            scaleX: 0.982,
            scaleY: 1.024
        )
    }

    private var waveReturnPose: NexiMotionPose {
        NexiMotionPose(
            horizontalOffset: -0.6,
            verticalOffset: -2,
            rotationDegrees: -1.05,
            scaleX: 0.992,
            scaleY: 1.014
        )
    }

    private var settlePose: NexiMotionPose {
        NexiMotionPose(
            horizontalOffset: 0,
            verticalOffset: 0.8,
            rotationDegrees: -0.38,
            scaleX: 1.008,
            scaleY: 0.992
        )
    }
}
