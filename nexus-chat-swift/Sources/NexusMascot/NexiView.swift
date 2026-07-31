import Foundation
import NexusDesignSystem
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A lightweight, power-aware SwiftUI renderer for the NexusChat mascot.
///
/// The current artwork is a flattened illustration, so animation is composed
/// from restrained character motion, lighting and mood-specific particles.
/// There is exactly one image renderer and one Canvas in the hierarchy.
public struct NexiView: View {
    @Environment(\.accessibilityDimFlashingLights)
    private var dimFlashingLights
    @Environment(\.accessibilityPlayAnimatedImages)
    private var playAnimatedImages
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var isVisible = false
    @State private var lowPowerMode = ProcessInfo.processInfo
        .isLowPowerModeEnabled
    @State private var thermalConstrained = Self
        .currentThermalConstraint
    @State private var tapScale: CGFloat = 1
    @State private var tapRotation = 0.0
    @State private var interactionBurstProgress: CGFloat = 1
    @State private var tapTask: Task<Void, Never>?
    @State private var animationEpoch = Date()

    private let mood: NexiMood
    private let size: CGFloat
    private let isInteractive: Bool
    private let accessibilityLabel: String?
    private let moodArtwork: Image?
    private let heroArtwork: NexiHeroFrames?

    public init(
        mood: NexiMood,
        size: CGFloat = 184,
        isInteractive: Bool = true,
        accessibilityLabel: String? = nil
    ) {
        self.mood = mood
        self.size = max(72, size)
        self.isInteractive = isInteractive
        self.accessibilityLabel = accessibilityLabel
        self.moodArtwork = mood == .greeting
            ? nil
            : Self.loadBundledImage(named: mood.resourceName)
        self.heroArtwork = mood == .greeting
            ? NexiHeroFrames(
                base: Self.loadBundledImage(
                    named: NexiHeroArtwork.baseResourceName
                ),
                wave: Self.loadBundledImage(
                    named: NexiHeroArtwork.waveResourceName
                ),
                blink: Self.loadBundledImage(
                    named: NexiHeroArtwork.blinkResourceName
                )
            )
            : nil
    }

