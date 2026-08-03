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
                shouldAnimate: shouldAnimate,
                suppressFlashing: dimFlashingLights
            ),
            accessibilityLabel:
                accessibilityLabel ?? scene.accessibilityDescription
        )
        #else
        Image(
            decorative: "NexiRigNeutral",
            bundle: .module
        )
        .resizable()
        .interpolation(.high)
        .antialiased(true)
        .scaledToFit()
        .padding(size * 0.035)
        #endif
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
