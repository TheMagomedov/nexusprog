import Foundation
import Testing
@testable import NexusAuth
import NexusCore
import NexusDomain
import NexusNetworking
import NexusSecurity

@Suite("Authentication vertical slice")
struct NexusAuthTests {
    #if DEBUG
    @Test("Session invalidation signs out only the matching authenticated UI")
    @MainActor
    func sessionInvalidationIsAccountScoped() {
        let repository = AuthRepository(
            remote: AuthRemoteStub(),
            vault: InMemoryCredentialVault()
        )
        let store = AuthStore(repository: repository)
        let profile = UserProfile(
            userID: UserID("account-a"),
            email: "a@example.test",
            username: "account_a",
            displayName: "Account A"
        )
        store.activateDevelopmentPreview(profile: profile)

        #expect(
            store.applySessionInvalidation(
                for: AccountID("account-b")
            ) == false
        )
        #expect(store.route == .authenticated(profile))
        #expect(
            store.applySessionInvalidation(
                for: AccountID("account-a")
            )
        )
        #expect(store.route == .email(.signIn))
        #expect(store.userMessage == .sessionExpired)
    }

    @Test("Logout completion reports success and local-cleanup failure")
    @MainActor
    func logoutCompletionCoversSuccessAndFailure() async {
        let profile = UserProfile(
            userID: UserID("account-a"),
            email: "a@example.test",
            username: "account_a",
            displayName: "Account A"
        )

        let successStore = AuthStore(repository: AuthRepository(
            remote: AuthRemoteStub(),
            vault: InMemoryCredentialVault()
        ))
        successStore.activateDevelopmentPreview(profile: profile)
        let success: AuthLogoutOutcome = await withCheckedContinuation {
            continuation in
            successStore.logout {
                continuation.resume(returning: $0)
            }
        }
        #expect(success == .succeeded)
        #expect(successStore.route == .email(.signIn))

        let failureStore = AuthStore(repository: AuthRepository(
            remote: AuthRemoteStub(),
            vault: ChallengePersistenceFailingVault(failOnDelete: true)
        ))
        failureStore.activateDevelopmentPreview(profile: profile)
        let failure: AuthLogoutOutcome = await withCheckedContinuation {
            continuation in
            failureStore.logout {
                continuation.resume(returning: $0)
            }
        }
        #expect(failure == .failed)
        #expect(failureStore.route == .authenticated(profile))
    }

    @Test("Cancelled logout still completes its coordinator lifecycle")
    @MainActor
    func cancelledLogoutCompletesLifecycle() async {
        let accountID = AccountID("user-1")
        let tokenPair = TokenPair(
            accessToken: "access",
            refreshToken: "refresh"
        )
        let remote = AuthRemoteStub(suspendsLogout: true)
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault(
                tokens: [accountID: tokenPair],
                activeAccountID: accountID
            )
        ))
        store.activateDevelopmentPreview(profile: remote.profile)

        let cancellation = Task { @MainActor in
            await remote.waitForLogoutStart()
            store.cancel()
            await remote.resumeLogout()
        }
        let outcome: AuthLogoutOutcome = await withCheckedContinuation {
            continuation in
            store.logout {
                continuation.resume(returning: $0)
            }
        }
        await cancellation.value

        #expect(outcome == .cancelled)
    }
    #endif

    @Test("Verification code normalizes safe autofill forms and rejects text")
    func normalizedCodeValidation() throws {
        #expect(try AuthInputValidator.code(" 123456 ") == "123456")
        #expect(try AuthInputValidator.code("１２３‑٤٥٦") == "123456")
        #expect(try AuthInputValidator.code("12 34\n56") == "123456")
        #expect(try AuthInputValidator.code("12345678") == "12345678")
        #expect(throws: AuthValidationError.invalidCode) {
            try AuthInputValidator.code("123456789")
        }
        #expect(throws: AuthValidationError.invalidCode) {
            try AuthInputValidator.code("  —  ")
        }
        #expect(throws: AuthValidationError.invalidCode) {
            try AuthInputValidator.code("12ab34")
        }
    }

    @Test("Email validation rejects ambiguous whitespace and duplicate separators")
    func strictEmailValidation() throws {
        #expect(
            try AuthInputValidator.email(" USER@Example.COM ")
                == "user@example.com"
        )
        #expect(throws: AuthValidationError.invalidEmail) {
            try AuthInputValidator.email("a b@example.com")
        }
        #expect(throws: AuthValidationError.invalidEmail) {
            try AuthInputValidator.email("a@@example.com")
        }
        #expect(throws: AuthValidationError.invalidEmail) {
            try AuthInputValidator.email("a@example..com")
        }
    }

    @Test("Registration bearer remains in the credential vault")
    func registrationCredentialIsNotUIState() async throws {
        let remote = RegistrationRemoteStub()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let challenge = PendingAuthChallenge(
            email: "new@example.test",
            mode: .registration,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "7"
        )
        #expect(outcome == .profileSetup(userID: UserID("new-user")))
        let pending = try #require(await vault.pendingProfileCredential())
        #expect(pending.temporaryToken == "registration-secret")
        #expect(
            await repository.bootstrap()
                == .profileSetup(
                    userID: UserID("new-user"),
                    email: "new@example.test"
                )
        )
        let fallback = try await repository.completeProfile(
            username: "new_user",
            displayName: "New User"
        )
        #expect(
            fallback == .authenticated(UserProfile(
                userID: UserID("new-user"),
                email: "new@example.test",
                username: "new_user",
                displayName: "New User"
            ))
        )
        #expect(await vault.pendingProfileCredential() == nil)
        #expect(
            await vault.tokenPair(for: AccountID("new-user"))
                == TokenPair(
                    accessToken: "new-access",
                    refreshToken: "new-refresh"
                )
        )
    }

    @Test("Device metadata is bounded before OTP verification")
    func verificationBoundsDeviceMetadata() async throws {
        let remote = DeviceMetadataAuthRemoteStub()
        let repository = AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault(),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: CustomDeviceIdentity(
                deviceName: String(repeating: "A", count: 120) + "\n",
                deviceType: String(repeating: "i", count: 24)
            )
        )
        let challenge = PendingAuthChallenge(
            email: "new@example.test",
            mode: .registration,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        #expect(
            try await repository.verifyCode(
                challenge: challenge,
                code: "123456"
            ) == .profileSetup(userID: nil)
        )
        #expect(await remote.receivedDeviceName.count == 100)
        #expect(await remote.receivedDeviceName.contains("\n") == false)
        #expect(await remote.receivedDeviceType.count == 20)
    }

    @Test("Registration challenge is normalized and persisted")
    func challengePersistence() async throws {
        let remote = AuthRemoteStub()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let challenge = try await repository.sendCode(
            email: "  USER@Example.COM ",
            mode: .registration
        )
        #expect(challenge.email == "user@example.com")
        #expect(await vault.pendingChallenge() == challenge)
    }

    @Test("Existing account verification persists stable credentials")
    func existingAccountVerification() async throws {
        let remote = AuthRemoteStub()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )
        let expected = AuthVerificationOutcome.authenticated(remote.profile)
        #expect(outcome == expected)
        #expect(await vault.activeAccountID() == AccountID("user-1"))
        #expect(
            await vault.tokenPair(for: AccountID("user-1"))
                == TokenPair(accessToken: "access", refreshToken: "refresh")
        )
    }

    @Test("Accepted code enters with only verified identity during a transient outage")
    func existingAccountHydrationUsesHonestFallback() async throws {
        let remote = HydrationFailingAuthRemoteStub()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let challenge = PendingAuthChallenge(
            email: "invented-name@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        let accountID = AccountID("hydrating-user")
        #expect(
            outcome == .authenticated(UserProfile(
                userID: UserID("hydrating-user"),
                email: "invented-name@example.test",
                username: "",
                displayName: ""
            ))
        )
        #expect(await vault.activeAccountID() == accountID)
        #expect(
            await vault.tokenPair(for: accountID)
                == TokenPair(
                    accessToken: "hydrating-access",
                    refreshToken: "hydrating-refresh"
                )
        )
        let account = try #require(await vault.accounts().first)
        #expect(account.userID == UserID("hydrating-user"))
        #expect(account.email == "invented-name@example.test")
        #expect(account.username.isEmpty)
        #expect(account.displayName.isEmpty)
        #expect(await vault.pendingChallenge() == nil)
    }

    @Test("Bootstrap profile persistence preserves a concurrently rotated pair")
    func bootstrapDoesNotRollBackRotatedTokens() async throws {
        let oldID = AccountID("legacy-active")
        let stableID = AccountID("user-1")
        let stalePair = TokenPair(
            accessToken: "stale-access",
            refreshToken: "stale-refresh"
        )
        let rotatedPair = TokenPair(
            accessToken: "rotated-access",
            refreshToken: "rotated-refresh"
        )
        let account = StoredAccount(
            accountID: oldID,
            userID: UserID(oldID.rawValue),
            username: "nexus_user",
            displayName: "Nexus User",
            avatarURL: nil,
            email: "user@example.test",
            addedAt: Date(timeIntervalSince1970: 900)
        )
        let vault = InMemoryCredentialVault(
            accounts: [account],
            tokens: [oldID: stalePair],
            activeAccountID: oldID
        )
        let remote = RotatingBootstrapAuthRemote(
            vault: vault,
            accountID: oldID,
            rotatedPair: rotatedPair
        )
        let repository = AuthRepository(remote: remote, vault: vault)

        #expect(await repository.bootstrap() == .authenticated(remote.profile))
        #expect(await vault.tokenPair(for: stableID) == rotatedPair)
        #expect(await vault.tokenPair(for: oldID) == nil)
        #expect(await vault.activeAccountID() == stableID)
    }

    @Test("Bootstrap cannot resurrect a concurrently invalidated credential")
    func bootstrapDoesNotResurrectInvalidatedCredential() async throws {
        let oldID = AccountID("legacy-active")
        let stableID = AccountID("user-1")
        let capturedPair = TokenPair(
            accessToken: "captured-access",
            refreshToken: "captured-refresh"
        )
        let account = StoredAccount(
            accountID: oldID,
            userID: UserID(oldID.rawValue),
            username: "cached_user",
            displayName: "Cached User",
            avatarURL: nil,
            email: "cached@example.test",
            addedAt: Date(timeIntervalSince1970: 900)
        )
        let vault = InMemoryCredentialVault(
            accounts: [account],
            tokens: [oldID: capturedPair],
            activeAccountID: oldID
        )
        let remote = InvalidatingBootstrapAuthRemote(
            vault: vault,
            accountID: oldID,
            expectedRefreshToken: capturedPair.refreshToken
        )
        let repository = AuthRepository(remote: remote, vault: vault)

        #expect(await repository.bootstrap() == .profileUnavailable)
        #expect(await vault.activeCredential() == nil)
        #expect(await vault.tokenPair(for: oldID) == nil)
        #expect(await vault.tokenPair(for: stableID) == nil)
        #expect(await vault.accounts() == [account])
    }

    @Test("Bootstrap announces a valid credential before profile hydration")
    func bootstrapCredentialCallbackPrecedesHydration() async throws {
        let accountID = AccountID("prefetch-user")
        let pair = TokenPair(
            accessToken: "prefetch-access",
            refreshToken: "prefetch-refresh"
        )
        let account = StoredAccount(
            accountID: accountID,
            userID: UserID(accountID.rawValue),
            username: "prefetch_user",
            displayName: "Prefetch User",
            avatarURL: nil,
            email: "prefetch@example.test",
            addedAt: Date(timeIntervalSince1970: 900)
        )
        let vault = InMemoryCredentialVault(
            accounts: [account],
            tokens: [accountID: pair],
            activeAccountID: accountID
        )
        let probe = BootstrapCredentialCallbackProbe()
        let remote = BootstrapCredentialOrderingRemote(probe: probe)
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            onBootstrapCredentialRestored: { restoredID in
                await probe.record(restoredID)
            }
        )

        let outcome = await repository.bootstrap(
            nativeCredentialStateIsPrepared: true
        )

        #expect(outcome == .authenticated(remote.profile))
        #expect(await probe.accountIDs == [accountID])
        #expect(await remote.hydrationObservedCallback)
    }

    @Test("Bootstrap deadline returns cached profile and ignores a late response")
    func bootstrapDeadlineUsesCacheWithoutLatePersistence() async throws {
        let accountID = AccountID("cached-account")
        let pair = TokenPair(
            accessToken: "cached-access",
            refreshToken: "cached-refresh"
        )
        let cached = StoredAccount(
            accountID: accountID,
            userID: UserID(accountID.rawValue),
            username: "cached_user",
            displayName: "Cached User",
            avatarURL: nil,
            email: "cached@example.test",
            addedAt: Date(timeIntervalSince1970: 900)
        )
        let vault = InMemoryCredentialVault(
            accounts: [cached],
            tokens: [accountID: pair],
            activeAccountID: accountID
        )
        let remote = DeferredBootstrapAuthRemote()
        let deadline = ControlledBootstrapSleep()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            bootstrapSleep: { duration in
                try await deadline.wait(for: duration)
            }
        )

        let bootstrap = Task { await repository.bootstrap() }
        for _ in 0..<1_000 {
            if await remote.hasStarted, await deadline.hasStarted { break }
            await Task.yield()
        }
        #expect(await remote.hasStarted)
        #expect(await deadline.requestedDuration
                == AuthRepository.defaultBootstrapProfileDeadline)

        await deadline.expire()
        #expect(await bootstrap.value == .offline(cached))
        #expect(await vault.activeAccountID() == accountID)
        #expect(await vault.tokenPair(for: accountID) == pair)

        let lateProfile = UserProfile(
            userID: UserID("late-server-user"),
            email: "late@example.test",
            username: "late_user",
            displayName: "Late User"
        )
        await remote.resolve(with: lateProfile)
        for _ in 0..<1_000 where !(await remote.hasCompleted) {
            await Task.yield()
        }

        #expect(await remote.hasCompleted)
        #expect(await vault.activeAccountID() == accountID)
        #expect(await vault.tokenPair(for: accountID) == pair)
        #expect(await vault.tokenPair(for: AccountID("late-server-user")) == nil)
        #expect(await vault.accounts() == [cached])
    }

    @Test("Bootstrap deadline without cache preserves credential and fails closed")
    func bootstrapDeadlineWithoutCachePreservesCredential() async throws {
        let accountID = AccountID("profile-pending")
        let pair = TokenPair(
            accessToken: "pending-access",
            refreshToken: "pending-refresh"
        )
        let vault = InMemoryCredentialVault(
            tokens: [accountID: pair],
            activeAccountID: accountID
        )
        let repository = AuthRepository(
            remote: CancellationAwareHangingBootstrapRemote(),
            vault: vault,
            bootstrapProfileDeadline: .zero,
            bootstrapSleep: { _ in }
        )

        #expect(await repository.bootstrap() == .profileUnavailable)
        #expect(await vault.activeAccountID() == accountID)
        #expect(await vault.tokenPair(for: accountID) == pair)
        #expect(await vault.accounts().isEmpty)
    }

    @Test("Cancelling bootstrap cannot persist a subsequently completed profile")
    func cancelledBootstrapCannotPersistLateProfile() async throws {
        let accountID = AccountID("cancelled-account")
        let pair = TokenPair(
            accessToken: "cancelled-access",
            refreshToken: "cancelled-refresh"
        )
        let cached = StoredAccount(
            accountID: accountID,
            userID: UserID(accountID.rawValue),
            username: "cancelled_user",
            displayName: "Cancelled User",
            avatarURL: nil,
            email: "cancelled@example.test",
            addedAt: Date(timeIntervalSince1970: 900)
        )
        let vault = InMemoryCredentialVault(
            accounts: [cached],
            tokens: [accountID: pair],
            activeAccountID: accountID
        )
        let remote = DeferredBootstrapAuthRemote()
        let deadline = ControlledBootstrapSleep()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            bootstrapSleep: { duration in
                try await deadline.wait(for: duration)
            }
        )

        let bootstrap = Task { await repository.bootstrap() }
        for _ in 0..<1_000 {
            if await remote.hasStarted, await deadline.hasStarted { break }
            await Task.yield()
        }
        #expect(await remote.hasStarted)
        #expect(await deadline.hasStarted)

        bootstrap.cancel()
        #expect(await bootstrap.value == .offline(cached))

        // These injected operations deliberately ignore cancellation until
        // resumed, modeling an uncooperative transport and deadline source.
        await deadline.expire()
        await remote.resolve(with: UserProfile(
            userID: UserID("late-cancelled-user"),
            email: "late-cancelled@example.test",
            username: "late_cancelled",
            displayName: "Late Cancelled"
        ))
        for _ in 0..<1_000 where !(await remote.hasCompleted) {
            await Task.yield()
        }

        #expect(await remote.hasCompleted)
        #expect(await vault.activeAccountID() == accountID)
        #expect(await vault.tokenPair(for: accountID) == pair)
        #expect(await vault.tokenPair(for: AccountID("late-cancelled-user")) == nil)
        #expect(await vault.accounts() == [cached])
    }

    @Test("A mismatched legacy identity cannot enter the offline shell")
    func mismatchedOfflineIdentityFailsClosed() async throws {
        let accountID = AccountID("credential-owner")
        let pair = TokenPair(
            accessToken: "cached-access",
            refreshToken: "cached-refresh"
        )
        let mismatched = StoredAccount(
            accountID: accountID,
            userID: UserID("different-user"),
            username: "cached_user",
            displayName: "Cached User",
            avatarURL: nil,
            email: "cached@example.test",
            addedAt: Date(timeIntervalSince1970: 900)
        )
        let vault = InMemoryCredentialVault(
            accounts: [mismatched],
            tokens: [accountID: pair],
            activeAccountID: accountID
        )
        let repository = AuthRepository(
            remote: CancellationAwareHangingBootstrapRemote(),
            vault: vault,
            bootstrapProfileDeadline: .zero,
            bootstrapSleep: { _ in }
        )

        #expect(await repository.bootstrap() == .profileUnavailable)
        // The cache is not presentation-safe, but the credential remains
        // available for a later authoritative identity repair.
        #expect(await vault.activeAccountID() == accountID)
        #expect(await vault.tokenPair(for: accountID) == pair)
        #expect(await vault.accounts() == [mismatched])
    }

    @Test("Authoritative 401 and 403 still invalidate the active credential")
    func bootstrapCredentialRejectionStillInvalidates() async throws {
        for rejection in [NexusError.unauthenticated, NexusError.forbidden] {
            let accountID = AccountID("rejected-account")
            let pair = TokenPair(
                accessToken: "rejected-access",
                refreshToken: "rejected-refresh"
            )
            let cached = StoredAccount(
                accountID: accountID,
                userID: UserID("rejected-user"),
                username: "rejected_user",
                displayName: "Rejected User",
                avatarURL: nil,
                email: "rejected@example.test",
                addedAt: Date(timeIntervalSince1970: 900)
            )
            let vault = InMemoryCredentialVault(
                accounts: [cached],
                tokens: [accountID: pair],
                activeAccountID: accountID
            )
            let repository = AuthRepository(
                remote: RejectingBootstrapAuthRemote(error: rejection),
                vault: vault
            )

            #expect(await repository.bootstrap() == .signedOut)
            #expect(await vault.activeAccountID() == nil)
            #expect(await vault.tokenPair(for: accountID) == nil)
        }
    }

    @Test("Live auth uses exact 2026-07-15 routes and JSON shapes")
    func exactLiveAuthContract() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"status":"code_sent","ttl":300}"#),
            authJSON(
                200,
                #"{"is_new":false,"user_id":"user-1","temp_token":"access","access_token":"access","refresh_token":"refresh"}"#
            ),
            authJSON(
                200,
                #"{"access_token":"new-access","refresh_token":"new-refresh"}"#
            ),
            authJSON(
                200,
                #"{"id":"user-1","email":"user@example.test","username":"nexus_user","display_name":"Nexus User"}"#
            ),
            authJSON(200, #"{"status":"logged_out"}"#),
        ])
        let api = LiveAuthRemoteAPI(client: client)

        #expect(
            try await api.sendCode(
                email: "user@example.test",
                mode: .signIn
            ) == .seconds(300)
        )
        let verified = try await api.verifyCode(
            email: "user@example.test",
            code: "123456",
            deviceName: "Test iPhone",
            deviceType: "ios"
        )
        #expect(verified.tokenPair == TokenPair(
            accessToken: "access",
            refreshToken: "refresh"
        ))
        let completed = try await api.completeProfile(
            temporaryToken: "temporary",
            username: "nexus_user",
            displayName: "Nexus User",
            deviceName: "Test iPhone",
            deviceType: "ios"
        )
        #expect(completed.tokenPair == TokenPair(
            accessToken: "new-access",
            refreshToken: "new-refresh"
        ))
        #expect(try await api.loadCurrentUser().userID == UserID("user-1"))
        try await api.logout()

        let requests = await client.requests
        #expect(requests.map(\.path) == [
            "/send-code", "/verify-code", "/set-profile", "/users/me",
            "/users/logout",
        ])
        #expect(requests.map(\.method) == [.post, .post, .post, .get, .post])
        #expect(requests[0].requiresAuthentication == false)
        #expect(requests[1].requiresAuthentication == false)
        #expect(requests[2].requiresAuthentication == false)
        #expect(
            requests[2].headers["Authorization"] == "Bearer temporary"
        )
        #expect(requests[3].requiresAuthentication)
        #expect(requests[3].timeout == LiveAuthRemoteAPI.currentUserTimeout)
        #expect(requests[4].requiresAuthentication)
        #expect(requests[4].body == nil)

        let send = try authObject(requests[0])
        #expect(send["email"] as? String == "user@example.test")
        #expect(send["is_login"] as? Bool == true)
        let verify = try authObject(requests[1])
        #expect(Set(verify.keys) == [
            "email", "code", "device_name", "device_type",
        ])
        let profile = try authObject(requests[2])
        #expect(Set(profile.keys) == [
            "temp_token", "username", "display_name", "device_name",
            "device_type",
        ])
    }

    @Test("Verify-code accepts compatible production token aliases")
    func verifyCodeTokenAliasCompatibility() async throws {
        let existingAPI = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(
                    200,
                    #"{"user_id":"existing","access_token":"access","refresh_token":"refresh"}"#
                ),
            ])
        )
        let existing = try await existingAPI.verifyCode(
            email: "user@example.test",
            code: "123456",
            deviceName: "Test iPhone",
            deviceType: "ios"
        )
        #expect(existing.isNewUser == false)
        #expect(
            existing.tokenPair
                == TokenPair(
                    accessToken: "access",
                    refreshToken: "refresh"
                )
        )

        let registrationAPI = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(
                    200,
                    #"{"is_new":true,"user_id":"new-user","access_token":"temporary"}"#
                ),
            ])
        )
        let registration = try await registrationAPI.verifyCode(
            email: "new@example.test",
            code: "654321",
            deviceName: "Test iPhone",
            deviceType: "ios"
        )
        #expect(registration.isNewUser)
        #expect(registration.userID == UserID("new-user"))
        #expect(registration.temporaryToken == "temporary")
        #expect(registration.tokenPair == nil)
    }

    @Test("Verify-code maps the current backend account outcomes")
    func verifyCodeAccountOutcomeMappings() async {
        let cases: [(Int, String, AuthRemoteError)] = [
            (
                404,
                #"{"detail":"Аккаунт с таким email не найден. Зарегистрируйтесь."}"#,
                .accountNotFound
            ),
            (
                403,
                #"{"detail":"Аккаунт заблокирован"}"#,
                .accountBlocked
            ),
            (
                403,
                #"{"detail":{"code":"account_sanctioned","sanction_type":"ban"}}"#,
                .accountBlocked
            ),
            (
                409,
                #"{"detail":"Аккаунт с таким email уже существует. Войдите в аккаунт."}"#,
                .emailAlreadyRegistered
            ),
        ]

        for (status, body, expected) in cases {
            let api = LiveAuthRemoteAPI(
                client: RecordingAuthHTTPClient(responses: [
                    authJSON(status, body),
                ])
            )
            await #expect(throws: expected) {
                _ = try await api.verifyCode(
                    email: "user@example.test",
                    code: "123456",
                    deviceName: "Test iPhone",
                    deviceType: "ios"
                )
            }
        }
    }

    @Test("Set-profile accepts handoff temp-token alias and returned user ID")
    func setProfileTokenAliasAndIdentityCompatibility() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(
                200,
                #"{"temp_token":"session-access","refresh_token":"session-refresh","user_id":"new-user"}"#
            ),
        ])
        let api = LiveAuthRemoteAPI(client: client)

        let result = try await api.completeProfile(
            temporaryToken: "registration-secret",
            username: "new_user",
            displayName: "New User",
            deviceName: "Test iPhone",
            deviceType: "ios"
        )

        #expect(result.userID == UserID("new-user"))
        #expect(result.tokenPair == TokenPair(
            accessToken: "session-access",
            refreshToken: "session-refresh"
        ))
        let request = try #require(await client.requests.first)
        #expect(
            request.headers["Authorization"]
                == "Bearer registration-secret"
        )
    }

    @Test("Immediate post-verification profile load bypasses premature refresh")
    func postVerificationProfileLoadExposesFirst401ToRepository() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(
                200,
                #"{"id":"user-1","email":"user@example.test","username":"nexus_user","display_name":"Nexus User"}"#
            ),
        ])
        let api = LiveAuthRemoteAPI(client: client)

        #expect(
            try await api.loadCurrentUserAfterVerification().userID
                == UserID("user-1")
        )
        let request = try #require(await client.requests.first)
        #expect(request.path == "/users/me")
        #expect(request.requiresAuthentication)
        #expect(request.allowsAuthenticationRetry == false)
        #expect(
            request.timeout
                == LiveAuthRemoteAPI.postVerificationCurrentUserTimeout
        )
    }

    @Test("Auth wire IDs reject unsafe values and accept 160 bytes")
    func authWireIdentifierBoundary() async throws {
        let invalidIDs = [
            "",
            " padded ",
            "bad\nidentifier",
            String(repeating: "a", count: 161),
        ]

        for rawID in invalidIDs {
            let meAPI = LiveAuthRemoteAPI(
                client: RecordingAuthHTTPClient(responses: [
                    try authObjectResponse([
                        "id": rawID,
                        "email": "user@example.test",
                        "username": "user",
                        "display_name": "User",
                    ]),
                ])
            )
            await #expect(throws: AuthRemoteError.malformedResponse) {
                _ = try await meAPI.loadCurrentUser()
            }

            let verifyAPI = LiveAuthRemoteAPI(
                client: RecordingAuthHTTPClient(responses: [
                    try authObjectResponse([
                        "is_new": false,
                        "user_id": rawID,
                        "access_token": "access",
                        "refresh_token": "refresh",
                    ]),
                ])
            )
            await #expect(throws: AuthRemoteError.malformedResponse) {
                _ = try await verifyAPI.verifyCode(
                    email: "user@example.test",
                    code: "123456",
                    deviceName: "Test iPhone",
                    deviceType: "ios"
                )
            }

            let profileAPI = LiveAuthRemoteAPI(
                client: RecordingAuthHTTPClient(responses: [
                    try authObjectResponse([
                        "user_id": rawID,
                        "access_token": "access",
                        "refresh_token": "refresh",
                    ]),
                ])
            )
            await #expect(throws: AuthRemoteError.malformedResponse) {
                _ = try await profileAPI.completeProfile(
                    temporaryToken: "temporary",
                    username: "user_name",
                    displayName: "User",
                    deviceName: "Test iPhone",
                    deviceType: "ios"
                )
            }
        }

        let boundary = String(repeating: "a", count: 160)
        let boundaryAPI = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                try authObjectResponse([
                    "id": boundary,
                    "email": "user@example.test",
                    "username": "user",
                    "display_name": "User",
                ]),
            ])
        )
        #expect(
            try await boundaryAPI.loadCurrentUser().userID.rawValue
                == boundary
        )
    }

    @Test("Repository rejects injected or cached unsafe account IDs")
    func repositoryIdentifierDefenseInDepth() async throws {
        let paddedID = UserID(" padded ")
        let injectedVault = InMemoryCredentialVault()
        let injectedRepository = AuthRepository(
            remote: InvalidIdentifierAuthRemoteStub(userID: paddedID),
            vault: injectedVault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000))
        )
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        #expect(
            try await injectedRepository.verifyCode(
                challenge: challenge,
                code: "123456"
            ) == .acceptedSessionUnavailable(.malformedAcknowledgement)
        )
        #expect(await injectedVault.activeCredential() == nil)
        #expect(await injectedVault.accounts().isEmpty)

        let validAccountID = AccountID("valid-account")
        let invalidCached = StoredAccount(
            accountID: validAccountID,
            userID: UserID(String(repeating: "u", count: 161)),
            username: "cached",
            displayName: "Cached",
            avatarURL: nil,
            email: "cached@example.test",
            addedAt: Date(timeIntervalSince1970: 1)
        )
        let cachedVault = InMemoryCredentialVault(
            accounts: [invalidCached],
            tokens: [
                validAccountID: TokenPair(
                    accessToken: "access",
                    refreshToken: "refresh"
                ),
            ],
            activeAccountID: validAccountID
        )
        let recoveryRemote = AuthRemoteStub()
        let cachedRepository = AuthRepository(
            remote: recoveryRemote,
            vault: cachedVault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        #expect(await cachedRepository.bootstrap() == .signedOut)
        #expect(await cachedVault.activeAccountID() == nil)
        #expect(await cachedVault.accounts().isEmpty)
        #expect(await cachedVault.tokenPair(for: validAccountID) == nil)

        let recovered = try await cachedRepository.verifyCode(
            challenge: challenge,
            code: "123456"
        )
        #expect(recovered == .authenticated(recoveryRemote.profile))
        #expect(await cachedVault.activeAccountID() == AccountID("user-1"))
        #expect(await cachedVault.accounts().map(\.accountID)
            == [AccountID("user-1")])

        let invalidActiveID = AccountID(String(repeating: "a", count: 161))
        let invalidActiveVault = InMemoryCredentialVault(
            tokens: [
                invalidActiveID: TokenPair(
                    accessToken: "access",
                    refreshToken: "refresh"
                ),
            ],
            activeAccountID: invalidActiveID
        )
        #expect(
            await AuthRepository(
                remote: AuthRemoteStub(),
                vault: invalidActiveVault
            ).bootstrap() == .signedOut
        )
        #expect(await invalidActiveVault.activeAccountID() == nil)
        #expect(await invalidActiveVault.tokenPair(for: invalidActiveID) == nil)

        let invalidPending = PendingProfileCredential(
            temporaryToken: "temporary",
            userID: paddedID,
            email: "new@example.test",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let pendingVault = InMemoryCredentialVault(
            pendingProfileCredential: invalidPending
        )
        #expect(
            await AuthRepository(
                remote: AuthRemoteStub(),
                vault: pendingVault
            ).bootstrap() == .signedOut
        )
        #expect(await pendingVault.pendingProfileCredential() == nil)
    }

    @Test("Post-repair credential and pending read faults fail closed")
    func bootstrapVaultReadFaultsNeedProfileRecovery() async {
        let vaults = [
            ChallengePersistenceFailingVault(
                failOnActiveCredentialRead: true
            ),
            ChallengePersistenceFailingVault(
                failOnPendingProfileRead: true
            ),
            ChallengePersistenceFailingVault(
                failOnPendingChallengeRead: true
            ),
        ]

        for vault in vaults {
            let repository = AuthRepository(
                remote: AuthRemoteStub(),
                vault: vault
            )
            #expect(await repository.bootstrap() == .profileUnavailable)
        }
    }

    @Test("Prepared bootstrap skips only the duplicate repair pass")
    func preparedBootstrapSkipsDuplicateRepair() async {
        let preparedVault = ChallengePersistenceFailingVault(
            failOnRepair: true
        )
        let preparedRepository = AuthRepository(
            remote: AuthRemoteStub(),
            vault: preparedVault
        )

        #expect(
            await preparedRepository.bootstrap(
                nativeCredentialStateIsPrepared: true
            ) == .signedOut
        )
        #expect(await preparedVault.repairAttempts == 0)

        let unpreparedVault = ChallengePersistenceFailingVault(
            failOnRepair: true
        )
        let unpreparedRepository = AuthRepository(
            remote: AuthRemoteStub(),
            vault: unpreparedVault
        )

        #expect(await unpreparedRepository.bootstrap() == .profileUnavailable)
        #expect(await unpreparedVault.repairAttempts == 1)
    }

    @Test("Send-code accepts the OpenAPI 200 body and rejects undocumented status")
    func exactAuthStatusAndAck() async throws {
        let unexpectedStatus = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(201, #"{"status":"code_sent","ttl":300}"#),
            ])
        )
        await #expect(throws: NexusError.self) {
            _ = try await unexpectedStatus.sendCode(
                email: "user@example.test",
                mode: .signIn
            )
        }

        let openAPIUnconstrainedAck = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(200, #"{"message":"Code sent"}"#),
            ])
        )
        #expect(
            try await openAPIUnconstrainedAck.sendCode(
                email: "user@example.test",
                mode: .signIn
            ) == .seconds(300)
        )

        let emptyLegacyAck = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(200, ""),
            ])
        )
        #expect(
            try await emptyLegacyAck.sendCode(
                email: "user@example.test",
                mode: .registration
            ) == .seconds(300)
        )

        let booleanTTLAck = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(200, #"{"ttl":true}"#),
            ])
        )
        #expect(
            try await booleanTTLAck.sendCode(
                email: "user@example.test",
                mode: .signIn
            ) == .seconds(300)
        )
    }

    @Test("A successful send-code response advances AuthStore to code entry")
    @MainActor
    func successfulSendCodeAdvancesToCodeEntry() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"message":"Code sent"}"#),
            authJSON(200, #"{"message":"Code sent"}"#),
            authJSON(200, #"{"message":"Code sent"}"#),
        ])
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: LiveAuthRemoteAPI(client: client),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let store = AuthStore(repository: repository)

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .email(.signIn))

        store.email = " USER@Example.COM "
        store.submitEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        let challenge = PendingAuthChallenge(
            email: "user@example.com",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 1_300)
        )
        #expect(store.route == .code(challenge))
        #expect(await vault.pendingChallenge() == challenge)
        #expect(store.userMessage == nil)
        #expect(store.successNotice == .codeSent)
        #expect((29...30).contains(store.sendCodeCooldownSeconds))
        #expect(store.sendCodeCooldownIsServerEnforced == false)
        #expect(store.resendAttemptsRemaining == 3)

        // Invalid input replaces the transient code-sent confirmation, so
        // the screen can never render success and failure simultaneously.
        store.code = "invalid"
        store.submitCode()
        #expect(store.userMessage == .invalidCode)
        #expect(store.successNotice == nil)

        // A resend can no longer invalidate a code that may still be in
        // flight from the initial email.
        store.resendCode()
        #expect(await client.requests.count == 1)
    }

    @Test("Resend delay is 30 seconds, then one minute after three resends")
    @MainActor
    func progressiveResendPolicy() {
        #expect(
            AuthStore.resendCooldownSeconds(afterSuccessfulResends: 0) == 30
        )
        #expect(
            AuthStore.resendCooldownSeconds(afterSuccessfulResends: 1) == 30
        )
        #expect(
            AuthStore.resendCooldownSeconds(afterSuccessfulResends: 2) == 30
        )
        #expect(
            AuthStore.resendCooldownSeconds(afterSuccessfulResends: 3) == 60
        )
        #expect(
            AuthStore.resendCooldownSeconds(afterSuccessfulResends: 20) == 60
        )
    }

    @Test("A successful resend starts a fresh 30-second interval")
    @MainActor
    func successfulResendStartsCooldown() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"message":"Code sent"}"#),
        ])
        let store = AuthStore(repository: AuthRepository(
            remote: LiveAuthRemoteAPI(client: client),
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000))
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }

        store.code = "old-code"
        store.resendCode()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(await client.requests.count == 1)
        #expect((29...30).contains(store.sendCodeCooldownSeconds))
        #expect(store.resendAttemptsRemaining == 2)
        #expect(store.code.isEmpty)
        #expect(store.successNotice == .codeSent)
    }

    @Test("Resend preserves a new OTP delivered while the request is in flight")
    @MainActor
    func resendPreservesAutofilledCode() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let remote = DeferredSendCodeAuthRemote()
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000))
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }

        store.code = "123456"
        store.resendCode()
        await remote.waitForSendStart()
        #expect(store.activeOperation == .resendCode)

        store.code = "654321"
        await remote.succeedSend()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.code == "654321")
        #expect(store.activeOperation == nil)
        #expect((29...30).contains(store.sendCodeCooldownSeconds))
    }

    @Test("Keyboard submit cannot start work with an invalid email")
    @MainActor
    func invalidKeyboardSubmitIsGatedInStore() async throws {
        let store = AuthStore(repository: AuthRepository(
            remote: AuthRemoteStub(),
            vault: InMemoryCredentialVault()
        ))
        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }

        store.email = "invalid@@example.test"
        store.submitEmail()

        #expect(store.isWorking == false)
        #expect(store.activeOperation == nil)
        #expect(store.userMessage == .invalidEmail)
    }

    @Test("Server Retry-After overrides the local resend schedule")
    @MainActor
    func serverRetryAfterOverridesResendBurst() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let client = RecordingAuthHTTPClient(responses: [
            HTTPResponse(
                statusCode: 429,
                headers: ["Retry-After": "193"],
                body: Data()
            ),
        ])
        let store = AuthStore(repository: AuthRepository(
            remote: LiveAuthRemoteAPI(client: client),
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000))
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .code(challenge))
        #expect(store.resendAttemptsRemaining == 3)
        store.resendCode()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.sendCodeCooldownSeconds >= 192)
        #expect(store.sendCodeCooldownIsServerEnforced)
        #expect(store.resendAttemptsRemaining == 3)
        #expect(isRateLimited(store.userMessage))

        store.resendCode()
        #expect(await client.requests.count == 1)
    }

    @Test("A Keychain challenge write failure cannot block code entry")
    @MainActor
    func challengeWriteFailureStillAdvancesToCodeEntry() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"status":"code_sent","ttl":300}"#),
        ])
        let vault = ChallengePersistenceFailingVault(failOnSave: true)
        let repository = AuthRepository(
            remote: LiveAuthRemoteAPI(client: client),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let store = AuthStore(repository: repository)

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .email(.signIn))

        store.email = " USER@Example.COM "
        store.submitEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        let challenge = PendingAuthChallenge(
            email: "user@example.com",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 1_300)
        )
        #expect(store.route == .code(challenge))
        #expect(store.successNotice == .codeSent)
        #expect(store.userMessage == nil)
        #expect(await vault.challengeSaveAttempts == 1)
        #expect(try await vault.pendingChallenge() == nil)
    }

    @Test("A Keychain challenge delete failure cannot trap code entry")
    @MainActor
    func challengeDeleteFailureStillAllowsChangingEmail() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"status":"code_sent","ttl":300}"#),
        ])
        let vault = ChallengePersistenceFailingVault(failOnDelete: true)
        let repository = AuthRepository(
            remote: LiveAuthRemoteAPI(client: client),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let store = AuthStore(repository: repository)

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.email = "user@example.test"
        store.submitEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard case .code = store.route else {
            Issue.record("Expected code entry before changing email")
            return
        }

        store.changeEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.userMessage == nil)
        #expect(await vault.challengeDeleteAttempts == 1)
    }

    @Test("A Keychain challenge delete failure cannot block verification")
    func challengeDeleteFailureStillAllowsVerification() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 1_300)
        )
        let vault = ChallengePersistenceFailingVault(
            pendingChallenge: challenge,
            failOnDelete: true
        )
        let repository = AuthRepository(
            remote: AuthRemoteStub(),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        #expect(
            outcome == .authenticated(
                UserProfile(
                    userID: UserID("user-1"),
                    email: "user@example.test",
                    username: "nexus_user",
                    displayName: "Nexus User"
                )
            )
        )
        #expect(await vault.challengeDeleteAttempts == 1)
        #expect(try await vault.activeCredential() != nil)
    }

    @Test("A stale pending-profile delete cannot discard accepted login")
    func pendingProfileCleanupFailurePreservesAcceptedLogin() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 1_300)
        )
        let vault = ChallengePersistenceFailingVault(
            pendingChallenge: challenge,
            failOnPendingProfileDelete: true
        )
        let remote = AuthRemoteStub()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        #expect(outcome == .authenticated(remote.profile))
        #expect(await vault.pendingProfileDeleteAttempts == 1)
        #expect(
            try await vault.tokenPair(for: AccountID("user-1"))
                == TokenPair(
                    accessToken: "access",
                    refreshToken: "refresh"
                )
        )
    }

    @Test("Send-code encodes login and registration modes exactly")
    func sendCodeEncodesMode() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"status":"code_sent","ttl":300}"#),
            authJSON(200, #"{"status":"code_sent","ttl":300}"#),
        ])
        let api = LiveAuthRemoteAPI(client: client)

        _ = try await api.sendCode(
            email: "existing@example.test",
            mode: .signIn
        )
        _ = try await api.sendCode(
            email: "new@example.test",
            mode: .registration
        )

        let requests = await client.requests
        #expect(requests.count == 2)
        #expect(try authObject(requests[0])["is_login"] as? Bool == true)
        #expect(try authObject(requests[1])["is_login"] as? Bool == false)
    }

    @Test("Registration stays private until verify rejects an existing email")
    @MainActor
    func existingRegistrationIsRejected() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"status":"code_sent","ttl":300}"#),
            authJSON(
                409,
                #"{"detail":"Аккаунт с таким email уже существует. Войдите в аккаунт."}"#
            ),
        ])
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: LiveAuthRemoteAPI(client: client),
            vault: vault
        )
        let store = AuthStore(repository: repository)

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.chooseMode(.registration)
        store.email = "existing@example.test"
        store.submitEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        let challenge = try #require({
            if case let .code(challenge) = store.route { return challenge }
            return nil
        }())
        #expect(store.userMessage == nil)
        #expect(store.successNotice == .codeSent)
        #expect(await vault.pendingChallenge() == challenge)

        store.code = "123456"
        store.submitCode()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .code(challenge))
        #expect(store.userMessage == .emailAlreadyRegistered)
        #expect(store.suggestedEmailMode == .signIn)
        #expect(store.successNotice == nil)
        #expect(await vault.pendingChallenge() == challenge)
        let requests = await client.requests
        #expect(requests.map(\.path) == ["/send-code", "/verify-code"])
        #expect(try authObject(requests[0])["is_login"] as? Bool == false)

        store.chooseMode(.signIn)
        #expect(store.route == .email(.signIn))
        #expect(store.email == "existing@example.test")
        #expect(store.userMessage == nil)
        #expect(store.suggestedEmailMode == nil)
    }

    @Test("Changing email removes the durable code challenge")
    @MainActor
    func changingEmailClearsChallenge() async throws {
        let client = RecordingAuthHTTPClient(responses: [
            authJSON(200, #"{"message":"Code sent"}"#),
        ])
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: LiveAuthRemoteAPI(client: client),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let store = AuthStore(repository: repository)

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.email = "user@example.test"
        store.submitEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await vault.pendingChallenge() != nil)

        store.changeEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.successNotice == nil)
        #expect(await vault.pendingChallenge() == nil)
        #expect(await repository.bootstrap() == .signedOut)
    }

    @Test("Restored code challenge does not show a fresh-send notice")
    @MainActor
    func restoredChallengeHasNoSuccessToast() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let vault = InMemoryCredentialVault(pendingChallenge: challenge)
        let repository = AuthRepository(
            remote: AuthRemoteStub(),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000))
        )
        let store = AuthStore(repository: repository)

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .code(challenge))
        #expect(store.successNotice == nil)
    }

    @Test("Existing-user verify can defer an omitted ID to users-me")
    func existingVerificationAllowsDeferredUserID() async throws {
        let api = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(
                    200,
                    #"{"is_new":false,"access_token":"access","refresh_token":"refresh"}"#
                ),
            ])
        )

        let result = try await api.verifyCode(
            email: "user@example.test",
            code: "123456",
            deviceName: "Test iPhone",
            deviceType: "ios"
        )

        #expect(result.isNewUser == false)
        #expect(result.userID == nil)
        #expect(result.tokenPair == TokenPair(
            accessToken: "access",
            refreshToken: "refresh"
        ))
    }

    @Test("Profile setup can safely restart registration")
    @MainActor
    func profileSetupCanRestart() async throws {
        let pending = PendingProfileCredential(
            temporaryToken: "temporary",
            userID: UserID("new-user"),
            email: "new@example.test",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let vault = InMemoryCredentialVault(
            pendingProfileCredential: pending
        )
        let store = AuthStore(repository: AuthRepository(
            remote: AuthRemoteStub(),
            vault: vault
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .profileSetup(userID: UserID("new-user")))

        store.username = "unfinished"
        store.displayName = "Unfinished"
        store.restartRegistration()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.registration))
        #expect(store.username.isEmpty)
        #expect(store.displayName.isEmpty)
        #expect(await vault.pendingProfileCredential() == nil)
    }

    @Test("Registration verify accepts handoff temp token before user ID exists")
    func registrationVerificationDefersUserIDToSetProfile() async throws {
        let api = LiveAuthRemoteAPI(
            client: RecordingAuthHTTPClient(responses: [
                authJSON(
                    200,
                    #"{"is_new":true,"temp_token":"temporary"}"#
                ),
            ])
        )

        let result = try await api.verifyCode(
            email: "new@example.test",
            code: "123456",
            deviceName: "Test iPhone",
            deviceType: "ios"
        )

        #expect(result.isNewUser)
        #expect(result.userID == nil)
        #expect(result.temporaryToken == "temporary")
    }

    @Test("Auth rate limits become a visible local resend cooldown")
    @MainActor
    func rateLimitCooldownPreventsRepeatedRequests() async throws {
        let remote = RateLimitedAuthRemoteStub()
        let repository = AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault()
        )
        let store = AuthStore(repository: repository)
        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .email(.signIn))

        store.email = "user@example.test"
        store.submitEmail()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.sendCodeCooldownSeconds > 0)
        #expect(isRateLimited(store.userMessage))
        store.submitEmail()
        #expect(await remote.sendCodeCalls == 1)
        store.finishConfirmedAccountDeletion()
        #expect(store.sendCodeCooldownSeconds == 0)
    }

    @Test("Verify rate limit preserves code and blocks duplicate submissions")
    @MainActor
    func verifyRateLimitPreservesChallenge() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let remote = VerifyRateLimitedAuthRemoteStub()
        let repository = AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let store = AuthStore(repository: repository)
        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .code(challenge))

        store.code = "123456"
        store.submitCode()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .code(challenge))
        #expect(store.code == "123456")
        #expect(store.verificationCooldownSeconds > 0)
        #expect(store.sendCodeCooldownSeconds > 0)
        #expect(isRateLimited(store.userMessage))
        store.submitCode()
        #expect(await remote.verifyCodeCalls == 1)
        store.code = "654321"
        store.codeInputDidChange()
        #expect(isRateLimited(store.userMessage))
        store.finishConfirmedAccountDeletion()
        #expect(store.verificationCooldownSeconds == 0)
    }

    @Test("Editing a rejected code clears only the stale input error")
    @MainActor
    func editingCodeClearsStaleError() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let store = AuthStore(repository: AuthRepository(
            remote: AuthRemoteStub(),
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000))
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }

        store.code = "invalid"
        store.submitCode()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.userMessage == .invalidCode)

        store.code = "１２３ ٤٥٦"
        store.codeInputDidChange()
        #expect(store.userMessage == nil)
        #expect(store.canSubmitCode)
    }

    @Test("Profile rate limit preserves registration fields and blocks duplicates")
    @MainActor
    func profileRateLimitPreservesInputs() async throws {
        let pending = PendingProfileCredential(
            temporaryToken: "temporary",
            userID: UserID("new-user"),
            email: "new@example.test",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let remote = RateLimitedAuthRemoteStub()
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault(
                pendingProfileCredential: pending
            )
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .profileSetup(userID: UserID("new-user")))

        store.username = "new_user"
        store.displayName = "New User"
        store.submitProfile()
        for _ in 0..<100 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect((29...30).contains(store.verificationCooldownSeconds))
        #expect(store.username == "new_user")
        #expect(store.displayName == "New User")
        #expect(await remote.completeProfileCalls == 1)
        store.submitProfile()
        #expect(await remote.completeProfileCalls == 1)
    }

    @Test("A transient post-verify 401 retries hydration, never the OTP")
    func acceptedCodeRetriesOnlyProfileHydration() async throws {
        let remote = ConsistencyRaceHydrationAuthRemoteStub()
        let sleep = DurationRecorder()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await sleep.record(duration)
            }
        )
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        #expect(outcome == .authenticated(remote.profile))
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await sleep.durations == [.milliseconds(800)])
        #expect(await vault.activeCredential() != nil)
    }

    @Test("AuthStore reaches authenticated route after the known post-verify 401")
    @MainActor
    func authStoreCompletesAfterConsistencyRace() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let remote = ConsistencyRaceHydrationAuthRemoteStub()
        let sleep = DurationRecorder()
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await sleep.record(duration)
            }
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .code(challenge))

        store.code = "123456"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .authenticated(remote.profile))
        #expect(store.userMessage == nil)
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await sleep.durations == [.milliseconds(800)])
    }

    @Test("Repeated post-verify 401 keeps the accepted OTP session")
    func repeatedPostVerify401UsesAcceptedSession() async throws {
        let remote = RejectedHydrationAuthRemoteStub()
        let vault = InMemoryCredentialVault()
        let sleep = DurationRecorder()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await sleep.record(duration)
            }
        )
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        #expect(outcome == .authenticated(UserProfile(
            userID: UserID("rejected-user"),
            email: "user@example.test",
            username: "",
            displayName: ""
        )))
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await sleep.durations == [.milliseconds(800)])
        #expect(await vault.activeCredential() != nil)
    }

    @Test("Profile hydration rate limit does not hold accepted login in foreground")
    func hydrationRateLimitUsesVerifiedIdentityWithoutSleeping() async throws {
        let remote = RateLimitedHydrationAuthRemoteStub()
        let sleep = DurationRecorder()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await sleep.record(duration)
            }
        )
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        #expect(
            outcome == .authenticated(UserProfile(
                userID: UserID("rate-limited-user"),
                email: "user@example.test",
                username: "",
                displayName: ""
            ))
        )
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 1)
        #expect(await sleep.durations.isEmpty)
        #expect(await vault.activeCredential() != nil)
    }

    @Test("A post-verification 404 never returns to the consumed OTP")
    func hydrationNotFoundKeepsAcceptedSession() async throws {
        let remote = HydrationFailingAuthRemoteStub(error: .notFound)
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        #expect(outcome == .authenticated(UserProfile(
            userID: UserID("hydrating-user"),
            email: "user@example.test",
            username: "",
            displayName: ""
        )))
        #expect(await vault.activeCredential() != nil)
        #expect(await vault.pendingChallenge() == nil)
    }

    @Test("Registration also survives the known first profile-hydration 401")
    func registrationRetriesProfileHydrationOnce() async throws {
        let remote = RegistrationConsistencyRaceRemoteStub()
        let sleep = DurationRecorder()
        let vault = InMemoryCredentialVault(
            pendingProfileCredential: PendingProfileCredential(
                temporaryToken: "registration-secret",
                userID: UserID("new-user"),
                email: "new@example.test",
                createdAt: Date(timeIntervalSince1970: 1_000)
            )
        )
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await sleep.record(duration)
            }
        )

        let profile = try await repository.completeProfile(
            username: "new_user",
            displayName: "New User"
        )

        #expect(profile == .authenticated(remote.profile))
        #expect(await remote.completeProfileCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await sleep.durations == [.milliseconds(800)])
        #expect(await vault.pendingProfileCredential() == nil)
        #expect(await vault.activeAccountID() == AccountID("new-user"))
    }

    @Test("One deadline bounds both post-OTP hydration attempts")
    func postOTPProfileHydrationUsesOneOverallDeadline() async throws {
        let remote = DeadlineBoundedHydrationAuthRemoteStub(
            verificationUserID: UserID("deadline-user")
        )
        let retrySleep = DurationRecorder()
        let deadline = ControlledBootstrapSleep()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await retrySleep.record(duration)
            },
            postVerificationDeadlineSleep: { duration in
                try await deadline.wait(for: duration)
            }
        )
        let challenge = PendingAuthChallenge(
            email: "deadline@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        let verification = Task {
            try await repository.verifyCode(
                challenge: challenge,
                code: "123456"
            )
        }
        for _ in 0..<1_000 {
            if await remote.secondHydrationStarted,
               await deadline.hasStarted {
                break
            }
            await Task.yield()
        }

        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await retrySleep.durations == [.milliseconds(800)])
        #expect(await deadline.requestCount == 1)
        #expect(
            await deadline.requestedDuration
                == AuthRepository.defaultPostVerificationHydrationDeadline
        )

        await deadline.expire()
        let outcome = try await verification.value

        #expect(outcome == .authenticated(UserProfile(
            userID: UserID("deadline-user"),
            email: "deadline@example.test",
            username: "",
            displayName: ""
        )))
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await vault.activeCredential() != nil)
        #expect(await vault.pendingChallenge() == nil)
    }

    @Test("One deadline bounds post-profile hydration without replaying setup")
    func postProfileHydrationUsesOneOverallDeadline() async throws {
        let remote = DeadlineBoundedHydrationAuthRemoteStub(
            verificationUserID: nil
        )
        let retrySleep = DurationRecorder()
        let deadline = ControlledBootstrapSleep()
        let vault = InMemoryCredentialVault(
            pendingProfileCredential: PendingProfileCredential(
                temporaryToken: "registration-secret",
                userID: nil,
                email: "new@example.test",
                createdAt: Date(timeIntervalSince1970: 1_000)
            )
        )
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await retrySleep.record(duration)
            },
            postVerificationDeadlineSleep: { duration in
                try await deadline.wait(for: duration)
            }
        )

        let completion = Task {
            try await repository.completeProfile(
                username: "new_user",
                displayName: "New User"
            )
        }
        for _ in 0..<1_000 {
            if await remote.secondHydrationStarted,
               await deadline.hasStarted {
                break
            }
            await Task.yield()
        }

        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await retrySleep.durations == [.milliseconds(800)])
        #expect(await deadline.requestCount == 1)
        #expect(
            await deadline.requestedDuration
                == AuthRepository.defaultPostVerificationHydrationDeadline
        )

        await deadline.expire()
        #expect(try await completion.value == .sessionRecovery)
        #expect(await remote.completeProfileCalls == 1)
        #expect(await vault.pendingProfileCredential() == nil)
        #expect(await vault.activeCredential() != nil)
    }

    @Test("Existing login safely resolves a missing verify user ID from users-me")
    func existingLoginHydratesMissingVerifyIdentity() async throws {
        let remote = MissingIdentityConsistencyRaceRemoteStub()
        let sleep = DurationRecorder()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity(),
            verificationRetrySleep: { duration in
                await sleep.record(duration)
            }
        )
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        let outcome = try await repository.verifyCode(
            challenge: challenge,
            code: "123456"
        )

        #expect(outcome == .authenticated(remote.profile))
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await sleep.durations == [.milliseconds(800)])
        #expect(await vault.activeAccountID() == AccountID("resolved-user"))
        #expect(await vault.accounts().map(\.accountID) == [
            AccountID("resolved-user"),
        ])
        #expect(
            await vault.tokenPair(for: AccountID("resolved-user"))
                == TokenPair(
                    accessToken: "resolved-access",
                    refreshToken: "resolved-refresh"
                )
        )
    }

    @Test("Registration resolves user ID at set-profile and accepts temp token alias")
    func registrationResolvesIdentityAtProfileCommit() async throws {
        let remote = DeferredRegistrationIdentityRemoteStub()
        let vault = InMemoryCredentialVault()
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )
        let challenge = PendingAuthChallenge(
            email: "new@example.test",
            mode: .registration,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )

        #expect(
            try await repository.verifyCode(
                challenge: challenge,
                code: "123456"
            ) == .profileSetup(userID: nil)
        )
        let pending = try #require(await vault.pendingProfileCredential())
        #expect(pending.userID == nil)
        #expect(
            await repository.bootstrap()
                == .profileSetup(
                    userID: nil,
                    email: "new@example.test"
                )
        )

        let profile = try await repository.completeProfile(
            username: "new_user",
            displayName: "New User"
        )

        #expect(
            profile == .authenticated(UserProfile(
                userID: UserID("new-user"),
                email: "new@example.test",
                username: "new_user",
                displayName: "New User"
            ))
        )
        #expect(await vault.pendingProfileCredential() == nil)
        #expect(await vault.activeAccountID() == AccountID("new-user"))
        #expect(
            await vault.tokenPair(for: AccountID("new-user"))
                == TokenPair(
                    accessToken: "new-access",
                    refreshToken: "new-refresh"
                )
        )
    }

    @Test("AuthStore advances to profile setup when registration verify has no user ID")
    @MainActor
    func authStoreAcceptsHandoffRegistrationVerification() async throws {
        let challenge = PendingAuthChallenge(
            email: "new@example.test",
            mode: .registration,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let store = AuthStore(repository: AuthRepository(
            remote: DeferredRegistrationIdentityRemoteStub(),
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .code(challenge))

        store.code = "123456"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .profileSetup(userID: nil))
        #expect(store.userMessage == nil)
    }

    @Test("Accepted OTP without an immediate user ID never returns to code entry")
    @MainActor
    func acceptedSessionRecoversWithoutReplayingOTP() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let remote = DeferredAcceptedSessionRemoteStub()
        let vault = InMemoryCredentialVault(pendingChallenge: challenge)
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .code(challenge))

        store.code = "１２３ ٤٥٦"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .sessionRecovery)
        #expect(store.code.isEmpty)
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await vault.pendingChallenge() == nil)
        #expect(await vault.activeCredential() != nil)

        store.retrySessionRecovery()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .authenticated(remote.profile))
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 2)
        #expect(await vault.activeAccountID() == AccountID("resolved-user"))
    }

    @Test("A consumed OTP is cleared when protected credential storage fails")
    @MainActor
    func acceptedCodeStorageFailureCannotInviteOTPReplay() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let vault = ChallengePersistenceFailingVault(
            pendingChallenge: challenge,
            failOnCredentialSave: true
        )
        let store = AuthStore(repository: AuthRepository(
            remote: AuthRemoteStub(),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .code(challenge))

        store.code = "123456"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.code.isEmpty)
        #expect(store.userMessage == .acceptedCodeStorageFailed)
        #expect(await vault.credentialSaveAttempts == 1)
        #expect(try await vault.pendingChallenge() == nil)
        #expect(try await vault.activeCredential() == nil)

        store.code = "654321"
        store.submitCode()
        await Task.yield()
        #expect(await vault.credentialSaveAttempts == 1)
    }

    @Test("Malformed post-verify profile never revives consumed code entry")
    @MainActor
    func malformedAcceptedLoginLeavesConsumedCodeRoute() async throws {
        let challenge = PendingAuthChallenge(
            email: "accepted@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let remote = AcceptedHydrationFailureAuthRemoteStub(
            failure: .malformed
        )
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: InMemoryCredentialVault(pendingChallenge: challenge),
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .code(challenge))

        store.code = "123456"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.code.isEmpty)
        #expect(store.route == .authenticated(UserProfile(
            userID: UserID("accepted-user"),
            email: "accepted@example.test",
            username: "",
            displayName: ""
        )))
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 1)
    }

    @Test("Malformed accepted verify acknowledgement exits code entry")
    @MainActor
    func malformedVerifyAcknowledgementNeverReturnsToCode() async throws {
        let challenge = PendingAuthChallenge(
            email: "accepted@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let remote = AcceptedHydrationFailureAuthRemoteStub(
            failure: .malformedAcknowledgement
        )
        let vault = InMemoryCredentialVault(pendingChallenge: challenge)
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.code = "123456"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.code.isEmpty)
        #expect(store.userMessage == .unsupportedResponse)
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 0)
        #expect(await vault.pendingChallenge() == nil)
        #expect(await vault.activeCredential() == nil)
    }

    @Test("Late profile-cache storage fault recovers accepted login")
    @MainActor
    func acceptedLoginMetadataStorageFaultNeverReturnsToCode() async throws {
        let challenge = PendingAuthChallenge(
            email: "user@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let vault = ChallengePersistenceFailingVault(
            pendingChallenge: challenge,
            failOnAccountSave: true
        )
        let store = AuthStore(repository: AuthRepository(
            remote: AuthRemoteStub(),
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.code = "123456"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .sessionRecovery)
        #expect(store.code.isEmpty)
        #expect(await vault.accountSaveAttempts == 2)
        #expect(try await vault.pendingChallenge() == nil)
        #expect(try await vault.activeCredential() != nil)
    }

    @Test("Credential rejection after accepted login exits code entry")
    @MainActor
    func rejectedAcceptedLoginNeverReturnsToCode() async throws {
        let challenge = PendingAuthChallenge(
            email: "accepted@example.test",
            mode: .signIn,
            expiresAt: Date(timeIntervalSince1970: 2_000)
        )
        let remote = AcceptedHydrationFailureAuthRemoteStub(
            failure: .credentialRejected
        )
        let vault = InMemoryCredentialVault(pendingChallenge: challenge)
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.code = "123456"
        store.submitCode()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.code.isEmpty)
        #expect(store.userMessage == .sessionExpired)
        #expect(await remote.verifyCodeCalls == 1)
        #expect(await vault.activeCredential() == nil)
    }

    @Test("Accepted profile storage fault exits consumed profile setup")
    @MainActor
    func acceptedProfileStorageFaultNeverResubmitsTemporaryToken() async throws {
        let pending = PendingProfileCredential(
            temporaryToken: "registration-secret",
            userID: UserID("accepted-user"),
            email: "accepted@example.test",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let remote = AcceptedHydrationFailureAuthRemoteStub(failure: .malformed)
        let vault = ChallengePersistenceFailingVault(
            pendingProfileCredential: pending,
            failOnAccountSave: true
        )
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.route == .profileSetup(userID: pending.userID))
        store.username = "accepted_user"
        store.displayName = "Accepted User"
        store.submitProfile()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.username.isEmpty)
        #expect(store.displayName.isEmpty)
        #expect(store.userMessage == .profileCreatedRecovery)
        #expect(await remote.completeProfileCalls == 1)
        #expect(try await vault.pendingProfileCredential() == nil)

        store.username = "accepted_user"
        store.displayName = "Accepted User"
        store.submitProfile()
        await Task.yield()
        #expect(await remote.completeProfileCalls == 1)
    }

    @Test("Malformed profile hydration keeps accepted profile completion")
    @MainActor
    func malformedAcceptedProfileNeverReturnsToSetup() async throws {
        let pending = PendingProfileCredential(
            temporaryToken: "registration-secret",
            userID: UserID("accepted-user"),
            email: "accepted@example.test",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let remote = AcceptedHydrationFailureAuthRemoteStub(failure: .malformed)
        let vault = InMemoryCredentialVault(pendingProfileCredential: pending)
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.username = "accepted_user"
        store.displayName = "Accepted User"
        store.submitProfile()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .authenticated(UserProfile(
            userID: UserID("accepted-user"),
            email: "accepted@example.test",
            username: "accepted_user",
            displayName: "Accepted User"
        )))
        #expect(store.username.isEmpty)
        #expect(store.displayName.isEmpty)
        #expect(await remote.completeProfileCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 1)
        #expect(await vault.pendingProfileCredential() == nil)
    }

    @Test("Malformed accepted set-profile acknowledgement exits setup")
    @MainActor
    func malformedProfileAcknowledgementNeverReturnsToSetup() async throws {
        let pending = PendingProfileCredential(
            temporaryToken: "registration-secret",
            userID: UserID("accepted-user"),
            email: "accepted@example.test",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let remote = AcceptedHydrationFailureAuthRemoteStub(
            failure: .malformedAcknowledgement
        )
        let vault = InMemoryCredentialVault(pendingProfileCredential: pending)
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.username = "accepted_user"
        store.displayName = "Accepted User"
        store.submitProfile()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.username.isEmpty)
        #expect(store.displayName.isEmpty)
        #expect(store.userMessage == .unsupportedResponse)
        #expect(await remote.completeProfileCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 0)
        #expect(await vault.pendingProfileCredential() == nil)
        #expect(await vault.activeCredential() == nil)
    }

    @Test("Credential rejection after profile acceptance exits setup")
    @MainActor
    func rejectedAcceptedProfileNeverReturnsToSetup() async throws {
        let pending = PendingProfileCredential(
            temporaryToken: "registration-secret",
            userID: UserID("accepted-user"),
            email: "accepted@example.test",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let remote = AcceptedHydrationFailureAuthRemoteStub(
            failure: .credentialRejected
        )
        let vault = InMemoryCredentialVault(pendingProfileCredential: pending)
        let store = AuthStore(repository: AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        ))

        store.start()
        for _ in 0..<200 {
            guard store.route == .bootstrapping || store.isWorking else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.username = "accepted_user"
        store.displayName = "Accepted User"
        store.submitProfile()
        for _ in 0..<200 where store.isWorking {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(store.route == .email(.signIn))
        #expect(store.username.isEmpty)
        #expect(store.displayName.isEmpty)
        #expect(store.userMessage == .sessionExpired)
        #expect(await remote.completeProfileCalls == 1)
        #expect(await vault.activeCredential() == nil)
    }

    @Test("Registration resolves an omitted set-profile user ID through users-me")
    func registrationProfileHydratesIdentityWhenBothAcksOmitIt() async throws {
        let remote = RegistrationIdentityFromMeRemoteStub()
        let vault = InMemoryCredentialVault(
            pendingProfileCredential: PendingProfileCredential(
                temporaryToken: "registration-secret",
                userID: nil,
                email: "new@example.test",
                createdAt: Date(timeIntervalSince1970: 1_000)
            )
        )
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            clock: FixedNexusClock(now: Date(timeIntervalSince1970: 1_000)),
            device: TestDeviceIdentity()
        )

        let outcome = try await repository.completeProfile(
            username: "new_user",
            displayName: "New User"
        )

        #expect(outcome == .authenticated(remote.profile))
        #expect(await remote.completeProfileCalls == 1)
        #expect(await remote.loadCurrentUserCalls == 1)
        #expect(await vault.pendingProfileCredential() == nil)
        #expect(await vault.activeAccountID() == AccountID("new-user"))
        #expect(await vault.accounts().map(\.accountID) == [
            AccountID("new-user"),
        ])
    }
}

