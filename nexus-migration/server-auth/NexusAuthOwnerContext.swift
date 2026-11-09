/// Immutable owner of an auth effect. All owners can issue a refresh request,
/// but their callback actions differ. Never infer this value from ticket.kind.
public enum NexusAuthOwnerContext: String, Codable, Sendable {
    case flow
    case session
    case durableFlow
}
