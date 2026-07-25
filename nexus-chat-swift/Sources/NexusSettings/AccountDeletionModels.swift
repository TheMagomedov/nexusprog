import Foundation

/// Client-side limits mirror the backend security contract. The server remains
/// authoritative; these checks keep the iOS flow conservative and fail closed.
public enum AccountDeletionPolicy {
    public static let requiredPhrase = "DELETE"
    public static let codeLength = 6
    public static let codeLifetime: TimeInterval = 5 * 60
    public static let resendCooldown: TimeInterval = 60
    public static let maximumAttempts = 5
    public static let challengeIDLength = 16...128

    public static func validatePhrase(_ value: String) throws {
        guard value == requiredPhrase else {
            throw AccountDeletionValidationError.invalidConfirmationPhrase
        }
    }

    public static func validateCode(_ value: String) throws {
        guard value.utf8.count == codeLength,
              value.utf8.allSatisfy({ (48...57).contains($0) })
        else {
            throw AccountDeletionValidationError.invalidCode
        }
    }

    public static func validateChallengeID(_ value: String) throws {
        guard challengeIDLength.contains(value.utf8.count),
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            throw AccountDeletionValidationError.malformedChallenge
        }
    }
}

public enum AccountDeletionStep: Equatable, Sendable {
    case confirmation
    case verification
    case completed
}

public struct AccountDeletionChallenge: Equatable, Sendable {
    public let challengeID: String
    public let expiresAt: Date
    public let resendAvailableAt: Date
    public let maximumAttempts: Int

    public init(
        challengeID: String,
        expiresAt: Date,
        resendAvailableAt: Date,
        maximumAttempts: Int
    ) {
        self.challengeID = challengeID
        self.expiresAt = expiresAt
        self.resendAvailableAt = resendAvailableAt
        self.maximumAttempts = maximumAttempts
    }

    public static func backendPolicy(
        from date: Date,
        challengeID: String
    ) -> Self {
        AccountDeletionChallenge(
            challengeID: challengeID,
            expiresAt: date.addingTimeInterval(
                AccountDeletionPolicy.codeLifetime
            ),
            resendAvailableAt: date.addingTimeInterval(
                AccountDeletionPolicy.resendCooldown
            ),
            maximumAttempts: AccountDeletionPolicy.maximumAttempts
        )
    }
}

/// A receipt is created only after the confirm endpoint has returned success.
/// Coordinators use it as the boundary for revoking local credentials and data.
public struct AccountDeletionReceipt: Equatable, Sendable {
    public let confirmedAt: Date

    public init(confirmedAt: Date) {
        self.confirmedAt = confirmedAt
    }
}

public enum AccountDeletionValidationError: Error, Equatable, Sendable {
    case invalidConfirmationPhrase
    case invalidCode
    case noActiveChallenge
    case codeExpired
    case resendCooldown
    case attemptsExhausted
    case malformedChallenge
}

extension AccountDeletionValidationError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidConfirmationPhrase:
            "Введите DELETE без пробелов и изменений"
        case .invalidCode:
            "Введите шестизначный код из письма"
        case .noActiveChallenge:
            "Сначала запросите код удаления"
        case .codeExpired:
            "Срок действия кода истёк. Запросите новый код."
        case .resendCooldown:
            "Повторную отправку можно запросить через минуту"
        case .attemptsExhausted:
            "Попытки исчерпаны. Запросите новый код."
        case .malformedChallenge:
            "Сервер вернул небезопасные параметры подтверждения"
        }
    }
}

public enum AccountDeletionRemoteError: Error, Equatable, Sendable {
    case invalidCode(attemptsRemaining: Int?)
    case codeExpired
    case attemptsExhausted
    case alreadyCompleted
    case malformedResponse
}

extension AccountDeletionRemoteError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .invalidCode(attemptsRemaining):
            if let attemptsRemaining {
                return "Неверный код. Осталось попыток: \(attemptsRemaining)."
            }
            return "Неверный код"
        case .codeExpired:
            return "Срок действия кода истёк. Запросите новый код."
        case .attemptsExhausted:
            return "Попытки исчерпаны. Запросите новый код."
        case .alreadyCompleted:
            return "Удаление уже обработано сервером"
        case .malformedResponse:
            return "Сервер вернул неподдерживаемый ответ"
        }
    }
}
