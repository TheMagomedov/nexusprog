import Foundation
import NexusDesignSystem
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A power-aware, frame-driven SwiftUI renderer for the NexusChat mascot.
///
/// Nexi uses a registered transparent key-pose rig on a 60 fps timeline.
/// Semantic moods select authored three-second motion programs instead of
/// moving circular avatar artwork as one rigid image.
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
    private let rigArtwork: NexiRigFrames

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
        self.rigArtwork = NexiRigFrames(
            neutral: Self.loadBundledImage(
                named: NexiRigFrame.neutral.rawValue
            ),
            anticipation: Self.loadBundledImage(
                named: NexiRigFrame.anticipation.rawValue
            ),
            bounce: Self.loadBundledImage(
                named: NexiRigFrame.bounce.rawValue
            ),
            blink: Self.loadBundledImage(
                named: NexiRigFrame.blink.rawValue
            ),
            waveMid: Self.loadBundledImage(
                named: NexiRigFrame.waveMid.rawValue
            ),
            waveHigh: Self.loadBundledImage(
                named: NexiRigFrame.waveHigh.rawValue
            )
        )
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
            let sample = shouldAnimate
                ? mood.motionSample(
                    at: seconds,
                    interactionProgress: Double(
                        interactionBurstProgress
                    )
                )
                : NexiMotionSample(
                    pose: .identity,
                    frameBlend: mood == .sleeping
                        ? .sleeping : .neutral,
                    effectIntensity: mood == .sleeping ? 0.24 : 0.16
                )

            ZStack {
                groundShadow(sample: sample)

                NexiParticleCanvas(
                    effect: mood.particleEffect,
                    seconds: seconds,
                    isAnimated: shouldAnimate,
                    suppressFlashing: dimFlashingLights,
                    interactionBurstProgress: interactionBurstProgress,
                    effectIntensity: sample.effectIntensity
                )
                .zIndex(mood == .sleeping ? 2 : 0)

                mascotArtwork(frame: sample.frameBlend.dominantFrame)
                .frame(
                    width: size * 1.18,
                    height: size * 1.18
                )
                .blur(
                    radius: size * 0.005
                        * sample.frameBlend.transitionIntensity
                )
                .shadow(
                    color: .black.opacity(0.10),
                    radius: size * 0.026,
                    y: size * 0.018
                )
                .scaleEffect(
                    x: sample.pose.scaleX * tapScale,
                    y: sample.pose.scaleY * tapScale,
                    anchor: .bottom
                )
                .rotationEffect(
                    .degrees(
                        sample.pose.rotationDegrees + tapRotation
                    ),
                    anchor: .bottom
                )
                .offset(
                    x: sample.pose.horizontalOffset,
                    y: sample.pose.verticalOffset
                )
                .zIndex(1)
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
        }
        .onTapGesture {
            reactToTap()
        }
        .allowsHitTesting(isInteractive)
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
                Self.viewportBounds.insetBy(
                    dx: -size,
                    dy: -size
                )
            )
        }
        .onAppear {
            animationEpoch = Date()
            isVisible = true
            isInViewport = true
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
        .accessibilityAddTraits(isInteractive ? .isButton : [])
    }

    private var shouldAnimate: Bool {
        NexiPlaybackPolicy.shouldAnimate(
            isVisible: isVisible && isInViewport,
            sceneIsActive: scenePhase == .active,
            reduceMotion: reduceMotion,
            playAnimatedImages: playAnimatedImages,
            lowPowerMode: lowPowerMode,
            thermalConstrained: thermalConstrained
        )
    }

    private func groundShadow(sample: NexiMotionSample) -> some View {
        Ellipse()
            .fill(
                LinearGradient(
                    colors: [
                        NexusColor.cyan.opacity(0.16),
                        NexusColor.electricBlue.opacity(0.055),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: size * 0.39, height: size * 0.052)
            .scaleEffect(
                x: 1.04 - min(
                    0.16,
                    abs(sample.pose.verticalOffset)
                        / max(1, size) * 2.4
                ),
                y: 1,
                anchor: .center
            )
            .offset(y: size * 0.39)
            .blur(radius: size * 0.013)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func mascotArtwork(frame: NexiRigFrame) -> some View {
        rigFrame(rigArtwork.image(for: frame))
    }

    private func rigFrame(_ image: Image) -> some View {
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

            withAnimation(.linear(duration: 0.92)) {
                interactionBurstProgress = 1
            }
            withAnimation(.spring(duration: 0.18, bounce: 0.15)) {
                tapScale = 0.955
                tapRotation = mood == .sleeping ? -0.4 : -0.7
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

    private static var viewportBounds: CGRect {
        #if canImport(UIKit)
        UIScreen.main.bounds
        #elseif canImport(AppKit)
        NSScreen.main?.frame ?? CGRect(
            x: 0,
            y: 0,
            width: 1_024,
            height: 768
        )
        #else
        CGRect(x: 0, y: 0, width: 1_024, height: 768)
        #endif
    }
}

private struct NexiRigFrames {
    let neutral: Image
    let anticipation: Image
    let bounce: Image
    let blink: Image
    let waveMid: Image
    let waveHigh: Image

    func image(for frame: NexiRigFrame) -> Image {
        switch frame {
        case .neutral:
            neutral
        case .anticipation:
            anticipation
        case .bounce:
            bounce
        case .blink:
            blink
        case .waveMid:
            waveMid
        case .waveHigh:
            waveHigh
        }
    }
}

private struct NexiViewportFramePreferenceKey: PreferenceKey {
    static let defaultValue = CGRect.null

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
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
        storage.countLimit = 12
        storage.totalCostLimit = 16 * 1_024 * 1_024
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
    let effectIntensity: Double

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: true) { context, size in
            let time = isAnimated ? seconds : 0.45
            var effectContext = context
            effectContext.opacity = min(1, max(0, effectIntensity))

            switch effect {
            case .camera:
                drawCameraScene(
                    context: effectContext,
                    size: size,
                    time: time,
                    suppressFlashing: suppressFlashing
                )
            case .confetti:
                drawConfetti(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .exploring:
                drawExploring(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .greeting:
                drawSparkles(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .paperPlane:
                drawPaperPlane(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .phone:
                drawPhone(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .privacy:
                drawPrivacy(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .question:
                drawQuestionParticles(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .reading:
                drawReading(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .searching:
                drawSearching(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .sleeping:
                drawSleeping(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .success:
                drawSuccess(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .surprised:
                drawSurprised(
                    context: effectContext,
                    size: size,
                    time: time
                )
            case .working:
                drawWorking(
                    context: effectContext,
                    size: size,
                    time: time
                )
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

    private func drawFloatingSymbol(
        _ name: String,
        context: GraphicsContext,
        size: CGSize,
        center: CGPoint,
        side: CGFloat,
        color: Color,
        opacity: Double,
        rotationDegrees: Double = 0
    ) {
        guard opacity > 0.001 else { return }

        var symbol = context.resolve(
            Image(systemName: name)
                .symbolRenderingMode(.hierarchical)
        )
        symbol.shading = .color(color)

        var item = context
        item.opacity = min(1, max(0, opacity))
        item.translateBy(x: center.x, y: center.y)
        item.rotate(by: .degrees(rotationDegrees))
        item.translateBy(x: -center.x, y: -center.y)
        item.draw(
            symbol,
            in: CGRect(
                x: center.x - side / 2,
                y: center.y - side / 2,
                width: side,
                height: side
            )
        )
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

    private func drawPhone(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let ring = (1 - cos(time * .pi * 3.2)) * 0.5
        drawFloatingSymbol(
            "phone.fill",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * (0.79 + sin(time * 9) * 0.008),
                y: size.height * (0.67 - ring * 0.035)
            ),
            side: size.width * 0.135,
            color: NexusColor.cyan,
            opacity: 0.42 + ring * 0.50,
            rotationDegrees: -14 + ring * 28
        )
    }

    private func drawReading(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let page = (1 - cos(time * .pi * 1.5)) * 0.5
        drawFloatingSymbol(
            "book.closed.fill",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * 0.78,
                y: size.height * (0.68 - page * 0.025)
            ),
            side: size.width * 0.15,
            color: NexusColor.electricBlue,
            opacity: 0.54 + page * 0.38,
            rotationDegrees: -8 + page * 7
        )
    }

    private func drawWorking(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let pulse = (1 - cos(time * .pi * 2)) * 0.5
        drawFloatingSymbol(
            "laptopcomputer",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * 0.50,
                y: size.height * (0.81 - pulse * 0.012)
            ),
            side: size.width * 0.22,
            color: NexusColor.cyan,
            opacity: 0.46 + pulse * 0.42
        )
    }

    private func drawSearching(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let sweep = sin(time * .pi * 1.25)
        drawFloatingSymbol(
            "magnifyingglass",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * (0.77 + sweep * 0.045),
                y: size.height * (0.59 + abs(sweep) * 0.025)
            ),
            side: size.width * 0.16,
            color: NexusColor.cyan,
            opacity: 0.76,
            rotationDegrees: -16 + sweep * 20
        )
    }

    private func drawCameraScene(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval,
        suppressFlashing: Bool
    ) {
        let cycle = loopProgress(time: time, speed: 0.18, offset: 0)
        let flash = suppressFlashing
            ? 0
            : max(0, 1 - abs(cycle - 0.12) * 15)
        let center = CGPoint(x: size.width * 0.76, y: size.height * 0.58)

        drawFloatingSymbol(
            "camera.fill",
            context: context,
            size: size,
            center: center,
            side: size.width * 0.16,
            color: NexusColor.electricBlue,
            opacity: 0.64 + flash * 0.30,
            rotationDegrees: -5 + sin(time * 2.4) * 2
        )

        var item = context
        item.opacity = flash * 0.8
        for ray in 0..<8 {
            let angle = Double(ray) * .pi / 4
            let inner = size.width * 0.105
            let outer = inner + size.width * (0.035 + flash * 0.03)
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
                    lineWidth: max(1.5, size.width * 0.009),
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

    private func drawSuccess(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let cycle = loopProgress(time: time, speed: 0.26, offset: 0)
        let pop = sin(cycle * .pi)
        drawFloatingSymbol(
            "checkmark",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * 0.78,
                y: size.height * (0.58 - pop * 0.04)
            ),
            side: size.width * (0.12 + pop * 0.035),
            color: NexusColor.cyan,
            opacity: pop * 0.86,
            rotationDegrees: -12 + pop * 12
        )
        drawSparkles(context: context, size: size, time: time)
    }

    private func drawSleeping(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        for index in 0..<3 {
            let progress = loopProgress(
                time: time,
                speed: 0.10,
                offset: Double(index) / 3
            )
            let text = context.resolve(
                Text("Z")
                    .font(.system(
                        size: size.width * (0.06 + Double(index) * 0.018),
                        weight: .bold,
                        design: .rounded
                    ))
                    .foregroundStyle(NexusColor.cyan)
            )
            var item = context
            item.opacity = sin(progress * .pi) * 0.66
            item.draw(
                text,
                at: CGPoint(
                    x: size.width * (0.70 + progress * 0.14),
                    y: size.height * (0.67 - progress * 0.42)
                )
            )
        }
    }

    private func drawSurprised(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let cycle = loopProgress(time: time, speed: 0.24, offset: 0)
        let pop = sin(cycle * .pi)
        drawFloatingSymbol(
            "exclamationmark",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * 0.79,
                y: size.height * (0.48 - pop * 0.05)
            ),
            side: size.width * (0.11 + pop * 0.045),
            color: NexusColor.warning,
            opacity: pop * 0.88
        )
    }

    private func drawPrivacy(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let pulse = (1 - cos(time * .pi * 1.4)) * 0.5
        drawFloatingSymbol(
            "lock.shield.fill",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * 0.78,
                y: size.height * (0.62 - pulse * 0.025)
            ),
            side: size.width * (0.13 + pulse * 0.012),
            color: NexusColor.cyan,
            opacity: 0.58 + pulse * 0.32
        )
    }

    private func drawExploring(
        context: GraphicsContext,
        size: CGSize,
        time: TimeInterval
    ) {
        let orbit = time * .pi * 0.72
        drawFloatingSymbol(
            "binoculars.fill",
            context: context,
            size: size,
            center: CGPoint(
                x: size.width * (0.77 + cos(orbit) * 0.025),
                y: size.height * (0.58 + sin(orbit) * 0.025)
            ),
            side: size.width * 0.16,
            color: NexusColor.electricBlue,
            opacity: 0.72,
            rotationDegrees: sin(orbit) * 7
        )
        drawStars(context: context, size: size, time: time)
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
