import Foundation
import NexusLocalization

/// Stable, non-sensitive presentation states emitted by `AuthStore`.
/// Transport/backend error text is intentionally never carried as payload.
public enum AuthUserMessage: Equatable, Sendable {
    case recoveryAccepted
    case acceptedCodeStorageFailed
    case profileCreatedRecovery
    case sessionExpired
    case profileUnavailable
    case invalidEmail
    case invalidCode
    case invalidUsername
    case invalidDisplayName
    case accountNotFound
    case emailAlreadyRegistered
    case accountBlocked
    case invalidOrExpiredCode
    case usernameTaken
    case rateLimited(seconds: Int)
    case authorizationRequired
    case forbidden
    case notFound
    case conflict
    case transport
    case timeout
    case cancelled
    case rejected
    case payloadTooLarge
    case updateRequired
    case serverUnavailable
    case unsupportedResponse
    case storage
    case requestFailed

    /// Locale-explicit presentation prevents the store from caching a string
    /// produced under a stale `Locale.current` value.
    public func localized(locale: Locale) -> String {
        AuthCopy.message(self, locale: locale)
    }
}

enum AuthCopy {
    static func continueAction(locale: Locale) -> String {
        text("auth.action.continue", "Продолжить", locale)
    }

    static func cancel(locale: Locale) -> String {
        text("auth.action.cancel", "Отмена", locale)
    }

    static func back(locale: Locale) -> String {
        text("auth.action.back", "Назад", locale)
    }

    static func loading(locale: Locale) -> String {
        text("auth.state.loading", "Загрузка", locale)
    }

    static func registrationRestartTitle(locale: Locale) -> String {
        text(
            "auth.registration_restart.title",
            "Начать регистрацию заново?",
            locale
        )
    }

    static func registrationRestartAction(locale: Locale) -> String {
        text("auth.registration_restart.action", "Начать заново", locale)
    }

    static func registrationRestartAccessibility(locale: Locale) -> String {
        text(
            "auth.registration_restart.accessibility",
            "Начать регистрацию заново",
            locale
        )
    }

    static func registrationRestartBody(locale: Locale) -> String {
        text(
            "auth.registration_restart.body",
            "Введённые имя и ник будут удалены.",
            locale
        )
    }

    static func sessionRestartTitle(locale: Locale) -> String {
        text(
            "auth.session_restart.title",
            "Начать вход заново?",
            locale
        )
    }

    static func sessionRestartAction(locale: Locale) -> String {
        text(
            "auth.session_restart.action",
            "Выйти и начать заново",
            locale
        )
    }

    static func sessionRestartBody(locale: Locale) -> String {
        text(
            "auth.session_restart.body",
            "Сохранённая сессия будет удалена. Новый код потребуется запросить заново.",
            locale
        )
    }

    static func emailTitle(signingIn: Bool, locale: Locale) -> String {
        signingIn
            ? text("auth.email.title.sign_in", "Ваш email", locale)
            : text("auth.email.title.registration", "Регистрация", locale)
    }

    static func emailSubtitle(locale: Locale) -> String {
        text(
            "auth.email.subtitle",
            "Введите адрес почты — мы отправим код подтверждения.",
            locale
        )
    }

    static func emailField(locale: Locale) -> String {
        text("auth.email.field", "Электронная почта", locale)
    }

    static func emailModeSwitch(signingIn: Bool, locale: Locale) -> String {
        signingIn
            ? text(
                "auth.email.switch_to_registration",
                "Нет аккаунта? Зарегистрироваться",
                locale
            )
            : text(
                "auth.email.switch_to_sign_in",
                "Уже есть аккаунт? Войти",
                locale
            )
    }

    static func verificationEmailSentAccessibility(locale: Locale) -> String {
        text(
            "auth.code.email_sent.accessibility",
            "Письмо с кодом отправлено",
            locale
        )
    }

    static func codeTitle(locale: Locale) -> String {
        text("auth.code.title", "Введите код", locale)
    }

    static func codeSentTo(_ email: String, locale: Locale) -> String {
        format(
            "auth.code.sent_to",
            "Код отправлен на %@",
            locale,
            email
        )
    }

    static func changeEmail(locale: Locale) -> String {
        text("auth.code.change_email", "Изменить адрес", locale)
    }

    static func codeField(locale: Locale) -> String {
        text("auth.code.field", "Код подтверждения", locale)
    }

    static func sending(locale: Locale) -> String {
        text("auth.code.sending", "Отправляем…", locale)
    }

    static func serverLimit(_ time: String, locale: Locale) -> String {
        format("auth.cooldown.server_limit", "Лимит сервера · %@", locale, time)
    }