    public var body: some View {
        TimelineView(
            .animation(
                minimumInterval: NexiPlaybackPolicy.minimumFrameInterval,
                paused: !shouldAnimate
            )
        ) { timeline in
            let seconds = max(
                0,
                timeline.date.timeIntervalSince(animationEpoch)
            )
            let pose = shouldAnimate
                ? mood.motionPose(at: seconds)
                : NexiMotionPose(
                    horizontalOffset: 0,
                    verticalOffset: 0,
                    rotationDegrees: 0,
                    scale: 1
                )

            ZStack {
                ambientHalo(seconds: seconds)

                NexiParticleCanvas(
                    effect: mood.particleEffect,
                    seconds: seconds,
                    isAnimated: shouldAnimate,
                    suppressFlashing: dimFlashingLights,
                    interactionBurstProgress: interactionBurstProgress
                )
                .zIndex(mood == .sleeping ? 2 : 0)

                mascotArtwork(seconds: seconds)
                .frame(
                    width: mood == .greeting ? size * 0.94 : size * 0.82,
                    height: mood == .greeting ? size * 0.94 : size * 0.82
                )
                .shadow(
                    color: NexusColor.cyan.opacity(
                        mood == .greeting ? 0.18 : 0.11
                    ),
                    radius: size * (
                        mood == .greeting ? 0.055 : 0.036
                    ),
                    y: size * 0.025
                )
                .scaleEffect(pose.scale * tapScale)
                .rotationEffect(
                    .degrees(pose.rotationDegrees + tapRotation)
                )
                .offset(
                    x: pose.horizontalOffset,
                    y: pose.verticalOffset
                )
                .zIndex(1)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .onTapGesture {
            reactToTap()
        }
        .allowsHitTesting(isInteractive)
        .onAppear {
            animationEpoch = Date()
            isVisible = true
            refreshPowerState()
        }
        .onDisappear {
            isVisible = false
            resetInteractionState()
        }
        .onChange(of: shouldAnimate) { _, animates in
            if animates {
                animationEpoch = Date()
            } else {
                resetInteractionState()
            }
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
            accessibilityLabel ?? mood.accessibilityDescription
        )
    }

    private var shouldAnimate: Bool {
        NexiPlaybackPolicy.shouldAnimate(
            isVisible: isVisible,
            sceneIsActive: scenePhase == .active,
            reduceMotion: reduceMotion,
            playAnimatedImages: playAnimatedImages,
            lowPowerMode: lowPowerMode,
            thermalConstrained: thermalConstrained
        )
    }

    private func ambientHalo(seconds: TimeInterval) -> some View {
        let pulse = shouldAnimate
            ? (sin(seconds * 1.35) + 1) * 0.5
            : 0.35

        return Circle()
            .fill(
                RadialGradient(
                    colors: [
                        NexusColor.cyan.opacity(0.16 + pulse * 0.055),
                        NexusColor.electricBlue.opacity(0.055),
                        .clear,
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: size * 0.47
                )
            )
            .frame(width: size * 0.96, height: size * 0.96)
            .scaleEffect(0.97 + pulse * 0.025)
            .blur(radius: size * 0.018)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func mascotArtwork(seconds: TimeInterval) -> some View {
        if let heroArtwork {
            let opacity = heroFrameOpacity(
                seconds: shouldAnimate ? seconds : 0
            )

            ZStack {
                heroFrame(heroArtwork.base)
                    .opacity(opacity.base)
                heroFrame(heroArtwork.wave)
                    .opacity(opacity.wave)
                heroFrame(heroArtwork.blink)
                    .opacity(opacity.blink)
            }
        } else if let moodArtwork {
            moodArtwork
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .scaledToFit()
        } else {
            Image(systemName: "pawprint.fill")
                .resizable()
                .scaledToFit()
        }
    }

    private func heroFrame(_ image: Image) -> some View {
        image
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .scaledToFit()
    }

    private static func loadBundledImage(named name: String) -> Image {
        guard let url = Bundle.module.url(
            forResource: name,
            withExtension: "png"
        ) else {
            return Image(systemName: "pawprint.fill")
        }

        #if canImport(UIKit)
        guard let image = NexiPlatformImageCache.shared.image(
            named: name,
            url: url
        ) else {
            return Image(systemName: "pawprint.fill")
        }
        return Image(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NexiPlatformImageCache.shared.image(
            named: name,
            url: url
        ) else {
            return Image(systemName: "pawprint.fill")
        }
        return Image(nsImage: image)
        #else
        return Image(decorative: name, bundle: .module)
        #endif
    }

    private func heroFrameOpacity(
        seconds: TimeInterval
    ) -> (base: Double, wave: Double, blink: Double) {
        guard shouldAnimate else {
            return (base: 1, wave: 0, blink: 0)
        }

        let cycle = seconds.truncatingRemainder(dividingBy: 5.2)
        let ambientWave = max(
            frameWindow(
                cycle,
                start: 0.38,
                end: 0.66,
                fade: 0.04
            ),
            frameWindow(
                cycle,
                start: 0.82,
                end: 1.08,
                fade: 0.04
            )
        )
        let interactionProgress = Double(interactionBurstProgress)
        let interactionWave = max(
            frameWindow(
                interactionProgress,
                start: 0.08,
                end: 0.36,
                fade: 0.045
            ),
            frameWindow(
                interactionProgress,
                start: 0.52,
                end: 0.80,
                fade: 0.045
            )
        )
        let wave = max(ambientWave, interactionWave)
        let blink = max(0, 1 - abs(cycle - 3.62) / 0.095)
        let blend = NexiHeroFrameBlend.normalized(
            wave: wave,
            blink: blink
        )
        return (blend.base, blend.wave, blend.blink)
    }

    private func frameWindow(
        _ value: Double,
        start: Double,
        end: Double,
        fade: Double
    ) -> Double {
        guard value >= start, value <= end else { return 0 }
        let fadeIn = min(1, (value - start) / fade)
        let fadeOut = min(1, (end - value) / fade)
        return max(0, min(fadeIn, fadeOut))
    }

    private func reactToTap() {
        guard isInteractive else { return }

        playTapHaptic()
        guard shouldAnimate else { return }

        tapTask?.cancel()
        var resetTransaction = Transaction()
        resetTransaction.disablesAnimations = true
        withTransaction(resetTransaction) {
            interactionBurstProgress = 0
        }

        tapTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.52)) {
                interactionBurstProgress = 1
            }
            withAnimation(.spring(duration: 0.18, bounce: 0.15)) {
                tapScale = 0.925
                tapRotation = mood == .sleeping ? -1.2 : -2.2
            }

            do {
                try await Task.sleep(for: .milliseconds(105))
            } catch {
                return
            }

            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.48, bounce: 0.34)) {
                tapScale = 1
                tapRotation = 0
            }
            tapTask = nil
        }
    }

