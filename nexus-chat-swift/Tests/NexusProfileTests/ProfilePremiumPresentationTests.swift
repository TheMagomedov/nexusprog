import Foundation
import Testing
@testable import NexusProfile

@Suite("Premium access presentation")
struct ProfilePremiumPresentationTests {
    @Test("A paid plan alone never claims that a feature is enabled")
    func planDoesNotGrantCapabilities() {
        let paid = ProfileEntitlements(plan: .plus, maximumFileSizeBytes: 0, maximumBioLength: 0)
        #expect(ProfilePremiumPresentation.featureState("animated_avatar", entitlements: paid, phase: .loaded) == .inactive)
        let explicit = ProfileEntitlements(plan: .free, maximumFileSizeBytes: 0, maximumBioLength: 0,
                                           enabledCapabilities: ["animated_avatar"])
        #expect(ProfilePremiumPresentation.featureState("animated_avatar", entitlements: explicit, phase: .loaded) == .active)
    }

    @Test("A failed or unfinished verification cannot present cached access as current")
    func staleEntitlementsStayUnverified() {
        let cached = ProfileEntitlements(plan: .plus, maximumFileSizeBytes: 500, maximumBioLength: 120,
                                         enabledCapabilities: ["animated_avatar"])
        for phase: ProfileLoadPhase in [.idle, .loading, .failed(message: "Offline")] {
            #expect(ProfilePremiumPresentation.featureState("animated_avatar", entitlements: cached, phase: phase) == .unverified)
        }
        #expect(ProfilePremiumPresentation.featureState("animated_avatar", entitlements: nil, phase: .loaded) == .unverified)
        let unknown = ProfileEntitlements(plan: .unverified, maximumFileSizeBytes: 0, maximumBioLength: 0,
                                          enabledCapabilities: ["animated_avatar"])
        #expect(ProfilePremiumPresentation.featureState("animated_avatar", entitlements: unknown, phase: .loaded) == .unverified)
    }

    @Test("The Premium screen preserves real plan names and localizes only known presentation copy")
    func localizedPlanAndCapabilityNames() {
        let english = Locale(identifier: "en_US")
        #expect(ProfilePremiumPresentation.planTitle(.plus, locale: english) == "Nexus Plus")
        #expect(ProfilePremiumPresentation.planTitle(.free, locale: english) == "Basic account")
        #expect(ProfilePremiumPresentation.planTitle(.unverified, locale: english) == "Plan not verified")
        #expect(ProfilePremiumPresentation.capabilityTitle("animated_avatar", locale: english) == "Animated avatar")
        #expect(ProfilePremiumPresentation.capabilityTitle("custom_server_capability", locale: english) == "Custom Server Capability")
    }
}
