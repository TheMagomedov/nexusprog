import Foundation

struct StoriesWireDecoder: Sendable {
    let mediaBaseURL: URL?

    init(mediaBaseURL: URL? = nil) {
        self.mediaBaseURL = mediaBaseURL
    }

    func decodePage(
        _ data: Data,
        fallbackServerTime: Date = .now
    ) throws -> StoryPage {
        let root = try json(data)
        guard let rawGroups = groupArray(root) else {
            throw StoriesContractError.malformedResponse
        }
        var groups: [StoryGroup] = []
        var IDs = Set<String>()
        for raw in rawGroups {
            guard let object = raw as? [String: Any] else {
                throw StoriesContractError.malformedResponse
            }
            let group = try decodeGroup(object)
            guard !group.stories.isEmpty else { continue }
            guard !group.id.isEmpty, IDs.insert(group.id).inserted else {
                throw StoriesContractError.malformedResponse
            }
            groups.append(group)
        }

        let metadata = root as? [String: Any]
        let nestedMetadata = metadata?["data"] as? [String: Any]
        let cursor = cleanString(
            metadata?["next_cursor"] ?? metadata?["nextCursor"]
                ?? nestedMetadata?["next_cursor"]
                ?? nestedMetadata?["nextCursor"]
        )
        let serverTime = parseDate(
            metadata?["server_time"] ?? metadata?["serverTime"]
                ?? nestedMetadata?["server_time"]
                ?? nestedMetadata?["serverTime"]
        ) ?? fallbackServerTime
        return StoryPage(
            groups: groups,
            nextCursor: cursor,
            serverTime: serverTime
        )
    }

    func decodeGroup(_ data: Data) throws -> StoryGroup {
        let root = try json(data)
        let object: [String: Any]
        if let direct = root as? [String: Any] {
            if let wrapped = direct["group"] as? [String: Any] {
                object = wrapped
            } else if let wrapped = direct["data"] as? [String: Any] {
                object = wrapped
            } else {
                object = direct
            }
        } else {
            throw StoriesContractError.malformedResponse
        }
        return try decodeGroup(object)
    }

    func decodeStory(_ data: Data) throws -> StoryItem {
        let root = try json(data)
        guard var object = root as? [String: Any] else {
            throw StoriesContractError.malformedResponse
        }
        for key in ["story", "item", "data"] {
            if let nested = object[key] as? [String: Any] {
                object = nested
                break
            }
        }
        return try decodeStory(object, fallbackOwnerID: nil)
    }

    func decodeStoryList(_ data: Data) throws -> [StoryItem] {
        let root = try json(data)
        guard let values = root as? [Any], values.count <= 300 else {
            throw StoriesContractError.malformedResponse
        }
        var identifiers = Set<String>()
        return try values.map { value in
            guard let object = value as? [String: Any] else {
                throw StoriesContractError.malformedResponse
            }
            let story = try decodeStory(object, fallbackOwnerID: nil)
            guard identifiers.insert(story.id).inserted else {
                throw StoriesContractError.malformedResponse
            }
            return story
        }
    }

    func decodeOwners(_ data: Data) throws -> [StoryOwnerSummary] {
        let root = try json(data)
        guard let values = root as? [Any], values.count <= 500 else {
            throw StoriesContractError.malformedResponse
        }
        var identifiers = Set<String>()
        return try values.map { value in
            guard let object = value as? [String: Any] else {
                throw StoriesContractError.malformedResponse
            }
            let owner = try decodeOwner(object)
            guard identifiers.insert(owner.id).inserted else {
                throw StoriesContractError.malformedResponse
            }
            return owner
        }
    }

    func decodeUploadedURL(_ data: Data) throws -> URL {
        let root = try json(data)
        guard let object = root as? [String: Any],
              let value = cleanString(object["url"]),
              let result = remoteURL(value)
        else { throw StoriesContractError.malformedResponse }
        return result
    }

