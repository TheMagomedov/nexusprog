import NexusDesignSystem
import SwiftUI

public struct ProfileSubscriptionsView: View {
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable private var store: ProfileStore

    public init(store: ProfileStore) { self.store = store }

    public var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                introduction
                localMessage
                accountStatus
                featurePreview
                purchaseContent
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("profile-premium-scroll")
        .background { NexusFormBackground() }
        .nexusSoftScrollEdges()
        .navigationTitle("Nexus Premium")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if store.entitlementsPhase == .idle { store.loadEntitlements() }
            if store.billingPhase == .idle { store.loadBillingProducts() }
        }
        .onChange(of: store.checkoutURL) { _, url in
            guard let url else { return }
            openURL(url) { accepted in
                if !accepted { store.presentLocalError("Не удалось открыть страницу оплаты") }
                store.consumeCheckoutURL()
            }
        }
    }

    private var introduction: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(NexusColor.violet.opacity(0.10)).frame(width: 116, height: 116)
                Image(systemName: "star.fill")
                    .font(.system(size: 54, weight: .medium))
                    .foregroundStyle(LinearGradient(colors: [NexusColor.electricBlue, NexusColor.violet],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                    .rotationEffect(.degrees(-9))
            }
            .accessibilityHidden(true)
            Text("Nexus Premium")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(copy("Больше возможностей. Ваш Nexus.", "More possibilities. Your Nexus."))
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
            Text(copy("Обзор возможностей и подписки вашего аккаунта. Доступность и условия указаны ниже.",
                      "Explore account features and subscriptions. Availability and terms are shown below."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var accountStatus: some View {
        switch store.entitlementsPhase {
        case .idle, .loading:
            ProfileStatusPanel(title: copy("Проверяем подписку", "Checking subscription"),
                               message: copy("Получаем актуальные возможности вашего аккаунта", "Loading your current account features"),
                               systemImage: "sparkles", showsProgress: true)
        case .failed(let message):
            ProfileStatusPanel(title: copy("Статус недоступен", "Status unavailable"),
                               message: ProfileSettingsCopy.notice(message, locale: locale),
                               systemImage: "exclamationmark.shield.fill", retry: store.refreshEntitlements)
        case .loaded:
            if let value = store.entitlements {
                accountCard(value)
            } else {
                Text(copy("Тариф не подтверждён", "Plan not verified")).foregroundStyle(.secondary)
            }
        }
    }

    private func accountCard(_ value: ProfileEntitlements) -> some View {
        NexusLiquidPanel(cornerRadius: 26) {
            VStack(alignment: .leading, spacing: 14) {
                Text(copy("ВАШ АККАУНТ", "YOUR ACCOUNT"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Label(ProfilePremiumPresentation.planTitle(value.plan, locale: locale),
                      systemImage: value.hasPlus ? "sparkles" : "person.crop.circle")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(NexusColor.electricBlue)
                if value.maximumFileSizeBytes > 0 {
                    metric(copy("Размер файла", "File size"),
                           ProfileSettingsCopy.byteCount(value.maximumFileSizeBytes, locale: locale))
                }
                if value.maximumBioLength > 0 {
                    metric(copy("Описание профиля", "Profile bio"),
                           copy("До \(value.maximumBioLength) символов", "Up to \(value.maximumBioLength) characters"))
                }
                if let expiresAt = value.expiresAt {
                    metric(copy("Действует до", "Valid until"),
                           expiresAt.formatted(.dateTime.day().month(.abbreviated).year().locale(locale)))
                }
                if !value.enabledCapabilities.isEmpty, value.plan != .unverified {
                    Divider()
                    ForEach(value.enabledCapabilities.sorted(), id: \.self) { capability in
                        Label(ProfilePremiumPresentation.capabilityTitle(capability, locale: locale),
                              systemImage: "checkmark.circle.fill")
                            .font(.subheadline).foregroundStyle(NexusColor.success)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .accessibilityIdentifier("profile-premium-account")
    }

    private var featurePreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(copy("Обзор возможностей", "Feature preview"))
                .font(.headline).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            NexusLiquidPanel(cornerRadius: 26) {
                VStack(spacing: 0) {
                    feature("animated_avatar", icon: "person.crop.circle.fill", tint: NexusColor.violet,
                            description: copy("Профиль с движением и характером", "Bring motion and character to your profile"))
                    Divider().padding(.leading, 70)
                    feature("individual_chat_lock", icon: "lock.shield", tint: NexusColor.electricBlue,
                            description: copy("Дополнительный контроль доступа к чатам", "Additional access controls for your chats"))
                    Divider().padding(.leading, 70)
                    feature("advanced_analytics", icon: "chart.bar.xaxis", tint: NexusColor.success,
                            description: copy("Больше информации для авторов", "More insights for creators"))
                }
            }
            Text(copy("Обзор не активирует возможности. Их состав зависит от подтверждённого тарифа и доступности в приложении.",
                      "This preview does not activate features. Included features depend on your verified plan and availability in the app."))
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
    }

    private func feature(_ capability: String, icon: String, tint: Color, description: String) -> some View {
        let state = ProfilePremiumPresentation.featureState(capability, entitlements: store.entitlements,
                                                            phase: store.entitlementsPhase)
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .foregroundStyle(tint).frame(width: 40, height: 40)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(ProfilePremiumPresentation.capabilityTitle(capability, locale: locale)).font(.body.weight(.semibold))
                Text(description).font(.subheadline).foregroundStyle(.secondary)
                Text(featureStateTitle(state)).font(.caption.weight(.medium))
                    .foregroundStyle(state == .active ? NexusColor.success : NexusColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile-premium-feature-\(capability)")
    }

    @ViewBuilder private var purchaseContent: some View {
        switch store.billingPhase {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView().tint(NexusColor.loadingIndicator)
                Text(copy("Загружаем доступные планы…", "Loading available plans…")).font(.subheadline)
            }
        case .failed(let message):
            purchaseUnavailable(ProfileSettingsCopy.notice(message, locale: locale))
        case .loaded:
            if store.billingProducts.isEmpty {
                purchaseUnavailable(copy("Сейчас нет доступных планов для покупки. Подтверждённые возможности аккаунта сохраняются.",
                                         "No plans are currently available to purchase. Your verified account features are unchanged."))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(copy("Доступные планы", "Available plans")).font(.headline).padding(.horizontal, 4)
                    ForEach(store.billingProducts) { product in productCard(product) }
                }
            }
        }
    }

    private func purchaseUnavailable(_ message: String) -> some View {
        NexusLiquidPanel(cornerRadius: 26) {
            VStack(alignment: .leading, spacing: 10) {
                Label(copy("Оформление пока недоступно", "Subscription checkout unavailable"), systemImage: "info.circle")
                    .font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                Button { store.loadBillingProducts() } label: {
                    Text(copy("Обновить доступность", "Check availability"))
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("profile-premium-refresh")
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile-premium-unavailable")
    }

    private func productCard(_ product: ProfileBillingProduct) -> some View {
        NexusLiquidPanel(cornerRadius: 26) {
            VStack(alignment: .leading, spacing: 12) {
                Text(product.title).font(.title3.bold())
                if let details = product.details { Text(details).font(.subheadline).foregroundStyle(.secondary) }
                if let price = product.priceText { Text(price).font(.title2.bold()) }
                if let period = product.billingPeriod { Text(period).font(.subheadline).foregroundStyle(.secondary) }
                Text(copy("Возможности и лимиты подтверждаются после активации.",
                          "Features and limits are confirmed after activation."))
                    .font(.footnote).foregroundStyle(.secondary)
                if store.capabilities.webCheckout.isAvailable {
                    Button { store.createSubscriptionCheckout(product) } label: {
                        HStack {
                            if store.isCreatingCheckout { ProgressView().tint(NexusColor.loadingIndicator) }
                            Text(copy("Перейти к оформлению", "Continue to checkout"))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .disabled(store.isCreatingCheckout)
                    .accessibilityIdentifier("profile-premium-checkout-\(product.id)")
                } else {
                    Label(ProfileSettingsCopy.notice(store.capabilities.webCheckout.unavailableReason
                          ?? copy("Оформление пока недоступно", "Subscription checkout unavailable"), locale: locale),
                          systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("profile-premium-checkout-unavailable")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        return layout {
            Text(title).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            Text(value).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline).accessibilityElement(children: .combine)
    }

    private func featureStateTitle(_ state: ProfilePremiumPresentation.FeatureState) -> String {
        switch state {
        case .active: copy("Доступно для аккаунта", "Available for your account")
        case .inactive: copy("Не включено в текущий тариф", "Not included in your current plan")
        case .unverified: copy("Доступность не подтверждена", "Availability not verified")
        }
    }

    @ViewBuilder private var localMessage: some View {
        if let error = store.errorMessage {
            ProfileMessageBanner(message: error, tint: NexusColor.danger,
                                 systemImage: "exclamationmark.triangle.fill", dismiss: store.clearMessages)
        } else if let notice = store.noticeMessage {
            ProfileMessageBanner(message: notice, tint: NexusColor.success,
                                 systemImage: "checkmark.circle.fill", dismiss: store.clearMessages)
        }
    }

    private func copy(_ ru: String, _ en: String) -> String {
        ProfileSettingsCopy.text(ru, en, locale: locale)
    }
}