private struct TestDeviceIdentity: DeviceIdentity {
    let deviceName = "Test iPhone"
    let deviceType = "ios"
}

private struct CustomDeviceIdentity: DeviceIdentity {
    let deviceName: String
    let deviceType: String
}

private struct InvalidIdentifierAuthRemoteStub: AuthRemoteAPIProtocol {
    let userID: UserID

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        VerificationResult(
            isNewUser: false,
            userID: userID,
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "access",
                refreshToken: "refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw NexusError.invariantViolation("unused")
    }

    func logout() async throws {}
}

private actor DeviceMetadataAuthRemoteStub: AuthRemoteAPIProtocol {
    private(set) var receivedDeviceName = ""
    private(set) var receivedDeviceType = ""

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        receivedDeviceName = deviceName
        receivedDeviceType = deviceType
        return VerificationResult(
            isNewUser: true,
            userID: nil,
            temporaryToken: "temporary",
            tokenPair: nil
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw NexusError.invariantViolation("unused")
    }

    func logout() async throws {}
}

private enum ChallengePersistenceTestError: Error {
    case unavailable
}

/// Fault-injection vault used to prove that optional auth-challenge recovery
/// state cannot override an already successful backend operation. Credential
/// and pending-profile writes still delegate normally and remain mandatory.
private actor ChallengePersistenceFailingVault: CredentialVault {
    private let storage: InMemoryCredentialVault
    private let failOnSave: Bool
    private let failOnDelete: Bool
    private let failOnPendingProfileDelete: Bool
    private let failOnCredentialSave: Bool
    private let failOnAccountSave: Bool
    private let failOnActiveCredentialRead: Bool
    private let failOnPendingProfileRead: Bool
    private let failOnPendingChallengeRead: Bool
    private let failOnRepair: Bool
    private(set) var challengeSaveAttempts = 0
    private(set) var challengeDeleteAttempts = 0
    private(set) var pendingProfileDeleteAttempts = 0
    private(set) var credentialSaveAttempts = 0
    private(set) var accountSaveAttempts = 0
    private(set) var repairAttempts = 0

    init(
        pendingChallenge: PendingAuthChallenge? = nil,
        pendingProfileCredential: PendingProfileCredential? = nil,
        failOnSave: Bool = false,
        failOnDelete: Bool = false,
        failOnPendingProfileDelete: Bool = false,
        failOnCredentialSave: Bool = false,
        failOnAccountSave: Bool = false,
        failOnActiveCredentialRead: Bool = false,
        failOnPendingProfileRead: Bool = false,
        failOnPendingChallengeRead: Bool = false,
        failOnRepair: Bool = false
    ) {
        storage = InMemoryCredentialVault(
            pendingChallenge: pendingChallenge,
            pendingProfileCredential: pendingProfileCredential
        )
        self.failOnSave = failOnSave
        self.failOnDelete = failOnDelete
        self.failOnPendingProfileDelete = failOnPendingProfileDelete
        self.failOnCredentialSave = failOnCredentialSave
        self.failOnAccountSave = failOnAccountSave
        self.failOnActiveCredentialRead = failOnActiveCredentialRead
        self.failOnPendingProfileRead = failOnPendingProfileRead
        self.failOnPendingChallengeRead = failOnPendingChallengeRead
        self.failOnRepair = failOnRepair
    }

    func repairInvalidNativeAccountState() async throws
        -> NativeCredentialRepairReport
    {
        repairAttempts += 1
        guard !failOnRepair else {
            throw ChallengePersistenceTestError.unavailable
        }
        return await storage.repairInvalidNativeAccountState()
    }

    func accounts() async throws -> [StoredAccount] {
        await storage.accounts()
    }

    func activeAccountID() async throws -> AccountID? {
        await storage.activeAccountID()
    }

    func setActiveAccountID(_ accountID: AccountID?) async throws {
        await storage.setActiveAccountID(accountID)
    }

    func tokenPair(for accountID: AccountID) async throws -> TokenPair? {
        await storage.tokenPair(for: accountID)
    }

    func activeCredential() async throws -> ActiveCredential? {
        guard !failOnActiveCredentialRead else {
            throw ChallengePersistenceTestError.unavailable
        }
        return await storage.activeCredential()
    }

    func save(
        _ tokenPair: TokenPair,
        for accountID: AccountID
    ) async throws {
        credentialSaveAttempts += 1
        guard !failOnCredentialSave else {
            throw ChallengePersistenceTestError.unavailable
        }
        await storage.save(tokenPair, for: accountID)
    }

    func replaceTokenPairIfActive(
        _ tokenPair: TokenPair,
        accountID: AccountID,
        expectedRefreshToken: String
    ) async throws -> Bool {
        await storage.replaceTokenPairIfActive(
            tokenPair,
            accountID: accountID,
            expectedRefreshToken: expectedRefreshToken
        )
    }

    func commitProfileIfActive(
        _ account: StoredAccount,
        replacing oldID: AccountID,
        expectedRefreshToken: String
    ) async throws -> Bool {
        accountSaveAttempts += 1
        guard !failOnAccountSave else {
            throw ChallengePersistenceTestError.unavailable
        }
        return await storage.commitProfileIfActive(
            account,
            replacing: oldID,
            expectedRefreshToken: expectedRefreshToken
        )
    }

    func invalidateActiveCredentialIfCurrent(
        accountID: AccountID,
        expectedRefreshToken: String
    ) async throws -> Bool {
        await storage.invalidateActiveCredentialIfCurrent(
            accountID: accountID,
            expectedRefreshToken: expectedRefreshToken
        )
    }

    func save(_ account: StoredAccount) async throws {
        accountSaveAttempts += 1
        guard !failOnAccountSave else {
            throw ChallengePersistenceTestError.unavailable
        }
        await storage.save(account)
    }

    func removeAccount(_ accountID: AccountID) async throws {
        await storage.removeAccount(accountID)
    }

    func pendingChallenge() async throws -> PendingAuthChallenge? {
        guard !failOnPendingChallengeRead else {
            throw ChallengePersistenceTestError.unavailable
        }
        return await storage.pendingChallenge()
    }

    func savePendingChallenge(
        _ challenge: PendingAuthChallenge?
    ) async throws {
        if let challenge {
            challengeSaveAttempts += 1
            guard !failOnSave else {
                throw ChallengePersistenceTestError.unavailable
            }
            await storage.savePendingChallenge(challenge)
        } else {
            challengeDeleteAttempts += 1
            guard !failOnDelete else {
                throw ChallengePersistenceTestError.unavailable
            }
            await storage.savePendingChallenge(nil)
        }
    }

    func pendingProfileCredential() async throws -> PendingProfileCredential? {
        guard !failOnPendingProfileRead else {
            throw ChallengePersistenceTestError.unavailable
        }
        return await storage.pendingProfileCredential()
    }

    func savePendingProfileCredential(
        _ credential: PendingProfileCredential?
    ) async throws {
        if credential == nil {
            pendingProfileDeleteAttempts += 1
            guard !failOnPendingProfileDelete else {
                throw ChallengePersistenceTestError.unavailable
            }
        }
        await storage.savePendingProfileCredential(credential)
    }
}

