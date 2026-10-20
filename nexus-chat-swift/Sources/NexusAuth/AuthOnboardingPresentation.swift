import Foundation
import NexusDomain

/// Welcome is a presentation choice, never an authentication state. Existing
/// challenges, recovery and errors always remain immediately actionable.
enum AuthOnboardingPresentation {
    static func showsWelcome(route: AuthRoute, hasEnteredFlow: Bool, hasError: Bool, isWorking: Bool) -> Bool {
        guard !hasEnteredFlow, !hasError, !isWorking, case .email = route else { return false }
        return true
    }

    static func progress(for route: AuthRoute) -> (step: Int, total: Int)? {
        switch route {
        case let .email(mode): (1, mode == .registration ? 3 : 2)
        case let .code(challenge): (2, challenge.mode == .registration ? 3 : 2)
        case .profileSetup: (3, 3)
        case .bootstrapping, .sessionRecovery, .authenticated: nil
        }
    }
}

struct AuthOnboardingCopy {
    let locale: Locale
    private var russian: Bool { locale.language.languageCode?.identifier == "ru" }
    func text(_ ru: String, _ en: String) -> String { russian ? ru : en }
    var welcomeTitle: String { text("Ваши люди.\nВаш Nexus.", "Your people.\nYour Nexus.") }
    var welcomeSubtitle: String { text("Сообщения, звонки и сообщества — всё, чтобы быть рядом.", "Messages, calls and communities. Stay close to the people who matter.") }
    var signIn: String { text("Войти", "Sign in") }
    var register: String { text("Создать аккаунт", "Create account") }
    var emailOnly: String { text("По email. Без номера телефона.", "Use your email. No phone number needed.") }
    var codeExplanation: String { text("Пароль не нужен — вход подтверждается кодом из письма.", "No password needed. Confirm your email with a code.") }
    var help: String { text("Нужна помощь со входом?", "Need help signing in?") }
    var helpTitle: String { text("Вход по email", "Sign in with email") }
    var helpCodeTitle: String { text("Письмо ещё не пришло", "Waiting for your code") }
    var helpCode: String { text("Проверьте адрес почты и папку «Спам». Когда таймер завершится, можно запросить новое письмо. Используйте код из последнего письма.", "Check your email address and spam folder. When the timer ends, you can request a new email. Use the code from the latest email.") }
    var helpAccessTitle: String { text("Нет доступа к почте", "Cannot access your email") }
    var helpAccess: String { text("Сначала восстановите доступ у почтового сервиса. Для входа Nexus требуется код, отправленный на ваш email.", "Restore access with your email provider first. Nexus requires the code sent to your email address to sign in.") }
    var helpPrivacyTitle: String { text("Код — только для вас", "Keep your code private") }
    var helpPrivacy: String { text("Не пересылайте код другим людям. Введите его только в приложении Nexus, где вы запросили вход.", "Do not share your code. Enter it only in the Nexus app where you requested to sign in.") }
    var close: String { text("Готово", "Done") }
    func step(_ step: Int, of total: Int) -> String { text("Шаг \(step) из \(total)", "Step \(step) of \(total)") }
    var codeHint: String { text("Код можно вставить из письма или выбрать в подсказке клавиатуры.", "Paste the code from your email or choose it from keyboard AutoFill.") }
    var profileHint: String { text("Имя будет видно в чатах. Username поможет другим найти вас.", "Your name appears in chats. A username helps others find you.") }
}
