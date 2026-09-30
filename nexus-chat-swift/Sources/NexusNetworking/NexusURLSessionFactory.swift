import CFNetwork
import Foundation
import Network

/// Creates the live URLSession used by REST and both WebSocket transports.
///
/// A physical iPhone always uses the system network stack directly. The iOS
/// Simulator can optionally reach Nexus through Happ's local HTTP CONNECT
/// proxy. This preserves the `api.nexus-corp.ru` hostname, SNI, ATS and normal
/// certificate validation while avoiding a known Packet Tunnel DNS failure.
public enum NexusURLSessionFactory {
    public static let defaultSimulatorProxyPort = 10_809

    public static func liveConfiguration(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URLSessionConfiguration {
        // The live API carries bearer-authenticated account data. Keep the
        // session completely outside Foundation's process-wide persistent
        // cache, cookie jar and credential store so a response or server-set
        // cookie cannot survive logout or cross an account boundary.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120

        #if targetEnvironment(simulator)
        if environment["NEXUS_SIMULATOR_PROXY_DISABLED"] != "1" {
            let configuredPort = environment["NEXUS_SIMULATOR_HTTP_PROXY_PORT"]
                .flatMap(Int.init)
            let port = validatedProxyPort(configuredPort)
            configuration.connectionProxyDictionary = simulatorProxyDictionary(
                port: port
            )
        }
        #endif
        return configuration
    }

    public static func liveSession(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URLSession {
        URLSession(configuration: liveConfiguration(environment: environment))
    }

    /// WebSocket-only configuration. CFNetwork's PAC agent can be interrupted
    /// across iOS Simulator shutdown/boot cycles even while ordinary REST
    /// requests recover. Both native sockets target Nexus exclusively, so an
    /// explicit HTTPS CONNECT proxy avoids that PAC lookup race without
    /// changing hostname, SNI or certificate validation.
    public static func liveWebSocketConfiguration(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URLSessionConfiguration {
        let configuration = liveConfiguration(environment: environment)
        #if targetEnvironment(simulator)
        if environment["NEXUS_SIMULATOR_PROXY_DISABLED"] != "1" {
            let configuredPort = environment["NEXUS_SIMULATOR_HTTP_PROXY_PORT"]
                .flatMap(Int.init)
            let descriptor = simulatorWebSocketProxy(port: configuredPort)
            let endpoint = NWEndpoint.hostPort(
                host: NWEndpoint.Host(descriptor.host),
                port: NWEndpoint.Port(rawValue: UInt16(descriptor.port))!
            )
            var proxy = ProxyConfiguration(httpCONNECTProxy: endpoint)
            proxy.matchDomains = descriptor.matchDomains
            proxy.allowFailover = descriptor.allowFailover

            // Remove the PAC script inherited from `liveConfiguration` before
            // installing the explicit CONNECT proxy. Keeping both lets the
            // interrupted Simulator PAC agent win the routing decision.
            configuration.connectionProxyDictionary = nil
            configuration.proxyConfigurations = [proxy]
        }
        #endif
        return configuration
    }

    /// Public for deterministic contract tests; production calls this only
    /// from the Simulator-only branch above.
    public static func simulatorProxyDictionary(
        port proposedPort: Int = defaultSimulatorProxyPort
    ) -> [AnyHashable: Any] {
        let port = validatedProxyPort(proposedPort)
        let script = """
        function FindProxyForURL(url, host) {
            host = host.toLowerCase();
            if (host === "api.nexus-corp.ru" ||
                host === "app.nexus-corp.ru" ||
                shExpMatch(host, "*.nexus-corp.ru")) {
                return "PROXY 127.0.0.1:\(port); DIRECT";
            }
            return "DIRECT";
        }
        """
        return [
            kCFNetworkProxiesProxyAutoConfigEnable as String: true,
            kCFNetworkProxiesProxyAutoConfigJavaScript as String: script,
        ]
    }

    public struct SimulatorWebSocketProxy: Equatable, Sendable {
        public let host: String
        public let port: Int
        public let matchDomains: [String]
        public let allowFailover: Bool

        public init(
            host: String,
            port: Int,
            matchDomains: [String],
            allowFailover: Bool
        ) {
            self.host = host
            self.port = port
            self.matchDomains = matchDomains
            self.allowFailover = allowFailover
        }
    }

    /// Explicit HTTP CONNECT proxy used only by Simulator WebSocket sessions.
    /// The URL remains `wss://api.nexus-corp.ru`; this descriptor never swaps
    /// in a raw server IP and never relaxes ATS or trust evaluation.
    public static func simulatorWebSocketProxy(
        port proposedPort: Int? = defaultSimulatorProxyPort
    ) -> SimulatorWebSocketProxy {
        let port = validatedProxyPort(proposedPort)
        return SimulatorWebSocketProxy(
            host: "127.0.0.1",
            port: port,
            matchDomains: ["api.nexus-corp.ru"],
            allowFailover: false
        )
    }

    private static func validatedProxyPort(_ value: Int?) -> Int {
        guard let value, (1...65_535).contains(value) else {
            return defaultSimulatorProxyPort
        }
        return value
    }
}
