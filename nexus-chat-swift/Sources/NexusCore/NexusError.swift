import Foundation

public enum NexusError: Error, Equatable, Sendable {
    case invalidInput(field: String, message: String)
    case unauthenticated
    case forbidden
    case notFound
    case conflict(code: String?)
    case rateLimited(retryAfter: Duration?)
    case transport
    case timeout
    case cancelled
    case server(status: Int, code: String?, message: String?)
    case decoding
    case storage
    case invariantViolation(String)
}

extension NexusError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .invalidInput(_, message): message
        case .unauthenticated: "Требуется авторизация"
        case .forbidden: "Доступ запрещён"
        case .notFound: "Данные не найдены"
        case .conflict: "Данные уже изменились. Обновите и повторите."
        case .rateLimited: "Слишком много попыток. Попробуйте позже."
        case .transport: "Нет подключения к серверу"
        case .timeout: "Сервер не ответил вовремя"
        case .cancelled: "Операция отменена"
        case let .server(status, _, _):
            switch status {
            case 400, 422:
                "Сервер отклонил запрос. Проверьте данные и попробуйте ещё раз."
            case 408:
                "Сервер не ответил вовремя. Попробуйте ещё раз."
            case 413:
                "Файл или данные слишком большие."
            case 426:
                "Требуется обновить приложение."
            case 500...599:
                "Ошибка сервера. Попробуйте позже."
            default:
                "Не удалось выполнить запрос. Попробуйте ещё раз."
            }
        case .decoding: "Сервер вернул неподдерживаемый формат данных"
        case .storage: "Не удалось сохранить данные"
        case let .invariantViolation(message): message
        }
    }
}
