import Foundation
import NexusCommunities
import NexusDomain
import NexusMessaging

/// Bridges the verified bulk community-member endpoint into Messaging without
/// making NexusMessaging depend on the Communities feature module. One adapter
/// is account/chat scoped by the coordinator and coalesces every concurrent
/// request into a single backend operation.
actor CommunityMessageSenderDirectoryAdapter: MessageSenderDirectory {
    private let api: any NexusCommunitiesAPI
    private let communityID: String
    private var cached: [UserID: MessageSenderPresentation]?
    private var inFlight:
        Task<[UserID: MessageSenderPresentation], Error>?

    init(api: any NexusCommunitiesAPI, communityID: String) {
        self.api = api
        self.communityID = communityID
    }

    func loadPresentations() async throws
        -> [UserID: MessageSenderPresentation]
    {
        if let cached { return cached }
        if let inFlight { return try await inFlight.value }

        let api = api
        let communityID = communityID
        let task = Task<[UserID: MessageSenderPresentation], Error> {
            let members = try await api.fetchMembers(
                communityID: communityID
            )
            return Dictionary(
                members.map { member in
                    let userID = UserID(member.userID)
                    return (
                        userID,
                        MessageSenderPresentation(
                            userID: userID,
                            displayName: Self.displayName(for: member),
                            avatarURL: Self.safeAvatarURL(member.avatarURL),
                            role: Self.role(member.role),
                            customTitle: Self.cleanText(
                                member.customTitle,
                                maximumLength: 64
                            )
                        )
                    )
                },
                uniquingKeysWith: { current, _ in current }
            )
        }
        inFlight = task
        do {
            let values = try await task.value
            cached = values
            inFlight = nil
            return values
        } catch {
            inFlight = nil
            throw error
        }
    }

    func invalidate() {
        cached = nil
        inFlight?.cancel()
        inFlight = nil
    }

    private static func displayName(
        for member: CommunityMember
    ) -> String? {
        cleanText(member.displayName, maximumLength: 128)
            ?? cleanText(member.username, maximumLength: 64)
    }

    private static func cleanText(
        _ value: String?,
        maximumLength: Int
    ) -> String? {
        guard let value else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              clean.count <= maximumLength,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }
        return clean
    }

    private static func safeAvatarURL(_ value: URL?) -> URL? {
        guard let value,
              let scheme = value.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              value.user == nil,
              value.password == nil
        else { return nil }
        return value
    }

    private static func role(_ role: CommunityRole) -> MessageSenderRole {
        switch role {
        case .owner: .owner
        case .admin: .admin
        case .member: .member
        case .unknown: .unknown
        }
    }
}

