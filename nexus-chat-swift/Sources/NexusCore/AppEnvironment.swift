import Foundation

public enum EnvironmentValidationError: Error, Equatable, Sendable {
    case insecureRESTURL
    case insecureRealtimeURL
    case insecureCallURL
}

public struct AppEnvironment: Equatable, Sendable {
    public let restBaseURL: URL
    public let realtimeURL: URL
    public let callSignalingURL: URL
    public let clientPlatform: String
    public let isProduction: Bool

    public init(
        restBaseURL: URL,
        realtimeURL: URL,
        callSignalingURL: URL,
        clientPlatform: String = "ios",
        isProduction: Bool
    ) throws {
        if isProduction, restBaseURL.scheme?.lowercased() != "https" {
            throw EnvironmentValidationError.insecureRESTURL
        }
        if isProduction, realtimeURL.scheme?.lowercased() != "wss" {
            throw EnvironmentValidationError.insecureRealtimeURL
        }
        if isProduction, callSignalingURL.scheme?.lowercased() != "wss" {
            throw EnvironmentValidationError.insecureCallURL
        }
        self.restBaseURL = restBaseURL
        self.realtimeURL = realtimeURL
        self.callSignalingURL = callSignalingURL
        self.clientPlatform = clientPlatform
        self.isProduction = isProduction
    }

    public static let production: AppEnvironment = {
        // Verified against backend handoff 0035 and the deployed production
        // health/capabilities endpoints. APIRequest paths are relative to
        // `/api`; call signaling and application realtime use separate WSS
        // transports.
        try! AppEnvironment(
            restBaseURL: URL(string: "https://api.nexus-corp.ru/api")!,
            realtimeURL: URL(string: "wss://api.nexus-corp.ru/ws/")!,
            callSignalingURL: URL(
                string: "wss://api.nexus-corp.ru/api/calls/signal"
            )!,
            isProduction: true
        )
    }()
}
