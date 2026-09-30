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
    static let startupTimeout: Duration = .seconds(1)
    static let startupPollInterval: Duration = .milliseconds(100)

    /// A confirmed enabled state is the only reason to present a PIN gate.
    /// Treating an unavailable server as an invented four-digit PIN traps users
    /// who never enabled app-lock. A late authoritative enabled response still
    /// wins and closes the shell through the pending startup observation.
    static func resolvedPhase(
        cached: Bool?,
        authoritative: Bool?
    ) -> AppLockGatePhase {
        if let authoritative {
            return authoritative ? .locked : .unlocked
        }
        return cached == true ? .locked : .unlocked
    }

    static func initialPhase(cached: Bool?) -> AppLockGatePhase {
        cached == true ? .locked : .checking
    }
}

/// Deterministic presentation state for the bounded startup lookup. A deadline
/// does not mark the lookup as complete: a late authoritative enabled response
/// can still close a shell that opened from local disabled/unknown state.
struct AppLockStartupGateState: Equatable {
    private(set) var phase: AppLockGatePhase = .checking
    private(set) var isAuthoritativeLookupPending = false
    private(set) var canRetryServerCheck = false
    private(set) var unlockAttemptID = UUID()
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

    /// A completed transport failure has no later response to observe. Only a
    /// locally confirmed enabled state remains locked and offers a retry.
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
    /// Accepts only an attempt issued for the current foreground lock epoch.
    /// `lock()` rotates the epoch even when the gate is already locked, so a
    /// PIN/biometric result started before backgrounding cannot reopen it.
    @discardableResult
    mutating func userDidUnlock(attemptID: UUID) -> Bool {
        guard attemptID == unlockAttemptID, phase == .locked else {
            return false
        }
        phase = .unlocked
        isAuthoritativeLookupPending = false
        canRetryServerCheck = false
        return true
    }

    mutating func authoritativeDisableArrivedOutsideStartup() {
        cached = false
        phase = .unlocked
        canRetryServerCheck = false
    }

    mutating func lock() {
        unlockAttemptID = UUID()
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
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var store: ProfileStore
    let userID: String
    let unlockAttemptID: UUID
    let canRetryServerCheck: Bool
    let unlock: (UUID) -> Void
    let retry: @MainActor () async -> Void

    @State private var pin = ""
    @State private var localError: String?
    @State private var biometricKind: BiometricKind = .unavailable
    @State private var isEvaluatingBiometrics = false
    @State private var pinVerificationTask: Task<Void, Never>?
    @State private var biometricTask: Task<Void, Never>?
    @State private var biometricContext: LAContext?

    var body: some View {
        ZStack {
            NexusDarkBackground()
            ScrollView {
                VStack(spacing: NexusSpacing.lg) {
                    Spacer(minLength: 64)
                    NexusBrandMark(size: 92)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 35, weight: .semibold))
                        .foregroundStyle(NexusColor.cyan)
                        .accessibilityHidden(true)

                    Text("Nexus заблокирован")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)

                    Text(
                        "Подтвердите, что это вы, чтобы открыть чаты и профиль."
                    )
                    .font(.subheadline)
                    .foregroundStyle(NexusColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                    unlockControls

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
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            cancelUnlockAttempts()
        }
        .onDisappear(perform: cancelUnlockAttempts)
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
        let attemptID = unlockAttemptID
        pin = ""
        pinVerificationTask?.cancel()
        pinVerificationTask = Task { @MainActor in
            defer { pinVerificationTask = nil }
            let isValid = await store.verifyAppLockPIN(transientPIN)
            if isValid, !Task.isCancelled {
                localError = nil
                unlock(attemptID)
            } else if !Task.isCancelled, store.errorMessage == nil {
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
        let attemptID = unlockAttemptID
        let context = LAContext()
        context.localizedCancelTitle = "Использовать код"
        biometricContext = context
        biometricTask?.cancel()
        biometricTask = Task { @MainActor in
            defer {
                isEvaluatingBiometrics = false
                biometricContext = nil
                biometricTask = nil
            }
            do {
                let success = try await context.evaluatePolicy(
                    .deviceOwnerAuthenticationWithBiometrics,
                    localizedReason: "Разблокировать Nexus"
                )
                if success, !Task.isCancelled { unlock(attemptID) }
            } catch {
                if !Task.isCancelled {
                    localError = "Биометрическая проверка не выполнена. Используйте код-пароль."
                }
            }
        }
    }

    private func cancelUnlockAttempts() {
        pinVerificationTask?.cancel()
        biometricContext?.invalidate()
        biometricTask?.cancel()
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