private actor AuthRemoteStub: AuthRemoteAPIProtocol {
    let profile = UserProfile(
        userID: UserID("user-1"),
        email: "user@example.test",
        username: "nexus_user",
        displayName: "Nexus User"
    )
    private let suspendsLogout: Bool
    private var logoutStarted = false
    private var logoutContinuation: CheckedContinuation<Void, Never>?
    private var logoutStartWaiters: [CheckedContinuation<Void, Never>] = []

    init(suspendsLogout: Bool = false) {
        self.suspendsLogout = suspendsLogout
    }

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        .seconds(300)
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        VerificationResult(
            isNewUser: false,
            userID: profile.userID,
            temporaryToken: nil,
            tokenPair: TokenPair(accessToken: "access", refreshToken: "refresh")
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        ProfileCompletionResult(
            tokenPair: TokenPair(accessToken: "access", refreshToken: "refresh")
        )
    }

    func loadCurrentUser() async throws -> UserProfile { profile }
    func logout() async throws {
        guard suspendsLogout else { return }
        logoutStarted = true
        let waiters = logoutStartWaiters
        logoutStartWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        await withCheckedContinuation { continuation in
            logoutContinuation = continuation
        }
    }

    func waitForLogoutStart() async {
        if logoutStarted { return }
        await withCheckedContinuation { continuation in
            logoutStartWaiters.append(continuation)
        }
    }

    func resumeLogout() {
        logoutContinuation?.resume()
        logoutContinuation = nil
    }
}

