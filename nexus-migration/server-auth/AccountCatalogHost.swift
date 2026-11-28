import Darwin
import Foundation

/// Independent account-startup executable. A signed host needs the access group
/// of the existing installation to inspect its device-bound Keychain object.
@main
private struct AccountCatalogHost {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.count == 3, let instance = instanceBytes(arguments[1]) else {
            fail("Usage: nexus-account-catalog ABSOLUTE_DATABASE_PATH EXPECTED_INSTANCE_HEX KEYCHAIN_ACCESS_GROUP", EX_USAGE)
        }
        do {
            let launch = try await NexusAccountCatalogRuntime.inspectExistingStore(
                path: arguments[0], expectedInstance: instance, accessGroup: arguments[2]
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            var data = try encoder.encode(launch)
            data.append(0x0a)
            try FileHandle.standardOutput.write(contentsOf: data)
        } catch {
            // Keep database paths, Keychain selectors and user data out of diagnostics.
            fail("The existing Nexus account catalog could not be verified.", EX_UNAVAILABLE)
        }
    }

    private static func instanceBytes(_ hex: String) -> [UInt8]? {
        guard hex.utf8.count == 64, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return nil
        }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let end = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<end], radix: 16) else { return nil }
            bytes.append(byte)
            index = end
        }
        return bytes.contains(where: { $0 != 0 }) ? bytes : nil
    }

    private static func fail(_ message: String, _ code: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }
}
