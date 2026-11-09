import Foundation
import NexusCore
import NexusDomain
import Observation

public enum AuthLogoutOutcome: Equatable, Sendable {
    case succeeded
    case failed
    case cancelled
}

public enum AuthRoute: Equatable, Sendable {
    case bootstrapping
    case email(AuthMode)
    case code(PendingAuthChallenge)
    case profileSetup(userID: UserID?)
    /// A one-time code/profile acknowledgement has already been accepted and
    /// durable credentials exist, but `/users/me` has not resolved identity
    /// yet. The OTP must never be submitted again from this state.
    case sessionRecovery
    case authenticated(UserProfile)
}

public enum AuthSuccessNotice: Equatable, Sendable {
    case codeSent
}

public enum AuthOperation: Equatable, Sendable {
    case bootstrap
    case sendEmail
    case verifyCode
    case completeProfile
    case recoverSession
    case changeEmail
    case restartRegistration
    case resendCode
    case logout
}

@MainActor
@Observable
public final class AuthStore {
    public private(set) var route: AuthRoute = .bootstrapping
    public var email = ""
    public var code = ""
    public var username = ""
    public var displayName = ""
    public private(set) var isWorking = false
    public private(set) var activeOperation: AuthOperation?
    public private(set) var userMessage: AuthUserMessage?
    public private(set) var suggestedEmailMode: AuthMode?
    public private(set) var successNotice: AuthSuccessNotice?
    public private(set) var sendCodeCooldownSeconds = 0
    public private(set) var sendCodeCooldownIsServerEnforced = false
    public private(set) var resendAttemptsRemaining = 3
    public private(set) var verificationCooldownSeconds = 0

    private let repository: any AuthRepositoryProtocol
    private var operation: Task<Void, Never>?
    private var operationID: UUID?
    private var sendCodeCooldownTask: Task<Void, Never>?
    private var sendCodeCooldownID: UUID?
    private var sendCodeCooldownDeadline: Date?
    private var verificationCooldownTask: Task<Void, Never>?
    private var verificationCooldownID: UUID?
    private var verificationCooldownDeadline: Date?
    private var rateLimitErrorID: UUID?
    private var successNoticeTask: Task<Void, Never>?
    private var successNoticeID: UUID?
    private var successfulResendCount = 0
    private var hasStarted = false

    public init(repository: any AuthRepositoryProtocol) {
        self.repository = repository
    }

    public var canSubmitEmail: Bool {
        (try? AuthInputValidator.email(email)) != nil
    }

    public var canSubmitCode: Bool {
        (try? AuthInputValidator.code(code)) != nil
    }

    public var canSubmitProfile: Bool {
        (try? AuthInputValidator.username(username)) != nil
            && (try? AuthInputValidator.displayName(displayName)) != nil
    }