private actor RegistrationRemoteStub: AuthRemoteAPIProtocol {
    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        .seconds(300)
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        VerificationResult(
            isNewUser: true,
            userID: UserID("new-user"),
            temporaryToken: "registration-secret",
            tokenPair: nil
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        ProfileCompletionResult(
            tokenPair: TokenPair(
                accessToken: "new-access",
                refreshToken: "new-refresh"
            )
        )
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw NexusError.transport
    }

    func logout() async throws {}
}

private actor HydrationFailingAuthRemoteStub: AuthRemoteAPIProtocol {
    private let error: NexusError

    init(error: NexusError = .transport) {
        self.error = error
    }

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        .seconds(300)
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        VerificationResult(
            isNewUser: false,
            userID: UserID("hydrating-user"),
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "hydrating-access",
                refreshToken: "hydrating-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw error
    }

    func logout() async throws {}
}

private struct RotatingBootstrapAuthRemote: AuthRemoteAPIProtocol {
    let vault: InMemoryCredentialVault
    let accountID: AccountID
    let rotatedPair: TokenPair
    let profile = UserProfile(
        userID: UserID("user-1"),
        email: "user@example.test",
        username: "nexus_user",
        displayName: "Nexus User"
    )

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        await vault.save(rotatedPair, for: accountID)
        return profile
    }

    func logout() async throws {}
}

