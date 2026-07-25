import Foundation

public protocol DeviceIdentity: Sendable {
    var deviceName: String { get async }
    var deviceType: String { get }
}

public struct SystemDeviceIdentity: DeviceIdentity {
    public init() {}

    public var deviceName: String {
        get async {
            #if os(iOS)
            await MainActor.run {
                UIDevice.current.name
            }
            #else
            Host.current().localizedName ?? "Apple Device"
            #endif
        }
    }

    public var deviceType: String { "ios" }
}

#if os(iOS)
import UIKit
#endif