    private func resetInteractionState() {
        tapTask?.cancel()
        tapTask = nil

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            tapScale = 1
            tapRotation = 0
            interactionBurstProgress = 1
        }
    }

    private func playTapHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .soft)
        generator.prepare()
        generator.impactOccurred(intensity: 0.46)
        #endif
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
}

private struct NexiHeroFrames {
    let base: Image
    let wave: Image
    let blink: Image
}

#if canImport(UIKit) || canImport(AppKit)
#if canImport(UIKit)
private typealias NexiPlatformImage = UIImage
#else
private typealias NexiPlatformImage = NSImage
#endif

/// `NSCache` is internally synchronized and releases decoded artwork under
/// memory pressure. The wrapper makes that thread-safety explicit to Swift 6.
private final class NexiPlatformImageCache: @unchecked Sendable {
    static let shared = NexiPlatformImageCache()

    private let storage = NSCache<NSString, NexiPlatformImage>()

    private init() {
        storage.countLimit = 20
        storage.totalCostLimit = 32 * 1_024 * 1_024
    }

    func image(named name: String, url: URL) -> NexiPlatformImage? {
        let key = name as NSString
        if let cached = storage.object(forKey: key) {
            return cached
        }

        #if canImport(UIKit)
        guard let loaded = UIImage(contentsOfFile: url.path) else {
            return nil
        }
        #else
        guard let loaded = NSImage(contentsOf: url) else {
            return nil
        }
        #endif

        #if canImport(UIKit)
        let decodedCost = loaded.cgImage.map {
            $0.bytesPerRow * $0.height
        } ?? 0
        #else
        let decodedCost = Int(
            loaded.size.width * loaded.size.height * 4
        )
        #endif

        storage.setObject(loaded, forKey: key, cost: decodedCost)
        return loaded
    }
}
#endif

