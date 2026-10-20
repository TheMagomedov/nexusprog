import NexusDesignSystem
import NexusDomain
import Observation
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum AuthNoticeSemanticTone: Equatable, Sendable {
    case success
    case warning
    case critical
}

enum AuthNoticePresentationPolicy {
    static func tone(
        for _: AuthSuccessNotice
    ) -> AuthNoticeSemanticTone {
        .success
    }

    static func tone(
        for _: AuthUserMessage,
        route: AuthRoute
    ) -> AuthNoticeSemanticTone {
        if case .sessionRecovery = route { return .warning }
        return .critical
    }
}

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
    @State private var hasEnteredFlow = false
    @State private var showsEmailHelp = false
    @ScaledMetric(relativeTo: .body) private var brandSize = 76

    public init(store: AuthStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            NexusFormBackground()

            switch store.route {
            case .bootstrapping:
                bootstrappingView
            case .authenticated:
                EmptyView()
            default:
                if showsWelcome {
                    AuthWelcomeView(signIn: { enterFlow(.signIn) }, register: { enterFlow(.registration) })
                } else {
                    authFlow
                }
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
            if value == "code" || value == "profile" || value == "session-recovery" || store.userMessage != nil {
                hasEnteredFlow = true
            }
        }
        .onChange(of: presentationKey, initial: true) { _, value in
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
        .sheet(isPresented: $showsEmailHelp) { AuthEmailHelpView() }
        .toolbar {
            #if os(iOS)
            if focusedField == .code {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AuthCopy.continueAction(locale: locale)) {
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
            AuthCopy.registrationRestartTitle(locale: locale),
            isPresented: $confirmsRegistrationRestart,
            titleVisibility: .visible
        ) {
            Button(
                AuthCopy.registrationRestartAction(locale: locale),
                role: .destructive,
                action: store.restartRegistration
            )
            Button(AuthCopy.cancel(locale: locale), role: .cancel) {}
        } message: {
            Text(AuthCopy.registrationRestartBody(locale: locale))
        }
        .confirmationDialog(
            AuthCopy.sessionRestartTitle(locale: locale),
            isPresented: $confirmsSessionRestart,
            titleVisibility: .visible
        ) {
            Button(AuthCopy.sessionRestartAction(locale: locale),
                   role: .destructive) {
                store.logout()
            }
            Button(AuthCopy.cancel(locale: locale), role: .cancel) {}
        } message: {
            Text(AuthCopy.sessionRestartBody(locale: locale))
        }
        .animation(
            NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
            value: presentationKey
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.successNotice
        )
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: store.userMessage != nil
        )
    }

    private var authFlow: some View {
        VStack(spacing: 0) {
            navigationBar

            ScrollView {
                routeContent
                    .frame(maxWidth: 410)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, NexusSpacing.lg)
                    .padding(.top, 24)
                    .padding(.bottom, NexusSpacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("auth-form-scroll")

            flowFooter
        }
    }

    private var onboardingCopy: AuthOnboardingCopy { .init(locale: locale) }
    private var showsWelcome: Bool {
        AuthOnboardingPresentation.showsWelcome(route: store.route, hasEnteredFlow: hasEnteredFlow, hasError: store.userMessage != nil, isWorking: store.isWorking)
    }
    private var presentationKey: String { showsWelcome ? "welcome" : routeKey }

    private func enterFlow(_ mode: AuthMode) {
        guard !store.isWorking else { return }
        hasEnteredFlow = true
        store.chooseMode(mode)
    }

    private var flowFooter: some View {
        VStack(spacing: 8) {
            switch store.route {
            case let .email(mode):
                primaryButton(title: sendCodeActionTitle, isLoading: store.activeOperation == .sendEmail,
                              isDisabled: store.isWorking || store.sendCodeCooldownSeconds > 0 || !store.canSubmitEmail,
                              action: store.submitEmail)
                Button {
                    store.chooseMode(mode == .signIn ? .registration : .signIn)
                } label: {
                    Text(AuthCopy.emailModeSwitch(signingIn: mode == .signIn, locale: locale))
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(store.isWorking)
                .accessibilityIdentifier("auth-mode-switch")
            case .code:
                primaryButton(title: verificationActionTitle, isLoading: store.activeOperation == .verifyCode,
                              isDisabled: store.isWorking || store.verificationCooldownSeconds > 0 || !store.canSubmitCode,
                              action: store.submitCode)
            case .profileSetup:
                primaryButton(title: profileActionTitle, isLoading: store.activeOperation == .completeProfile,
                              isDisabled: store.isWorking || store.verificationCooldownSeconds > 0 || !store.canSubmitProfile,
                              action: store.submitProfile)
            case .sessionRecovery:
                primaryButton(title: AuthCopy.retryLoading(locale: locale), isLoading: store.activeOperation == .recoverSession,
                              isDisabled: store.isWorking, action: store.retrySessionRecovery)
            case .bootstrapping, .authenticated:
                EmptyView()
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .foregroundStyle(.primary)
        .frame(maxWidth: 410)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(authBackground.opacity(0.94))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("auth-action-area")
    }

    @ViewBuilder
    private var navigationBar: some View {
        HStack(spacing: 0) {
            Group {
                if case .email = store.route {
                    Button {
                        focusedField = nil
                        hasEnteredFlow = false
                    } label: {
                        Image(systemName: "chevron.left").font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .disabled(store.isWorking || store.userMessage != nil)
                    .accessibilityLabel(AuthCopy.back(locale: locale))
                    .accessibilityIdentifier("auth-welcome-back")
                } else if case .code = store.route {
                    Button(action: store.changeEmail) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .frame(
                                width: NexusControlMetric.minimumTouch,
                                height: NexusControlMetric.minimumTouch
                            )
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .foregroundStyle(.primary)
                    .disabled(store.isWorking)
                    .accessibilityLabel(AuthCopy.back(locale: locale))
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
                    .foregroundStyle(.primary)
                    .disabled(store.isWorking)
                    .accessibilityLabel(
                        AuthCopy.registrationRestartAccessibility(
                            locale: locale
                        )
                    )
                } else {
                    Color.clear
                        .frame(
                            width: NexusControlMetric.minimumTouch,
                            height: NexusControlMetric.minimumTouch
                        )
                        .accessibilityHidden(true)
                }
            }

            VStack(spacing: 2) {
                Text(navigationTitle).font(.headline)
                if let progress = AuthOnboardingPresentation.progress(for: store.route) {
                    Text(onboardingCopy.step(progress.step, of: progress.total))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("auth-step-progress")
                }
            }
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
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
            NexusBrandMark(size: min(64, brandSize))
                .padding(.top, NexusSpacing.xs)
                .nexusStaggeredEntrance(index: 0, offset: 8)

            stepHeading(
                title: mode == .signIn
                    ? AuthCopy.emailTitle(signingIn: true, locale: locale)
                    : AuthCopy.emailTitle(signingIn: false, locale: locale),
                subtitle: AuthCopy.emailSubtitle(locale: locale)
            )
            .padding(.top, 22)
            .nexusStaggeredEntrance(index: 2, offset: 8)

            AuthTextField(
                title: AuthCopy.emailField(locale: locale),
                systemImage: "envelope",
                text: $store.email,
                kind: .email,
                identifier: "auth-email-field"
            )
            .focused($focusedField, equals: .email)
            .disabled(store.activeOperation == .sendEmail)
            .submitLabel(.continue)
            .onSubmit(store.submitEmail)
            .onChange(of: store.email) {
                store.emailInputDidChange()
            }
            .padding(.top, NexusSpacing.lg)

            Text(onboardingCopy.codeExplanation)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)

            errorNotice
                .padding(.top, store.userMessage == nil ? 0 : NexusSpacing.sm)

            helpButton.padding(.top, 12)
        }
    }

    private func codeStep(challenge: PendingAuthChallenge) -> some View {
        VStack(spacing: 0) {
            stepSymbol(
                "envelope.badge",
                accessibilityLabel:
                    AuthCopy.verificationEmailSentAccessibility(
                        locale: locale
                    )
            )
            .padding(.bottom, NexusSpacing.lg)
            .nexusStaggeredEntrance(index: 0, offset: 8)

            stepHeading(
                title: AuthCopy.codeTitle(locale: locale),
                subtitle: AuthCopy.codeSentTo(
                    challenge.email,
                    locale: locale
                )
            )
            .nexusStaggeredEntrance(index: 1, offset: 8)

            Button(action: store.changeEmail) {
                Text(AuthCopy.changeEmail(locale: locale))
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: NexusControlMetric.minimumTouch)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.electricBlue)
            .disabled(store.isWorking)

            AuthTextField(
                title: AuthCopy.codeField(locale: locale),
                systemImage: "number",
                text: $store.code,
                kind: .oneTimeCode,
                centered: true,
                identifier: "auth-code-field"
            )
            .focused($focusedField, equals: .code)
            .disabled(store.activeOperation == .verifyCode)
            .submitLabel(.continue)
            .onSubmit(store.submitCode)
            .onChange(of: store.code) {
                store.codeInputDidChange()
            }
            .padding(.top, NexusSpacing.sm)

            Text(onboardingCopy.codeHint)
                .font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            successNotice
                .padding(.top, store.successNotice == nil ? 0 : NexusSpacing.sm)
            errorNotice
                .padding(.top, store.userMessage == nil ? 0 : NexusSpacing.sm)

            Button(action: store.resendCode) {
                HStack(spacing: NexusSpacing.xs) {
                    if store.activeOperation == .resendCode {
                        ProgressView().tint(NexusColor.loadingIndicator)
                            .controlSize(.small)
                        Text(AuthCopy.sending(locale: locale))
                            .foregroundStyle(.secondary)
                    } else if store.sendCodeCooldownSeconds > 0 {
                        Group {
                            if store.sendCodeCooldownIsServerEnforced {
                                Text(AuthCopy.serverLimit(
                                    cooldownClock(
                                        store.sendCodeCooldownSeconds
                                    ),
                                    locale: locale
                                ))
                            } else {
                                Text(AuthCopy.newCodeIn(
                                    cooldownClock(
                                        store.sendCodeCooldownSeconds
                                    ),
                                    locale: locale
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
            .accessibilityIdentifier("auth-resend-code")
            helpButton
        }
    }

    private var profileStep: some View {
        VStack(spacing: 0) {
            stepSymbol(
                "person.crop.circle.badge.plus",
                accessibilityLabel:
                    AuthCopy.profileSetupAccessibility(locale: locale)
            )
            .padding(.bottom, NexusSpacing.lg)
            .nexusStaggeredEntrance(index: 0, offset: 8)

            stepHeading(
                title: AuthCopy.profileTitle(locale: locale),
                subtitle: AuthCopy.profileSubtitle(locale: locale)
            )
            .nexusStaggeredEntrance(index: 1, offset: 8)

            VStack(spacing: 0) {
                AuthTextField(
                    title: AuthCopy.displayNameField(locale: locale),
                    systemImage: "person",
                    text: $store.displayName,
                    kind: .displayName,
                    grouped: true,
                    identifier: "auth-name-field"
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
                    title: AuthCopy.usernameField(locale: locale),
                    systemImage: "at",
                    text: $store.username,
                    kind: .username,
                    grouped: true,
                    trailingText: "4–20",
                    identifier: "auth-username-field"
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

            Text(AuthCopy.usernameHint(locale: locale))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NexusSpacing.md)
            .padding(.top, NexusSpacing.xs)

            errorNotice
                .padding(.top, store.userMessage == nil ? 0 : NexusSpacing.sm)

            Text(onboardingCopy.profileHint)
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 16)
        }
    }

    private var sessionRecoveryStep: some View {
        VStack(spacing: 0) {
            stepSymbol(
                "arrow.triangle.2.circlepath.circle",
                accessibilityLabel:
                    AuthCopy.sessionRecoveryAccessibility(locale: locale)
            )
            .padding(.bottom, NexusSpacing.lg)
            .nexusStaggeredEntrance(index: 0, offset: 8)

            stepHeading(
                title: AuthCopy.sessionRecoveryTitle(locale: locale),
                subtitle: AuthCopy.sessionRecoverySubtitle(locale: locale)
            )
            .nexusStaggeredEntrance(index: 1, offset: 8)

            errorNotice
                .padding(.top, store.userMessage == nil ? 0 : NexusSpacing.lg)

            Button {
                confirmsSessionRestart = true
            } label: {
                HStack(spacing: NexusSpacing.xs) {
                    if store.activeOperation == .logout {
                        ProgressView().tint(NexusColor.loadingIndicator)
                            .controlSize(.small)
                    }
                    Text(AuthCopy.startSignInAgain(locale: locale))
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
            NexusBrandMark(size: min(92, brandSize))
            Text("Nexus")
                .font(.title.bold())
            ProgressView().tint(NexusColor.loadingIndicator)
                .tint(NexusColor.loadingIndicator)
                .accessibilityLabel(
                    AuthCopy.restoringSession(locale: locale)
                )
        }
        .accessibilityElement(children: .contain)
        .nexusEntrance(offset: 8)
    }

    private var helpButton: some View {
        Button { showsEmailHelp = true } label: {
            Text(onboardingCopy.help)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityIdentifier("auth-email-help")
    }

    private func stepHeading(title: String, subtitle: String) -> some View {
        VStack(spacing: NexusSpacing.xs) {
            Text(title)
                .font(.title.bold())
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
                    ProgressView().tint(NexusColor.loadingIndicator)
                        .tint(.white)
                        .accessibilityLabel(
                            AuthCopy.loading(locale: locale)
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 54)
            .padding(.horizontal, NexusSpacing.sm)
            .background(
                (isDisabled && !isLoading
                    ? Color.secondary : NexusColor.electricBlue),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(isLoading || isDisabled)
        .accessibilityIdentifier("auth-continue")
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: isLoading
        )
    }

    @ViewBuilder
    private var successNotice: some View {
        if store.userMessage == nil,
           let successNotice = store.successNotice,
           successNotice == .codeSent
        {
            let tone = AuthNoticePresentationPolicy.tone(for: successNotice)
            NexusStatusNotice(
                message: AuthCopy.codeSent(locale: locale),
                systemImage: tone.systemImage,
                tone: tone.nexusTone,
                accessibilityIdentifier: "auth-success-notice"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(
                reduceMotion
                    ? .identity
                    : .opacity.combined(with: .move(edge: .top))
            )
        }
    }

    @ViewBuilder
    private var errorNotice: some View {
        if let userMessage = store.userMessage {
            let message = userMessage.localized(locale: locale)
            let tone = AuthNoticePresentationPolicy.tone(
                for: userMessage,
                route: store.route
            )
            NexusStatusNotice(
                message: message,
                systemImage: tone.systemImage,
                tone: tone.nexusTone,
                accessibilityIdentifier: tone.accessibilityIdentifier,
                actionTitle: suggestedModeTitle,
                isActionInProgress: store.isWorking,
                action: suggestedModeAction
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(
                tone == .warning
                    ? Text(message)
                    : Text(AuthCopy.errorAccessibility(
                        message,
                        locale: locale
                    ))
            )
            .transition(
                reduceMotion
                    ? .identity
                    : .opacity.combined(with: .move(edge: .top))
            )
        }
    }

    private var suggestedModeTitle: String? {
        guard let mode = store.suggestedEmailMode else { return nil }
        return AuthCopy.suggestedMode(
            registration: mode == .registration,
            locale: locale
        )
    }

    private var suggestedModeAction: (() -> Void)? {
        guard let mode = store.suggestedEmailMode else { return nil }
        return { store.chooseMode(mode) }
    }

    private var navigationTitle: String {
        switch store.route {
        case let .email(mode):
            mode == .signIn
                ? AuthCopy.navigationSignIn(locale: locale)
                : AuthCopy.navigationRegistration(locale: locale)
        case .code:
            AuthCopy.navigationVerification(locale: locale)
        case .profileSetup:
            AuthCopy.navigationProfile(locale: locale)
        case .sessionRecovery:
            AuthCopy.navigationSignIn(locale: locale)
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
            return AuthCopy.continueAction(locale: locale)
        }
        let time = cooldownClock(store.sendCodeCooldownSeconds)
        if store.sendCodeCooldownIsServerEnforced {
            return AuthCopy.serverLimit(time, locale: locale)
        }
        return AuthCopy.retryIn(time, locale: locale)
    }

    private var resendActionTitle: String {
        guard store.resendAttemptsRemaining == 0 else {
            return AuthCopy.sendAgain(escalated: false, locale: locale)
        }
        return AuthCopy.sendAgain(
            escalated: true,
            locale: locale
        )
    }

    private var verificationActionTitle: String {
        guard store.verificationCooldownSeconds > 0 else {
            return AuthCopy.continueAction(locale: locale)
        }
        let time = cooldownClock(store.verificationCooldownSeconds)
        return AuthCopy.serverLimit(time, locale: locale)
    }

    private var profileActionTitle: String {
        guard store.verificationCooldownSeconds > 0 else {
            return AuthCopy.done(locale: locale)
        }
        let time = cooldownClock(store.verificationCooldownSeconds)
        return AuthCopy.serverLimit(time, locale: locale)
    }

    private func cooldownClock(_ seconds: Int) -> String {
        let bounded = max(0, seconds)
        let minutes = bounded / 60
        let remainder = bounded % 60
        guard minutes > 0 else {
            return AuthCopy.seconds(remainder, locale: locale)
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

    private func requestRegistrationRestart() {
        guard store.hasProfileDraft else {
            store.restartRegistration()
            return
        }
        confirmsRegistrationRestart = true
    }
}

private extension AuthNoticeSemanticTone {
    var nexusTone: NexusStatusNoticeTone {
        switch self {
        case .success: .success
        case .warning: .warning
        case .critical: .critical
        }
    }

    var systemImage: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "exclamationmark.circle.fill"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .success: "auth-success-notice"
        case .warning: "auth-recovery-notice"
        case .critical: "auth-error-notice"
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
    var identifier: String = ""

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            HStack(spacing: NexusSpacing.sm) {
                Image(systemName: systemImage)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)

                TextField(title, text: $text, prompt: Text(title).foregroundStyle(.secondary))
                .font(centered ? .title3.monospacedDigit() : .body)
                .multilineTextAlignment(centered ? .center : .leading)
                .autocorrectionDisabled(kind != .displayName)
                .modifier(AuthInputBehavior(kind: kind))
                .frame(maxWidth: .infinity, minHeight: NexusControlMetric.minimumTouch)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
                .privacySensitive()

                if let trailingText {
                    Text(trailingText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, NexusSpacing.md)
        .padding(.vertical, 10)
        .background {
            if !grouped {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(fieldBackground)
            }
        }
        .overlay {
            if !grouped {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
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
