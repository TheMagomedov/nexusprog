import Foundation
import NexusCore
import Observation

public typealias AccountDeletionTeardownHandler =
    @MainActor @Sendable (AccountDeletionReceipt) -> Void

@MainActor
@Observable
public final class AccountDeletionStore {
    public var confirmationPhrase = ""
    public var verificationCode = ""

    public private(set) var step: AccountDeletionStep = .confirmation
    public private(set) var isWorking = false
    public private(set) var errorMessage: String?
    public private(set) var codeExpiresAt: Date?
    public private(set) var resendAvailableAt: Date?
    public private(set) var attemptsRemaining = 0
    public private(set) var deletionReceipt: AccountDeletionReceipt?

    @ObservationIgnored private let api: any AccountDeletionAPI
    @ObservationIgnored private let clock: any NexusClock
    @ObservationIgnored private let onDeletionConfirmed:
        AccountDeletionTeardownHandler
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var didDeliverReceipt = false
    @ObservationIgnored private var challengeID: String?

    public init(
        api: any AccountDeletionAPI,
        clock: any NexusClock = SystemNexusClock(),
        onDeletionConfirmed: @escaping AccountDeletionTeardownHandler = { _ in }
    ) {
        self.api = api
        self.clock = clock
        self.onDeletionConfirmed = onDeletionConfirmed
    }

    deinit {
        operation?.cancel()
    }

    public var canRequestCode: Bool {
        !isWorking
            && step == .confirmation
            && confirmationPhrase == AccountDeletionPolicy.requiredPhrase
    }

    public var canConfirmDeletion: Bool {
        guard !isWorking,
              step == .verification,
              confirmationPhrase == AccountDeletionPolicy.requiredPhrase,
              attemptsRemaining > 0,
              !isCodeExpired
        else { return false }
        return (try? AccountDeletionPolicy.validateCode(verificationCode)) != nil
    }

    public var canResendCode: Bool {
        !isWorking
            && step == .verification
            && confirmationPhrase == AccountDeletionPolicy.requiredPhrase
            && resendSecondsRemaining == 0
    }

    public var isCodeExpired: Bool {
        guard let codeExpiresAt else { return true }
        return clock.now >= codeExpiresAt
    }

    public var codeSecondsRemaining: Int {
        remainingSeconds(until: codeExpiresAt, at: clock.now)
    }

    public var resendSecondsRemaining: Int {
        remainingSeconds(until: resendAvailableAt, at: clock.now)
    }

    public func codeSecondsRemaining(at date: Date) -> Int {
        remainingSeconds(until: codeExpiresAt, at: date)
    }

    public func resendSecondsRemaining(at date: Date) -> Int {
        remainingSeconds(until: resendAvailableAt, at: date)
    }

    public func requestCode() {
        guard !isWorking, step == .confirmation else { return }
        do {
            try AccountDeletionPolicy.validatePhrase(confirmationPhrase)
        } catch {
            show(error)
            return
        }
        startCodeRequest()
    }

    public func resendCode() {
        guard !isWorking, step == .verification else { return }
        do {
            try AccountDeletionPolicy.validatePhrase(confirmationPhrase)
            guard resendSecondsRemaining == 0 else {
                throw AccountDeletionValidationError.resendCooldown
            }
        } catch {
            show(error)
            return
        }
        startCodeRequest()
    }

    public func confirmDeletion() {
        guard !isWorking, step == .verification else { return }
        do {
            try AccountDeletionPolicy.validatePhrase(confirmationPhrase)
            try AccountDeletionPolicy.validateCode(verificationCode)
            guard codeExpiresAt != nil else {
                throw AccountDeletionValidationError.noActiveChallenge
            }
            guard let challengeID else {
                throw AccountDeletionValidationError.noActiveChallenge
            }
            try AccountDeletionPolicy.validateChallengeID(challengeID)
            guard !isCodeExpired else {
                throw AccountDeletionValidationError.codeExpired
            }
            guard attemptsRemaining > 0 else {
                throw AccountDeletionValidationError.attemptsExhausted
            }
        } catch {
            show(error)
            return
        }

        // Count every submission handed to the network. A timeout is ambiguous:
        // the backend may already have evaluated the one-time code, so the iOS
        // client never restores an attempt after a transport failure.
        attemptsRemaining -= 1
        let phrase = confirmationPhrase
        let code = verificationCode
        let challengeID = challengeID!
        verificationCode = ""
        let id = beginOperation()
        let api = api
        operation = Task { [weak self] in
            do {
                let receipt = try await api.confirmDeletion(
                    challengeID: challengeID,
                    confirmationPhrase: phrase,
                    code: code
                )
                guard let self, self.isCurrent(id) else { return }
                self.acceptDeletion(receipt)
            } catch {
                guard let self,
                      self.isCurrent(id),
                      !Self.isCancellation(error)
                else { return }
                self.acceptConfirmationFailure(error)
            }
            self?.finishOperation(id)
        }
    }

    /// Clears a pending challenge but never erases a completed receipt. The
    /// owning coordinator is responsible for removing this store after teardown.
    public func startOver() {
        guard step != .completed else { return }
        cancel()
        confirmationPhrase = ""
        verificationCode = ""
        step = .confirmation
        codeExpiresAt = nil
        resendAvailableAt = nil
        attemptsRemaining = 0
        challengeID = nil
        errorMessage = nil
    }

