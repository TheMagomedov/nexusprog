import LocalAuthentication
import NexusDesignSystem
import NexusProfile
import Observation
import SwiftUI

enum AppLockGatePhase: Equatable {
    case checking
    case locked
    case unlocked
}

enum AppLockGatePolicy {
    /// The app-lock lookup must never inherit the transport's much longer
    /// resource timeout. This deadline only bounds the startup presentation;
    /// it deliberately does not cancel the authoritative request so a late
    /// enabled response can still close the gate.
    static let startupTimeout: Duration = .seconds(7)
    static let startupPollInterval: Duration = .milliseconds(100)

    /// Called after the authoritative lookup completes. A server result wins;
    /// otherwise only a previously confirmed disabled state may open offline.
    static func resolvedPhase(
        cached: Bool?,
        authoritative: Bool?
    ) -> AppLockGatePhase {
        if let authoritative {
            return authoritative ? .locked : .unlocked
        }
        return cached == false ? .unlocked : .locked
    }

    static func initialPhase(cached: Bool?) -> AppLockGatePhase {
        cached == true ? .locked : .checking
    }
}

/// Deterministic presentation state for the bounded startup lookup. A deadline
/// does not mark the lookup as complete: keeping it pending is what lets a late
/// authoritative `enabled` response immediately re-lock an app that was opened
/// from a previously confirmed `disabled` cache entry.
struct AppLockStartupGateState: Equatable {
    private(set) var phase: AppLockGatePhase = .checking
    private(set) var isAuthoritativeLookupPending = false
    private(set) var canRetryServerCheck = false
    private var cached: Bool?

    mutating func beginAuthoritativeLookup(cached: Bool?) {
        self.cached = cached
        phase = AppLockGatePolicy.initialPhase(cached: cached)
        isAuthoritativeLookupPending = true
        canRetryServerCheck = false
    }

    /// Resolves the startup presentation at the bounded deadline while leaving
    /// the in-flight lookup observable for a possible late server response.
    mutating func startupDeadlineElapsed() {
        guard isAuthoritativeLookupPending else { return }
        phase = AppLockGatePolicy.resolvedPhase(
            cached: cached,
            authoritative: nil
        )
        canRetryServerCheck = phase == .locked
    }

    /// A completed transport failure has no later response to observe. The
    /// same fail-closed cache policy applies and locked users receive retry UI.
    mutating func authoritativeLookupUnavailable() {
        guard isAuthoritativeLookupPending else { return }
        phase = AppLockGatePolicy.resolvedPhase(
            cached: cached,
            authoritative: nil
        )
        isAuthoritativeLookupPending = false
        canRetryServerCheck = phase == .locked
    }

    mutating func receiveAuthoritativeState(enabled: Bool) {
        cached = enabled
        phase = AppLockGatePolicy.resolvedPhase(
            cached: cached,
            authoritative: enabled
        )
        isAuthoritativeLookupPending = false
        canRetryServerCheck = false
    }

    /// A successful local unlock proves device ownership for this foreground
    /// session. It must not be undone by the response that supplied the state
    /// used for the same PIN verification.
    mutating func userDidUnlock() {
        phase = .unlocked
        isAuthoritativeLookupPending = false
        canRetryServerCheck = false
    }

    mutating func authoritativeDisableArrivedOutsideStartup() {
        cached = false
        phase = .unlocked
        canRetryServerCheck = false
    }

    mutating func lock() {
        phase = .locked
    }
}