    private func decodeGroup(_ object: [String: Any]) throws -> StoryGroup {
        guard let rawStories = object["stories"] as? [Any] else {
            throw StoriesContractError.malformedResponse
        }
        let rawOwner = (object["user"] ?? object["owner"]) as? [String: Any]
        var channelObject = object["channel"] as? [String: Any]
        if channelObject == nil,
           object["channel_id"] != nil || object["channelId"] != nil
        {
            var fallback: [String: Any] = [:]
            fallback["id"] = object["channel_id"] ?? object["channelId"]
            fallback["title"] = object["channel_title"] ?? object["channelTitle"]
            fallback["avatar_url"] = object["channel_avatar_url"]
                ?? object["channelAvatarUrl"]
            fallback["is_public"] = object["is_public"] ?? object["isPublic"]
            fallback["can_publish"] = object["can_publish"]
                ?? object["canPublish"]
            channelObject = fallback
        }
        var owner = try rawOwner.map(decodeOwner)
        var channel = try channelObject.map(decodeChannel)
        let fallbackOwnerID = owner?.id ?? channel.map { "channel:\($0.id)" }
        let stories = try rawStories.map { raw -> StoryItem in
            guard let story = raw as? [String: Any] else {
                throw StoriesContractError.malformedResponse
            }
            return try decodeStory(story, fallbackOwnerID: fallbackOwnerID)
        }

        if channel == nil,
           let first = stories.first(where: \.isChannelStory),
           let channelID = first.channelID
        {
            channel = StoryChannelInfo(
                id: channelID,
                title: first.channelTitle ?? "",
                avatarURL: first.channelAvatarURL
            )
        }
        let rawSource = cleanString(object["source_type"] ?? object["sourceType"])
        let source = (rawSource ?? (channel == nil ? "user" : "channel"))
            .lowercased()
        if channel == nil, owner == nil {
            throw StoriesContractError.malformedResponse
        }
        if source == "channel", channel == nil {
            throw StoriesContractError.malformedResponse
        }
        if owner == nil, channel == nil, let first = stories.first {
            owner = StoryOwnerSummary(
                id: first.userID,
                displayName: "Пользователь"
            )
        }
        let latest = parseDate(object["latest_at"] ?? object["latestAt"])
            ?? stories.map(\.createdAt).max()
            ?? Date(timeIntervalSince1970: 0)
        return StoryGroup(
            owner: owner,
            sourceType: source,
            channel: channel,
            stories: stories,
            latestAt: latest
        )
    }

    private func decodeOwner(_ object: [String: Any]) throws -> StoryOwnerSummary {
        guard let id = cleanString(
            object["id"] ?? object["user_id"] ?? object["userId"]
        ) else { throw StoriesContractError.malformedResponse }
        let username = cleanString(object["username"]) ?? ""
        let name = cleanString(
            object["display_name"] ?? object["displayName"]
                ?? object["name"] ?? object["local_name"]
                ?? object["localName"]
        ) ?? (username.isEmpty ? "Пользователь" : username)
        return StoryOwnerSummary(
            id: id,
            username: username,
            displayName: name,
            avatarURL: cleanString(
                object["avatar_url"] ?? object["avatarUrl"]
            ).flatMap(remoteURL)
        )
    }

    private func decodeChannel(
        _ object: [String: Any]
    ) throws -> StoryChannelInfo {
        guard let id = cleanString(object["id"] ?? object["channel_id"]) else {
            throw StoriesContractError.malformedResponse
        }
        return StoryChannelInfo(
            id: id,
            title: cleanString(
                object["title"] ?? object["name"] ?? object["channel_title"]
            ) ?? "",
            avatarURL: cleanString(
                object["avatar_url"] ?? object["avatarUrl"]
                    ?? object["channel_avatar_url"]
                    ?? object["channelAvatarUrl"]
            ).flatMap(remoteURL),
            isPublic: bool(
                object["is_public"] ?? object["isPublic"],
                default: true
            ),
            canPublish: bool(
                object["can_publish"] ?? object["canPublish"],
                default: false
            )
        )
    }

