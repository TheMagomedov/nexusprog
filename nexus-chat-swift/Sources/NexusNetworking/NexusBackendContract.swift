import Foundation

/// Immutable identity negotiated by handoff 0061.
///
/// REST keeps the request header optional for older clients, but this native
/// client always sends it. WebSocket readiness is stricter: the protocol-v2
/// `connected` frame must advertise this contract and its event catalog before
/// application operations are allowed to leave the device.
public enum NexusBackendContract {
    public static let headerName = "X-Nexus-Contract-ID"
    public static let identifier = "nexus-native-backend-delta/1"
    public static let version = 1
    public static let webSocketProtocolVersion = 2
    public static let webSocketEventCatalogVersion = "catalog-v1"

    static func validatedIdentifier(_ value: String) -> String? {
        let bytes = value.utf8
        guard (1...128).contains(bytes.count),
              bytes.allSatisfy({ (0x21...0x7E).contains($0) })
        else { return nil }
        return value
    }
}