/// A local presentation gate backed by the authoritative server app-lock
/// state. The PIN is kept only in transient view state and is verified by the
/// backend; biometric success proves device ownership without persisting the
/// PIN or copying it into logs/observable models.
@MainActor
struct NexusAppLockGateView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: ProfileStore
    let userID: String
    let isChecking: Bool
    let canRetryServerCheck: Bool
    let unlock: () -> Void
    let retry: @MainActor () async -> Void

    @State private var pin = ""
    @State private var localError: String?
    @State private var biometricKind: BiometricKind = .unavailable
    @State private var isEvaluatingBiometrics = false

    var body: some View {
        ZStack {
            NexusAmbientBackground()
            ScrollView {
                VStack(spacing: NexusSpacing.lg) {
                    Spacer(minLength: 64)
                    NexusBrandMark(size: 92)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 35, weight: .semibold))
                        .foregroundStyle(NexusColor.cyan)
                        .accessibilityHidden(true)

                    Text(isChecking ? "Проверяем защиту" : "Nexus заблокирован")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                        .animation(
                            NexusMotion.resolved(
                                .quick,
                                reduceMotion: reduceMotion
                            ),
                            value: isChecking
                        )

                    Text(isChecking
                        ? "Получаем актуальные настройки безопасности…"
                        : "Подтвердите, что это вы, чтобы открыть чаты и профиль.")
                    .font(.subheadline)
                    .foregroundStyle(NexusColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(
                        NexusMotion.resolved(
                            .quick,
                            reduceMotion: reduceMotion
                        ),
                        value: isChecking
                    )

                    Group {
                        if isChecking {
                            ProgressView()
                                .controlSize(.large)
                                .tint(NexusColor.electricBlue)
                                .padding(.top, NexusSpacing.md)
                                .transition(
                                    NexusMotion.presentationTransition(
                                        reduceMotion: reduceMotion
                                    )
                                )
                        } else {
                            unlockControls
                                .transition(
                                    NexusMotion.presentationTransition(
                                        reduceMotion: reduceMotion
                                    )
                                )
                        }
                    }
                    .animation(
                        NexusMotion.resolved(
                            .standard,
                            reduceMotion: reduceMotion
                        ),
                        value: isChecking
                    )

                    Spacer(minLength: 44)
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, NexusSpacing.lg)
                .frame(maxWidth: .infinity)
                .nexusEntrance(offset: 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .preferredColorScheme(.dark)
        .task { determineBiometricKind() }
    }

    private var unlockControls: some View {
        VStack(spacing: NexusSpacing.md) {
            if biometricKind != .unavailable {
                Button(action: authenticateWithBiometrics) {
                    Label(
                        biometricKind.buttonTitle,
                        systemImage: biometricKind.symbol
                    )
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent)
                .tint(NexusColor.electricBlue)
                .disabled(isEvaluatingBiometrics || store.isAppLockMutationRunning)
            }

            NexusGlassSurface {
                VStack(alignment: .leading, spacing: NexusSpacing.sm) {
                    Text("Код-пароль")
                        .font(.headline)

                    SecureField(
                        "\(requiredPINLength) цифры",
                        text: $pin
                    )
                    .textFieldStyle(.plain)
                    .font(.title3.monospacedDigit())
                    .submitLabel(.done)
                    .onSubmit(verifyPIN)
                    .onChange(of: pin) { _, value in
                        let normalized = String(value.compactMap { character in
                            guard let ascii = character.asciiValue,
                                  (48...57).contains(ascii)
                            else { return nil }
                            return character
                        }.prefix(requiredPINLength))
                        if normalized != value { pin = normalized }
                        localError = nil
                    }
                    .padding(.horizontal, NexusSpacing.md)
                    .frame(minHeight: 52)
                    .background(
                        Color.primary.opacity(0.07),
                        in: RoundedRectangle(
                            cornerRadius: NexusRadius.control,
                            style: .continuous
                        )
                    )
                    .accessibilityLabel("Код-пароль Nexus")

                    if let message = localError ?? store.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(NexusColor.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }

                    Button(action: verifyPIN) {
                        Group {
                            if store.isAppLockMutationRunning {
                                ProgressView().tint(.white)
                            } else {
                                Text("Разблокировать")
                                    .font(.headline.weight(.semibold))
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(NexusColor.electricBlue)
                    .disabled(
                        pin.count != requiredPINLength
                            || store.isAppLockMutationRunning
                    )
                }
                .padding(NexusSpacing.md)
            }
            .animation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
                value: localError ?? store.errorMessage
            )

            if canRetryServerCheck {
                Button("Повторить проверку сервера") {
                    Task { await retry() }
                }
                .buttonStyle(.bordered)
                .tint(NexusColor.cyan)
                .transition(
                    NexusMotion.presentationTransition(
                        reduceMotion: reduceMotion
                    )
                )
            }
        }
        .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: canRetryServerCheck
        )
    }

    private var requiredPINLength: Int {
        store.appLockState?.pinLength ?? 4
    }

    private func verifyPIN() {
        guard pin.count == requiredPINLength,
              !store.isAppLockMutationRunning
        else { return }
        let transientPIN = pin
        pin = ""
        Task { @MainActor in
            let isValid = await store.verifyAppLockPIN(transientPIN)
            if isValid {
                localError = nil
                unlock()
            } else if store.errorMessage == nil {
                localError = "Неверный код-пароль"
            }
        }
    }

    private func determineBiometricKind() {
        guard ProfileAppLockLocalPolicy.biometricsEnabled(for: userID) else {
            biometricKind = .unavailable
            return
        }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            error: &error
        ) else {
            biometricKind = .unavailable
            return
        }
        biometricKind = switch context.biometryType {
        case .faceID: .faceID
        case .touchID: .touchID
        default: .unavailable
        }
    }

    private func authenticateWithBiometrics() {
        guard biometricKind != .unavailable, !isEvaluatingBiometrics else {
            return
        }
        isEvaluatingBiometrics = true
        localError = nil
        let context = LAContext()
        context.localizedCancelTitle = "Использовать код"
        Task { @MainActor in
            defer { isEvaluatingBiometrics = false }
            do {
                let success = try await context.evaluatePolicy(
                    .deviceOwnerAuthenticationWithBiometrics,
                    localizedReason: "Разблокировать Nexus"
                )
                if success { unlock() }
            } catch {
                localError = "Биометрическая проверка не выполнена. Используйте код-пароль."
            }
        }
    }
}

private enum BiometricKind: Equatable {
    case unavailable
    case faceID
    case touchID

    var buttonTitle: String {
        switch self {
        case .unavailable: "Биометрия недоступна"
        case .faceID: "Разблокировать с Face ID"
        case .touchID: "Разблокировать с Touch ID"
        }
    }

    var symbol: String {
        switch self {
        case .unavailable: "lock.fill"
        case .faceID: "faceid"
        case .touchID: "touchid"
        }
    }
}

/// Covers private UI before iOS records the app-switcher snapshot.
struct NexusPrivacyShield: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: NexusSpacing.md) {
                NexusBrandMark(size: 72)
                Text("Nexus защищён")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .accessibilityHidden(true)
        .transition(.opacity)
    }
}