    /// Used when the screen disappears or the account/session generation changes.
    public func cancel() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        isWorking = false
    }

    public func beginCancellationBarrier() -> Task<Void, Never> {
        let task = operation
        cancel()
        return Task { await task?.value }
    }

    public func clearError() {
        errorMessage = nil
    }

    public func waitForCurrentOperation() async {
        let task = operation
        await task?.value
    }

    private func startCodeRequest() {
        let phrase = confirmationPhrase
        let id = beginOperation()
        let api = api
        operation = Task { [weak self] in
            do {
                let challenge = try await api.requestDeletionCode(
                    confirmationPhrase: phrase
                )
                guard let self, self.isCurrent(id) else { return }
                try self.acceptChallenge(challenge)
            } catch {
                guard let self,
                      self.isCurrent(id),
                      !Self.isCancellation(error)
                else { return }
                self.show(error)
            }
            self?.finishOperation(id)
        }
    }

    private func acceptChallenge(
        _ challenge: AccountDeletionChallenge
    ) throws {
        let now = clock.now
        let maximumExpiry = now.addingTimeInterval(
            AccountDeletionPolicy.codeLifetime
        )
        let minimumResend = now.addingTimeInterval(
            AccountDeletionPolicy.resendCooldown
        )
        let safeExpiry = min(challenge.expiresAt, maximumExpiry)
        let safeResend = max(challenge.resendAvailableAt, minimumResend)
        let safeAttempts = min(
            challenge.maximumAttempts,
            AccountDeletionPolicy.maximumAttempts
        )
        do {
            try AccountDeletionPolicy.validateChallengeID(
                challenge.challengeID
            )
        } catch {
            throw AccountDeletionValidationError.malformedChallenge
        }
        guard safeExpiry > now, safeAttempts > 0 else {
            throw AccountDeletionValidationError.malformedChallenge
        }

        verificationCode = ""
        challengeID = challenge.challengeID
        codeExpiresAt = safeExpiry
        resendAvailableAt = safeResend
        attemptsRemaining = safeAttempts
        step = .verification
        errorMessage = nil
    }

    private func acceptDeletion(_ receipt: AccountDeletionReceipt) {
        guard step == .verification, !didDeliverReceipt else { return }
        step = .completed
        deletionReceipt = receipt
        confirmationPhrase = ""
        verificationCode = ""
        codeExpiresAt = nil
        resendAvailableAt = nil
        attemptsRemaining = 0
        challengeID = nil
        errorMessage = nil
        didDeliverReceipt = true
        onDeletionConfirmed(receipt)
    }

    private func acceptConfirmationFailure(_ error: Error) {
        switch error {
        case let AccountDeletionRemoteError.invalidCode(serverRemaining):
            if let serverRemaining {
                attemptsRemaining = min(
                    attemptsRemaining,
                    max(0, serverRemaining)
                )
            }
            if attemptsRemaining == 0 {
                show(AccountDeletionValidationError.attemptsExhausted)
            } else {
                show(error)
            }
        case AccountDeletionRemoteError.codeExpired:
            codeExpiresAt = clock.now
            show(error)
        case AccountDeletionRemoteError.attemptsExhausted:
            attemptsRemaining = 0
            show(error)
        case AccountDeletionRemoteError.alreadyCompleted:
            // This is an authoritative backend terminal response, not a
            // transport timeout. Resume the same one-time local teardown path.
            acceptDeletion(AccountDeletionReceipt(confirmedAt: clock.now))
        default:
            show(error)
        }
    }

    private func beginOperation() -> UUID {
        operation?.cancel()
        let id = UUID()
        generation = id
        isWorking = true
        errorMessage = nil
        return id
    }

    private func finishOperation(_ id: UUID) {
        guard generation == id else { return }
        isWorking = false
        operation = nil
    }

    private func isCurrent(_ id: UUID) -> Bool {
        !Task.isCancelled && generation == id
    }

    private func remainingSeconds(until date: Date?, at now: Date) -> Int {
        guard let date else { return 0 }
        return max(0, Int(ceil(date.timeIntervalSince(now))))
    }

    private func show(_ error: Error) {
        errorMessage = Self.message(for: error)
    }

    private static func message(for error: Error) -> String {
        switch error {
        case AccountDeletionValidationError.invalidConfirmationPhrase:
            return "Введите DELETE без пробелов и изменений"
        case AccountDeletionValidationError.invalidCode:
            return "Введите шестизначный код из письма"
        case AccountDeletionValidationError.noActiveChallenge:
            return "Сначала запросите код удаления"
        case AccountDeletionValidationError.codeExpired,
             AccountDeletionRemoteError.codeExpired:
            return "Срок действия кода истёк. Запросите новый код."
        case AccountDeletionValidationError.resendCooldown:
            return "Повторную отправку можно запросить через минуту"
        case AccountDeletionValidationError.attemptsExhausted,
             AccountDeletionRemoteError.attemptsExhausted:
            return "Попытки исчерпаны. Запросите новый код."
        case AccountDeletionValidationError.malformedChallenge,
             AccountDeletionRemoteError.malformedResponse:
            return NexusUserFacingError.message(
                for: error,
                unknownCode: .invalidResponse
            ) ?? "Не удалось обработать ответ сервера."
        case let AccountDeletionRemoteError.invalidCode(attemptsRemaining):
            if let attemptsRemaining {
                return "Неверный код. Осталось попыток: \(max(0, attemptsRemaining))."
            }
            return "Неверный код"
        case AccountDeletionRemoteError.alreadyCompleted:
            return "Удаление уже обработано сервером"
        case is AccountDeletionContractUnavailableError:
            return "Безопасное удаление пока недоступно в этой версии Nexus."
        default:
            return NexusUserFacingError.message(for: error)
                ?? "Не удалось выполнить защищённое удаление. Попробуйте ещё раз."
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? NexusError) == .cancelled
    }
}
