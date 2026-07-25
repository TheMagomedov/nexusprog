import NexusDesignSystem
import Observation
import SwiftUI

public struct AccountDeletionView: View {
    @Bindable private var store: AccountDeletionStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedField: InputField?
    private let onDismiss: () -> Void

    public init(
        store: AccountDeletionStore,
        onDismiss: @escaping () -> Void = {}
    ) {
        self.store = store
        self.onDismiss = onDismiss
    }

    public var body: some View {
        List {
            content
        }
        .modifier(AccountDeletionListStyleModifier())
        .navigationTitle("Удаление аккаунта")
        .modifier(AccountDeletionNavigationTitleModifier())
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: store.step
        )
        .onChange(of: store.step) { _, step in
            switch step {
            case .confirmation: focusedField = nil
            case .verification: focusedField = .code
            case .completed: focusedField = nil
            }
        }
        .onDisappear(perform: store.cancel)
    }

    @ViewBuilder
    private var content: some View {
        switch store.step {
        case .confirmation:
            confirmationContent
        case .verification:
            verificationContent
        case .completed:
            completedContent
        }
    }

    @ViewBuilder
    private var confirmationContent: some View {
        Section {
            HStack(alignment: .top, spacing: NexusSpacing.sm) {
                SettingsDangerIcon(
                    systemName: "person.crop.circle.badge.xmark"
                )
                VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
                    Text("Удалить аккаунт Nexus?")
                        .font(.headline)
                    Text("Это действие необратимо.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, NexusSpacing.xxs)
            .accessibilityElement(children: .combine)
        }

        Section("После удаления") {
            ForEach(AccountDeletionPresentation.consequences) { consequence in
                consequenceRow(consequence)
            }
        }

        Section {
            HStack(spacing: NexusSpacing.sm) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(NexusColor.danger)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                TextField("DELETE", text: $store.confirmationPhrase)
                    .textFieldStyle(.plain)
                    .focused($focusedField, equals: .phrase)
                    .modifier(DeletionPhraseInputModifier())
                    .onSubmit(store.requestCode)
            }
            .frame(minHeight: NexusControlMetric.minimumTouch)
            .accessibilityElement(children: .contain)
        } header: {
            Text("Подтверждение")
        } footer: {
            Text("Введите DELETE заглавными буквами без пробелов. Затем Nexus отправит одноразовый код на email аккаунта.")
        }

        errorSection

        Section {
            deletionActionButton(
                title: "Получить код удаления",
                systemImage: "envelope.fill",
                isDisabled: !store.canRequestCode,
                action: store.requestCode
            )
        }
    }

    @ViewBuilder
    private var verificationContent: some View {
        Section {
            HStack(alignment: .top, spacing: NexusSpacing.sm) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(NexusColor.success)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
                    Text("Код отправлен")
                        .font(.headline)
                    Text("Проверьте почту, привязанную к аккаунту.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, NexusSpacing.xxs)
            .accessibilityElement(children: .combine)
        }

        Section {
            HStack(spacing: NexusSpacing.sm) {
                Image(systemName: "number.square.fill")
                    .foregroundStyle(NexusColor.electricBlue)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                TextField("000000", text: $store.verificationCode)
                    .textFieldStyle(.plain)
                    .focused($focusedField, equals: .code)
                    .modifier(DeletionCodeInputModifier())
                    .onSubmit(store.confirmDeletion)
                Text("6 цифр")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: NexusControlMetric.minimumTouch)
            .accessibilityElement(children: .contain)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                timingStatus(at: context.date)
            }
        } header: {
            Text("Код подтверждения")
        } footer: {
            Text("Код одноразовый и действует не более пяти минут. После пяти неверных попыток потребуется новый код.")
        }

        errorSection

        Section {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                deletionActionButton(
                    title: "Удалить аккаунт навсегда",
                    systemImage: "trash.fill",
                    isDisabled: !store.canConfirmDeletion
                        || store.codeSecondsRemaining(at: context.date) == 0,
                    action: store.confirmDeletion
                )
            }

            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = store.resendSecondsRemaining(at: context.date)
                Button {
                    store.resendCode()
                } label: {
                    HStack {
                        Text(
                            remaining == 0
                                ? "Отправить код повторно"
                                : "Повторно через \(remaining) с"
                        )
                        .monospacedDigit()
                        Spacer(minLength: NexusSpacing.xs)
                        Image(systemName: "arrow.clockwise")
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: NexusControlMetric.minimumTouch)
                }
                .disabled(store.isWorking || remaining > 0)
                .accessibilityHint("Запрашивает новый одноразовый код")
            }

            Button("Начать заново", action: store.startOver)
                .frame(minHeight: NexusControlMetric.minimumTouch)
                .disabled(store.isWorking)
        }
    }

    @ViewBuilder
    private var completedContent: some View {
        Section {
            HStack(alignment: .top, spacing: NexusSpacing.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(NexusColor.success)
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
                    Text("Удаление подтверждено")
                        .font(.headline)
                    Text("Сервер принял запрос. Nexus завершает локальную сессию и очищает данные аккаунта.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, NexusSpacing.xxs)
            .accessibilityElement(children: .combine)
        }

        Section {
            Button(action: onDismiss) {
                HStack {
                    Spacer()
                    Text("Готово")
                        .fontWeight(.semibold)
                    Spacer()
                }
                .frame(minHeight: NexusControlMetric.minimumTouch)
            }
        }
    }

    private func consequenceRow(
        _ consequence: AccountDeletionConsequence
    ) -> some View {
        HStack(alignment: .top, spacing: NexusSpacing.sm) {
            Image(systemName: consequence.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NexusColor.danger)
                .frame(width: 30, height: 30)
                .background(
                    NexusColor.danger.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .accessibilityHidden(true)
            Text(consequence.text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, NexusSpacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private func timingStatus(at date: Date) -> some View {
        let remaining = store.codeSecondsRemaining(at: date)
        return HStack(spacing: NexusSpacing.sm) {
            Label(
                remaining == 0 ? "Код истёк" : "Код: \(time(remaining))",
                systemImage: "timer"
            )
            Spacer(minLength: NexusSpacing.xs)
            Text("Попыток: \(store.attemptsRemaining)")
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(remaining == 0 ? NexusColor.danger : .secondary)
        .frame(minHeight: NexusControlMetric.minimumTouch)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var errorSection: some View {
        if let message = store.errorMessage {
            Section {
                HStack(alignment: .top, spacing: NexusSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(NexusColor.danger)
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: NexusSpacing.xs)
                    Button {
                        store.clearError()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Закрыть сообщение")
                }
                .padding(.vertical, NexusSpacing.xxs)
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func deletionActionButton(
        title: String,
        systemImage: String,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: .destructive, action: action) {
            HStack {
                Spacer()
                if store.isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Выполняется запрос")
                } else {
                    Label(title, systemImage: systemImage)
                        .fontWeight(.semibold)
                }
                Spacer()
            }
            .frame(minHeight: NexusControlMetric.minimumTouch)
            .contentShape(Rectangle())
        }
        .disabled(isDisabled || store.isWorking)
    }

    private func time(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct AccountDeletionConsequence: Identifiable, Equatable, Sendable {
    let id: String
    let systemImage: String
    let text: String
}

enum AccountDeletionPresentation {
    static let consequences: [AccountDeletionConsequence] = [
        AccountDeletionConsequence(
            id: "profile",
            systemImage: "person.crop.circle.badge.minus",
            text: "Профиль будет необратимо анонимизирован."
        ),
        AccountDeletionConsequence(
            id: "sessions",
            systemImage: "rectangle.portrait.and.arrow.right",
            text: "Все сессии, push/VoIP-токены и E2EE-устройства будут отозваны."
        ),
        AccountDeletionConsequence(
            id: "email",
            systemImage: "envelope.badge.shield.half.filled",
            text: "Для подтверждения Nexus отправит одноразовый код на email аккаунта."
        ),
    ]
}

private enum InputField: Hashable {
    case phrase
    case code
}

private struct SettingsDangerIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(
                NexusColor.danger,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

private struct DeletionPhraseInputModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
        #else
        content
        #endif
    }
}

private struct DeletionCodeInputModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .textInputAutocapitalization(.never)
        #else
        content
        #endif
    }
}

private struct AccountDeletionListStyleModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content.listStyle(.insetGrouped)
        #else
        content.listStyle(.inset)
        #endif
    }
}

private struct AccountDeletionNavigationTitleModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content.navigationBarTitleDisplayMode(.inline)
        #else
        content
        #endif
    }
}