private struct NexiParticleCanvas: View {
    let effect: NexiParticleEffect
    let seconds: TimeInterval
    let isAnimated: Bool
    let suppressFlashing: Bool
    let interactionBurstProgress: CGFloat

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: true) { context, size in
            let time = isAnimated ? seconds : 0.45

            switch effect {
            case .bubbles:
                drawBubbles(context: context, size: size, time: time)
            case .cameraFlash:
                if suppressFlashing {
                    drawStars(context: context, size: size, time: 0.45)
                } else {
                    drawCameraFlash(context: context, size: size, time: time)
                }
            case .confetti:
                drawConfetti(context: context, size: size, time: time)
            case .paperPlane:
                drawPaperPlane(context: context, size: size, time: time)
            case .question:
                drawQuestionParticles(context: context, size: size, time: time)
            case .sparkles:
                drawSparkles(context: context, size: size, time: time)
            case .stars:
                drawStars(context: context, size: size, time: time)
            }

            if interactionBurstProgress < 1 {
                drawInteractionBurst(
                    context: context,
                    size: size,
                    progress: Double(interactionBurstProgress)
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawInteractionBurst(
        context: GraphicsContext,
        size: CGSize,
        progress: Double
    ) {
        let clamped = min(1, max(0, progress))
        let eased = 1 - pow(1 - clamped, 2)
        let opacity = sin(clamped * .pi)
            * (suppressFlashing ? 0.28 : 0.62)
        guard opacity > 0.001 else { return }

        let center = CGPoint(
            x: size.width * 0.5,
            y: size.height * 0.48
        )

        for index in 0..<8 {
            let angle = Double(index) * .pi / 4 - .pi / 2
            let radius = size.width * (0.20 + eased * 0.19)
            let diameter = size.width * (
                0.020 - clamped * 0.008
            )
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            var item = context
            item.opacity = opacity
            item.fill(
                Path(
                    ellipseIn: CGRect(
                        x: point.x - diameter / 2,
                        y: point.y - diameter / 2,
                        width: diameter,
                        height: diameter
                    )
                ),
                with: .color(
                    index.isMultiple(of: 2)
                        ? NexusColor.cyan : NexusColor.electricBlue
                )
            )
        }
    }

    private func drawBubbles(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        for index in 0..<4 {
            let progress = loopProgress(
                time: time,
                speed: 0.09,
                offset: Double(index) / 4
            )
            let diameter = size.width * (0.022 + Double(index) * 0.004)
            let point = CGPoint(
                x: size.width * (0.22 + Double(index) * 0.17),
                y: size.height * (0.79 - progress * 0.56)
            )
            var item = context
            item.opacity = sin(progress * .pi) * 0.48
            item.stroke(
                Path(
                    ellipseIn: CGRect(
                        x: point.x - diameter / 2,
                        y: point.y - diameter / 2,
                        width: diameter,
                        height: diameter
                    )
                ),
                with: .color(NexusColor.cyan),
                lineWidth: max(1, size.width * 0.007)
            )
        }
    }

    private func drawCameraFlash(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let cycle = loopProgress(time: time, speed: 0.18, offset: 0)
        let flash = max(0, 1 - abs(cycle - 0.12) * 15)
        let center = CGPoint(x: size.width * 0.72, y: size.height * 0.38)
        var item = context
        item.opacity = flash * 0.8

        for ray in 0..<8 {
            let angle = Double(ray) * .pi / 4
            let inner = size.width * 0.075
            let outer = inner + size.width * (0.04 + flash * 0.035)
            var path = Path()
            path.move(to: CGPoint(
                x: center.x + cos(angle) * inner,
                y: center.y + sin(angle) * inner
            ))
            path.addLine(to: CGPoint(
                x: center.x + cos(angle) * outer,
                y: center.y + sin(angle) * outer
            ))
            item.stroke(
                path,
                with: .color(.white),
                style: StrokeStyle(
                    lineWidth: max(1.5, size.width * 0.011),
                    lineCap: .round
                )
            )
        }
    }

    private func drawConfetti(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let colors: [Color] = [
            NexusColor.cyan,
            NexusColor.electricBlue,
            NexusColor.violet,
            NexusColor.warning,
            .pink,
        ]

        for index in 0..<12 {
            let progress = loopProgress(
                time: time,
                speed: 0.16,
                offset: Double(index) / 12
            )
            let lane = pseudoRandom(index * 7 + 3)
            let sway = sin(progress * .pi * 4 + Double(index)) * 0.035
            let point = CGPoint(
                x: size.width * (0.08 + lane * 0.84 + sway),
                y: size.height * (-0.05 + progress * 1.08)
            )
            let length = size.width * 0.036
            let angle = progress * .pi * 5 + Double(index)
            var path = Path()
            path.move(to: point)
            path.addLine(to: CGPoint(
                x: point.x + cos(angle) * length,
                y: point.y + sin(angle) * length
            ))
            var item = context
            item.opacity = sin(progress * .pi) * 0.82
            item.stroke(
                path,
                with: .color(colors[index % colors.count]),
                style: StrokeStyle(
                    lineWidth: max(1.5, size.width * 0.014),
                    lineCap: .round
                )
            )
        }
    }

    private func drawPaperPlane(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let progress = loopProgress(time: time, speed: 0.11, offset: 0)
        let eased = progress * progress * (3 - 2 * progress)
        let point = CGPoint(
            x: size.width * (0.02 + eased * 0.94),
            y: size.height
                * (0.76 - eased * 0.55 + sin(progress * .pi) * 0.06)
        )
        let unit = size.width * 0.034
        var plane = Path()
        plane.move(to: CGPoint(x: point.x + unit * 1.4, y: point.y))
        plane.addLine(to: CGPoint(
            x: point.x - unit,
            y: point.y - unit * 0.72
        ))
        plane.addLine(to: CGPoint(
            x: point.x - unit * 0.42,
            y: point.y + unit * 0.05
        ))
        plane.addLine(to: CGPoint(
            x: point.x - unit,
            y: point.y + unit * 0.72
        ))
        plane.closeSubpath()

        var item = context
        item.opacity = sin(progress * .pi) * 0.72
        item.fill(plane, with: .color(NexusColor.cyan))
    }

    private func drawQuestionParticles(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        for index in 0..<3 {
            let progress = loopProgress(
                time: time,
                speed: 0.075,
                offset: Double(index) / 3
            )
            let text = context.resolve(
                Text("?")
                    .font(.system(
                        size: size.width * (0.075 + Double(index) * 0.012),
                        weight: .bold,
                        design: .rounded
                    ))
                    .foregroundStyle(NexusColor.cyan)
            )
            var item = context
            item.opacity = sin(progress * .pi) * 0.52
            item.draw(
                text,
                at: CGPoint(
                    x: size.width * (0.73 + Double(index) * 0.07),
                    y: size.height * (0.67 - progress * 0.48)
                )
            )
        }
    }

    private func drawSparkles(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        for index in 0..<7 {
            let progress = loopProgress(
                time: time,
                speed: 0.12,
                offset: Double(index) / 7
            )
            let angle = Double(index) / 7 * .pi * 2
            let radius = size.width * (0.34 + 0.1 * progress)
            let point = CGPoint(
                x: size.width / 2 + cos(angle) * radius,
                y: size.height / 2 + sin(angle) * radius
            )
            drawStar(
                context: context,
                center: point,
                radius: size.width * (0.013 + 0.014 * progress),
                color: index.isMultiple(of: 2)
                    ? NexusColor.cyan
                    : NexusColor.warning,
                opacity: sin(progress * .pi) * 0.72
            )
        }
    }

    private func drawStars(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        for index in 0..<5 {
            let progress = loopProgress(
                time: time,
                speed: 0.085,
                offset: Double(index) / 5
            )
            let side = index.isMultiple(of: 2) ? 1.0 : -1.0
            drawStar(
                context: context,
                center: CGPoint(
                    x: size.width * (0.5 + side * (0.34 + progress * 0.08)),
                    y: size.height * (0.78 - progress * 0.58)
                ),
                radius: size.width * (0.014 + Double(index) * 0.003),
                color: index.isMultiple(of: 2)
                    ? NexusColor.warning
                    : NexusColor.cyan,
                opacity: sin(progress * .pi) * 0.58
            )
        }
    }

    private func drawStar(
        context: GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        color: Color,
        opacity: Double
    ) {
        var path = Path()
        for pointIndex in 0..<8 {
            let angle = Double(pointIndex) * .pi / 4 - .pi / 2
            let pointRadius = pointIndex.isMultiple(of: 2)
                ? radius
                : radius * 0.28
            let point = CGPoint(
                x: center.x + cos(angle) * pointRadius,
                y: center.y + sin(angle) * pointRadius
            )
            if pointIndex == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()

        var item = context
        item.opacity = opacity
        item.fill(path, with: .color(color))
    }

    private func loopProgress(
        time: TimeInterval,
        speed: Double,
        offset: Double
    ) -> Double {
        let value = time * speed + offset
        return value - floor(value)
    }

    private func pseudoRandom(_ seed: Int) -> Double {
        let value = sin(Double(seed) * 12.9898) * 43_758.5453
        return value - floor(value)
    }
}
