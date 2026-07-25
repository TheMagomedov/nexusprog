import Flutter
import UIKit

/// Narrow, read-only system signal stream used exclusively to choose the
/// rendering cost of Nexus glass controls.
final class NexusGlassEnvironmentBridge: NSObject, FlutterStreamHandler {
  static let channelName = "com.nexus/glass_environment"

  private let channel: FlutterEventChannel
  private var eventSink: FlutterEventSink?
  private var observers: [NSObjectProtocol] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterEventChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    super.init()
    channel.setStreamHandler(self)
  }

  deinit {
    stopObserving()
    channel.setStreamHandler(nil)
  }

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    onMain { [weak self] in
      guard let self else { return }
      self.eventSink = events
      self.startObserving()
      self.emitCurrentEnvironment()
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    onMain { [weak self] in
      self?.eventSink = nil
      self?.stopObserving()
    }
    return nil
  }

  private func startObserving() {
    stopObserving()
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      Notification.Name.NSProcessInfoPowerStateDidChange,
      ProcessInfo.thermalStateDidChangeNotification,
      UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      UIApplication.didBecomeActiveNotification
    ]
    observers = names.map { name in
      center.addObserver(
        forName: name,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.emitCurrentEnvironment()
      }
    }
  }

  private func stopObserving() {
    let center = NotificationCenter.default
    observers.forEach(center.removeObserver)
    observers.removeAll()
  }

  private func emitCurrentEnvironment() {
    guard let eventSink else { return }
    eventSink([
      "lowPowerMode": ProcessInfo.processInfo.isLowPowerModeEnabled,
      "reduceTransparency": UIAccessibility.isReduceTransparencyEnabled,
      "thermalState": thermalStateName(ProcessInfo.processInfo.thermalState)
    ])
  }

  private func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal:
      return "nominal"
    case .fair:
      return "fair"
    case .serious:
      return "serious"
    case .critical:
      return "critical"
    @unknown default:
      // A future OS state must not accidentally enable expensive effects.
      return "unknown"
    }
  }

  private func onMain(_ work: @escaping () -> Void) {
    if Thread.isMainThread {
      work()
    } else {
      DispatchQueue.main.async(execute: work)
    }
  }
}