    static func newCodeIn(_ time: String, locale: Locale) -> String {
        format("auth.cooldown.new_code", "Новый код через %@", locale, time)
    }

    static func retryIn(_ time: String, locale: Locale) -> String {
        format("auth.cooldown.retry", "Повтор через %@", locale, time)
    }

    static func seconds(_ count: Int, locale: Locale) -> String {
        let format = text(
            "auth.cooldown.seconds",
            "%lld сек.",
            locale
        )
        return String(
            format: format,
            locale: locale,
            arguments: [Int64(max(0, count))]
        )
    }

    static func sendAgain(escalated: Bool, locale: Locale) -> String {
        escalated
            ? text(
                "auth.code.send_again_escalated",
                "Отправить снова · интервал 1 мин.",
                locale
            )
            : text("auth.code.send_again", "Отправить снова", locale)
    }

    static func profileSetupAccessibility(locale: Locale) -> String {
        text(
            "auth.profile.setup.accessibility",
            "Настройка профиля",
            locale
        )
    }

    static func profileTitle(locale: Locale) -> String {
        text("auth.profile.title", "Ваш профиль", locale)
    }

    static func profileSubtitle(locale: Locale) -> String {
        text(
            "auth.profile.subtitle",
            "Добавьте имя и уникальный ник. Их можно изменить позже.",
            locale
        )
    }

    static func displayNameField(locale: Locale) -> String {
        text("auth.profile.name_field", "Имя", locale)
    }

    static func usernameField(locale: Locale) -> String {
        text("auth.profile.username_field", "Имя пользователя", locale)
    }

    static func usernameHint(locale: Locale) -> String {
        text(
            "auth.profile.username_hint",
            "Ник: 4–20 латинских букв, цифр или символов подчёркивания.",
            locale
        )
    }

    static func sessionRecoveryAccessibility(locale: Locale) -> String {
        text(
            "auth.recovery.accessibility",
            "Восстанавливаем принятую сессию",
            locale
        )
    }

    static func sessionRecoveryTitle(locale: Locale) -> String {
        text("auth.recovery.title", "Код принят", locale)
    }

    static func sessionRecoverySubtitle(locale: Locale) -> String {
        text(
            "auth.recovery.subtitle",
            "Повторно вводить код не нужно. Загружаем ваш профиль с сервера.",
            locale
        )
    }

    static func retryLoading(locale: Locale) -> String {
        text("auth.recovery.retry", "Повторить загрузку", locale)
    }

    static func startSignInAgain(locale: Locale) -> String {
        text("auth.recovery.restart", "Войти заново", locale)
    }

    static func restoringSession(locale: Locale) -> String {
        text(
            "auth.bootstrap.restoring_session",
            "Восстанавливаем сессию",
            locale
        )
    }

    static func codeSent(locale: Locale) -> String {
        text("auth.notice.code_sent", "Код отправлен", locale)
    }

    static func errorAccessibility(
        _ message: String,
        locale: Locale
    ) -> String {
        format("auth.error.accessibility", "Ошибка. %@", locale, message)
    }

    static func suggestedMode(
        registration: Bool,
        locale: Locale
    ) -> String {
        registration
            ? text("auth.error.create_account", "Создать аккаунт", locale)
            : text("auth.error.go_to_sign_in", "Перейти ко входу", locale)
    }

    static func navigationSignIn(locale: Locale) -> String {
        text("auth.navigation.sign_in", "Вход", locale)
    }

    static func navigationRegistration(locale: Locale) -> String {
        text("auth.navigation.registration", "Регистрация", locale)
    }

    static func navigationVerification(locale: Locale) -> String {
        text("auth.navigation.verification", "Подтверждение", locale)
    }

    static func navigationProfile(locale: Locale) -> String {
        text("auth.navigation.profile", "Профиль", locale)
    }

    static func sendAgain(locale: Locale) -> String {
        text("auth.code.send_again", "Отправить снова", locale)
    }

    static func done(locale: Locale) -> String {
        text("auth.action.done", "Готово", locale)
    }