    private func decodeStory(
        _ object: [String: Any],
        fallbackOwnerID: String?
    ) throws -> StoryItem {
        guard let id = cleanString(object["id"]) else {
            throw StoriesContractError.malformedResponse
        }
        let channelID = cleanString(object["channel_id"] ?? object["channelId"])
        let source = (cleanString(
            object["source_type"] ?? object["sourceType"]
        ) ?? (channelID == nil ? "user" : "channel")).lowercased()
        guard let userID = cleanString(
            object["owner_id"] ?? object["user_id"] ?? object["userId"]
        ) ?? fallbackOwnerID else {
            throw StoriesContractError.malformedResponse
        }

        let media = object["media"] as? [String: Any]
        let kind = try StoryMediaKind(wireValue: cleanString(
            media?["type"] ?? media?["media_type"]
                ?? object["media_type"] ?? object["mediaType"]
        ) ?? "text")
        let mediaURL = cleanString(
            media?["remote_url"] ?? media?["media_url"] ?? media?["url"]
                ?? object["media_url"] ?? object["mediaUrl"]
        ).flatMap(remoteURL)
        if kind != .text, mediaURL == nil {
            throw StoriesContractError.malformedResponse
        }

        guard let created = parseDate(
            object["created_at"] ?? object["createdAt"]
        ) else { throw StoriesContractError.malformedResponse }
        let expires = parseDate(object["expires_at"] ?? object["expiresAt"])
        guard expires != nil else {
            throw StoriesContractError.malformedResponse
        }

        let caption = captionString(object["caption"])
        let privacy = object["privacy"] as? [String: Any]
        let viewer = object["viewer_state"] as? [String: Any]
        let reactionCounts = intMap(
            object["reaction_counts"] ?? object["reactionCounts"]
        )
        let explicitReactions = integer(
            object["reactions_count"] ?? object["reactionsCount"]
                ?? object["reaction_count"]
        )
        let reactionsCount = explicitReactions
            ?? reactionCounts.values.reduce(0, +)
        guard let viewsCount = nonnegativeInteger(
            object["views_count"] ?? object["viewsCount"]
                ?? object["view_count"],
            default: 0
        ), let safeReactions = nonnegativeInteger(reactionsCount, default: 0)
        else { throw StoriesContractError.malformedResponse }

        return StoryItem(
            id: id,
            userID: userID,
            channelID: channelID,
            sourceType: source,
            channelTitle: cleanString(
                object["channel_title"] ?? object["channelTitle"]
            ),
            channelAvatarURL: cleanString(
                object["channel_avatar_url"] ?? object["channelAvatarUrl"]
            ).flatMap(remoteURL),
            mediaURL: mediaURL,
            mediaKind: kind,
            caption: caption,
            backgroundColor: cleanString(
                object["background_color"] ?? object["backgroundColor"]
            ),
            durationSeconds: integer(
                media?["duration_seconds"] ?? object["duration_seconds"]
                    ?? object["durationSeconds"]
            ),
            audience: StoryAudience(wireValue: cleanString(
                privacy?["audience"] ?? object["audience"]
            )),
            includedUsersCount: nonnegativeInteger(
                object["include_users_count"] ?? object["includeUsersCount"],
                default: 0
            ) ?? 0,
            excludedUsersCount: nonnegativeInteger(
                object["exclude_users_count"] ?? object["excludeUsersCount"],
                default: 0
            ) ?? 0,
            createdAt: created,
            expiresAt: expires,
            viewedByMe: bool(
                viewer?["has_viewed"] ?? viewer?["viewed"]
                    ?? object["viewed_by_me"] ?? object["viewedByMe"],
                default: false
            ),
            viewsCount: viewsCount,
            reactionsCount: safeReactions,
            reactionCounts: reactionCounts,
            myReaction: cleanString(
                viewer?["reaction"] ?? viewer?["my_reaction"]
                    ?? object["my_reaction"] ?? object["myReaction"]
            ),
            allowReplies: bool(
                privacy?["allow_replies"] ?? object["allow_replies"],
                default: true
            ),
            allowSharing: bool(
                privacy?["allow_sharing"] ?? object["allow_sharing"],
                default: true
            ),
            isPinnedToProfile: bool(
                object["is_pinned_to_profile"] ?? object["pin_to_profile"],
                default: false
            ),
            isArchived: bool(
                object["is_archived"] ?? object["isArchived"],
                default: false
            )
        )
    }

