import Foundation

/// Presentation-only selection. Neither a UUID nor a catalog revision is a session.
enum NexusAppAccountStartup: Equatable, Sendable {
    case otherAccountSources
    case accounts(NexusInstalledAccountCatalog, selected: String?)
    case recovery
    case unavailable

    typealias Inspect = @Sendable () async throws -> NexusInstalledAccountCatalog?

    /// Re-read the installation when a previously displayed account is chosen.
    /// Never leave an observed catalog implicitly after it disappears or changes.
    static func inspect(
        previous: NexusInstalledAccountCatalog? = nil, selecting id: String? = nil,
        previouslyObserved: Bool = false,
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

    static func inspectInstalled() async throws -> NexusInstalledAccountCatalog? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "NexusAccountCatalogAccessGroup") as? String else {
            throw NexusImmutableObjectError.invalidAccessGroup
        }
        return try await NexusAccountCatalogRuntime.discover(accessGroup: group)
    }
}
