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

@MainActor
@Observable
public final class AuthStore {
    public private(set) var route: AuthRoute = .bootstrapping
    public var email = ""
    public var code = ""
    public var username = ""
    public var displayName = ""
    public private(set) var isWorking = false
    public private(set) var errorMessage: String?
    public private(set) var successNotice: AuthSuccessNotice?
    public private(set) var sendCodeCooldownSeconds = 0
    public private(set) var sendCodeCooldownIsServerEnforced = false
    public private(set) var resendAttemptsRemaining = 2
    public private(set) var verificationCooldownSeconds = 0

    private let repository: AuthRepository
    private var operation: Task<Void, Never>?
    private var operationID: UUID?
    private var sendCodeCooldownTask: Task<Void, Never>?
    private var sendCodeCooldownID: UUID?
    private var verificationCooldownTask: Task<Void, Never>?
    private var verificationCooldownID: UUID?
    private var rateLimitErrorID: UUID?
    private var successNoticeTask: Task<Void, Never>?
    private var successNoticeID: UUID?
    private var hasStarted = false

    public init(repository: AuthRepository) {
        self.repository = repository
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        run { [repository] in
            let result = await repository.bootstrap()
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
        guard sendCodeCooldownSeconds == 0 else { return }
        let value = email
        run { [repository] in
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
                    self.resetResendBurst()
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
        guard verificationCooldownSeconds == 0 else { return }
        dismissSuccessNotice()
        let value = code
        run { [repository] in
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
                        self.errorMessage =
                            "Код принят. Сервер ещё восстанавливает профиль — "
                            + "повторно вводить код не нужно."
                    case let .authenticated(profile):
                        self.route = .authenticated(profile)
                    }
                }
            } catch AuthRepositoryError.acceptedCodeStorageFailed {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    // The server consumed this one-time code before protected
                    // storage failed. Never leave the consumed value visible
                    // or invite the user to submit it again.
                    self.code = ""
                    self.stopVerificationCooldown()
                    self.errorMessage =
                        "Код принят сервером, но сессию не удалось безопасно "
                        + "сохранить. Перезапустите приложение и запросите "
                        + "новый код."
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error, rateLimitTarget: .verification)
            }
        }
    }

    public func submitProfile() {
        guard case .profileSetup = route else { return }
        let username = username
        let displayName = displayName
        run { [repository] in
            do {
                let outcome = try await repository.completeProfile(
                    username: username,
                    displayName: displayName
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    switch outcome {
                    case let .authenticated(profile):
                        self.route = .authenticated(profile)
                    case .sessionRecovery:
                        self.route = .sessionRecovery
                        self.errorMessage =
                            "Профиль создан. Сервер ещё завершает вход — "
                            + "повторно отправлять данные не нужно."
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self.show(error)
            }
        }
    }

    /// Retries only profile/session hydration after the server has already
    /// accepted a one-time code. This never calls `/verify-code` and therefore
    /// cannot consume or replay an OTP.
    public func retrySessionRecovery() {
        guard case .sessionRecovery = route else { return }
        run { [repository] in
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
        run { [repository] in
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

    public func resendCode() {
        guard case let .code(challenge) = route else { return }
        guard sendCodeCooldownSeconds == 0 else { return }
        guard resendAttemptsRemaining > 0 else { return }
        dismissSuccessNotice()
        run { [repository] in
            do {
                let refreshed = try await repository.sendCode(
                    email: challenge.email,
                    mode: challenge.mode
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.code = ""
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
        run { [repository] in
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
        route = .email(.signIn)
        code = ""
        username = ""
        displayName = ""
        stopSendCodeCooldown()
        stopVerificationCooldown()
        errorMessage = "Сессия истекла. Войдите снова."
        return true
    }

    /// Completes the local UI transition only after an authoritative account
    /// deletion receipt and coordinator-owned key/token/database teardown.
    public func finishConfirmedAccountDeletion() {
        operation?.cancel()
        operation = nil
        operationID = nil
        isWorking = false
        route = .email(.signIn)
        email = ""
        code = ""
        username = ""
        displayName = ""
        errorMessage = nil
        dismissSuccessNotice()
        stopSendCodeCooldown()
        stopVerificationCooldown()
    }

    public func cancel() {
        operation?.cancel()
        operation = nil
        operationID = nil
        isWorking = false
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
        errorMessage = nil
        dismissSuccessNotice()
        stopSendCodeCooldown()
        stopVerificationCooldown()
        route = .authenticated(profile)
    }
    #endif

    public func clearError() {
        rateLimitErrorID = nil
        errorMessage = nil
    }

    public func dismissSuccessNotice() {
        successNoticeTask?.cancel()
        successNoticeTask = nil
        successNoticeID = nil
        successNotice = nil
    }

    private func run(
        _ work: @escaping @Sendable () async -> Void
    ) {
        guard !isWorking else { return }
        isWorking = true
        rateLimitErrorID = nil
        errorMessage = nil
        operation?.cancel()
        let id = UUID()
        operationID = id
        operation = Task { [weak self] in
            await work()
            guard let self, self.operationID == id else { return }
            self.isWorking = false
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
            errorMessage =
                "Код уже принят, но профиль пока недоступен. "
                + "Проверьте подключение и повторите загрузку."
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
        rateLimitErrorID = nil
        switch error {
        case AuthValidationError.invalidEmail:
            errorMessage = "Введите корректный email"
        case AuthValidationError.invalidCode:
            errorMessage = "Введите код из письма"
        case AuthValidationError.invalidUsername:
            errorMessage = "Ник: 4–20 символов, латиница, цифры или _"
        case AuthValidationError.invalidDisplayName:
            errorMessage = "Введите отображаемое имя"
        case AuthRemoteError.accountNotFound:
            errorMessage = "Аккаунт не найден. Создайте новый."
        case AuthRemoteError.emailAlreadyRegistered:
            errorMessage = "Этот email уже зарегистрирован. Войдите в аккаунт."
        case AuthRemoteError.accountBlocked:
            errorMessage = "Аккаунт заблокирован"
        case AuthRemoteError.invalidOrExpiredCode:
            errorMessage = "Код неверный или уже истёк"
        case AuthRemoteError.usernameTaken:
            errorMessage = "Этот ник уже занят"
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
            case .none:
                errorMessage = Self.rateLimitMessage(seconds: seconds)
            }
        case let nexusError as NexusError:
            errorMessage = nexusError.errorDescription
                ?? "Не удалось выполнить запрос. Попробуйте ещё раз."
        default:
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "Не удалось выполнить запрос. Попробуйте ещё раз."
        }
    }

    private func startSendCodeCooldown(
        seconds: Int,
        displaysError: Bool,
        serverEnforced: Bool
    ) {
        let seconds = max(
            sendCodeCooldownSeconds,
            max(1, min(3_600, seconds))
        )
        let authoritativeServerLimit =
            sendCodeCooldownIsServerEnforced || serverEnforced
        if let previousID = sendCodeCooldownID,
           rateLimitErrorID == previousID
        {
            rateLimitErrorID = nil
            errorMessage = nil
        }
        sendCodeCooldownTask?.cancel()
        let id = UUID()
        sendCodeCooldownID = id
        sendCodeCooldownSeconds = seconds
        sendCodeCooldownIsServerEnforced = authoritativeServerLimit
        resendAttemptsRemaining = 0
        if displaysError {
            rateLimitErrorID = id
            errorMessage = Self.rateLimitMessage(seconds: seconds)
        }
        sendCodeCooldownTask = Task { [weak self] in
            for remaining in stride(from: seconds, through: 1, by: -1) {
                guard !Task.isCancelled,
                      let self,
                      self.sendCodeCooldownID == id
                else { return }
                self.sendCodeCooldownSeconds = remaining
                if displaysError, self.rateLimitErrorID == id {
                    self.errorMessage = Self.rateLimitMessage(
                        seconds: remaining
                    )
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
            self.resendAttemptsRemaining = Self.resendBurstLimit
            self.sendCodeCooldownID = nil
            self.sendCodeCooldownTask = nil
            if displaysError, self.rateLimitErrorID == id {
                self.rateLimitErrorID = nil
                self.errorMessage = nil
            }
        }
    }

    private func stopSendCodeCooldown() {
        let id = sendCodeCooldownID
        sendCodeCooldownTask?.cancel()
        sendCodeCooldownTask = nil
        sendCodeCooldownID = nil
        sendCodeCooldownSeconds = 0
        sendCodeCooldownIsServerEnforced = false
        resendAttemptsRemaining = Self.resendBurstLimit
        if let id, rateLimitErrorID == id {
            rateLimitErrorID = nil
            errorMessage = nil
        }
    }

    private func startVerificationCooldown(seconds: Int) {
        let seconds = max(
            verificationCooldownSeconds,
            max(1, min(3_600, seconds))
        )
        if let previousID = verificationCooldownID,
           rateLimitErrorID == previousID
        {
            rateLimitErrorID = nil
            errorMessage = nil
        }
        verificationCooldownTask?.cancel()
        let id = UUID()
        verificationCooldownID = id
        rateLimitErrorID = id
        verificationCooldownSeconds = seconds
        errorMessage = Self.rateLimitMessage(seconds: seconds)
        verificationCooldownTask = Task { [weak self] in
            for remaining in stride(from: seconds, through: 1, by: -1) {
                guard !Task.isCancelled,
                      let self,
                      self.verificationCooldownID == id
                else { return }
                self.verificationCooldownSeconds = remaining
                if self.rateLimitErrorID == id {
                    self.errorMessage = Self.rateLimitMessage(
                        seconds: remaining
                    )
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
            self.verificationCooldownTask = nil
            if self.rateLimitErrorID == id {
                self.rateLimitErrorID = nil
                self.errorMessage = nil
            }
        }
    }

    private func stopVerificationCooldown() {
        let id = verificationCooldownID
        verificationCooldownTask?.cancel()
        verificationCooldownTask = nil
        verificationCooldownID = nil
        verificationCooldownSeconds = 0
        if let id, rateLimitErrorID == id {
            rateLimitErrorID = nil
            errorMessage = nil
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

    private static func rateLimitMessage(seconds: Int) -> String {
        "Слишком много запросов. Лимит сервера: "
            + cooldownText(seconds: seconds) + "."
    }

    private static func cooldownText(seconds: Int) -> String {
        let bounded = max(1, seconds)
        let minutes = bounded / 60
        let remainder = bounded % 60
        guard minutes > 0 else { return "\(remainder) сек." }
        let padded = remainder < 10 ? "0\(remainder)" : "\(remainder)"
        return "\(minutes):\(padded)"
    }

    private func resetResendBurst() {
        stopSendCodeCooldown()
    }

    private func recordSuccessfulResend() {
        resendAttemptsRemaining = max(0, resendAttemptsRemaining - 1)
        guard resendAttemptsRemaining == 0 else { return }
        startSendCodeCooldown(
            seconds: Self.resendBurstCooldownSeconds,
            displaysError: false,
            serverEnforced: false
        )
    }

    /// The first accepted send plus two immediate resends form one burst of
    /// three server-accepted requests.
    private static let resendBurstLimit = 2
    private static let resendBurstCooldownSeconds = 60

    private enum RateLimitTarget {
        case none
        case sendCode
        case verification
    }
}
