import NexusDesignSystem
import NexusDomain
import NexusMascot
import Observation
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Compact, system-native authentication flow. Authentication state and all
/// validation remain owned by `AuthStore`; this view never invents a success
/// state before the backend confirms it.
public struct NexusAuthView: View {
    @Bindable private var store: AuthStore
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedField: AuthFocusField?
    @State private var confirmsRegistrationRestart = false
    @State private var confirmsSessionRestart = false

    public init(store: AuthStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            authBackground
                .ignoresSafeArea()

            switch store.route {
            case .bootstrapping:
                bootstrappingView
            case .authenticated:
                EmptyView()
            default:
                authFlow
            }
        }
        .onAppear(perform: store.start)
        .task(id: routeKey) {
            guard routeKey == "session-recovery" else { return }
            // Let the accepted verify/set-profile operation unwind first, then
            // retry only `/users/me`. This never resubmits the one-time code.
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            store.retrySessionRecovery()
        }
        .onChange(of: routeKey, initial: true) { _, value in
            switch value {
            case let route where route.hasPrefix("email-"):
                focusedField = .email
            case "code":
                focusedField = .code
            case "profile":
                focusedField = .displayName
            default:
                focusedField = nil
            }
        }
        .toolbar {
            #if os(iOS)
            if focusedField == .code {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(copy("Продолжить", "Continue")) {
                        store.submitCode()
                    }
                    .disabled(
                        store.isWorking
                            || store.verificationCooldownSeconds > 0
                            || !store.canSubmitCode
                    )
                }
            }
            #endif
        }
        .confirmationDialog(
            copy("Начать регистрацию заново?", "Restart registration?"),
            isPresented: $confirmsRegistrationRestart,
            titleVisibility: .visible
        ) {
            Button(
                copy("Начать заново", "Restart"),
                role: .destructive,
                action: store.restartRegistration
            )
            Button(copy("Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(copy(
                "Введённые имя и ник будут удалены.",
                "The entered name and username will be deleted."
            ))
        }
        .confirmationDialog(
            copy("Начать вход заново?", "Start sign-in again?"),
            isPresented: $confirmsSessionRestart,
            titleVisibility: .visible
        ) {
            Button(copy("Выйти и начать заново", "Sign out and restart"),
                   role: .destructive) {
                store.logout()
            }
            Button(copy("Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(copy(
                "Сохранённая сессия будет удалена. Новый код потребуется запросить заново.",
                "The saved session will be removed and you’ll need to request a new code."
            ))
        }
        .animation(
            NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
            value: routeKey
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.successNotice
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.errorMessage != nil
        )
    }

    private var authFlow: some View {
        VStack(spacing: 0) {
            navigationBar

            ScrollView {
                routeContent
                    .frame(maxWidth: 390)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, NexusSpacing.lg)
                    .padding(.top, 18)
                    .padding(.bottom, NexusSpacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private var navigationBar: some View {
        HStack(spacing: 0) {
            Group {
                if case .code = store.route {
                    Button(action: store.changeEmail) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .frame(
                                width: NexusControlMetric.minimumTouch,
                                height: NexusControlMetric.minimumTouch
                            )
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .foregroundStyle(NexusColor.electricBlue)
                    .disabled(store.isWorking)
                    .accessibilityLabel(copy("Назад", "Back"))
                } else if case .profileSetup = store.route {
                    Button(action: requestRegistrationRestart) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .frame(
                                width: NexusControlMetric.minimumTouch,
                                height: NexusControlMetric.minimumTouch
                            )
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .foregroundStyle(NexusColor.electricBlue)
                    .disabled(store.isWorking)
                    .accessibilityLabel(copy(
                        "Начать регистрацию заново",
                        "Restart registration"
                    ))
                } else {
                    Color.clear
                        .frame(
                            width: NexusControlMetric.minimumTouch,
                            height: NexusControlMetric.minimumTouch
                        )
                        .accessibilityHidden(true)
                }
            }

            Text(navigationTitle)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .contentTransition(
                    reduceMotion ? .identity : .interpolate
                )
                .animation(
                    NexusMotion.resolved(
                        .quick,
                        reduceMotion: reduceMotion
                    ),
                    value: navigationTitle
                )

            Color.clear
                .frame(
                    width: NexusControlMetric.minimumTouch,
                    height: NexusControlMetric.minimumTouch
                )
                .accessibilityHidden(true)
        }
        .frame(minHeight: NexusControlMetric.minimumTouch)
        .padding(.horizontal, NexusSpacing.xs)
        .background(authBackground.opacity(0.96))
        .overlay(alignment: .bottom) {
            Divider().opacity(0.45)
        }
    }

    @ViewBuilder
    private var routeContent: some View {
        switch store.route {
        case let .email(mode):
            emailStep(mode: mode)
                .transition(
                    NexusMotion.directionalTransition(
                        edge: .leading,
                        reduceMotion: reduceMotion
                    )
                )
        case let .code(challenge):
            codeStep(challenge: challenge)
                .transition(
                    NexusMotion.directionalTransition(
                        edge: .trailing,
                        reduceMotion: reduceMotion
                    )
                )
        case .profileSetup:
            profileStep
                .transition(
                    NexusMotion.directionalTransition(
                        edge: .trailing,
                        reduceMotion: reduceMotion
                    )
                )
        case .sessionRecovery:
            sessionRecoveryStep
                .transition(
                    NexusMotion.presentationTransition(
                        reduceMotion: reduceMotion
                    )
                )
        case .bootstrapping, .authenticated:
            EmptyView()
        }
    }

    private func emailStep(mode: AuthMode) -> some View {
        VStack(spacing: 0) {
            NexiView(
                mood: AuthMascotPresentation.mood(for: .email),
                size: 112,
                isInteractive: true,
                accessibilityLabel: copy(
                    "Nexi приветствует вас в Nexus",
                    "Nexi welcomes you to Nexus"
                )
            )
                .padding(.top, NexusSpacing.xs)
                .nexusStaggeredEntrance(index: 0, offset: 8)

            Text("Nexus")
                .font(.title.bold())
                .foregroundStyle(.primary)
                .padding(.top, NexusSpacing.sm)
                .padding(.bottom, NexusSpacing.lg)
                .nexusStaggeredEntrance(index: 1, offset: 8)

            stepHeading(
                title: mode == .signIn
                    ? copy("Ваш email", "Your email")
                    : copy("Регистрация", "Create account"),
                subtitle: copy(
                    "Введите адрес почты — мы отправим код подтверждения.",
                    "Enter your email and we’ll send a verification code."
                )
            )
            .nexusStaggeredEntrance(index: 2, offset: 8)

            AuthTextField(
                title: copy("Электронная почта", "Email address"),
                systemImage: "envelope",
                text: $store.email,
                kind: .email
            )
            .focused($focusedField, equals: .email)
            .disabled(store.activeOperation == .sendEmail)
            .submitLabel(.continue)
            .onSubmit(store.submitEmail)
            .onChange(of: store.email) {
                store.emailInputDidChange()
            }
            .padding(.top, NexusSpacing.lg)

            errorNotice
                .padding(.top, store.errorMessage == nil ? 0 : NexusSpacing.sm)

            primaryButton(
                title: sendCodeActionTitle,
                isLoading: store.activeOperation == .sendEmail,
                isDisabled: store.isWorking
                    || store.sendCodeCooldownSeconds > 0
                    || !store.canSubmitEmail,
                action: store.submitEmail
            )
            .padding(.top, NexusSpacing.lg)

            Button {
                store.chooseMode(mode == .signIn ? .registration : .signIn)
            } label: {
                Text(mode == .signIn
                     ? copy("Нет аккаунта? Зарегистрироваться", "No account? Sign up")
                     : copy("Уже есть аккаунт? Войти", "Already have an account? Sign in"))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: NexusControlMetric.minimumTouch)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.electricBlue)
            .disabled(store.isWorking)
            .padding(.top, NexusSpacing.sm)
        }
    }

    private func codeStep(challenge: PendingAuthChallenge) -> some View {
        VStack(spacing: 0) {
            NexiView(
                mood: AuthMascotPresentation.mood(for: .code),
                size: 116,
                isInteractive: true,
                accessibilityLabel: copy(
                    "Письмо с кодом отправлено",
                    "Verification email sent"
                )
            )
                .padding(.bottom, NexusSpacing.lg)
                .nexusStaggeredEntrance(index: 0, offset: 8)

            stepHeading(
                title: copy("Введите код", "Enter code"),
                subtitle: copy(
                    "Код отправлен на \(challenge.email)",
                    "We sent a code to \(challenge.email)"
                )
            )
            .nexusStaggeredEntrance(index: 1, offset: 8)

            Button(action: store.changeEmail) {
                Text(copy("Изменить адрес", "Change email"))
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: NexusControlMetric.minimumTouch)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.electricBlue)
            .disabled(store.isWorking)

            AuthTextField(
                title: copy("Код подтверждения", "Verification code"),
                systemImage: "number",
                text: $store.code,
                kind: .oneTimeCode,
                centered: true
            )
            .focused($focusedField, equals: .code)
            .disabled(store.activeOperation == .verifyCode)
            .submitLabel(.continue)
            .onSubmit(store.submitCode)
            .onChange(of: store.code) {
                store.codeInputDidChange()
            }
            .padding(.top, NexusSpacing.sm)

            successNotice
                .padding(.top, store.successNotice == nil ? 0 : NexusSpacing.sm)
            errorNotice
                .padding(.top, store.errorMessage == nil ? 0 : NexusSpacing.sm)

            primaryButton(
                title: verificationActionTitle,
                isLoading: store.activeOperation == .verifyCode,
                isDisabled: store.isWorking
                    || store.verificationCooldownSeconds > 0
                    || !store.canSubmitCode,
                action: store.submitCode
            )
            .padding(.top, NexusSpacing.lg)

            Button(action: store.resendCode) {
                HStack(spacing: NexusSpacing.xs) {
                    if store.activeOperation == .resendCode {
                        ProgressView()
                            .controlSize(.small)
                        Text(copy("Отправляем…", "Sending…"))
                            .foregroundStyle(.secondary)
                    } else if store.sendCodeCooldownSeconds > 0 {
                        Group {
                            if store.sendCodeCooldownIsServerEnforced {
                                Text(copy(
                                    "Лимит сервера · \(cooldownClock(store.sendCodeCooldownSeconds))",
                                    "Server limit · \(cooldownClock(store.sendCodeCooldownSeconds))"
                                ))
                            } else {
                                Text(copy(
                                    "Новый код через \(cooldownClock(store.sendCodeCooldownSeconds))",
                                    "New code in \(cooldownClock(store.sendCodeCooldownSeconds))"
                                ))
                            }
                        }
                        .foregroundStyle(.secondary)
                    } else {
                        Text(resendActionTitle)
                            .foregroundStyle(NexusColor.electricBlue)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: NexusControlMetric.minimumTouch)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .disabled(store.isWorking || store.sendCodeCooldownSeconds > 0)
            .padding(.top, NexusSpacing.sm)
        }
    }

    private var profileStep: some View {
        VStack(spacing: 0) {
            NexiView(
                mood: AuthMascotPresentation.mood(for: .profile),
                size: 116,
                isInteractive: true,
                accessibilityLabel: copy(
                    "Настройка профиля",
                    "Profile setup"
                )
            )
                .padding(.bottom, NexusSpacing.lg)
                .nexusStaggeredEntrance(index: 0, offset: 8)

            stepHeading(
                title: copy("Ваш профиль", "Your profile"),
                subtitle: copy(
                    "Добавьте имя и уникальный ник. Их можно изменить позже.",
                    "Add your name and a unique username. You can change them later."
                )
            )
            .nexusStaggeredEntrance(index: 1, offset: 8)

            VStack(spacing: 0) {
                AuthTextField(
                    title: copy("Имя", "Name"),
                    systemImage: "person",
                    text: $store.displayName,
                    kind: .displayName,
                    grouped: true
                )
                .focused($focusedField, equals: .displayName)
                .disabled(store.activeOperation == .completeProfile)
                .submitLabel(.next)
                .onSubmit { focusedField = .username }
                .onChange(of: store.displayName) {
                    store.profileInputDidChange()
                }

                Divider()
                    .padding(.leading, 52)

                AuthTextField(
                    title: copy("Имя пользователя", "Username"),
                    systemImage: "at",
                    text: $store.username,
                    kind: .username,
                    grouped: true,
                    trailingText: "4–20"
                )
                .focused($focusedField, equals: .username)
                .disabled(store.activeOperation == .completeProfile)
                .submitLabel(.done)
                .onSubmit(store.submitProfile)
                .onChange(of: store.username) {
                    store.profileInputDidChange()
                }
            }
            .background(authGroupedBackground, in: RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            ))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
            .padding(.top, NexusSpacing.lg)

            Text(copy(
                "Ник: 4–20 латинских букв, цифр или символов подчёркивания.",
                "Username: 4–20 Latin letters, numbers, or underscores."
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NexusSpacing.md)
            .padding(.top, NexusSpacing.xs)

            errorNotice
                .padding(.top, store.errorMessage == nil ? 0 : NexusSpacing.sm)

            primaryButton(
                title: profileActionTitle,
                isLoading: store.activeOperation == .completeProfile,
                isDisabled: store.isWorking
                    || store.verificationCooldownSeconds > 0
                    || !store.canSubmitProfile,
                action: store.submitProfile
            )
            .padding(.top, NexusSpacing.lg)
        }
    }

    private var sessionRecoveryStep: some View {
        VStack(spacing: 0) {
            stepSymbol(
                "arrow.triangle.2.circlepath.circle",
                accessibilityLabel: copy(
                    "Восстанавливаем принятую сессию",
                    "Recovering accepted session"
                )
            )
            .padding(.bottom, NexusSpacing.lg)
            .nexusStaggeredEntrance(index: 0, offset: 8)

            stepHeading(
                title: copy("Код принят", "Code accepted"),
                subtitle: copy(
                    "Повторно вводить код не нужно. Загружаем ваш профиль с сервера.",
                    "There is no need to enter the code again. We’re loading your profile."
                )
            )
            .nexusStaggeredEntrance(index: 1, offset: 8)

            errorNotice
                .padding(.top, store.errorMessage == nil ? 0 : NexusSpacing.lg)

            primaryButton(
                title: copy("Повторить загрузку", "Retry loading"),
                isLoading: store.activeOperation == .recoverSession,
                isDisabled: store.isWorking,
                action: store.retrySessionRecovery
            )
            .padding(.top, NexusSpacing.lg)

            Button {
                confirmsSessionRestart = true
            } label: {
                HStack(spacing: NexusSpacing.xs) {
                    if store.activeOperation == .logout {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(copy("Войти заново", "Start sign-in again"))
                }
                .font(.subheadline.weight(.semibold))
                .frame(
                    maxWidth: .infinity,
                    minHeight: NexusControlMetric.minimumTouch
                )
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.electricBlue)
            .disabled(store.isWorking)
            .padding(.top, NexusSpacing.sm)
        }
    }

    private var bootstrappingView: some View {
        VStack(spacing: NexusSpacing.lg) {
            NexiView(
                mood: AuthMascotPresentation.mood(for: .bootstrapping),
                size: 116,
                isInteractive: false,
                accessibilityLabel: copy(
                    "Nexi восстанавливает вашу сессию",
                    "Nexi is restoring your session"
                )
            )
            Text("Nexus")
                .font(.title.bold())
            ProgressView()
                .tint(NexusColor.electricBlue)
                .accessibilityLabel(copy(
                    "Восстанавливаем сессию",
                    "Restoring session"
                ))
        }
        .accessibilityElement(children: .contain)
        .nexusEntrance(offset: 8)
    }

    private func stepHeading(title: String, subtitle: String) -> some View {
        VStack(spacing: NexusSpacing.xs) {
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func stepSymbol(
        _ systemName: String,
        accessibilityLabel: String
    ) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 36, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(NexusColor.electricBlue)
            .frame(width: 78, height: 78)
            .background(
                NexusColor.electricBlue.opacity(0.12),
                in: Circle()
            )
            .accessibilityLabel(accessibilityLabel)
    }

    private func primaryButton(
        title: String,
        isLoading: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Text(title)
                    .opacity(isLoading ? 0 : 1)
                    .transition(.opacity)
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .accessibilityLabel(copy("Загрузка", "Loading"))
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .padding(.horizontal, NexusSpacing.sm)
            .background(
                (isDisabled && !isLoading
                    ? Color.secondary : NexusColor.electricBlue),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isLoading || isDisabled)
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: isLoading
        )
    }

    @ViewBuilder
    private var successNotice: some View {
        if store.successNotice == .codeSent {
            Label(
                copy("Код отправлен", "Code sent"),
                systemImage: "checkmark.circle.fill"
            )
            .font(.footnote.weight(.semibold))
            .foregroundStyle(NexusColor.success)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isStaticText)
            .transition(
                reduceMotion
                    ? .identity
                    : .opacity.combined(with: .move(edge: .top))
            )
        }
    }

    @ViewBuilder
    private var errorNotice: some View {
        if let message = store.errorMessage {
            VStack(alignment: .leading, spacing: NexusSpacing.xs) {
                Label {
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill")
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(copy(
                    "Ошибка. \(message)",
                    "Error. \(message)"
                ))
                if let mode = store.suggestedEmailMode {
                    Button {
                        store.chooseMode(mode)
                    } label: {
                        Text(mode == .registration
                             ? copy("Создать аккаунт", "Create account")
                             : copy("Перейти ко входу", "Go to sign in"))
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .foregroundStyle(NexusColor.electricBlue)
                    .disabled(store.isWorking)
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(NexusColor.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .transition(
                reduceMotion
                    ? .identity
                    : .opacity.combined(with: .move(edge: .top))
            )
        }
    }

    private var navigationTitle: String {
        switch store.route {
        case let .email(mode):
            mode == .signIn
                ? copy("Вход", "Sign in")
                : copy("Регистрация", "Sign up")
        case .code:
            copy("Подтверждение", "Verification")
        case .profileSetup:
            copy("Профиль", "Profile")
        case .sessionRecovery:
            copy("Вход", "Sign in")
        case .bootstrapping, .authenticated:
            "Nexus"
        }
    }

    private var routeKey: String {
        switch store.route {
        case .bootstrapping: "bootstrapping"
        case let .email(mode): "email-\(mode.rawValue)"
        case .code: "code"
        case .profileSetup: "profile"
        case .sessionRecovery: "session-recovery"
        case .authenticated: "authenticated"
        }
    }

    private var sendCodeActionTitle: String {
        guard store.sendCodeCooldownSeconds > 0 else {
            return copy("Продолжить", "Continue")
        }
        let time = cooldownClock(store.sendCodeCooldownSeconds)
        if store.sendCodeCooldownIsServerEnforced {
            return copy(
                "Лимит сервера · \(time)",
                "Server limit · \(time)"
            )
        }
        return copy(
            "Повтор через \(time)",
            "Retry in \(time)"
        )
    }

    private var resendActionTitle: String {
        guard store.resendAttemptsRemaining == 0 else {
            return copy("Отправить снова", "Send again")
        }
        return copy(
            "Отправить снова · интервал 1 мин.",
            "Send again · 1 min interval"
        )
    }

    private var verificationActionTitle: String {
        guard store.verificationCooldownSeconds > 0 else {
            return copy("Продолжить", "Continue")
        }
        let time = cooldownClock(store.verificationCooldownSeconds)
        return copy(
            "Лимит сервера · \(time)",
            "Server limit · \(time)"
        )
    }

    private var profileActionTitle: String {
        guard store.verificationCooldownSeconds > 0 else {
            return copy("Готово", "Done")
        }
        let time = cooldownClock(store.verificationCooldownSeconds)
        return copy(
            "Лимит сервера · \(time)",
            "Server limit · \(time)"
        )
    }

    private func cooldownClock(_ seconds: Int) -> String {
        let bounded = max(0, seconds)
        let minutes = bounded / 60
        let remainder = bounded % 60
        guard minutes > 0 else {
            return copy("\(remainder) сек.", "\(remainder)s")
        }
        let padded = remainder < 10 ? "0\(remainder)" : "\(remainder)"
        return "\(minutes):\(padded)"
    }

    private var authBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemBackground)
        #elseif canImport(AppKit)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color.black
        #endif
    }

    private var authGroupedBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #elseif canImport(AppKit)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.primary.opacity(0.06)
        #endif
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? ru : en
    }

    private func requestRegistrationRestart() {
        guard store.hasProfileDraft else {
            store.restartRegistration()
            return
        }
        confirmsRegistrationRestart = true
    }
}

enum AuthMascotStep: Sendable {
    case bootstrapping
    case email
    case code
    case profile
}

enum AuthMascotPresentation {
    static func mood(for step: AuthMascotStep) -> NexiMood {
        switch step {
        case .bootstrapping:
            .thinking
        case .email:
            .greeting
        case .code:
            .sending
        case .profile:
            .working
        }
    }
}

private struct AuthTextField: View {
    let title: String
    let systemImage: String
    @Binding var text: String
    let kind: NexusInputKind
    var centered = false
    var grouped = false
    var trailingText: String?

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        HStack(spacing: NexusSpacing.sm) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(NexusColor.electricBlue)
                .frame(width: 24)
                .accessibilityHidden(true)

            TextField(title, text: $text)
                .font(centered ? .title3.monospacedDigit() : .body)
                .multilineTextAlignment(centered ? .center : .leading)
                .autocorrectionDisabled(kind != .displayName)
                .modifier(AuthInputBehavior(kind: kind))
                .frame(maxWidth: .infinity, minHeight: NexusControlMetric.minimumTouch)
                .accessibilityLabel(title)

            if let trailingText {
                Text(trailingText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, NexusSpacing.md)
        .padding(.vertical, grouped ? NexusSpacing.xxs : NexusSpacing.xs)
        .background {
            if !grouped {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fieldBackground)
            }
        }
        .overlay {
            if !grouped {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        Color.primary.opacity(differentiate ? 0.28 : 0.14),
                        lineWidth: differentiate ? 1.5 : 0.75
                    )
            }
        }
    }

    private var fieldBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemBackground)
        #elseif canImport(AppKit)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.primary.opacity(0.06)
        #endif
    }
}

private struct AuthInputBehavior: ViewModifier {
    let kind: NexusInputKind

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        switch kind {
        case .email:
            content
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
        case .oneTimeCode:
            content
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
        case .username:
            content
                .keyboardType(.asciiCapable)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
        case .displayName:
            content
                .textContentType(.name)
                .textInputAutocapitalization(.words)
        case .standard:
            content
        }
        #else
        content
        #endif
    }
}

private enum AuthFocusField: Hashable {
    case email
    case code
    case displayName
    case username
}
