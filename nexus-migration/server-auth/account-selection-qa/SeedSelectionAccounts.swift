import Foundation
import Security

/// Separate, signed Simulator fixture. This entry point never belongs to Nexus.app.
/// The Rust fixture exports synthetic immutable objects for both head snapshots.
@main
struct SeedSelectionAccounts {
    static func main() throws {
        guard let id = Bundle.main.bundleIdentifier,
              id.hasPrefix("com.nexuscorp.qa.accountstartup."), id.hasSuffix(".seed"),
              let group = Bundle.main.object(forInfoDictionaryKey: "NexusAccountCatalogAccessGroup") as? String,
              group.hasSuffix("." + String(id.dropLast(".seed".count))) else {
            throw NexusImmutableObjectError.invalidAccessGroup
        }
        let items = try NexusDeviceKeychainItems(accessGroup: group)
        let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: false)
        let file = docs.appendingPathComponent("synthetic-items.json")
        let records = try JSONDecoder().decode([String: [UInt8]].self, from: Data(contentsOf: file))
        // Two catalog snapshots, two Ready credentials and the revoked immutable successor.
        guard records.count == 5 else { throw NexusImmutableObjectError.invalidPayload }
        func add(_ service: String, _ key: String, _ bytes: Data) throws {
            guard try items.read(service: service, account: key) == nil,
                  try items.add(service: service, account: key, bytes: bytes) == .added,
                  try items.read(service: service, account: key) == bytes else {
                throw NexusImmutableObjectError.objectMismatch
            }
        }
        try add("chat.nexus.auth-installation.v1", "account-catalog", Data(repeating: 3, count: 32))
        for (selector, bytes) in records {
            try add(NexusImmutableObjectReference.service, selector, Data(bytes))
        }
        print("PASS isolated selection fixture")
    }
}
