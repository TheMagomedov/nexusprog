import Foundation

public enum AuthValidationError: Error, Equatable, Sendable {
    case invalidEmail
    case invalidCode
    case invalidUsername
    case invalidDisplayName
}

public enum AuthInputValidator {
    public static func email(_ input: String) throws -> String {
        let value = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let addressParts = value.split(
            separator: "@",
            omittingEmptySubsequences: false
        )
        guard value.count <= 254,
              addressParts.count == 2,
              !addressParts[0].isEmpty,
              addressParts[0].count <= 64,
              !addressParts[1].isEmpty,
              addressParts[1].contains("."),
              !addressParts[1].hasPrefix("."),
              !addressParts[1].hasSuffix("."),
              !value.contains(".."),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0)
                      || CharacterSet.controlCharacters.contains($0)
              })
        else { throw AuthValidationError.invalidEmail }
        return value
    }

    public static func code(_ input: String) throws -> String {
        // Mail/SMS autofill and copy/paste can insert whitespace, a grouping
        // dash, control characters, full-width digits, or locale-specific
        // decimal digits. Normalize only those unambiguous forms to ASCII;
        // every other character remains a hard validation failure.
        let scalars = input.unicodeScalars
        guard scalars.count <= 64 else {
            throw AuthValidationError.invalidCode
        }
        let separators = CharacterSet(
            charactersIn: "-‐‑‒–—―"
        )
        var value = ""
        value.reserveCapacity(min(8, scalars.count))
        for scalar in scalars {
            if (48...57).contains(scalar.value) {
                value.unicodeScalars.append(scalar)
                continue
            }
            if CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar)
                || separators.contains(scalar)
            {
                continue
            }
            if scalar.properties.numericType == .decimal,
               let numericValue = scalar.properties.numericValue,
               numericValue.rounded(.towardZero) == numericValue,
               (0...9).contains(numericValue)
            {
                value.append(String(Int(numericValue)))
                continue
            }
            throw AuthValidationError.invalidCode
        }
        guard (1...8).contains(value.utf8.count) else {
            throw AuthValidationError.invalidCode
        }
        return value
    }

    public static func username(_ input: String) throws -> String {
        let value = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard (4...20).contains(value.count),
              value.unicodeScalars.allSatisfy({ scalar in
                  CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
                      .contains(scalar)
              })
        else { throw AuthValidationError.invalidUsername }
        return value
    }

    public static func displayName(_ input: String) throws -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(value.count),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw AuthValidationError.invalidDisplayName }
        return value
    }
}
