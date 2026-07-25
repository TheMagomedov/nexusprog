import Foundation

public enum SubscriptionPlan: String, Codable, Sendable {
    case basic = "free"
    case plus = "plus"
    case businessCreator = "business_creator"
    case unknown
}

public struct UserEntitlements: Codable, Equatable, Sendable {
    public let plan: SubscriptionPlan
    public let maxFileSizeBytes: Int64
    public let maxBioLength: Int
    public let capabilities: Set<String>

    public init(
        plan: SubscriptionPlan,
        maxFileSizeBytes: Int64,
        maxBioLength: Int,
        capabilities: Set<String>
    ) {
        self.plan = plan
        self.maxFileSizeBytes = max(0, maxFileSizeBytes)
        self.maxBioLength = max(0, maxBioLength)
        self.capabilities = capabilities
    }

    public func allows(_ capability: String) -> Bool {
        capabilities.contains(capability)
    }
}

