import Foundation

/// Domain errors may opt in by selecting a client-owned, closed error code.
/// They deliberately cannot supply presentation text: doing so would let a
/// server response, URL, filesystem path or SDK diagnostic cross the UI
/// boundary under the guise of `LocalizedError`.
public protocol NexusUserPresentableError: Error, Sendable {
    var nexusUserFacingErrorCode: NexusUserFacingErrorCode { get }
}

public enum NexusUserFacingErrorCode: Equatable, Sendable {
    case offline
    case timeout
    case authenticationRequired
    case permissionDenied
    case notFound
    case conflict
    case rateLimited
    case serviceUnavailable
    case invalidInput
    case invalidResponse
    case payloadTooLarge
    case updateRequired
    case storageUnavailable
    case generic
}

public enum NexusUserFacingErrorKind: Equatable, Sendable {
    case offline
    case timeout
    case authentication
    case permission
    case notFound
    case conflict
    case rateLimited
    case unavailable
    case invalidData
    case storage
    case generic
}

public struct NexusUserFacingErrorPresentation: Equatable, Sendable {
    public let code: NexusUserFacingErrorCode
    public let kind: NexusUserFacingErrorKind
    public let message: String
    public let isRetryable: Bool

    public init(
        code: NexusUserFacingErrorCode,
        kind: NexusUserFacingErrorKind,
        message: String,
        isRetryable: Bool
    ) {
        self.code = code
        self.kind = kind
        self.message = message
        self.isRetryable = isRetryable
    }
}

/// Converts transport/domain failures into short, non-technical UI copy.
/// Arbitrary `localizedDescription`, response bodies and server messages are
/// deliberately ignored so internal domains, URLs and credentials cannot be
/// rendered in banners or blocking states.
public enum NexusUserFacingError {
    public static func presentation(
        for error: any Error,
        unknownCode: NexusUserFacingErrorCode = .generic
    ) -> NexusUserFacingErrorPresentation? {
        if error is CancellationError { return nil }

        if let nexusError = error as? NexusError {
            return presentation(for: nexusError)
        }

        if let urlError = error as? URLError {
            return presentation(for: urlError)
        }

        if let presentable = error as? any NexusUserPresentableError {
            return presentation(forCode: presentable.nexusUserFacingErrorCode)
        }

        // Bridging reads only the numeric domain/code pair. Never inspect
        // localizedDescription, localizedFailureReason or userInfo here.
        let bridged = error as NSError
        if bridged.domain == NSURLErrorDomain
            || bridged.domain == "kCFErrorDomainCFNetwork"
        {
            return presentationForURLCode(bridged.code)
        }

        return presentation(forCode: unknownCode)
    }

    public static func message(
        for error: any Error,
        unknownCode: NexusUserFacingErrorCode = .generic
    ) -> String? {
        presentation(for: error, unknownCode: unknownCode)?.message
    }

    private static func presentation(
        for error: NexusError
    ) -> NexusUserFacingErrorPresentation? {
        switch error {
        case .invalidInput:
            // The associated message is useful to the domain layer but is not
            // a trusted UI value. It may contain a field name, path, URL or a
            // future server-provided validation string.
            return presentation(forCode: .invalidInput)
        case .unauthenticated:
            return presentation(forCode: .authenticationRequired)
        case .forbidden:
            return presentation(forCode: .permissionDenied)
        case .notFound:
            return presentation(forCode: .notFound)
        case .conflict:
            return presentation(forCode: .conflict)
        case .rateLimited:
            return presentation(forCode: .rateLimited)
        case .transport:
            return presentation(forCode: .offline)
        case .timeout:
            return presentation(forCode: .timeout)
        case .cancelled:
            return nil
        case let .server(status, _, _):
            // Backend code/message remain available for recovery and redacted
            // diagnostics. Only the HTTP class crosses this UI boundary.
            switch status {
            case 401:
                return presentation(forCode: .authenticationRequired)
            case 403:
                return presentation(forCode: .permissionDenied)
            case 404, 410:
                return presentation(forCode: .notFound)
            case 408:
                return presentation(forCode: .timeout)
            case 409:
                return presentation(forCode: .conflict)
            case 413:
                return presentation(forCode: .payloadTooLarge)
            case 426:
                return presentation(forCode: .updateRequired)
            case 429:
                return presentation(forCode: .rateLimited)
            case 500...599:
                return presentation(forCode: .serviceUnavailable)
            case 400, 422:
                return presentation(forCode: .invalidInput)
            default:
                return presentation(forCode: .generic)
            }
        case .decoding:
            return presentation(forCode: .invalidResponse)
        case .storage:
            return presentation(forCode: .storageUnavailable)
        case .invariantViolation:
            return presentation(forCode: .generic)
        }
    }