private struct InvalidatingBootstrapAuthRemote: AuthRemoteAPIProtocol {
    let vault: InMemoryCredentialVault
    let accountID: AccountID
    let expectedRefreshToken: String
    let profile = UserProfile(
        userID: UserID("user-1"),
        email: "user@example.test",
        username: "nexus_user",
        displayName: "Nexus User"
    )

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        let invalidated = await vault.invalidateActiveCredentialIfCurrent(
            accountID: accountID,
            expectedRefreshToken: expectedRefreshToken
        )
        guard invalidated else {
            throw NexusError.invariantViolation(
                "fixture credential was not current"
            )
        }
        return profile
    }

    func logout() async throws {}
}

private actor ControlledBootstrapSleep {
    private var continuation: CheckedContinuation<Void, any Error>?
    private(set) var requestedDuration: Duration?
    private(set) var requestCount = 0

    var hasStarted: Bool { continuation != nil }

    func wait(for duration: Duration) async throws {
        requestCount += 1
        requestedDuration = duration
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func expire() {
        continuation?.resume()
        continuation = nil
    }
}

private actor BootstrapCredentialCallbackProbe {
    private(set) var accountIDs: [AccountID] = []

    func record(_ accountID: AccountID) {
        accountIDs.append(accountID)
    }
}

private actor BootstrapCredentialOrderingRemote: AuthRemoteAPIProtocol {
    let profile = UserProfile(
        userID: UserID("prefetch-user"),
        email: "prefetch@example.test",
        username: "prefetch_user",
        displayName: "Prefetch User"
    )
    private let probe: BootstrapCredentialCallbackProbe
    private(set) var hydrationObservedCallback = false

    init(probe: BootstrapCredentialCallbackProbe) {
        self.probe = probe
    }

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        hydrationObservedCallback = await probe.accountIDs == [
            AccountID(profile.userID.rawValue),
        ]
        return profile
    }

    func logout() async throws {}
}

