import Foundation
import NexusCore
import NexusDomain
import NexusSecurity

public enum AuthBootstrap: Equatable, Sendable {
    case signedOut
    /// A usable credential exists, but no authoritative or previously cached
    /// profile identity is available yet.
    case profileUnavailable
    case challenge(PendingAuthChallenge)
    case profileSetup(userID: UserID?, email: String)
    case authenticated(UserProfile)
    case offline(StoredAccount)
}

public enum AuthVerificationOutcome: Equatable, Sendable {
    case profileSetup(userID: UserID?)
    case authenticated(UserProfile)
    /// `/verify-code` already issued and persisted a durable token pair, but
    /// the backend did not include `user_id` and `/users/me` is temporarily
    /// unavailable. The one-time code must not be shown or submitted again.
    case sessionRecovery
}

public enum AuthProfileCompletionOutcome: Equatable, Sendable {
    case authenticated(UserProfile)
    /// `/set-profile` committed successfully and issued a durable token pair,
    /// but only `/users/me` can currently resolve the new account ID.
    case sessionRecovery
}

public enum AuthRepositoryError: Error, Equatable, Sendable {
    /// `/verify-code` accepted and consumed the one-time code, but the issued
    /// credential could not be committed to the protected credential vault.
    /// The same OTP must never be submitted again from this state.
    case acceptedCodeStorageFailed
}