    private func groupArray(_ root: Any) -> [Any]? {
        if let result = root as? [Any] { return result }
        guard let object = root as? [String: Any] else { return nil }
        for key in ["groups", "items", "results"] {
            if let result = object[key] as? [Any] { return result }
        }
        if let data = object["data"] { return groupArray(data) }
        return nil
    }

    private func json(_ data: Data) throws -> Any {
        guard !data.isEmpty else { throw StoriesContractError.malformedResponse }
        do {
            return try JSONSerialization.jsonObject(
                with: data,
                options: [.fragmentsAllowed]
            )
        } catch {
            throw StoriesContractError.malformedResponse
        }
    }

    private func captionString(_ value: Any?) -> String? {
        if let value = value as? String { return cleanString(value) }
        guard let object = value as? [String: Any] else { return nil }
        return cleanString(object["plain_text"] ?? object["text"])
    }

    private func cleanString(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        let clean = String(describing: value)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty || clean == "null" ? nil : clean
    }

    private func integer(_ value: Any?) -> Int? {
        switch value {
        case let value as Int: value
        case let value as NSNumber: value.intValue
        case let value as String: Int(value.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    private func nonnegativeInteger(_ value: Any?, default fallback: Int) -> Int? {
        let result = integer(value) ?? fallback
        return result >= 0 ? result : nil
    }

    private func bool(_ value: Any?, default fallback: Bool) -> Bool {
        switch value {
        case let value as Bool: value
        case let value as NSNumber: value.intValue != 0
        case let value as String:
            ["true", "1", "yes"].contains(value.lowercased())
        default: fallback
        }
    }

    private func intMap(_ value: Any?) -> [String: Int] {
        guard let object = value as? [String: Any] else { return [:] }
        return object.reduce(into: [String: Int]()) { result, entry in
            if let count = integer(entry.value), count > 0,
               !entry.key.trimmingCharacters(in: .whitespaces).isEmpty
            {
                result[entry.key] = count
            }
        }
    }

    private func parseDate(_ value: Any?) -> Date? {
        guard let value = cleanString(value) else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func remoteURL(_ raw: String) -> URL? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("//") { return URL(string: "https:\(value)") }
        if var absolute = URL(string: value), let scheme = absolute.scheme {
            guard scheme.lowercased() == "http" || scheme.lowercased() == "https"
            else { return nil }
            if scheme.lowercased() == "http" {
                var components = URLComponents(url: absolute, resolvingAgainstBaseURL: false)
                components?.scheme = "https"
                guard let upgraded = components?.url else { return nil }
                absolute = upgraded
            }
            return absolute.host == nil ? nil : absolute
        }
        guard let mediaBaseURL else { return nil }
        guard var origin = URLComponents(
            url: mediaBaseURL,
            resolvingAgainstBaseURL: false
        ), origin.scheme != nil, origin.host != nil else { return nil }
        origin.path = ""
        origin.query = nil
        origin.fragment = nil
        guard let originURL = origin.url else { return nil }
        let path = value.hasPrefix("/") ? value : "/\(value)"
        return URL(string: path, relativeTo: originURL)?.absoluteURL
    }
}