private actor DeadlineBoundedHydrationAuthRemoteStub:
    AuthRemoteAPIProtocol
{
    private let verificationUserID: UserID?
    private(set) var verifyCodeCalls = 0
    private(set) var completeProfileCalls = 0
    private(set) var loadCurrentUserCalls = 0
    private(set) var secondHydrationStarted = false

    init(verificationUserID: UserID?) {
        self.verificationUserID = verificationUserID
    }

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        return VerificationResult(
            isNewUser: false,
            userID: verificationUserID,
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "deadline-access",
                refreshToken: "deadline-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        completeProfileCalls += 1
        return ProfileCompletionResult(
            tokenPair: TokenPair(
                accessToken: "deadline-access",
                refreshToken: "deadline-refresh"
            ),
            userID: nil
        )
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        if loadCurrentUserCalls == 1 {
            throw NexusError.unauthenticated
        }
        secondHydrationStarted = true
        try await Task.sleep(for: .seconds(3_600))
        throw NexusError.invariantViolation("unreachable")
    }

    func logout() async throws {}
}

private actor DeferredBootstrapAuthRemote: AuthRemoteAPIProtocol {
    private var continuation: CheckedContinuation<UserProfile, any Error>?
    private(set) var hasStarted = false
    private(set) var hasCompleted = false

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        hasStarted = true
        let profile = try await withCheckedThrowingContinuation {
            continuation in
            self.continuation = continuation
        }
        hasCompleted = true
        return profile
    }

    func resolve(with profile: UserProfile) {
        continuation?.resume(returning: profile)
        continuation = nil
    }

    func logout() async throws {}
}

