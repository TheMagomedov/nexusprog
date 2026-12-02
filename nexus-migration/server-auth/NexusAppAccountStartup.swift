import Foundation

/// Presentation-only selection. Neither a UUID nor a catalog revision is a session.
enum NexusAppAccountStartup: Equatable, Sendable {
    case otherAccountSources
    case accounts(NexusInstalledAccountCatalog, selected: String?)
    case recovery
    case unavailable

    typealias Inspect = @Sendable () async throws -> NexusInstalledAccountCatalog?

    typealias Verify = @Sendable (String, NexusInstalledAccountCatalog) async throws -> Void

    /// Re-read the installation when a previously displayed account is chosen.
    /// Never leave an observed catalog implicitly after it disappears or changes.
    static func inspect(
        previous: NexusInstalledAccountCatalog? = nil, selecting id: String? = nil,
        previouslyObserved: Bool = false,
        verify: Verify = verifyInstalled,
        read: Inspect
    ) async throws -> Self {
        do {
            let current = try await read()
            try Task.checkCancellation()
            guard let current, current.catalog.nextStep != .inspectOtherAccountSources else {
                return previous == nil && !previouslyObserved ? .otherAccountSources : .unavailable
            }
            if current.catalog.nextStep == .recoverPendingAdoption { return .recovery }
            if let id, previous == current, current.catalog.accounts.contains(id) {
                try await verify(id, current)
                try Task.checkCancellation()
                return .accounts(current, selected: id)
            }
            return .accounts(current, selected: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return .unavailable
        }
    }

    private static func accessGroup() throws -> String {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "NexusAccountCatalogAccessGroup") as? String else {
            throw NexusImmutableObjectError.invalidAccessGroup
        }
        return group
    }

    static func inspectInstalled() async throws -> NexusInstalledAccountCatalog? {
        try await NexusAccountCatalogRuntime.discover(accessGroup: accessGroup())
    }

    static func verifyInstalled(_ account: String, _ expected: NexusInstalledAccountCatalog) async throws {
        try await NexusAccountCatalogRuntime.verifySelection(account, in: expected, accessGroup: accessGroup())
    }
}