public actor AuthRepository {
    public static let defaultBootstrapProfileDeadline: Duration = .seconds(7)

    private let remote: any AuthRemoteAPIProtocol
    private let vault: any CredentialVault
    private let clock: any NexusClock
    private let device: any DeviceIdentity
    private let bootstrapProfileDeadline: Duration
    private let bootstrapSleep: @Sendable (Duration) async throws -> Void
    private let verificationRetrySleep:
        @Sendable (Duration) async throws -> Void

    public init(
        remote: any AuthRemoteAPIProtocol,
        vault: any CredentialVault,
        clock: any NexusClock = SystemNexusClock(),
        device: any DeviceIdentity = SystemDeviceIdentity(),
        bootstrapProfileDeadline: Duration =
            AuthRepository.defaultBootstrapProfileDeadline,
        bootstrapSleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        verificationRetrySleep:
            @escaping @Sendable (Duration) async throws -> Void = {
                try await Task.sleep(for: $0)
        }
    ) {
        self.remote = remote
        self.vault = vault
        self.clock = clock
        self.device = device
        self.bootstrapProfileDeadline = bootstrapProfileDeadline
        self.bootstrapSleep = bootstrapSleep
        self.verificationRetrySleep = verificationRetrySleep
    }

    public func bootstrap() async -> AuthBootstrap {
        if let credential = try? await vault.activeCredential() {
            let accounts = try? await vault.accounts()
            let cached = accounts?.first {
                $0.accountID == credential.accountID
            }
            do {
                let profile = try await loadCurrentUserForBootstrap()
                try Task.checkCancellation()
                try await persistProfile(
                    profile,
                    tokenPair: credential.tokenPair,
                    oldID: credential.accountID
                )
                return .authenticated(profile)
            } catch {
                if Self.isCredentialRejection(error) {
                    _ = try? await vault.invalidateActiveCredentialIfCurrent(
                        accountID: credential.accountID,
                        expectedRefreshToken:
                            credential.tokenPair.refreshToken
                    )
                } else if let cached {
                    return .offline(cached)
                } else {
                    return .profileUnavailable
                }
            }
        }

        if let pending = try? await vault.pendingProfileCredential() {
            if pending.isUsable {
                return .profileSetup(
                    userID: pending.userID,
                    email: pending.email
                )
            }
            // Only an unusable temporary credential is stale. Handoff 0035
            // permits the account ID to arrive later from `/set-profile`.
            try? await vault.savePendingProfileCredential(nil)
        }

        if let challenge = try? await vault.pendingChallenge() {
            if challenge.isExpired(at: clock.now) {
                try? await vault.savePendingChallenge(nil)
            } else {
                return .challenge(challenge)
            }
        }
        return .signedOut
    }

    /// Races only the bootstrap profile hydration against a bounded deadline.
    /// The unstructured operations can finish after this method returns, but their
    /// only output is a closed stream: all vault/session persistence remains in
    /// `bootstrap()` and therefore cannot run for a late response.
    private func loadCurrentUserForBootstrap() async throws -> UserProfile {
        let remote = remote
        let sleep = bootstrapSleep
        let deadline = bootstrapProfileDeadline
        let (events, continuation) = AsyncStream<BootstrapProfileEvent>
            .makeStream(bufferingPolicy: .bufferingOldest(1))

        let remoteTask = Task {
            do {
                let profile = try await remote.loadCurrentUser()
                continuation.yield(.profile(profile))
            } catch is CancellationError {
                continuation.yield(.cancelled)
            } catch {
                continuation.yield(.failure(error))
            }
        }
        let deadlineTask = Task {
            do {
                try await sleep(deadline)
                continuation.yield(.deadlineReached)
            } catch is CancellationError {
                // The remote request won the race or bootstrap was cancelled.
            } catch {
                // A custom/injected deadline source failing is conservatively
                // equivalent to reaching the deadline.
                continuation.yield(.deadlineReached)
            }
        }

        let first = await withTaskCancellationHandler {
            var iterator = events.makeAsyncIterator()
            return await iterator.next() ?? .cancelled
        } onCancel: {
            continuation.yield(.cancelled)
            continuation.finish()
            remoteTask.cancel()
            deadlineTask.cancel()
        }

        continuation.finish()
        remoteTask.cancel()
        deadlineTask.cancel()
        try Task.checkCancellation()

        switch first {
        case let .profile(profile):
            return profile
        case let .failure(error):
            throw error
        case .deadlineReached:
            throw BootstrapProfileDeadlineReached()
        case .cancelled:
            throw CancellationError()
        }
    }

    public func sendCode(email: String, mode: AuthMode) async throws
        -> PendingAuthChallenge
    {
        let normalized = try AuthInputValidator.email(email)
        let ttl = try await remote.sendCode(email: normalized, mode: mode)
        let challenge = PendingAuthChallenge(
            email: normalized,
            mode: mode,
            expiresAt: clock.now.addingTimeInterval(ttl.timeInterval)
        )
        // The backend has already accepted the request and may already have
        // delivered the email. Persisting this non-secret challenge is only a
        // recovery convenience for an app restart; a transient Keychain error
        // must not keep the live flow on the email screen after that success.
        try? await vault.savePendingChallenge(challenge)
        return challenge
    }

    public func cancelPendingChallenge() async throws {
        // Leaving code entry must not depend on deleting optional recovery
        // state. Expiry still prevents a stale challenge from being accepted.
        try? await vault.savePendingChallenge(nil)
    }

    public func verifyCode(
        challenge: PendingAuthChallenge,
        code: String
    ) async throws -> AuthVerificationOutcome {
        guard !challenge.isExpired(at: clock.now) else {
            try? await vault.savePendingChallenge(nil)
            throw AuthRemoteError.invalidOrExpiredCode
        }
        let normalizedCode = try AuthInputValidator.code(code)
        let result = try await remote.verifyCode(
            email: challenge.email,
            code: normalizedCode,
            deviceName: Self.normalizedDeviceName(await device.deviceName),
            deviceType: Self.normalizedDeviceType(device.deviceType)
        )
        if result.isNewUser {
            guard let temporary = result.temporaryToken else {
                throw AuthRemoteError.malformedResponse
            }
            let pending = PendingProfileCredential(
                temporaryToken: temporary,
                userID: result.userID,
                email: challenge.email,
                createdAt: clock.now
            )
            // The temporary credential is the mandatory commit for a
            // successful registration verification. Optional recovery-state
            // cleanup must never run first and mask that server success.
            do {
                try await vault.savePendingProfileCredential(pending)
            } catch {
                try? await vault.savePendingChallenge(nil)
                throw AuthRepositoryError.acceptedCodeStorageFailed
            }
            try? await vault.savePendingChallenge(nil)
            return .profileSetup(userID: result.userID)
        }
        guard let pair = result.tokenPair else {
            throw AuthRemoteError.malformedResponse
        }
        // Some deployed existing-user responses omit `user_id`; the supplied
        // production client relies on `/users/me` for that identity and the
        // OpenAPI 200 body is intentionally unconstrained. Use a random,
        // clearly non-domain key only as an internal credential slot, then
        // atomically replace it with the authoritative profile ID.
        let provisionalID = result.userID.map {
            AccountID($0.rawValue)
        } ?? AccountID("pending-auth-\(UUID().uuidString.lowercased())")
        // Verification established a valid session, but it did not establish
        // a username or display name. Preserve the credential under the
        // backend user ID without manufacturing identity from the email.
        do {
            try await persistCredentialOnly(pair, accountID: provisionalID)
        } catch {
            // A partially written provisional slot must not be mistaken for a
            // recoverable authenticated session on the next launch.
            try? await vault.removeAccount(provisionalID)
            try? await vault.savePendingChallenge(nil)
            throw AuthRepositoryError.acceptedCodeStorageFailed
        }
        // These entries are optional recovery state. In particular, a stale
        // delete must not turn an accepted one-time code into a failed login
        // after the backend has already consumed it.
        try? await vault.savePendingChallenge(nil)
        try? await vault.savePendingProfileCredential(nil)
        for attempt in 0..<Self.postVerificationHydrationAttemptCount {
            do {
                let profile = try await remote
                    .loadCurrentUserAfterVerification()
                try await persistProfile(
                    profile,
                    tokenPair: pair,
                    oldID: provisionalID
                )
                return .authenticated(profile)
            } catch {
                if let delay = Self.profileHydrationRetryDelay(
                    for: error,
                    afterAttempt: attempt
                )
                {
                    // The shipped production client documents a short Redis
                    // consistency race: `/users/me` can briefly return 401
                    // immediately after `/verify-code` issued fresh tokens.
                    // Use a short bounded backoff without ever reusing or
                    // resubmitting the one-time code.
                    try await verificationRetrySleep(delay)
                    continue
                }
                if Self.isImmediatePostVerificationRace(error) {
                    return await finishAcceptedVerificationWithoutProfile(
                        result: result,
                        challenge: challenge,
                        tokenPair: pair,
                        provisionalID: provisionalID
                    )
                }
                if Self.isCredentialRejection(error) {
                    _ = try? await vault.invalidateActiveCredentialIfCurrent(
                        accountID: provisionalID,
                        expectedRefreshToken: pair.refreshToken
                    )
                    throw error
                }
                if Self.allowsAcceptedSessionRecovery(for: error) {
                    return await finishAcceptedVerificationWithoutProfile(
                        result: result,
                        challenge: challenge,
                        tokenPair: pair,
                        provisionalID: provisionalID
                    )
                }
                throw error
            }
        }
        return .sessionRecovery
    }

    public func completeProfile(
        username: String,
        displayName: String
    ) async throws -> AuthProfileCompletionOutcome {
        let normalizedUsername = try AuthInputValidator.username(username)
        let normalizedName = try AuthInputValidator.displayName(displayName)
        guard let pending = try await vault.pendingProfileCredential(),
              pending.isUsable
        else { throw AuthRemoteError.invalidOrExpiredCode }
        let result = try await remote.completeProfile(
            temporaryToken: pending.temporaryToken,
            username: normalizedUsername,
            displayName: normalizedName,
            deviceName: Self.normalizedDeviceName(await device.deviceName),
            deviceType: Self.normalizedDeviceType(device.deviceType)
        )
        let knownUserID = result.userID ?? pending.userID
        let provisionalID = knownUserID.map {
            AccountID($0.rawValue)
        } ?? AccountID("pending-auth-\(UUID().uuidString.lowercased())")
        let completedProfile = knownUserID.map {
            UserProfile(
                userID: $0,
                email: pending.email,
                username: normalizedUsername,
                displayName: normalizedName
            )
        }
        if let completedProfile {
            try await persistProfile(
                completedProfile,
                tokenPair: result.tokenPair,
                oldID: provisionalID
            )
        } else {
            // The deployed Flutter client does not require `user_id` in the
            // `/set-profile` acknowledgement; it resolves identity from
            // `/users/me`. Preserve the accepted token pair under an internal
            // collision-safe slot until the same resolution succeeds here.
            try await persistCredentialOnly(
                result.tokenPair,
                accountID: provisionalID
            )
        }
        // `/set-profile` already consumed the temporary registration token.
        // Optional cleanup failure must not make the UI submit it a second time.
        try? await vault.savePendingProfileCredential(nil)
        for attempt in 0..<Self.postVerificationHydrationAttemptCount {
            do {
                let profile = try await remote
                    .loadCurrentUserAfterVerification()
                try await persistProfile(
                    profile,
                    tokenPair: result.tokenPair,
                    oldID: provisionalID
                )
                return .authenticated(profile)
            } catch {
                if let delay = Self.profileHydrationRetryDelay(
                    for: error,
                    afterAttempt: attempt
                )
                {
                    try await verificationRetrySleep(delay)
                    continue
                }
                if Self.isImmediatePostVerificationRace(error) {
                    if let completedProfile {
                        return .authenticated(completedProfile)
                    }
                    return .sessionRecovery
                }
                if Self.isCredentialRejection(error) {
                    _ = try? await vault.invalidateActiveCredentialIfCurrent(
                        accountID: provisionalID,
                        expectedRefreshToken: result.tokenPair.refreshToken
                    )
                    throw error
                }
                // Unlike sign-in verification, profile completion is an
                // authoritative server acknowledgement of these exact user
                // inputs, so it is safe to use them while /users/me is offline.
                if let completedProfile {
                    return .authenticated(completedProfile)
                }
                // No ID was present in either accepted server response. Keep
                // the committed credential and recover identity separately;
                // never invent a user/account identifier.
                return .sessionRecovery
            }
        }
        if let completedProfile {
            return .authenticated(completedProfile)
        }
        return .sessionRecovery
    }

    /// Abandons an unfinished registration without affecting any established
    /// account. This gives profile setup a safe way back to the email step when
    /// a temporary registration token has expired or the user chose the wrong
    /// address.
    public func cancelPendingProfileSetup() async throws {
        try await vault.savePendingProfileCredential(nil)
        try? await vault.savePendingChallenge(nil)
    }

    public func logout() async throws {
        let credential = try await vault.activeCredential()
        if credential != nil { try? await remote.logout() }
        // Clear non-session secrets first. If account removal fails, the UI
        // remains authenticated and can truthfully report that logout failed.
        try await vault.savePendingChallenge(nil)
        try await vault.savePendingProfileCredential(nil)
        if let credential {
            try await vault.removeAccount(credential.accountID)
        }
    }

    private func persistProfile(
        _ profile: UserProfile,
        tokenPair: TokenPair,
        oldID: AccountID
    ) async throws {
        let stableID = AccountID(profile.userID.rawValue)
        // `loadCurrentUser` runs through LiveAPIClient and may rotate the pair
        // atomically before returning the profile. Never overwrite that newer
        // credential with the fallback captured before the request. When the
        // server resolves a provisional account ID to its stable ID, transfer
        // the pair that is current at the old ID instead of the captured pair.
        if oldID != stableID,
           let currentOldPair = try await vault.tokenPair(for: oldID)
        {
            // The refresh belongs to the active provisional identity, so it is
            // authoritative over any stale residue already stored at stableID.
            try await vault.save(currentOldPair, for: stableID)
        } else if try await vault.tokenPair(for: stableID) == nil {
            try await vault.save(tokenPair, for: stableID)
        }
        let accounts = try await vault.accounts()
        let existing = accounts.first { $0.accountID == stableID }
        try await vault.save(
            StoredAccount(
                accountID: stableID,
                userID: profile.userID,
                username: profile.username,
                displayName: profile.displayName,
                avatarURL: profile.avatarURL,
                email: profile.email,
                addedAt: existing?.addedAt ?? clock.now
            )
        )
        try await vault.setActiveAccountID(stableID)
        if oldID != stableID { try await vault.removeAccount(oldID) }
    }

    private func persistCredentialOnly(
        _ tokenPair: TokenPair,
        accountID: AccountID
    ) async throws {
        try await vault.save(tokenPair, for: accountID)
        try await vault.setActiveAccountID(accountID)
    }

    private func finishAcceptedVerificationWithoutProfile(
        result: VerificationResult,
        challenge: PendingAuthChallenge,
        tokenPair: TokenPair,
        provisionalID: AccountID
    ) async -> AuthVerificationOutcome {
        guard let userID = result.userID else {
            // The token pair is durably committed and the OTP is consumed.
            // Identity can only come from `/users/me`, so never return to OTP.
            return .sessionRecovery
        }
        let provisionalProfile = UserProfile(
            userID: userID,
            email: challenge.email,
            username: "",
            displayName: ""
        )
        do {
            try await persistProfile(
                provisionalProfile,
                tokenPair: tokenPair,
                oldID: provisionalID
            )
            return .authenticated(provisionalProfile)
        } catch {
            // A failure to cache optional profile metadata must not turn a
            // server-accepted one-time code into an invalid-code UI state.
            return .sessionRecovery
        }
    }

    private static let postVerificationHydrationRetryDelays: [Duration] = [
        .milliseconds(800),
    ]

    private static var postVerificationHydrationAttemptCount: Int {
        postVerificationHydrationRetryDelays.count + 1
    }

    private static func profileHydrationRetryDelay(
        for error: Error,
        afterAttempt attempt: Int
    ) -> Duration? {
        guard let nexusError = error as? NexusError,
              nexusError == .unauthenticated,
              postVerificationHydrationRetryDelays.indices.contains(attempt)
        else { return nil }
        return postVerificationHydrationRetryDelays[attempt]
    }

    private static func allowsAcceptedSessionRecovery(
        for error: Error
    ) -> Bool {
        guard let nexusError = error as? NexusError else { return false }
        switch nexusError {
        case .transport, .timeout, .rateLimited:
            return true
        case let .server(status, _, _):
            return status == 408 || (500...599).contains(status)
        case .decoding:
            // The token acknowledgement and its user ID are authoritative.
            // Optional/malformed profile metadata must not revive a consumed
            // OTP; bootstrap can hydrate the profile again.
            return true
        case .invalidInput, .unauthenticated, .forbidden, .notFound,
             .conflict, .cancelled, .storage, .invariantViolation:
            return false
        }
    }

    private static func isImmediatePostVerificationRace(
        _ error: Error
    ) -> Bool {
        (error as? NexusError) == .unauthenticated
    }

    private static func isCredentialRejection(_ error: Error) -> Bool {
        guard let error = error as? NexusError else { return false }
        return error == .unauthenticated || error == .forbidden
    }

    private static func normalizedDeviceName(_ input: String) -> String {
        var sanitized = ""
        sanitized.reserveCapacity(min(100, input.count))
        for scalar in input.unicodeScalars
        where !CharacterSet.controlCharacters.contains(scalar) {
            sanitized.unicodeScalars.append(scalar)
        }
        let trimmed = sanitized.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let bounded = String(trimmed.prefix(100))
        return bounded.isEmpty ? "Apple Device" : bounded
    }

    private static func normalizedDeviceType(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let bounded = String(trimmed.prefix(20))
        return bounded.isEmpty ? "ios" : bounded
    }
}

private enum BootstrapProfileEvent: Sendable {
    case profile(UserProfile)
    case failure(any Error)
    case deadlineReached
    case cancelled
}

private struct BootstrapProfileDeadlineReached: Error, Sendable {}

private extension Duration {
    var timeInterval: TimeInterval {
        let value = components
        return Double(value.seconds)
            + Double(value.attoseconds) / 1_000_000_000_000_000_000
    }
}