private actor DeferredSendCodeAuthRemote: AuthRemoteAPIProtocol {
    private var sendContinuation:
        CheckedContinuation<Duration, any Error>?
    private var sendStarted = false
    private var sendStartWaiters: [CheckedContinuation<Void, Never>] = []

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        sendStarted = true
        let waiters = sendStartWaiters
        sendStartWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        return try await withCheckedThrowingContinuation { continuation in
            sendContinuation = continuation
        }
    }

    func waitForSendStart() async {
        if sendStarted { return }
        await withCheckedContinuation { continuation in
            sendStartWaiters.append(continuation)
        }
    }

    func succeedSend() {
        sendContinuation?.resume(returning: .seconds(300))
        sendContinuation = nil
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw NexusError.invariantViolation("unused")
    }

    func logout() async throws {}
}

private actor CancellationAwareHangingBootstrapRemote: AuthRemoteAPIProtocol {
    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        try await Task.sleep(for: .seconds(3_600))
        throw NexusError.invariantViolation("unreachable")
    }

    func logout() async throws {}
}

private struct RejectingBootstrapAuthRemote: AuthRemoteAPIProtocol {
    let error: NexusError

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile { throw error }
    func logout() async throws {}
}

private actor RateLimitedAuthRemoteStub: AuthRemoteAPIProtocol {
    private(set) var sendCodeCalls = 0
    private(set) var completeProfileCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        _ = email
        _ = mode
        sendCodeCalls += 1
        throw NexusError.rateLimited(retryAfter: .seconds(30))
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        _ = email
        _ = code
        _ = deviceName
        _ = deviceType
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        _ = temporaryToken
        _ = username
        _ = displayName
        _ = deviceName
        _ = deviceType
        completeProfileCalls += 1
        throw NexusError.rateLimited(retryAfter: .seconds(30))
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw NexusError.invariantViolation("unused")
    }

    func logout() async throws {}
}

