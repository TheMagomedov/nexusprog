import NexusCore

public struct NexusRolloutDependencyPolicy: Equatable, Sendable {
    public let requirements: [NexusFeature: Set<NexusFeature>]
    /// Some features may permit native execution but forbid shadow execution
    /// because shadow still performs sensitive work. The product-approved set
    /// is intentionally required from compiled policy; this target defines no
    /// production default.
    public let shadowForbiddenFeatures: Set<NexusFeature>

    public init(
        requirements: [NexusFeature: Set<NexusFeature>],
        shadowForbiddenFeatures: Set<NexusFeature>
    ) {
        self.requirements = requirements
        self.shadowForbiddenFeatures = shadowForbiddenFeatures
    }
}

enum NexusRolloutRouteResolver {
    /// Intersects only compile-time-known feature IDs and routes. Remote data
    /// can narrow a route but can never exceed either local eligibility or the
    /// binary's compiled maximum. Dependencies are a compiled typed graph and
    /// are reduced to a bounded fixed point, including cycles.
    static func resolve(
        localEligibility: FeatureFlagSnapshot,
        compiledMaximum: FeatureFlagSnapshot,
        global acceptedGlobal: NexusAcceptedRolloutManifest,
        account acceptedAccount: NexusAcceptedRolloutManifest?,
        expectedAccountBinding: NexusRolloutAccountBinding?,
        dependencies: NexusRolloutDependencyPolicy
    ) throws -> FeatureFlagSnapshot {
        guard acceptedGlobal.manifest.scope == .global,
              acceptedGlobal.contextBinding.scope == .global
        else {
            throw NexusRolloutRejection.scopeMismatch
        }
        guard isSelfConsistent(acceptedGlobal) else {
            throw NexusRolloutRejection.runtimeContextMismatch
        }
        if let acceptedAccount {
            guard case let .account(binding) = acceptedAccount.manifest.scope,
                  case let .account(contextBinding) =
                      acceptedAccount.contextBinding.scope,
                  let expectedAccountBinding,
                  binding == expectedAccountBinding,
                  contextBinding == expectedAccountBinding
            else {
                throw NexusRolloutRejection.scopeMismatch
            }
            guard isSelfConsistent(acceptedAccount) else {
                throw NexusRolloutRejection.runtimeContextMismatch
            }
            guard acceptedGlobal.contextBinding.hasSameRuntime(
                as: acceptedAccount.contextBinding
            ) else {
                throw NexusRolloutRejection.runtimeContextMismatch
            }
        } else if expectedAccountBinding != nil {
            // A global decision cannot provide positive account authority.
            // Callers must supply the exact accepted account token or use an
            // explicitly global-only resolution without an account binding.
            throw NexusRolloutRejection.scopeMismatch
        }

        var values: [NexusFeature: FeatureRoute] = [:]
        for feature in NexusFeature.allCases {
            var route = mostRestrictive(
                localEligibility[feature],
                compiledMaximum[feature]
            )
            route = mostRestrictive(
                route,
                acceptedGlobal.manifest.route(for: feature)
            )
            if let acceptedAccount {
                route = mostRestrictive(
                    route,
                    acceptedAccount.manifest.route(for: feature)
                )
            }
            values[feature] = applyCompiledRouteHoles(
                route,
                feature: feature,
                policy: dependencies,
                hasAccountAuthority: acceptedAccount != nil
            )
        }

        var changed = true
        while changed {
            changed = false
            for feature in NexusFeature.allCases {
                var route = values[feature] ?? .disabled
                for dependency in dependencies.requirements[feature] ?? [] {
                    route = mostRestrictive(
                        route,
                        values[dependency] ?? .disabled
                    )
                }
                route = applyCompiledRouteHoles(
                    route,
                    feature: feature,
                    policy: dependencies,
                    hasAccountAuthority: acceptedAccount != nil
                )
                if route != values[feature] {
                    values[feature] = route
                    changed = true
                }
            }
        }
        return FeatureFlagSnapshot(values: values)
    }

    private static func mostRestrictive(
        _ left: FeatureRoute,
        _ right: FeatureRoute
    ) -> FeatureRoute {
        rank(left) <= rank(right) ? left : right
    }

    private static func isSelfConsistent(
        _ accepted: NexusAcceptedRolloutManifest
    ) -> Bool {
        let manifest = accepted.manifest
        let context = accepted.contextBinding
        return manifest.environment == context.environment
            && manifest.platform == context.platform
            && manifest.bundleID == context.bundleID
            && manifest.minimumBuild <= context.currentBuild
            && context.currentBuild <= manifest.maximumBuild
            && manifest.scope == context.scope
    }

    private static func applyCompiledRouteHoles(
        _ route: FeatureRoute,
        feature: NexusFeature,
        policy: NexusRolloutDependencyPolicy,
        hasAccountAuthority: Bool
    ) -> FeatureRoute {
        // Canary is a signed account/cohort decision. A global manifest may
        // permit a higher route, but it cannot activate a locally-canary path
        // without an exact accepted account authority.
        if route == .canary, !hasAccountAuthority {
            return .disabled
        }
        if route == .shadow,
           policy.shadowForbiddenFeatures.contains(feature)
        {
            return .disabled
        }
        return route
    }

    private static func rank(_ route: FeatureRoute) -> Int {
        switch route {
        case .disabled: 0
        case .shadow: 1
        case .canary: 2
        case .native: 3
        }
    }
}
