import Foundation

/// A stable, strongly typed identifier. Array offsets are never domain IDs.
public struct EntityID<Tag>: RawRepresentable, Codable, Hashable, Sendable,
    CustomStringConvertible
{
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }
    public var isEmpty: Bool { rawValue.isEmpty }
}