    private static func presentation(
        for error: URLError
    ) -> NexusUserFacingErrorPresentation? {
        switch error.code {
        case .cancelled:
            nil
        case .timedOut:
            presentation(forCode: .timeout)
        case .notConnectedToInternet,
             .cannotFindHost,
             .cannotConnectToHost,
             .dnsLookupFailed,
             .networkConnectionLost,
             .internationalRoamingOff,
             .dataNotAllowed:
            presentation(forCode: .offline)
        case .userAuthenticationRequired:
            presentation(forCode: .authenticationRequired)
        case .secureConnectionFailed,
             .serverCertificateHasBadDate,
             .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid,
             .clientCertificateRejected,
             .clientCertificateRequired:
            presentation(forCode: .serviceUnavailable)
        default:
            presentation(forCode: .serviceUnavailable)
        }
    }

    private static func presentationForURLCode(
        _ rawValue: Int
    ) -> NexusUserFacingErrorPresentation? {
        if rawValue == URLError.cancelled.rawValue { return nil }
        if rawValue == URLError.timedOut.rawValue {
            return presentation(forCode: .timeout)
        }
        if rawValue == URLError.userAuthenticationRequired.rawValue {
            return presentation(forCode: .authenticationRequired)
        }
        return presentation(forCode: .offline)
    }

    private static func presentation(
        forCode code: NexusUserFacingErrorCode
    ) -> NexusUserFacingErrorPresentation {
        switch code {
        case .offline:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .offline,
                message: "Нет подключения. Проверьте интернет и повторите.",
                isRetryable: true
            )
        case .timeout:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .timeout,
                message: "Сервер не ответил. Попробуйте ещё раз.",
                isRetryable: true
            )
        case .authenticationRequired:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .authentication,
                message: "Сессия завершена. Войдите снова.",
                isRetryable: false
            )
        case .permissionDenied:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .permission,
                message: "Это действие сейчас недоступно.",
                isRetryable: false
            )
        case .notFound:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .notFound,
                message: "Данные больше недоступны.",
                isRetryable: false
            )
        case .conflict:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .conflict,
                message: "Данные изменились. Обновите и повторите.",
                isRetryable: true
            )
        case .rateLimited:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .rateLimited,
                message: "Слишком много попыток. Попробуйте позже.",
                isRetryable: true
            )
        case .serviceUnavailable:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .unavailable,
                message: "Сервис временно недоступен. Попробуйте позже.",
                isRetryable: true
            )
        case .invalidInput:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .invalidData,
                message: "Проверьте введённые данные и повторите.",
                isRetryable: false
            )
        case .invalidResponse:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .invalidData,
                message: "Не удалось обработать ответ сервера.",
                isRetryable: false
            )
        case .payloadTooLarge:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .invalidData,
                message: "Файл или данные слишком большие.",
                isRetryable: false
            )
        case .updateRequired:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .unavailable,
                message: "Обновите Nexus, чтобы продолжить.",
                isRetryable: false
            )
        case .storageUnavailable:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .storage,
                message: "Не удалось сохранить данные на устройстве.",
                isRetryable: true
            )
        case .generic:
            NexusUserFacingErrorPresentation(
                code: code,
                kind: .generic,
                message: "Не удалось выполнить действие. Попробуйте ещё раз.",
                isRetryable: true
            )
        }
    }
}
