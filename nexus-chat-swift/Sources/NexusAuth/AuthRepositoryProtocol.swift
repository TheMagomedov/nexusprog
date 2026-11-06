import Foundation
import NexusDomain

/// Presentation boundary for authentication. Implementations own credential
/// persistence and recovery; screens receive only non-secret domain outcomes.
/// Conforming does not itself enable a replacement driver in the application.
public protocol AuthRepositoryProtocol: Sendable {
    func bootstrap(
        nativeCredentialStateIsPrepared: Bool
    ) async -> AuthBootstrap

    func sendCode(
        email: String,
        mode: AuthMode
    ) async throws -> PendingAuthChallenge

    func verifyCode(
        challenge: PendingAuthChallenge,
        code: String
    ) async throws -> AuthVerificationOutcome

    func completeProfile(
        username: String,
        displayName: String
    ) async throws -> AuthProfileCompletionOutcome

    func cancelPendingChallenge() async throws
    func cancelPendingProfileSetup() async throws
    func logout() async throws
}

public extension AuthRepositoryProtocol {
    func bootstrap() async -> AuthBootstrap {
        await bootstrap(nativeCredentialStateIsPrepared: false)
    }
}
