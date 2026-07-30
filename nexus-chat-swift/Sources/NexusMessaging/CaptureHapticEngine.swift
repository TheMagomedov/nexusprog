import Foundation

#if canImport(UIKit)
import UIKit
#endif

enum CaptureHapticEvent: Equatable, Sendable {
    case modeChanged
    case holdRecognized
    case cancelThresholdEntered
    case cancelThresholdExited
    case locked
    case completed
    case cancelled
    case failed
}

/// Reuses prepared Taptic Engine generators so capture milestones feel like a
/// short, precise click instead of a delayed generic vibration.
///
/// UIKit automatically respects the user's system haptics preference. Reduce
/// Motion intentionally does not disable this separate accessibility channel.
@MainActor
final class CaptureHapticEngine {
#if canImport(UIKit)
    private var selectionGenerator: UISelectionFeedbackGenerator?
    private var rigidGenerator: UIImpactFeedbackGenerator?
    private var mediumGenerator: UIImpactFeedbackGenerator?
    private var softGenerator: UIImpactFeedbackGenerator?
#endif

    func prepareForCapture() {
#if canImport(UIKit)
        let selection = selectionGenerator ?? UISelectionFeedbackGenerator()
        let rigid = rigidGenerator
            ?? UIImpactFeedbackGenerator(style: .rigid)
        let medium = mediumGenerator
            ?? UIImpactFeedbackGenerator(style: .medium)
        let soft = softGenerator ?? UIImpactFeedbackGenerator(style: .soft)
        selectionGenerator = selection
        rigidGenerator = rigid
        mediumGenerator = medium
        softGenerator = soft
        selection.prepare()
        rigid.prepare()
        medium.prepare()
        soft.prepare()
#endif
    }

    func play(_ event: CaptureHapticEvent) {
#if canImport(UIKit)
        prepareForCapture()
        switch event {
        case .modeChanged:
            selectionGenerator?.selectionChanged()
        case .holdRecognized:
            rigidGenerator?.impactOccurred(intensity: 0.72)
        case .cancelThresholdEntered:
            mediumGenerator?.impactOccurred(intensity: 0.62)
        case .cancelThresholdExited:
            selectionGenerator?.selectionChanged()
        case .locked:
            rigidGenerator?.impactOccurred(intensity: 0.86)
        case .completed:
            softGenerator?.impactOccurred(intensity: 0.78)
        case .cancelled:
            rigidGenerator?.impactOccurred(intensity: 0.52)
        case .failed:
            rigidGenerator?.impactOccurred(intensity: 0.44)
        }
#else
        _ = event
#endif
    }
}
