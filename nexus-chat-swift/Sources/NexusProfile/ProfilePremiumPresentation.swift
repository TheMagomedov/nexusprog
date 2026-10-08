import Foundation

/// Presentation never infers paid access from a plan name or a cached response
/// while its latest verification failed. Capability checks remain server-owned.
enum ProfilePremiumPresentation {
    enum FeatureState: Equatable {
        case active, inactive, unverified
    }

    static func featureState(
        _ capability: String,
        entitlements: ProfileEntitlements?,
        phase: ProfileLoadPhase
    ) -> FeatureState {
        guard phase == .loaded, let entitlements,
              entitlements.plan != .unverified else { return .unverified }
        return entitlements.allows(capability) ? .active : .inactive
    }

    static func planTitle(_ plan: ProfileSubscriptionPlan, locale: Locale) -> String {
        switch plan {
        case .free: ProfileSettingsCopy.text("Базовый аккаунт", "Basic account", locale: locale)
        case .plus: "Nexus Plus"
        case .businessCreator: "Business / Creator"
        case .unverified: ProfileSettingsCopy.text("Тариф не подтверждён", "Plan not verified", locale: locale)
        }
    }

    static func capabilityTitle(_ value: String, locale: Locale) -> String {
        let names: (String, String)
        switch value {
        case "animated_avatar": names = ("Анимированный аватар", "Animated avatar")
        case "hidden_chats": names = ("Скрытые чаты", "Hidden chats")
        case "individual_chat_lock": names = ("Блокировка отдельных чатов", "Individual chat locks")
        case "public_page": names = ("Публичная страница канала", "Public channel page")
        case "subscriber_stats": names = ("Статистика подписчиков", "Subscriber statistics")
        case "paid_private_channels": names = ("Платные приватные каналы", "Paid private channels")
        case "broadcasts": names = ("Рассылки", "Broadcasts")
        case "team_roles": names = ("Командные роли", "Team roles")
        case "branded_profile": names = ("Брендированный профиль", "Branded profile")
        case "scheduled_posts": names = ("Отложенные публикации", "Scheduled posts")
        case "autoposting": names = ("Автопостинг", "Automatic posting")
        case "custom_channel_link": names = ("Своя ссылка канала", "Custom channel link")
        case "advanced_analytics": names = ("Расширенная аналитика", "Advanced analytics")
        default: return value.replacingOccurrences(of: "_", with: " ").capitalized
        }
        return ProfileSettingsCopy.text(names.0, names.1, locale: locale)
    }
}