    public var hasProfileDraft: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !displayName.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty
    }

    public func start() {
        start(nativeCredentialStateIsPrepared: false)
    }

    public func start(nativeCredentialStateIsPrepared: Bool) {
        guard !hasStarted else { return }
        hasStarted = true
        run(.bootstrap) { [repository] in
            let result = await repository.bootstrap(
                nativeCredentialStateIsPrepared:
                    nativeCredentialStateIsPrepared
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.applyBootstrap(result)
            }
        }
    }

    public func chooseMode(_ mode: AuthMode) {
        guard !isWorking else { return }
        clearError()
        dismissSuccessNotice()
        route = .email(mode)
    }

    public func submitEmail() {
        guard case let .email(mode) = route else { return }
        guard !isWorking else { return }
        guard sendCodeCooldownSeconds == 0 else { return }
        guard canSubmitEmail else {
            show(AuthValidationError.invalidEmail)
            return
        }
        let value = email
        run(.sendEmail) { [repository] in
            do {
                let challenge = try await repository.sendCode(
                    email: value,
                    mode: mode
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.email = challenge.email
                    self.code = ""
                    self.route = .code(challenge)
                    self.startInitialResendCooldown()
                    self.showCodeSentNotice()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error, rateLimitTarget: .sendCode)
            }
        }
    }

    public func submitCode() {
        guard case let .code(challenge) = route else { return }
        guard !isWorking else { return }
        guard verificationCooldownSeconds == 0 else { return }
        guard canSubmitCode else {
            show(AuthValidationError.invalidCode)
            return
        }
        dismissSuccessNotice()
        let value = code
        run(.verifyCode) { [repository] in
            do {
                let outcome = try await repository.verifyCode(
                    challenge: challenge,
                    code: value
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.clearError()
                    // The backend has consumed the one-time secret. Remove it
                    // from observable memory before exposing any next route.
                    self.code = ""
                    self.stopSendCodeCooldown()
                    self.stopVerificationCooldown()
                    switch outcome {
                    case let .profileSetup(userID):
                        self.route = .profileSetup(userID: userID)
                    case .sessionRecovery:
                        self.route = .sessionRecovery
                        self.userMessage = .recoveryAccepted
                    case let .acceptedSessionUnavailable(reason):
                        // No usable accepted session remains to hydrate. Go
                        // straight to a fresh sign-in instead of entering the
                        // recovery route, whose automatic bootstrap could
                        // rediscover optional stale challenge metadata.
                        self.route = .email(.signIn)
                        self.userMessage = switch reason {
                        case .malformedAcknowledgement:
                            .unsupportedResponse
                        case .credentialStorageUnavailable:
                            .acceptedCodeStorageFailed
                        case .credentialRejected:
                            .sessionExpired
                        }
                    case let .authenticated(profile):
                        self.route = .authenticated(profile)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error, rateLimitTarget: .verification)
            }
        }
    }

    public func submitProfile() {
        guard case .profileSetup = route else { return }
        guard !isWorking else { return }
        guard verificationCooldownSeconds == 0 else { return }
        guard canSubmitProfile else {
            if (try? AuthInputValidator.displayName(displayName)) == nil {
                show(AuthValidationError.invalidDisplayName)
            } else {
                show(AuthValidationError.invalidUsername)
            }
            return
        }
        let username = username
        let displayName = displayName
        run(.completeProfile) { [repository] in
            do {
                let outcome = try await repository.completeProfile(
                    username: username,
                    displayName: displayName
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    // `/set-profile` consumed the temporary token for every
                    // typed outcome. Remove editable values before exposing the
                    // next route so this form cannot be submitted again.
                    self.username = ""
                    self.displayName = ""
                    switch outcome {
                    case let .authenticated(profile):
                        self.route = .authenticated(profile)
                    case .sessionRecovery:
                        self.route = .sessionRecovery
                        self.userMessage = .profileCreatedRecovery
                    case let .acceptedSessionUnavailable(reason):
                        self.route = .email(.signIn)
                        self.userMessage = switch reason {
                        case .malformedAcknowledgement:
                            .unsupportedResponse
                        case .credentialStorageUnavailable:
                            .profileCreatedRecovery
                        case .credentialRejected:
                            .sessionExpired
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error, rateLimitTarget: .profile)
            }
        }
    }

    /// Retries only profile/session hydration after the server has already
    /// accepted a one-time code. This never calls `/verify-code` and therefore
    /// cannot consume or replay an OTP.
    public func retrySessionRecovery() {
        guard case .sessionRecovery = route else { return }
        run(.recoverSession) { [repository] in
            let result = await repository.bootstrap()
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.applyBootstrap(result)
            }
        }
    }

    public func changeEmail() {
        guard !isWorking else { return }
        let mode: AuthMode
        if case let .code(challenge) = route {
            mode = challenge.mode
        } else {
            mode = .signIn
        }
        dismissSuccessNotice()
        stopVerificationCooldown()
        run(.changeEmail) { [repository] in
            do {
                try await repository.cancelPendingChallenge()
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.code = ""
                    self.route = .email(mode)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error)
            }
        }
    }

    public func restartRegistration() {
        guard case .profileSetup = route, !isWorking else { return }
        dismissSuccessNotice()
        run(.restartRegistration) { [repository] in
            do {
                try await repository.cancelPendingProfileSetup()
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.code = ""
                    self.username = ""
                    self.displayName = ""
                    self.stopVerificationCooldown()
                    self.route = .email(.registration)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error)
            }
        }
    }

    public func resendCode() {
        guard case let .code(challenge) = route else { return }
        guard !isWorking else { return }
        guard sendCodeCooldownSeconds == 0 else { return }
        dismissSuccessNotice()
        let codeAtRequestStart = code
        run(.resendCode) { [repository] in
            do {
                let refreshed = try await repository.sendCode(
                    email: challenge.email,
                    mode: challenge.mode
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    // AutoFill can deliver the newly requested OTP while the
                    // resend request is still in flight. Clear only the old
                    // value that existed when the request began.
                    if self.code == codeAtRequestStart {
                        self.code = ""
                    }
                    self.route = .code(refreshed)
                    self.recordSuccessfulResend()
                    self.showCodeSentNotice()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error, rateLimitTarget: .sendCode)
            }
        }
    }

    public func logout(
        onCompletion: @escaping @MainActor @Sendable (
            AuthLogoutOutcome
        ) -> Void = { _ in }
    ) {
        operation?.cancel()
        isWorking = false
        activeOperation = nil
        run(.logout) { [repository] in
            do {
                try await repository.logout()
                guard !Task.isCancelled else {
                    await onCompletion(.cancelled)
                    return
                }
                await MainActor.run {
                    self.route = .email(.signIn)
                    self.code = ""
                    self.username = ""
                    self.displayName = ""
                    self.dismissSuccessNotice()
                    self.stopSendCodeCooldown()
                    self.stopVerificationCooldown()
                }
                await onCompletion(.succeeded)
            } catch {
                guard !Task.isCancelled else {
                    await onCompletion(.cancelled)
                    return
                }
                await self.show(error)
                await onCompletion(.failed)
            }
        }
    }

    /// Applies a network-authoritative session invalidation only to the UI
    /// session that owns the rejected account. Returns false for a stale event
    /// delivered after the user has moved to another authentication flow.
    @discardableResult
    public func applySessionInvalidation(for accountID: AccountID) -> Bool {
        switch route {
        case .bootstrapping:
            break
        case let .authenticated(profile):
            guard AccountID(profile.userID.rawValue) == accountID else {
                return false
            }
            email = profile.email
        case .email, .code, .profileSetup, .sessionRecovery:
            return false
        }

        operation?.cancel()
        operation = nil
        operationID = nil
        isWorking = false
        activeOperation = nil
        route = .email(.signIn)
        code = ""
        username = ""
        displayName = ""
        stopSendCodeCooldown()
        stopVerificationCooldown()
        userMessage = .sessionExpired
        return true
    }

    /// Completes the local UI transition only after an authoritative account
    /// deletion receipt and coordinator-owned key/token/database teardown.
    public func finishConfirmedAccountDeletion() {
        operation?.cancel()
        operation = nil
        operationID = nil
        isWorking = false
        activeOperation = nil
        route = .email(.signIn)
        email = ""
        code = ""
        username = ""
        displayName = ""
        userMessage = nil
        dismissSuccessNotice()
        stopSendCodeCooldown()
        stopVerificationCooldown()
    }

    public func cancel() {
        operation?.cancel()
        operation = nil
        operationID = nil
        isWorking = false
        activeOperation = nil
        dismissSuccessNotice()
    }

    #if DEBUG
    /// Isolated UI-review entry point for the simulator build. Release builds
    /// do not compile this method and can never bypass server authentication.
    public func activateDevelopmentPreview(profile: UserProfile) {
        operation?.cancel()
        operation = nil
        operationID = nil
        hasStarted = true
        isWorking = false
        activeOperation = nil
        userMessage = nil
        dismissSuccessNotice()
        stopSendCodeCooldown()
        stopVerificationCooldown()
        route = .authenticated(profile)
    }
    #endif

    public func clearError() {
        rateLimitErrorID = nil
        userMessage = nil
        suggestedEmailMode = nil
    }

    public func emailInputDidChange() {
        guard case .email = route else { return }
        clearEditableInputError()
    }

    public func codeInputDidChange() {
        guard case .code = route else { return }
        clearEditableInputError()
    }

    public func profileInputDidChange() {
        guard case .profileSetup = route else { return }
        clearEditableInputError()
    }

    /// Clears a stale field/server error as soon as the user corrects input.
    /// An active server Retry-After notice remains authoritative.
    private func clearEditableInputError() {
        guard rateLimitErrorID == nil else { return }
        userMessage = nil
        suggestedEmailMode = nil
    }

    public func dismissSuccessNotice() {
        successNoticeTask?.cancel()
        successNoticeTask = nil
        successNoticeID = nil
        successNotice = nil
    }

    private func run(
        _ activeOperation: AuthOperation,
        _ work: @escaping @Sendable () async -> Void
    ) {
        guard !isWorking else { return }
        isWorking = true
        self.activeOperation = activeOperation
        rateLimitErrorID = nil
        userMessage = nil
        suggestedEmailMode = nil
        operation?.cancel()
        let id = UUID()
        operationID = id
        operation = Task { [weak self] in
            await work()
            guard let self, self.operationID == id else { return }
            self.isWorking = false
            self.activeOperation = nil
            self.operation = nil
            self.operationID = nil
        }
    }

    private func applyBootstrap(_ result: AuthBootstrap) {
        switch result {
        case .signedOut:
            route = .email(.signIn)
        case .profileUnavailable:
            route = .sessionRecovery
            userMessage = .profileUnavailable
        case let .challenge(challenge):
            email = challenge.email
            route = .code(challenge)
        case let .profileSetup(userID, email):
            self.email = email
            route = .profileSetup(userID: userID)
        case let .authenticated(profile):
            clearError()
            route = .authenticated(profile)
        case let .offline(account):
            clearError()
            route = .authenticated(
                UserProfile(
                    userID: account.userID,
                    email: account.email,
                    username: account.username,
                    displayName: account.displayName,
                    avatarURL: account.avatarURL
                )
            )
        }
    }

    private func show(
        _ error: Error,
        rateLimitTarget: RateLimitTarget = .none
    ) {
        // A failure replaces any transient confirmation. Keeping both would
        // present mutually contradictory feedback for the same auth step.
        dismissSuccessNotice()
        rateLimitErrorID = nil
        suggestedEmailMode = nil
        switch error {
        case AuthValidationError.invalidEmail:
            userMessage = .invalidEmail
        case AuthValidationError.invalidCode:
            userMessage = .invalidCode
        case AuthValidationError.invalidUsername:
            userMessage = .invalidUsername
        case AuthValidationError.invalidDisplayName:
            userMessage = .invalidDisplayName
        case AuthRemoteError.accountNotFound:
            userMessage = .accountNotFound
            suggestedEmailMode = .registration
        case AuthRemoteError.emailAlreadyRegistered:
            userMessage = .emailAlreadyRegistered
            suggestedEmailMode = .signIn
        case AuthRemoteError.accountBlocked:
            userMessage = .accountBlocked
        case AuthRemoteError.invalidOrExpiredCode:
            userMessage = .invalidOrExpiredCode
        case AuthRemoteError.usernameTaken:
            userMessage = .usernameTaken
        case AuthRemoteError.malformedResponse:
            userMessage = .unsupportedResponse
        case let NexusError.rateLimited(retryAfter):
            let seconds = retryAfter.map {
                max(1, min(3_600, Int(clamping: $0.components.seconds)))
            } ?? 60
            switch rateLimitTarget {
            case .sendCode:
                startSendCodeCooldown(
                    seconds: seconds,
                    displaysError: true,
                    serverEnforced: true
                )
            case .verification:
                // Auth throttling is commonly shared by email and IP. Keep
                // the current code/challenge intact, block duplicate verify
                // taps, and also prevent a resend from extending the limit.
                startSendCodeCooldown(
                    seconds: seconds,
                    displaysError: false,
                    serverEnforced: true
                )
                startVerificationCooldown(seconds: seconds)
            case .profile:
                // Profile completion already owns a consumed temporary token.
                // Keep all entered fields and block only duplicate completion
                // requests until the authoritative server limit expires.
                startVerificationCooldown(seconds: seconds)
            case .none:
                userMessage = .rateLimited(seconds: seconds)
            }
        case let nexusError as NexusError:
            userMessage = Self.userMessage(for: nexusError)
        default:
            userMessage = .requestFailed
        }
    }

    private func startSendCodeCooldown(
        seconds: Int,
        displaysError: Bool,
        serverEnforced: Bool
    ) {
        let requestedSeconds = max(1, min(3_600, seconds))
        let requestedDeadline = Date().addingTimeInterval(
            TimeInterval(requestedSeconds)
        )
        let deadline = max(
            sendCodeCooldownDeadline ?? requestedDeadline,
            requestedDeadline
        )
        let seconds = Self.remainingCooldownSeconds(until: deadline)
        let authoritativeServerLimit =
            sendCodeCooldownIsServerEnforced || serverEnforced
        if let previousID = sendCodeCooldownID,
           rateLimitErrorID == previousID
        {
            rateLimitErrorID = nil
            userMessage = nil
        }
        sendCodeCooldownTask?.cancel()
        let id = UUID()
        sendCodeCooldownID = id
        sendCodeCooldownDeadline = deadline
        sendCodeCooldownSeconds = seconds
        sendCodeCooldownIsServerEnforced = authoritativeServerLimit
        if displaysError {
            rateLimitErrorID = id
            userMessage = .rateLimited(seconds: seconds)
        }
        sendCodeCooldownTask = Task { [weak self] in
            while true {
                guard !Task.isCancelled,
                      let self,
                      self.sendCodeCooldownID == id
                else { return }
                let remaining = Self.remainingCooldownSeconds(
                    until: deadline
                )
                guard remaining > 0 else { break }
                self.sendCodeCooldownSeconds = remaining
                if displaysError, self.rateLimitErrorID == id {
                    self.userMessage = .rateLimited(seconds: remaining)
                }
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
            guard !Task.isCancelled,
                  let self,
                  self.sendCodeCooldownID == id
            else { return }
            self.sendCodeCooldownSeconds = 0
            self.sendCodeCooldownIsServerEnforced = false
            self.sendCodeCooldownID = nil
            self.sendCodeCooldownDeadline = nil
            self.sendCodeCooldownTask = nil
            if displaysError, self.rateLimitErrorID == id {
                self.rateLimitErrorID = nil
                self.userMessage = nil
            }
        }
    }

    private func stopSendCodeCooldown() {
        let id = sendCodeCooldownID
        sendCodeCooldownTask?.cancel()
        sendCodeCooldownTask = nil
        sendCodeCooldownID = nil
        sendCodeCooldownDeadline = nil
        sendCodeCooldownSeconds = 0
        sendCodeCooldownIsServerEnforced = false
        successfulResendCount = 0
        resendAttemptsRemaining = Self.resendEscalationThreshold
        if let id, rateLimitErrorID == id {
            rateLimitErrorID = nil
            userMessage = nil
        }
    }

    private func startVerificationCooldown(seconds: Int) {
        let requestedSeconds = max(1, min(3_600, seconds))
        let requestedDeadline = Date().addingTimeInterval(
            TimeInterval(requestedSeconds)
        )
        let deadline = max(
            verificationCooldownDeadline ?? requestedDeadline,
            requestedDeadline
        )
        let seconds = Self.remainingCooldownSeconds(until: deadline)
        if let previousID = verificationCooldownID,
           rateLimitErrorID == previousID
        {
            rateLimitErrorID = nil
            userMessage = nil
        }
        verificationCooldownTask?.cancel()
        let id = UUID()
        verificationCooldownID = id
        verificationCooldownDeadline = deadline
        rateLimitErrorID = id
        verificationCooldownSeconds = seconds
        userMessage = .rateLimited(seconds: seconds)
        verificationCooldownTask = Task { [weak self] in
            while true {
                guard !Task.isCancelled,
                      let self,
                      self.verificationCooldownID == id
                else { return }
                let remaining = Self.remainingCooldownSeconds(
                    until: deadline
                )
                guard remaining > 0 else { break }
                self.verificationCooldownSeconds = remaining
                if self.rateLimitErrorID == id {
                    self.userMessage = .rateLimited(seconds: remaining)
                }
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
            guard !Task.isCancelled,
                  let self,
                  self.verificationCooldownID == id
            else { return }
            self.verificationCooldownSeconds = 0
            self.verificationCooldownID = nil
            self.verificationCooldownDeadline = nil
            self.verificationCooldownTask = nil
            if self.rateLimitErrorID == id {
                self.rateLimitErrorID = nil
                self.userMessage = nil
            }
        }
    }

    private func stopVerificationCooldown() {
        let id = verificationCooldownID
        verificationCooldownTask?.cancel()
        verificationCooldownTask = nil
        verificationCooldownID = nil
        verificationCooldownDeadline = nil
        verificationCooldownSeconds = 0
        if let id, rateLimitErrorID == id {
            rateLimitErrorID = nil
            userMessage = nil
        }
    }

    private func showCodeSentNotice() {
        successNoticeTask?.cancel()
        let id = UUID()
        successNoticeID = id
        successNotice = .codeSent
        successNoticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) }
            catch { return }
            guard !Task.isCancelled,
                  let self,
                  self.successNoticeID == id
            else { return }
            self.successNotice = nil
            self.successNoticeID = nil
            self.successNoticeTask = nil
        }
    }

    private static func userMessage(
        for error: NexusError
    ) -> AuthUserMessage {
        switch error {
        case .invalidInput, .invariantViolation:
            .requestFailed
        case .unauthenticated:
            .authorizationRequired
        case .forbidden:
            .forbidden
        case .notFound:
            .notFound
        case .conflict:
            .conflict
        case let .rateLimited(retryAfter):
            .rateLimited(seconds: retryAfter.map {
                max(1, min(3_600, Int(clamping: $0.components.seconds)))
            } ?? 60)
        case .transport:
            .transport
        case .timeout:
            .timeout
        case .cancelled:
            .cancelled
        case let .server(status, _, _):
            switch status {
            case 400, 422: .rejected
            case 408: .timeout
            case 413: .payloadTooLarge
            case 426: .updateRequired
            case 500...599: .serverUnavailable
            default: .requestFailed
            }
        case .decoding:
            .unsupportedResponse
        case .storage:
            .storage
        }
    }

    private func startInitialResendCooldown() {
        stopSendCodeCooldown()
        startSendCodeCooldown(
            seconds: Self.resendCooldownSeconds(
                afterSuccessfulResends: successfulResendCount
            ),
            displaysError: false,
            serverEnforced: false
        )
    }

    private func recordSuccessfulResend() {
        successfulResendCount += 1
        resendAttemptsRemaining = max(
            0,
            Self.resendEscalationThreshold - successfulResendCount
        )
        startSendCodeCooldown(
            seconds: Self.resendCooldownSeconds(
                afterSuccessfulResends: successfulResendCount
            ),
            displaysError: false,
            serverEnforced: false
        )
    }

    /// Initial send and the first two successful resends wait 30 seconds.
    /// Starting with the third successful resend, every interval is one minute.
    nonisolated static func resendCooldownSeconds(
        afterSuccessfulResends count: Int
    ) -> Int {
        count >= resendEscalationThreshold ? 60 : 30
    }

    private nonisolated static func remainingCooldownSeconds(
        until deadline: Date,
        now: Date = Date()
    ) -> Int {
        max(0, Int(ceil(deadline.timeIntervalSince(now))))
    }

    private nonisolated static let resendEscalationThreshold = 3

    private enum RateLimitTarget {
        case none
        case sendCode
        case verification
        case profile
    }
}