    static func message(
        _ message: AuthUserMessage,
        locale: Locale
    ) -> String {
        return switch message {
        case .recoveryAccepted:
            text(
                "auth.message.recovery_accepted",
                "Код принят. Сервер ещё восстанавливает профиль — повторно вводить код не нужно.",
                locale
            )
        case .acceptedCodeStorageFailed:
            text(
                "auth.message.accepted_code_storage_failed",
                "Код принят сервером, но сессию не удалось безопасно сохранить. Перезапустите приложение и запросите новый код.",
                locale
            )
        case .profileCreatedRecovery:
            text(
                "auth.message.profile_created_recovery",
                "Профиль создан. Сервер ещё завершает вход — повторно отправлять данные не нужно.",
                locale
            )
        case .sessionExpired:
            text(
                "auth.message.session_expired",
                "Сессия истекла. Войдите снова.",
                locale
            )
        case .profileUnavailable:
            text(
                "auth.message.profile_unavailable",
                "Код уже принят, но профиль пока недоступен. Проверьте подключение и повторите загрузку.",
                locale
            )
        case .invalidEmail:
            text("auth.message.invalid_email", "Введите корректный email", locale)
        case .invalidCode:
            text("auth.message.invalid_code", "Введите код из письма", locale)
        case .invalidUsername:
            text(
                "auth.message.invalid_username",
                "Ник: 4–20 символов, латиница, цифры или _",
                locale
            )
        case .invalidDisplayName:
            text(
                "auth.message.invalid_display_name",
                "Введите отображаемое имя",
                locale
            )
        case .accountNotFound:
            text(
                "auth.message.account_not_found",
                "Аккаунт не найден. Создайте новый.",
                locale
            )
        case .emailAlreadyRegistered:
            text(
                "auth.message.email_already_registered",
                "Этот email уже зарегистрирован. Войдите в аккаунт.",
                locale
            )
        case .accountBlocked:
            text(
                "auth.message.account_blocked",
                "Аккаунт заблокирован",
                locale
            )
        case .invalidOrExpiredCode:
            text(
                "auth.message.invalid_or_expired_code",
                "Код неверный или уже истёк",
                locale
            )
        case .usernameTaken:
            text(
                "auth.message.username_taken",
                "Этот ник уже занят",
                locale
            )
        case let .rateLimited(seconds):
            rateLimited(seconds: seconds, locale: locale)
        case .authorizationRequired:
            text(
                "auth.message.authorization_required",
                "Требуется авторизация",
                locale
            )
        case .forbidden:
            text("auth.message.forbidden", "Доступ запрещён", locale)
        case .notFound:
            text("auth.message.not_found", "Данные не найдены", locale)
        case .conflict:
            text(
                "auth.message.conflict",
                "Данные уже изменились. Обновите и повторите.",
                locale
            )
        case .transport:
            text(
                "auth.message.transport",
                "Нет подключения к серверу",
                locale
            )
        case .timeout:
            text(
                "auth.message.timeout",
                "Сервер не ответил вовремя",
                locale
            )
        case .cancelled:
            text("auth.message.cancelled", "Операция отменена", locale)
        case .rejected:
            text(
                "auth.message.rejected",
                "Сервер отклонил запрос. Проверьте данные и попробуйте ещё раз.",
                locale
            )
        case .payloadTooLarge:
            text(
                "auth.message.payload_too_large",
                "Файл или данные слишком большие.",
                locale
            )
        case .updateRequired:
            text(
                "auth.message.update_required",
                "Требуется обновить приложение.",
                locale
            )
        case .serverUnavailable:
            text(
                "auth.message.server_unavailable",
                "Ошибка сервера. Попробуйте позже.",
                locale
            )
        case .unsupportedResponse:
            text(
                "auth.message.unsupported_response",
                "Сервер вернул неподдерживаемый формат данных",
                locale
            )
        case .storage:
            text(
                "auth.message.storage",
                "Не удалось сохранить данные",
                locale
            )
        case .requestFailed:
            text(
                "auth.message.request_failed",
                "Не удалось выполнить запрос. Попробуйте ещё раз.",
                locale
            )
        }
    }

    private static func rateLimited(
        seconds: Int,
        locale: Locale
    ) -> String {
        let bounded = max(1, min(3_600, seconds))
        let minutes = bounded / 60
        let remainder = bounded % 60
        guard minutes > 0 else {
            let format = text(
                "auth.message.rate_limited_seconds",
                "Слишком много запросов. Лимит сервера: %lld сек.",
                locale
            )
            return String(
                format: format,
                locale: locale,
                arguments: [Int64(remainder)]
            )
        }
        let padded = remainder < 10 ? "0\(remainder)" : "\(remainder)"
        return format(
            "auth.message.rate_limited",
            "Слишком много запросов. Лимит сервера: %@.",
            locale,
            "\(minutes):\(padded)"
        )
    }

    private static func text(
        _ key: StaticString,
        _ defaultValue: String.LocalizationValue,
        _ locale: Locale
    ) -> String {
        NexusLocalizer.string(
            key,
            defaultValue: defaultValue,
            locale: locale
        )
    }

    private static func format(
        _ key: StaticString,
        _ defaultValue: String.LocalizationValue,
        _ locale: Locale,
        _ argument: String
    ) -> String {
        let format = text(key, defaultValue, locale)
        return String(format: format, locale: locale, arguments: [argument])
    }
}