private actor VerifyRateLimitedAuthRemoteStub: AuthRemoteAPIProtocol {
    private(set) var verifyCodeCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        throw NexusError.rateLimited(retryAfter: .seconds(30))
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw NexusError.invariantViolation("unused")
    }

    func logout() async throws {}
}

private actor ConsistencyRaceHydrationAuthRemoteStub: AuthRemoteAPIProtocol {
    let profile = UserProfile(
        userID: UserID("hydrated-user"),
        email: "user@example.test",
        username: "hydrated_user",
        displayName: "Hydrated User"
    )
    private(set) var verifyCodeCalls = 0
    private(set) var loadCurrentUserCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        return VerificationResult(
            isNewUser: false,
            userID: profile.userID,
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "hydrated-access",
                refreshToken: "hydrated-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        if loadCurrentUserCalls == 1 {
            throw NexusError.unauthenticated
        }
        return profile
    }

    func logout() async throws {}
}

private actor RejectedHydrationAuthRemoteStub: AuthRemoteAPIProtocol {
    private(set) var verifyCodeCalls = 0
    private(set) var loadCurrentUserCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        return VerificationResult(
            isNewUser: false,
            userID: UserID("rejected-user"),
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "rejected-access",
                refreshToken: "rejected-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        throw NexusError.unauthenticated
    }

    func logout() async throws {}
}

private enum AcceptedHydrationFailureMode: Sendable {
    case malformed
    case malformedAcknowledgement
    case credentialRejected
}

/// Returns a successful verify/set-profile acknowledgement, then fails only
/// the optional profile hydration that follows that irreversible boundary.
private actor AcceptedHydrationFailureAuthRemoteStub:
    AuthRemoteAPIProtocol
{
    let profile = UserProfile(
        userID: UserID("accepted-user"),
        email: "accepted@example.test",
        username: "accepted_user",
        displayName: "Accepted User"
    )
    private let failure: AcceptedHydrationFailureMode
    private(set) var verifyCodeCalls = 0
    private(set) var completeProfileCalls = 0
    private(set) var loadCurrentUserCalls = 0

    init(failure: AcceptedHydrationFailureMode) {
        self.failure = failure
    }

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        .seconds(300)
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        if case .malformedAcknowledgement = failure {
            throw AuthRemoteError.malformedResponse
        }
        return VerificationResult(
            isNewUser: false,
            userID: profile.userID,
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "accepted-access",
                refreshToken: "accepted-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        completeProfileCalls += 1
        if case .malformedAcknowledgement = failure {
            throw AuthRemoteError.malformedResponse
        }
        return ProfileCompletionResult(
            tokenPair: TokenPair(
                accessToken: "accepted-access",
                refreshToken: "accepted-refresh"
            ),
            userID: profile.userID
        )
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        switch failure {
        case .malformed:
            throw AuthRemoteError.malformedResponse
        case .malformedAcknowledgement:
            throw NexusError.invariantViolation("unused")
        case .credentialRejected:
            throw NexusError.forbidden
        }
    }

    func logout() async throws {}
}

private actor RateLimitedHydrationAuthRemoteStub: AuthRemoteAPIProtocol {
    private(set) var verifyCodeCalls = 0
    private(set) var loadCurrentUserCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        return VerificationResult(
            isNewUser: false,
            userID: UserID("rate-limited-user"),
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "rate-limited-access",
                refreshToken: "rate-limited-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        throw NexusError.rateLimited(retryAfter: .seconds(193))
    }

    func logout() async throws {}
}

private actor RegistrationConsistencyRaceRemoteStub: AuthRemoteAPIProtocol {
    let profile = UserProfile(
        userID: UserID("new-user"),
        email: "new@example.test",
        username: "new_user",
        displayName: "New User"
    )
    private(set) var completeProfileCalls = 0
    private(set) var loadCurrentUserCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        completeProfileCalls += 1
        return ProfileCompletionResult(tokenPair: TokenPair(
            accessToken: "new-access",
            refreshToken: "new-refresh"
        ))
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        if loadCurrentUserCalls == 1 {
            throw NexusError.unauthenticated
        }
        return profile
    }

    func logout() async throws {}
}

private actor MissingIdentityConsistencyRaceRemoteStub:
    AuthRemoteAPIProtocol
{
    let profile = UserProfile(
        userID: UserID("resolved-user"),
        email: "user@example.test",
        username: "resolved_user",
        displayName: "Resolved User"
    )
    private(set) var verifyCodeCalls = 0
    private(set) var loadCurrentUserCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        return VerificationResult(
            isNewUser: false,
            userID: nil,
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "resolved-access",
                refreshToken: "resolved-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        if loadCurrentUserCalls == 1 {
            throw NexusError.unauthenticated
        }
        return profile
    }

    func logout() async throws {}
}

private actor DeferredRegistrationIdentityRemoteStub: AuthRemoteAPIProtocol {
    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        VerificationResult(
            isNewUser: true,
            userID: nil,
            temporaryToken: "registration-secret",
            tokenPair: nil
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        ProfileCompletionResult(
            tokenPair: TokenPair(
                accessToken: "new-access",
                refreshToken: "new-refresh"
            ),
            userID: UserID("new-user")
        )
    }

    func loadCurrentUser() async throws -> UserProfile {
        throw NexusError.transport
    }

    func logout() async throws {}
}

private actor DeferredAcceptedSessionRemoteStub: AuthRemoteAPIProtocol {
    let profile = UserProfile(
        userID: UserID("resolved-user"),
        email: "user@example.test",
        username: "resolved_user",
        displayName: "Resolved User"
    )
    private(set) var verifyCodeCalls = 0
    private(set) var loadCurrentUserCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        verifyCodeCalls += 1
        #expect(code == "123456")
        return VerificationResult(
            isNewUser: false,
            userID: nil,
            temporaryToken: nil,
            tokenPair: TokenPair(
                accessToken: "accepted-access",
                refreshToken: "accepted-refresh"
            )
        )
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        throw NexusError.invariantViolation("unused")
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        if loadCurrentUserCalls == 1 {
            throw NexusError.transport
        }
        return profile
    }

    func logout() async throws {}
}

private actor RegistrationIdentityFromMeRemoteStub: AuthRemoteAPIProtocol {
    let profile = UserProfile(
        userID: UserID("new-user"),
        email: "new@example.test",
        username: "new_user",
        displayName: "New User"
    )
    private(set) var completeProfileCalls = 0
    private(set) var loadCurrentUserCalls = 0

    func sendCode(email: String, mode: AuthMode) async throws -> Duration {
        throw NexusError.invariantViolation("unused")
    }

    func verifyCode(
        email: String,
        code: String,
        deviceName: String,
        deviceType: String
    ) async throws -> VerificationResult {
        throw NexusError.invariantViolation("unused")
    }

    func completeProfile(
        temporaryToken: String,
        username: String,
        displayName: String,
        deviceName: String,
        deviceType: String
    ) async throws -> ProfileCompletionResult {
        completeProfileCalls += 1
        return ProfileCompletionResult(
            tokenPair: TokenPair(
                accessToken: "new-access",
                refreshToken: "new-refresh"
            ),
            userID: nil
        )
    }

    func loadCurrentUser() async throws -> UserProfile {
        loadCurrentUserCalls += 1
        return profile
    }

    func logout() async throws {}
}

private actor DurationRecorder {
    private(set) var durations: [Duration] = []

    func record(_ duration: Duration) {
        durations.append(duration)
    }
}

private actor RecordingAuthHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var requests: [APIRequest] = []

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: APIRequest) throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }
}

private func isRateLimited(_ message: AuthUserMessage?) -> Bool {
    if case .rateLimited = message { return true }
    return false
}

private func authJSON(_ status: Int, _ body: String) -> HTTPResponse {
    HTTPResponse(statusCode: status, headers: [:], body: Data(body.utf8))
}

private func authObjectResponse(
    _ object: [String: Any]
) throws -> HTTPResponse {
    HTTPResponse(
        statusCode: 200,
        headers: [:],
        body: try JSONSerialization.data(withJSONObject: object)
    )
}

private func authObject(_ request: APIRequest) throws -> [String: Any] {
    let body = try #require(request.body)
    return try #require(
        JSONSerialization.jsonObject(with: body) as? [String: Any]
    )
}
