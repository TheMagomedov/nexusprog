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
    /// The server consumed the one-time code, but the resulting session cannot
    /// safely be used. Presentation must leave code entry and require a fresh
    /// sign-in instead of offering the consumed secret again.
    case acceptedSessionUnavailable(AuthAcceptedSessionFailure)
}

public enum AuthProfileCompletionOutcome: Equatable, Sendable {
    case authenticated(UserProfile)
    /// `/set-profile` committed successfully and issued a durable token pair,
    /// but only `/users/me` can currently resolve the new account ID.
    case sessionRecovery
    /// `/set-profile` committed, but its resulting session cannot safely be
    /// used. Presentation must leave profile setup because the temporary token
    /// may already have been consumed by the server.
    case acceptedSessionUnavailable(AuthAcceptedSessionFailure)
}

public enum AuthAcceptedSessionFailure: Equatable, Sendable {
    case malformedAcknowledgement
    case credentialStorageUnavailable
    case credentialRejected
}

public actor AuthRepository: AuthRepositoryProtocol {
    public static let defaultBootstrapProfileDeadline: Duration =
        .milliseconds(1_200)
    public static let defaultPostVerificationHydrationDeadline: Duration =
        .seconds(3)

    private let remote: any AuthRemoteAPIProtocol
    private let vault: any CredentialVault
    private let clock: any NexusClock
    private let device: any DeviceIdentity
    private let bootstrapProfileDeadline: Duration
    private let bootstrapSleep: @Sendable (Duration) async throws -> Void
    private let verificationRetrySleep:
        @Sendable (Duration) async throws -> Void
    private let postVerificationHydrationDeadline: Duration
    private let postVerificationDeadlineSleep:
        @Sendable (Duration) async throws -> Void
    private let onBootstrapCredentialRestored:
        @Sendable (AccountID) async -> Void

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
            },
        postVerificationHydrationDeadline: Duration =
            AuthRepository.defaultPostVerificationHydrationDeadline,
        postVerificationDeadlineSleep:
            @escaping @Sendable (Duration) async throws -> Void = {
                try await Task.sleep(for: $0)
            },
        onBootstrapCredentialRestored:
            @escaping @Sendable (AccountID) async -> Void = { _ in }
    ) {
        self.remote = remote
        self.vault = vault
        self.clock = clock
        self.device = device
        self.bootstrapProfileDeadline = bootstrapProfileDeadline
        self.bootstrapSleep = bootstrapSleep
        self.verificationRetrySleep = verificationRetrySleep
        self.postVerificationHydrationDeadline =
            postVerificationHydrationDeadline
        self.postVerificationDeadlineSleep = postVerificationDeadlineSleep
        self.onBootstrapCredentialRestored = onBootstrapCredentialRestored
    }

    public func bootstrap(
        nativeCredentialStateIsPrepared: Bool = false
    ) async -> AuthBootstrap {
        if !nativeCredentialStateIsPrepared {
            do {
                _ = try await vault.repairInvalidNativeAccountState()
            } catch {
                // Structurally ambiguous or temporarily unreadable native
                // state must not be treated as a clean sign-out. Composition
                // may skip this duplicate pass only after the same vault has
                // completed its ordered repair + migration preparation.
                return .profileUnavailable
            }
        }
        let activeCredential: ActiveCredential?
        do {
            activeCredential = try await vault.activeCredential()
        } catch {
            return .profileUnavailable
        }
        if let credential = activeCredential {
            guard Self.isValid(credential.accountID) else {
                return .profileUnavailable
            }
            // Composition can use this non-throwing hook to start app-lock
            // prefetch as soon as a trustworthy credential owner is known,
            // overlapping that request with `/users/me`. The default is a
            // no-op and the callback cannot weaken bootstrap's fail-closed
            // handling of vault/profile failures.
            await onBootstrapCredentialRestored(credential.accountID)
            let accounts: [StoredAccount]
            do {
                accounts = try await vault.accounts()
            } catch {
                return .profileUnavailable
            }
            let cached = accounts.first {
                $0.accountID == credential.accountID
            }.flatMap { Self.isUsableOfflineCache($0) ? $0 : nil }
            do {
                let profile = try await loadCurrentUserForBootstrap()
                try Task.checkCancellation()
                try await persistProfile(
                    profile,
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
                } else if let cached,
                          await hasUsableActiveCredential(
                            for: credential.accountID
                          ) {
                    return .offline(cached)
                } else {
                    return .profileUnavailable
                }
            }
        }

        let pendingProfile: PendingProfileCredential?
        do {
            pendingProfile = try await vault.pendingProfileCredential()
        } catch {
            return .profileUnavailable
        }
        if let pending = pendingProfile {
            if pending.isUsable, Self.isValid(pending.userID) {
                return .profileSetup(
                    userID: pending.userID,
                    email: pending.email
                )
            }
            // Only an unusable temporary credential is stale. Handoff 0035
            // permits the account ID to arrive later from `/set-profile`.
            try? await vault.savePendingProfileCredential(nil)
        }

        let pendingChallenge: PendingAuthChallenge?
        do {
            pendingChallenge = try await vault.pendingChallenge()
        } catch {
            return .profileUnavailable
        }
        if let challenge = pendingChallenge {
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
                try await sleep(bootstrapProfileDeadline)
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
        let result: VerificationResult
        do {
            result = try await remote.verifyCode(
                email: challenge.email,
                code: normalizedCode,
                deviceName: Self.normalizedDeviceName(await device.deviceName),
                deviceType: Self.normalizedDeviceType(device.deviceType)
            )
        } catch AuthRemoteError.malformedResponse {
            // LiveAuthRemoteAPI emits this only after HTTP 200 could not be
            // decoded into the acknowledged session shape. The OTP may already
            // be consumed, so malformed success can never return to code entry.
            try? await vault.savePendingChallenge(nil)
            return .acceptedSessionUnavailable(.malformedAcknowledgement)
        }
        guard Self.isValid(result.userID) else {
            try? await vault.savePendingChallenge(nil)
            return .acceptedSessionUnavailable(.malformedAcknowledgement)
        }
        if result.isNewUser {
            guard let temporary = result.temporaryToken,
                  !temporary.trimmingCharacters(
                    in: .whitespacesAndNewlines
                  ).isEmpty
            else {
                try? await vault.savePendingChallenge(nil)
                return .acceptedSessionUnavailable(.malformedAcknowledgement)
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
                return .acceptedSessionUnavailable(
                    .credentialStorageUnavailable
                )
            }
            try? await vault.savePendingChallenge(nil)
            return .profileSetup(userID: result.userID)
        }
        guard let pair = result.tokenPair, pair.isUsable else {
            try? await vault.savePendingChallenge(nil)
            return .acceptedSessionUnavailable(.malformedAcknowledgement)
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
            return .acceptedSessionUnavailable(
                .credentialStorageUnavailable
            )
        }
        // These entries are optional recovery state. In particular, a stale
        // delete must not turn an accepted one-time code into a failed login
        // after the backend has already consumed it.
        try? await vault.savePendingChallenge(nil)
        try? await vault.savePendingProfileCredential(nil)
        do {
            let profile = try await loadCurrentUserAfterVerificationWithinDeadline()
            try await persistProfile(
                profile,
                oldID: provisionalID
            )
            return .authenticated(profile)
        } catch {
            if Self.isCancellation(error) { throw error }
            if error is PostVerificationHydrationDeadlineReached
                || Self.isImmediatePostVerificationRace(error)
            {
                return await finishAcceptedVerificationWithoutProfile(
                    result: result,
                    challenge: challenge,
                    provisionalID: provisionalID
                )
            }
            if Self.isCredentialRejection(error) {
                _ = try? await vault.invalidateActiveCredentialIfCurrent(
                    accountID: provisionalID,
                    expectedRefreshToken: pair.refreshToken
                )
                return .acceptedSessionUnavailable(.credentialRejected)
            }
            // The verify acknowledgement and committed credential are the
            // irreversible boundary. A malformed/unsupported `/users/me`
            // payload, Keychain metadata fault, or any other late failure must
            // recover the accepted session instead of returning to code entry.
            return await finishAcceptedVerificationWithoutProfile(
                result: result,
                challenge: challenge,
                provisionalID: provisionalID
            )
        }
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
        guard Self.isValid(pending.userID) else {
            try? await vault.savePendingProfileCredential(nil)
            throw AuthRemoteError.malformedResponse
        }
        let result: ProfileCompletionResult
        do {
            result = try await remote.completeProfile(
                temporaryToken: pending.temporaryToken,
                username: normalizedUsername,
                displayName: normalizedName,
                deviceName: Self.normalizedDeviceName(await device.deviceName),
                deviceType: Self.normalizedDeviceType(device.deviceType)
            )
        } catch AuthRemoteError.malformedResponse {
            // A malformed HTTP-200 acknowledgement is still past the point at
            // which `/set-profile` may have consumed its temporary credential.
            try? await vault.savePendingProfileCredential(nil)
            return .acceptedSessionUnavailable(.malformedAcknowledgement)
        }
        guard Self.isValid(result.userID), result.tokenPair.isUsable else {
            try? await vault.savePendingProfileCredential(nil)
            return .acceptedSessionUnavailable(.malformedAcknowledgement)
        }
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
        // `/set-profile` already consumed the temporary registration token.
        // Clear it before any fallible session persistence so neither this UI
        // nor a restart can submit the consumed value a second time.
        try? await vault.savePendingProfileCredential(nil)
        do {
            // Every accepted `/set-profile` response establishes the issued
            // pair as the active context before any profile write. This gives
            // persistProfile one exact vault-owned credential to compare and
            // prevents a captured response token from being restored later.
            try await persistCredentialOnly(
                result.tokenPair,
                accountID: provisionalID
            )
            if let completedProfile {
                try await persistProfile(
                    completedProfile,
                    oldID: provisionalID
                )
            }
        } catch {
            if Self.isCancellation(error) { throw error }
            return .acceptedSessionUnavailable(
                .credentialStorageUnavailable
            )
        }
        do {
            let profile = try await loadCurrentUserAfterVerificationWithinDeadline()
            try await persistProfile(
                profile,
                oldID: provisionalID
            )
            return .authenticated(profile)
        } catch {
            if Self.isCancellation(error) { throw error }
            if error is PostVerificationHydrationDeadlineReached
                || Self.isImmediatePostVerificationRace(error)
            {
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
                return .acceptedSessionUnavailable(.credentialRejected)
            }
            // Unlike sign-in verification, profile completion is an
            // authoritative server acknowledgement of these exact user
            // inputs, so it is safe to use them while /users/me is offline.
            if let completedProfile {
                return .authenticated(completedProfile)
            }
            // No ID was present in either accepted server response. Keep the
            // committed credential and recover identity separately; never
            // invent a user/account identifier.
            return .sessionRecovery
        }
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
        oldID: AccountID
    ) async throws {
        guard Self.isValid(profile.userID), Self.isValid(oldID) else {
            throw AuthRemoteError.malformedResponse
        }
        let stableID = AccountID(profile.userID.rawValue)
        let accounts = try await vault.accounts()
        let existing = accounts.first { $0.accountID == stableID }
        // Snapshot the exact active credential after profile hydration. A
        // concurrent invalidation, account switch, or later rotation makes the
        // vault-side compare-and-commit return false without writing anything.
        guard let active = try await vault.activeCredential(),
              active.accountID == oldID
        else { throw AuthProfilePersistenceContextChanged() }
        let account = StoredAccount(
            accountID: stableID,
            userID: profile.userID,
            username: profile.username,
            displayName: profile.displayName,
            avatarURL: profile.avatarURL,
            email: profile.email,
            addedAt: existing?.addedAt ?? clock.now
        )
        let committed = try await vault.commitProfileIfActive(
            account,
            replacing: oldID,
            expectedRefreshToken: active.tokenPair.refreshToken
        )
        guard committed else {
            throw AuthProfilePersistenceContextChanged()
        }
    }

    private func persistCredentialOnly(
        _ tokenPair: TokenPair,
        accountID: AccountID
    ) async throws {
        guard Self.isValid(accountID) else {
            throw AuthRemoteError.malformedResponse
        }
        try await vault.save(tokenPair, for: accountID)
        try await vault.setActiveAccountID(accountID)
    }

    private func finishAcceptedVerificationWithoutProfile(
        result: VerificationResult,
        challenge: PendingAuthChallenge,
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
                oldID: provisionalID
            )
            return .authenticated(provisionalProfile)
        } catch {
            // A failure to cache optional profile metadata must not turn a
            // server-accepted one-time code into an invalid-code UI state.
            return .sessionRecovery
        }
    }

    /// Applies one wall-clock budget to the complete post-acceptance profile
    /// hydration sequence: first request, the single documented 800 ms 401
    /// backoff, and the retry. Only the profile value crosses the race boundary;
    /// vault persistence remains actor-isolated in the caller, so an
    /// uncooperative late response cannot mutate credential state.
    private func loadCurrentUserAfterVerificationWithinDeadline() async throws
        -> UserProfile
    {
        let remote = remote
        let retrySleep = verificationRetrySleep
        let deadlineSleep = postVerificationDeadlineSleep
        let deadline = postVerificationHydrationDeadline
        let (events, continuation) =
            AsyncStream<PostVerificationHydrationEvent>.makeStream(
                bufferingPolicy: .bufferingOldest(1)
            )

        let hydrationTask = Task {
            for attempt in 0..<Self.postVerificationHydrationAttemptCount {
                do {
                    let profile = try await remote
                        .loadCurrentUserAfterVerification()
                    continuation.yield(.profile(profile))
                    return
                } catch is CancellationError {
                    continuation.yield(.cancelled)
                    return
                } catch {
                    guard let delay = Self.profileHydrationRetryDelay(
                        for: error,
                        afterAttempt: attempt
                    ) else {
                        continuation.yield(.failure(error))
                        return
                    }
                    do {
                        try await retrySleep(delay)
                    } catch is CancellationError {
                        continuation.yield(.cancelled)
                        return
                    } catch {
                        continuation.yield(.failure(error))
                        return
                    }
                }
            }
        }
        let deadlineTask = Task {
            do {
                try await deadlineSleep(deadline)
                continuation.yield(.deadlineReached)
            } catch is CancellationError {
                // Hydration won the race or the parent operation was cancelled.
            } catch {
                // An injected deadline source failing is conservatively the
                // same as reaching the deadline.
                continuation.yield(.deadlineReached)
            }
        }

        let first = await withTaskCancellationHandler {
            var iterator = events.makeAsyncIterator()
            return await iterator.next() ?? .cancelled
        } onCancel: {
            continuation.yield(.cancelled)
            continuation.finish()
            hydrationTask.cancel()
            deadlineTask.cancel()
        }

        continuation.finish()
        hydrationTask.cancel()
        deadlineTask.cancel()
        try Task.checkCancellation()

        switch first {
        case let .profile(profile): return profile
        case let .failure(error): throw error
        case .deadlineReached: throw PostVerificationHydrationDeadlineReached()
        case .cancelled: throw CancellationError()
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

    private static func isImmediatePostVerificationRace(
        _ error: Error
    ) -> Bool {
        (error as? NexusError) == .unauthenticated
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? NexusError) == .cancelled
            || Task.isCancelled
    }

    private static func isCredentialRejection(_ error: Error) -> Bool {
        guard let error = error as? NexusError else { return false }
        return error == .unauthenticated || error == .forbidden
    }

    private func hasUsableActiveCredential(
        for accountID: AccountID
    ) async -> Bool {
        do {
            return try await vault.activeCredential()?.accountID == accountID
        } catch {
            return false
        }
    }

    private static func isValid(_ accountID: AccountID) -> Bool {
        NexusAccountIdentifierPolicy.isValid(accountID.rawValue)
    }

    private static func isValid(_ userID: UserID?) -> Bool {
        userID.map { NexusAccountIdentifierPolicy.isValid($0.rawValue) }
            ?? true
    }

    private static func isValid(_ account: StoredAccount) -> Bool {
        isValid(account.accountID) && isValid(account.userID)
    }

    /// AppFeature scopes every authenticated repository by the profile's user
    /// identifier. A legacy row whose credential owner differs from that user
    /// can still be repaired by an authoritative `/users/me`, but it must not
    /// enter the offline shell where every request would be rejected as
    /// cross-account and sensitive local state could be bound to the wrong ID.
    private static func isUsableOfflineCache(_ account: StoredAccount) -> Bool {
        isValid(account)
            && account.accountID.rawValue == account.userID.rawValue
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

private enum PostVerificationHydrationEvent: Sendable {
    case profile(UserProfile)
    case failure(any Error)
    case deadlineReached
    case cancelled
}

private struct PostVerificationHydrationDeadlineReached: Error, Sendable {}

private struct AuthProfilePersistenceContextChanged: Error, Sendable {}

private extension Duration {
    var timeInterval: TimeInterval {
        let value = components
        return Double(value.seconds)
            + Double(value.attoseconds) / 1_000_000_000_000_000_000
    }
}
