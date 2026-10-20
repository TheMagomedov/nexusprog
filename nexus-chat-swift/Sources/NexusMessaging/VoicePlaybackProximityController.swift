import Foundation
#if os(iOS)
import UIKit
#endif

@MainActor
protocol VoicePlaybackProximityMonitoring: AnyObject {
    var isEnabled: Bool { get set }
    var isNear: Bool { get }
    var onChange: (@MainActor () -> Void)? { get set }
}

/// Owns only the sensor activation made for actual built-in voice playback.
/// Headsets, paused audio, music and other features never acquire this lease.
@MainActor
final class VoicePlaybackProximityController {
    enum Output: Equatable { case speaker, receiver, external, unavailable }
    private let monitor: any VoicePlaybackProximityMonitoring
    private let route: @MainActor (Bool) -> Bool
    private var ownsMonitoring = false
    private var isActive = false
    private var lastNear: Bool?

    init(monitor: any VoicePlaybackProximityMonitoring, route: @escaping @MainActor (Bool) -> Bool) {
        self.monitor = monitor
        self.route = route
    }

    func update(isVoice: Bool, isPlaying: Bool, output: Output) {
        let eligible = isVoice && isPlaying && (output == .speaker || output == .receiver)
        guard eligible else { stop(); return }
        guard !isActive else { applyCurrentProximity(); return }
        isActive = true
        ownsMonitoring = !monitor.isEnabled
        if ownsMonitoring { monitor.isEnabled = true }
        guard monitor.isEnabled else { stop(); return } // iPad/simulator without a sensor
        monitor.onChange = { [weak self] in self?.applyCurrentProximity() }
        applyCurrentProximity()
    }

    func stop() {
        isActive = false
        lastNear = nil
        monitor.onChange = nil
        if ownsMonitoring { monitor.isEnabled = false }
        ownsMonitoring = false
    }

    private func applyCurrentProximity() {
        guard isActive, monitor.isEnabled else { return }
        let near = monitor.isNear
        guard lastNear != near else { return }
        // Set before routing: a synchronous route update must not recurse.
        lastNear = near
        if !route(near) { stop() }
    }

    isolated deinit { stop() }
}

#if os(iOS)
@MainActor
final class DeviceVoicePlaybackProximityMonitor: VoicePlaybackProximityMonitoring {
    var isEnabled: Bool {
        get { UIDevice.current.isProximityMonitoringEnabled }
        set { UIDevice.current.isProximityMonitoringEnabled = newValue }
    }
    var isNear: Bool { UIDevice.current.proximityState }
    var onChange: (@MainActor () -> Void)?
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.onChange?() }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
#endif
