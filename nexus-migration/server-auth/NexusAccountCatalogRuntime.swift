import Foundation
import Security

/// The next presentation step after reading this installation's Rust catalog.
/// Every route still requires its own authorization before exposing account data.
public struct NexusAccountCatalogLaunch: Encodable, Equatable, Sendable {
    public enum NextStep: String, Encodable, Sendable {
        case inspectOtherAccountSources
        case recoverPendingAdoption
        case chooseAccount
        case verifyActiveCredential
    }

    public let accounts: [String]
    public let activeAccount: String?
    public let catalogRevision: UInt64
    public let switchGeneration: UInt64
    public let nextStep: NextStep

    init(_ snapshot: NexusStoredAccounts) {
        accounts = snapshot.accounts
        activeAccount = snapshot.activeAccount
        catalogRevision = snapshot.revision
        switchGeneration = snapshot.switchGeneration
        if snapshot.hasReservation {
            nextStep = .recoverPendingAdoption
        } else if activeAccount != nil {
            nextStep = .verifyActiveCredential
        } else if accounts.isEmpty {
            nextStep = .inspectOtherAccountSources
        } else {
            nextStep = .chooseAccount
        }
    }
}

struct NexusInstalledAccountCatalog: Sendable, Equatable {
    // Opaque comparison only. Never render or serialize the installation binding.
    let installation: [UInt8]
    let catalog: NexusAccountCatalogLaunch
}

public enum NexusAccountCatalogRuntime {
    /// Optional discovery for a client that also has existing accounts in other
    /// stores. Rust verifies every present installation exactly as in the host.
    static func discover(accessGroup: String) async throws -> NexusInstalledAccountCatalog? {
        guard let installation = try await NexusAccountInstallation.discover(accessGroup: accessGroup) else {
            return nil
        }
        let catalog = try await inspectExistingStore(path: installation.databasePath,
                                                    expectedInstance: installation.instance, accessGroup: accessGroup)
        return NexusInstalledAccountCatalog(installation: installation.instance, catalog: catalog)
    }

    /// Normal startup obtains its expected instance from the installation Keychain.
    public static func inspectExistingStore(accessGroup: String) async throws -> NexusAccountCatalogLaunch {
        let installation = try await NexusAccountInstallation.existing(accessGroup: accessGroup)
        return try await inspectExistingStore(path: installation.databasePath,
                                              expectedInstance: installation.instance, accessGroup: accessGroup)
    }

    /// One inspection during launch. The installation supplies its existing
    /// canonical database path, separately retained identity and signed access group.
    public static func inspectExistingStore(
        path: String, expectedInstance: [UInt8], accessGroup: String
    ) async throws -> NexusAccountCatalogLaunch {
        let backing = try NexusImmutableKeychainObjects(accessGroup: accessGroup)
        return try await inspectExistingStore(path: path, expectedInstance: expectedInstance,
                                             objects: NexusImmutableAuthObjects(backing: backing))
    }

    static func inspectExistingStore(
        path: String, expectedInstance: [UInt8], objects: NexusImmutableAuthObjects,
        transport: any NexusCatalogTransport = NexusCatalogCABI()
    ) async throws -> NexusAccountCatalogLaunch {
        try Task.checkCancellation()
        let owner = try NexusAccountInstallation.randomBytes(16)
        let store = try NexusAuthCatalogStorage(path: path, instance: expectedInstance, owner: owner,
                                                mode: .existing, objects: objects, transport: transport)
        do {
            try await store.open()
            try Task.checkCancellation()
            let snapshot = try await store.readCurrentCatalog()
            try await store.close()
            try Task.checkCancellation()
            return NexusAccountCatalogLaunch(snapshot)
        } catch {
            // Also reconciles an interrupted open/close for this exact owner.
            try? await store.close()
            throw error
        }
    }
}
