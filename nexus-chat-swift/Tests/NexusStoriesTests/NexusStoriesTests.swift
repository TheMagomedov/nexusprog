import Foundation
import NexusNetworking
import Testing

@testable import NexusStories

@Suite("Native stories contracts", .serialized)
struct NexusStoriesTests {
    @Test("Legacy user and channel groups decode without fabricated media")
    func legacyRailDecoding() throws {
        let decoder = StoriesWireDecoder(
            mediaBaseURL: URL(string: "https://api.nexus.test/api")
        )
        let page = try decoder.decodePage(Data(
            """
            {
              "groups": [
                {
                  "user": {
                    "id": "peer-1",
                    "username": "alice",
                    "display_name": "Алиса",
                    "avatar_url": "/avatars/alice.jpg"
                  },
                  "latest_at": "2026-07-15T11:00:00Z",
                  "stories": [{
                    "id": "story-1",
                    "user_id": "peer-1",
                    "media_type": "image",
                    "media_url": "/stories/one.jpg",
                    "caption": "Горы",
                    "created_at": "2026-07-15T10:00:00.123Z",
                    "expires_at": "2026-07-16T10:00:00Z",
                    "viewed_by_me": false,
                    "views_count": "4",
                    "reaction_counts": {"❤️": 2, "🔥": "3"},
                    "my_reaction": "🔥"
                  }]
                },
                {
                  "sourceType": "channel",
                  "channel": {
                    "channel_id": "news",
                    "name": "Новости",
                    "canPublish": true
                  },
                  "stories": [{
                    "id": "story-2",
                    "owner_id": "editor",
                    "channel_id": "news",
                    "source_type": "channel",
                    "media_type": "text",
                    "caption": "Главное за день",
                    "background_color": "#166FD9",
                    "created_at": "2026-07-15T11:00:00Z",
                    "expires_at": "2026-07-16T11:00:00Z"
                  }]
                }
              ],
              "next_cursor": "page-2",
              "server_time": "2026-07-15T12:00:00Z"
            }
            """.utf8
        ))

        #expect(page.groups.count == 2)
        #expect(page.nextCursor == "page-2")
        #expect(page.groups[0].owner?.displayName == "Алиса")
        #expect(
            page.groups[0].displayAvatarURL?.absoluteString
                == "https://api.nexus.test/avatars/alice.jpg"
        )
        let image = try #require(page.groups[0].stories.first)
        #expect(image.mediaURL?.absoluteString == "https://api.nexus.test/stories/one.jpg")
        #expect(image.reactionsCount == 5)
        #expect(image.myReaction == "🔥")
        #expect(page.groups[1].id == "channel:news")
        #expect(page.groups[1].canManageChannelStories)
    }

    @Test("Malformed remote media fails closed")
    func malformedMediaFailsClosed() {
        let payload = Data(
            """
            [{"user":{"id":"u","display_name":"User"},"stories":[{
              "id":"s","user_id":"u","media_type":"image",
              "created_at":"2026-07-15T10:00:00Z",
              "expires_at":"2026-07-16T10:00:00Z"
            }]}]
            """.utf8
        )
        #expect(throws: StoriesContractError.malformedResponse) {
            try StoriesWireDecoder().decodePage(payload)
        }
    }

    @Test("Missing channel title stays unknown instead of fabricating a brand")
    func missingChannelTitleIsTruthful() throws {
        let page = try StoriesWireDecoder().decodePage(Data(
            """
            [{
              "source_type":"channel",
              "channel":{"id":"untitled"},
              "stories":[{
                "id":"story", "owner_id":"editor",
                "channel_id":"untitled", "source_type":"channel",
                "media_type":"text", "caption":"Новость",
                "created_at":"2026-07-15T10:00:00Z",
                "expires_at":"2026-07-16T10:00:00Z"
              }]
            }]
            """.utf8
        ))

        let group = try #require(page.groups.first)
        #expect(group.channel?.title == "")
        #expect(group.displayTitle == "Канал")
        #expect(group.displayTitle != "Nexus")
    }

    @Test("Fetch, view, reaction and reply preserve shipped routes")
    func interactionRequests() async throws {
        let client = RecordingStoriesHTTPClient(responses: [
            response("[]"),
            response("{}", statusCode: 201),
            response(storyJSON(reaction: "🔥")),
            response(storyJSON(reaction: nil)),
            response("{}", statusCode: 201),
        ])
        let api = LiveNexusStoriesAPI(client: client)

        _ = try await api.fetchActiveStories(limit: 100, cursor: " page-2 ")
        try await api.markViewed(storyID: "story/one")
        _ = try await api.setReaction(storyID: "story/one", emoji: " 🔥 ")
        _ = try await api.deleteReaction(storyID: "story/one")
        try await api.reply(storyID: "story/one", text: " Отлично! ")

        let requests = await client.requests
        #expect(requests.count == 5)
        #expect(requests[0].method == .get)
        #expect(requests[0].path == "/stories/")
        #expect(requests[0].query.first(where: { $0.name == "limit" })?.value == "100")
        #expect(requests[0].query.first(where: { $0.name == "cursor" }) == nil)
        #expect(requests[1].path == "/stories/story%2Fone/view")
        #expect(requests[1].body == nil)
        #expect(requests[2].path == "/stories/story%2Fone/reaction")
        #expect(try body(requests[2])["emoji"] as? String == "🔥")
        #expect(requests[3].method == .delete)
        #expect(requests[3].path == "/stories/story%2Fone/reaction")
        #expect(requests[4].path == "/stories/story%2Fone/reply")
        #expect(try body(requests[4])["text"] as? String == "Отлично!")
        #expect(requests.allSatisfy { $0.allowsAuthenticationRetry })
    }

    @Test("Story archive and viewers use the published REST contract")
    func archiveAndViewersContract() async throws {
        let storyID = "66de8cf5-2061-4d28-9503-497630921f30"
        let userID = "dc251df2-89e8-45d1-b920-0c8ab481bd09"
        let client = RecordingStoriesHTTPClient(responses: [
            response(
                """
                [{
                  "id":"\(storyID)",
                  "user_id":"\(userID)",
                  "media_type":"text",
                  "caption":"Архивный статус",
                  "created_at":"2026-08-01T10:00:00Z",
                  "expires_at":"2026-08-02T10:00:00Z",
                  "views_count":3
                }]
                """
            ),
            response(
                """
                [{
                  "id":"\(userID)",
                  "display_name":"Алиса",
                  "username":"alice",
                  "avatar_url":"/avatars/alice.jpg"
                }]
                """
            ),
        ])
        let api = LiveNexusStoriesAPI(
            client: client,
            mediaBaseURL: URL(string: "https://api.nexus.test/api")
        )

        let archive = try await api.fetchArchivedStories(days: 90, limit: 40)
        let viewers = try await api.fetchViewers(storyID: storyID, limit: 250)

        #expect(archive.map(\.id) == [storyID])
        #expect(archive.first?.caption == "Архивный статус")
        #expect(viewers.map(\.displayName) == ["Алиса"])
        #expect(
            viewers.first?.avatarURL?.absoluteString
                == "https://api.nexus.test/avatars/alice.jpg"
        )
        let requests = await client.requests
        #expect(requests.count == 2)
        #expect(requests[0].path == "/stories/me/archive")
        #expect(requests[0].query.first { $0.name == "days" }?.value == "90")
        #expect(requests[0].query.first { $0.name == "limit" }?.value == "40")
        #expect(requests[1].path == "/stories/\(storyID)/views")
        #expect(requests[1].query.first?.value == "250")
        #expect(requests.allSatisfy { $0.requiresAuthentication })
    }

    @Test("Archive and viewer bounds fail before network")
    func archiveAndViewerBounds() async {
        let client = RecordingStoriesHTTPClient(responses: [])
        let api = LiveNexusStoriesAPI(client: client)
        await #expect(throws: StoriesContractError.invalidDraft("days")) {
            _ = try await api.fetchArchivedStories(days: 0, limit: 100)
        }
        await #expect(throws: StoriesContractError.invalidDraft("limit")) {
            _ = try await api.fetchViewers(storyID: "story", limit: 501)
        }
        #expect(await client.requests.isEmpty)
    }

    @Test("Text publishing sends only current StoryCreate fields")
    func textPublishingPayload() async throws {
        let client = RecordingStoriesHTTPClient(responses: [
            response(storyJSON(kind: "text", mediaURL: nil, reaction: nil), statusCode: 201),
        ])
        let api = LiveNexusStoriesAPI(client: client)
        let audience = try StoryAudienceDraft(
            audience: .selected,
            includedUserIDs: ["u1", "u2"],
            excludedUserIDs: ["u3"]
        )
        let draft = try StoryCreateDraft(
            mediaKind: .text,
            caption: "Новый статус",
            backgroundColor: "#7C3AED",
            expiresInHours: 48,
            audience: audience
        )

        _ = try await api.createStory(draft)

        let request = try #require(await client.requests.first)
        #expect(request.method == .post)
        #expect(request.path == "/stories/")
        #expect(request.allowsAuthenticationRetry)
        let value = try body(request)
        #expect(value["media_type"] as? String == "text")
        #expect(value["caption"] as? String == "Новый статус")
        #expect(value["background_color"] as? String == "#7C3AED")
        #expect(value["expires_in_hours"] as? Int == 48)
        #expect(value["audience"] as? String == "contacts")
        #expect(value["allow_replies"] == nil)
        #expect(value["allow_sharing"] == nil)
        #expect(value["profile_permanent"] == nil)
        #expect(value["overlays"] == nil)
        #expect(value["include_user_ids"] as? [String] == ["u1", "u2"])
        #expect(value["exclude_user_ids"] as? [String] == ["u3"])
        #expect(value["media_url"] == nil)
    }

    @Test("Media upload is exact multipart file contract")
    func mediaUploadContract() async throws {
        let client = RecordingStoriesHTTPClient(responses: [
            response(#"{"url":"/uploads/story.jpg"}"#, statusCode: 201),
        ])
        let api = LiveNexusStoriesAPI(
            client: client,
            mediaBaseURL: URL(string: "https://api.nexus.test/api")
        )
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nexus-story-\(UUID().uuidString).jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let url = try await api.uploadStoryMedia(
            fileURL: fileURL,
            mimeType: "image/jpeg"
        )

        #expect(url.absoluteString == "https://api.nexus.test/uploads/story.jpg")
        let request = try #require(await client.requests.first)
        #expect(request.method == .post)
        #expect(request.path == "/files/upload")
        #expect(request.allowsAuthenticationRetry)
        #expect(request.timeout == .seconds(120))
        let contentType = try #require(request.headers["Content-Type"])
        #expect(contentType.hasPrefix("multipart/form-data; boundary=NexusBoundary-"))
        #expect(request.body == nil)
        let fileBody = try #require(request.fileBody)
        #expect(
            request.headers["Content-Length"] == String(fileBody.byteCount)
        )
        let capturedBody = try #require(await client.fileBodies.first)
        let multipart = String(decoding: capturedBody, as: UTF8.self)
        #expect(multipart.contains("name=\"file\""))
        #expect(multipart.contains("Content-Type: image/jpeg"))
        #expect(multipart.contains(fileURL.lastPathComponent))
        #expect(capturedBody.range(of: Data([0xFF, 0xD8, 0xFF, 0xD9])) != nil)
        #expect(!FileManager.default.fileExists(atPath: fileBody.fileURL.path))
    }

    @Test("Story inputs enforce the published schema before network")
    func storySchemaLimits() async {
        #expect(throws: StoriesContractError.invalidDraft("caption")) {
            try StoryCreateDraft.text(String(repeating: "а", count: 513))
        }
        #expect(throws: StoriesContractError.invalidDraft("duration_seconds")) {
            try StoryCreateDraft(
                mediaURL: URL(string: "https://api.nexus.test/files/v.mp4"),
                mediaKind: .video,
                durationSeconds: 2
            )
        }
        #expect(throws: StoriesContractError.invalidDraft("expires_in_hours")) {
            try StoryCreateDraft(
                mediaKind: .text,
                caption: "Status",
                expiresInHours: 49
            )
        }
        #expect(throws: StoriesContractError.invalidDraft("audience")) {
            try StoryAudienceDraft(audience: .closeFriends)
        }

        let client = RecordingStoriesHTTPClient(responses: [])
        let api = LiveNexusStoriesAPI(client: client)
        await #expect(throws: StoriesContractError.invalidDraft("emoji")) {
            _ = try await api.setReaction(
                storyID: "story",
                emoji: String(repeating: "x", count: 17)
            )
        }
        await #expect(throws: StoriesContractError.invalidDraft("text")) {
            try await api.reply(
                storyID: "story",
                text: String(repeating: "x", count: 1_001)
            )
        }
        #expect(await client.requests.isEmpty)
    }

    @Test("Store marks one view optimistically and deduplicates it")
    @MainActor
    func storeViewDeduplication() async throws {
        let story = fixtureStory()
        let group = StoryGroup(
            owner: StoryOwnerSummary(id: "peer", displayName: "Peer"),
            sourceType: "user",
            stories: [story],
            latestAt: story.createdAt
        )
        let api = StoriesAPISpy(page: StoryPage(
            groups: [group], nextCursor: nil,
            serverTime: Date(timeIntervalSince1970: 1_752_600_000)
        ))
        let store = NexusStoriesStore(
            currentUserID: "me",
            api: api,
            now: { Date(timeIntervalSince1970: 1_752_600_000) }
        )

        await store.load()
        let loaded = try #require(store.story(id: story.id))
        await store.markViewed(loaded)
        await store.markViewed(loaded)

        #expect(store.story(id: story.id)?.viewedByMe == true)
        #expect(store.story(id: story.id)?.viewsCount == 1)
        #expect(await api.viewedIDs == [story.id])
    }

    @Test("Hiding a story is reversible, local and never marks it viewed")
    @MainActor
    func hidingStoryIsLocalAndSurvivesRefresh() async throws {
        let story = fixtureStory()
        let group = StoryGroup(
            owner: StoryOwnerSummary(id: "peer", displayName: "Peer"),
            sourceType: "user", stories: [story], latestAt: story.createdAt
        )
        let api = StoriesAPISpy(page: StoryPage(
            groups: [group], nextCursor: nil,
            serverTime: Date(timeIntervalSince1970: 1_752_600_000)
        ))
        var changes: [Set<String>] = []
        let store = NexusStoriesStore(
            currentUserID: "me", api: api,
            onHiddenGroupsChange: { changes.append($0) },
            now: { Date(timeIntervalSince1970: 1_752_600_000) }
        )
        await store.load()
        store.hideGroup(id: group.id)
        store.hideGroup(id: group.id)
        #expect(store.visibleGroups.isEmpty)
        #expect(store.hiddenGroups.map(\.id) == [group.id])
        #expect(store.story(id: story.id)?.viewedByMe == false)
        #expect(await api.viewedIDs.isEmpty)
        #expect(changes == [Set([group.id])])
        await store.load()
        #expect(store.visibleGroups.isEmpty)
        #expect(store.groups.count == 1)
        store.showGroup(id: group.id)
        #expect(store.visibleGroups.map(\.id) == [group.id])
        #expect(store.hiddenGroups.isEmpty)
        #expect(changes == [Set([group.id]), Set<String>()])
        #expect(await api.viewedIDs.isEmpty)
    }

    @Test("Hidden story preference never hides own group or leaks between stores")
    @MainActor
    func hidingStoriesRespectsAccountAndOwnGroup() async {
        let story = fixtureStory()
        let group = StoryGroup(
            owner: StoryOwnerSummary(id: "peer", displayName: "Peer"),
            sourceType: "user", stories: [story], latestAt: story.createdAt
        )
        let api = StoriesAPISpy(page: StoryPage(
            groups: [group], nextCursor: nil,
            serverTime: Date(timeIntervalSince1970: 1_752_600_000)
        ))
        let owner = NexusStoriesStore(
            currentUserID: "peer", api: api, hiddenGroupIDs: [group.id],
            now: { Date(timeIntervalSince1970: 1_752_600_000) }
        )
        await owner.load()
        owner.hideGroup(id: group.id)
        #expect(owner.visibleGroups.map(\.id) == [group.id])
        #expect(owner.hiddenGroups.isEmpty)
        let other = NexusStoriesStore(
            currentUserID: "other", api: api,
            now: { Date(timeIntervalSince1970: 1_752_600_000) }
        )
        await other.load()
        #expect(other.hiddenGroupIDs.isEmpty)
        other.hideGroup(id: group.id)
        #expect(other.visibleGroups.isEmpty)
        #expect(owner.visibleGroups.count == 1)
    }

    @Test("Revocation clears hidden projection without rewriting persisted preference")
    @MainActor
    func hiddenStoryRevocationDoesNotResurrectOrRewritePreferences() async {
        let story = fixtureStory()
        let group = StoryGroup(
            owner: StoryOwnerSummary(id: "peer", displayName: "Peer"),
            sourceType: "user", stories: [story], latestAt: story.createdAt
        )
        let api = StoriesAPISpy(page: StoryPage(
            groups: [group], nextCursor: nil,
            serverTime: Date(timeIntervalSince1970: 1_752_600_000)
        ))
        var writes = 0
        let store = NexusStoriesStore(
            currentUserID: "me", api: api, hiddenGroupIDs: [group.id],
            onHiddenGroupsChange: { _ in writes += 1 },
            now: { Date(timeIntervalSince1970: 1_752_600_000) }
        )
        await store.load()
        store.revoke()
        store.showGroup(id: group.id)
        store.hideGroup(id: group.id)
        await store.load()
        #expect(store.visibleGroups.isEmpty)
        #expect(store.hiddenGroups.isEmpty)
        #expect(store.hiddenGroupIDs.isEmpty)
        #expect(writes == 0)
    }

    @Test("View sync failure rolls back silently without covering the story")
    @MainActor
    func storeViewFailureIsNonBlocking() async throws {
        let story = fixtureStory()
        let group = StoryGroup(
            owner: StoryOwnerSummary(id: "peer", displayName: "Peer"),
            sourceType: "user",
            stories: [story],
            latestAt: story.createdAt
        )
        let api = StoriesAPISpy(
            page: StoryPage(
                groups: [group],
                nextCursor: nil,
                serverTime: Date(timeIntervalSince1970: 1_752_600_000)
            ),
            viewError: .malformedResponse
        )
        let store = NexusStoriesStore(
            currentUserID: "me",
            api: api,
            now: { Date(timeIntervalSince1970: 1_752_600_000) }
        )

        await store.load()
        let loaded = try #require(store.story(id: story.id))
        await store.markViewed(loaded)

        #expect(store.story(id: story.id)?.viewedByMe == false)
        #expect(store.story(id: story.id)?.viewsCount == 0)
        #expect(store.message == nil)
        #expect(!store.messageIsError)
    }

    @Test("Realtime reconciliation reports only an applied remote story page")
    @MainActor
    func authoritativeStoryReconciliation() async {
        let page = StoryPage(
            groups: [],
            nextCursor: nil,
            serverTime: Date(timeIntervalSince1970: 1_752_600_000)
        )
        let failed = NexusStoriesStore(
            currentUserID: "me",
            api: StoriesAPISpy(
                page: page,
                fetchError: .malformedResponse
            )
        )
        #expect(!(await failed.reconcileAuthoritatively()))

        let succeeded = NexusStoriesStore(
            currentUserID: "me",
            api: StoriesAPISpy(page: page)
        )
        #expect(await succeeded.reconcileAuthoritatively())
        #expect(succeeded.phase == .empty)
    }

    @Test("Text publishing defaults closed while media publishing remains available")
    @MainActor
    func publishingCapabilityFailsClosed() async throws {
        let api = StoriesAPISpy(page: StoryPage(
            groups: [], nextCursor: nil,
            serverTime: Date(timeIntervalSince1970: 1_752_600_000)
        ))
        let store = NexusStoriesStore(currentUserID: "me", api: api)
        let textDraft = try StoryCreateDraft.text("Статус")

        #expect(await store.publish(textDraft) == nil)
        #expect(store.messageIsError)
        #expect(await api.createdDrafts.isEmpty)

        let mediaDraft = try StoryCreateDraft(
            mediaURL: URL(string: "https://cdn.nexus.test/story.jpg"),
            mediaKind: .image
        )
        #expect(await store.publish(mediaDraft) != nil)
        #expect(await api.createdDrafts == [mediaDraft])

        let enabledAPI = StoriesAPISpy(page: StoryPage(
            groups: [], nextCursor: nil,
            serverTime: Date(timeIntervalSince1970: 1_752_600_000)
        ))
        let enabledStore = NexusStoriesStore(
            currentUserID: "me",
            api: enabledAPI,
            publishingCapabilities: StoryPublishingCapabilities(
                allowsTextStories: true
            )
        )
        #expect(await enabledStore.publish(textDraft) != nil)
        #expect(await enabledAPI.createdDrafts == [textDraft])
    }

    @Test("Composer exposes text only after the authoritative rollout gate")
    func composerModesFailClosed() {
        #expect(
            StoryPublishingCapabilities.failClosed.availableComposerModes
                == [.media]
        )
        #expect(
            StoryPublishingCapabilities(allowsTextStories: true)
                .availableComposerModes == [.media, .text]
        )
    }

    @Test("Viewer starts at first unseen and otherwise at the newest story")
    func viewerInitialIndex() {
        let base = Date(timeIntervalSince1970: 1_752_596_400)
        func story(_ id: String, offset: TimeInterval, viewed: Bool) -> StoryItem {
            StoryItem(
                id: id,
                userID: "peer",
                mediaURL: URL(string: "https://cdn.nexus.test/\(id).jpg"),
                mediaKind: .image,
                createdAt: base.addingTimeInterval(offset),
                expiresAt: base.addingTimeInterval(86_400),
                viewedByMe: viewed
            )
        }

        let partiallyViewed = StoryGroup(
            owner: StoryOwnerSummary(id: "peer", displayName: "Peer"),
            sourceType: "user",
            stories: [
                story("one", offset: 0, viewed: true),
                story("two", offset: 1, viewed: false),
                story("three", offset: 2, viewed: false),
            ],
            latestAt: base.addingTimeInterval(2)
        )
        #expect(partiallyViewed.initialViewerIndex == 1)

        let fullyViewed = StoryGroup(
            owner: partiallyViewed.owner,
            sourceType: "user",
            stories: [
                story("one", offset: 0, viewed: true),
                story("two", offset: 1, viewed: true),
                story("three", offset: 2, viewed: true),
            ],
            latestAt: base.addingTimeInterval(2)
        )
        #expect(fullyViewed.initialViewerIndex == 2)
    }

    @Test("Strong rail pull selects the first unread peer, never own story")
    func strongPullSelectionPolicy() {
        let date = Date(timeIntervalSince1970: 1_752_596_400)
        func group(_ id: String, viewed: Bool) -> StoryGroup {
            StoryGroup(
                owner: StoryOwnerSummary(id: id, displayName: id),
                sourceType: "user",
                stories: [
                    StoryItem(
                        id: "story-\(id)",
                        userID: id,
                        mediaURL: URL(
                            string: "https://cdn.nexus.test/\(id).jpg"
                        ),
                        mediaKind: .image,
                        createdAt: date,
                        expiresAt: date.addingTimeInterval(86_400),
                        viewedByMe: viewed
                    ),
                ],
                latestAt: date
            )
        }

        let own = group("me", viewed: false)
        let viewedPeer = group("viewed", viewed: true)
        let unreadPeer = group("unread", viewed: false)

        #expect(
            StoryRailPresentationPolicy.automaticLaunchGroupID(
                groups: [own, viewedPeer, unreadPeer],
                currentUserID: "me"
            ) == "unread"
        )
        #expect(
            StoryRailPresentationPolicy.automaticLaunchGroupID(
                groups: [own, viewedPeer],
                currentUserID: "me"
            ) == "viewed"
        )
        #expect(
            StoryRailPresentationPolicy.automaticLaunchGroupID(
                groups: [own],
                currentUserID: "me"
            ) == nil
        )
        #expect(StoryRailPresentationPolicy.emphasisScale(for: -1) == 1)
        #expect(StoryRailPresentationPolicy.emphasisScale(for: 0.5) == 1.21)
        #expect(StoryRailPresentationPolicy.emphasisScale(for: 2) == 1.42)
    }

    @Test("Story rail fan and depth stay bounded at gesture extremes")
    func storyRailMotionBounds() {
        let resting = StoryRailPresentationPolicy.compactFan(
            index: 2,
            count: 3,
            progress: -1
        )
        #expect(resting.xOffset == 28)
        #expect(resting.yOffset == 0)
        #expect(resting.scale == 1)
        #expect(resting.rotationDegrees == 0)

        let expanded = StoryRailPresentationPolicy.compactFan(
            index: 2,
            count: 3,
            progress: 2
        )
        #expect(expanded.xOffset == 34)
        #expect(expanded.yOffset == 2)
        #expect(expanded.scale == 0.975)
        #expect(expanded.rotationDegrees == 5)

        let leadingDepth = StoryRailPresentationPolicy.depth(
            phaseValue: -10
        )
        let centeredDepth = StoryRailPresentationPolicy.depth(
            phaseValue: 0
        )
        #expect(leadingDepth.opacity == 0.78)
        #expect(leadingDepth.scale == 0.925)
        #expect(leadingDepth.yOffset == 4)
        #expect(leadingDepth.rotationDegrees == -9)
        #expect(centeredDepth.opacity == 1)
        #expect(centeredDepth.scale == 1)
        #expect(centeredDepth.yOffset == 0)
        #expect(centeredDepth.rotationDegrees == 0)
    }

    @Test("Story rail keeps standard geometry and expands only for accessibility text")
    func storyRailDynamicTypeHeightPolicy() {
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: false,
            emphasisProgress: 0
        ) == 84)
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: false,
            emphasisProgress: 1
        ) == 114)
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: true,
            emphasisProgress: 0
        ) == 132)
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: true,
            emphasisProgress: 1
        ) == 162)
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: false,
            emphasisProgress: -10
        ) == 84)
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: false,
            emphasisProgress: 10
        ) == 114)
    }

    @Test("Story rail fits the scaled caption instead of clipping at its base height")
    func storyRailFitsLargeCaption() {
        let lineHeight: CGFloat = 42
        let contentHeight: CGFloat = 60 + 3 + 2 * lineHeight + 10
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: true,
            emphasisProgress: 0,
            captionLineHeight: lineHeight
        ) >= contentHeight)
        #expect(StoryRailPresentationPolicy.expandedRailHeight(
            usesAccessibilityTextSize: true,
            emphasisProgress: 1,
            captionLineHeight: lineHeight
        ) >= contentHeight + 30)
    }

    @Test("Story preview autoplay follows Reduce Motion")
    func storyPreviewMotionPolicy() {
        #expect(StoryMediaMotionPolicy.shouldAutoplayPreview(
            reduceMotion: false
        ))
        #expect(!StoryMediaMotionPolicy.shouldAutoplayPreview(
            reduceMotion: true
        ))
    }

    @Test("Story background choices have stable Russian accessibility names")
    func storyBackgroundAccessibilityPolicy() {
        let expected = [
            "#166FD9": "Цвет фона: Синий",
            "#0D9488": "Цвет фона: Бирюзовый",
            "#7C3AED": "Цвет фона: Фиолетовый",
            "#E11D48": "Цвет фона: Малиновый",
            "#EA580C": "Цвет фона: Оранжевый",
        ]

        for (hex, label) in expected {
            #expect(
                StoryComposerAccessibilityPolicy.backgroundColorLabel(
                    hex: hex
                ) == label
            )
        }
        #expect(
            StoryComposerAccessibilityPolicy.backgroundColorLabel(
                hex: "#000000"
            ) == "Цвет фона: Пользовательский"
        )
        #expect(
            StoryComposerAccessibilityPolicy.selectionValue(
                isSelected: true
            ) == "Выбран"
        )
        #expect(
            StoryComposerAccessibilityPolicy.selectionValue(
                isSelected: false
            ) == "Не выбран"
        )
        let english = Locale(identifier: "en_US")
        #expect(StoryComposerAccessibilityPolicy.backgroundColorLabel(
            hex: "#166fd9", locale: english
        ) == "Background color: Blue")
        #expect(StoryComposerAccessibilityPolicy.backgroundColorLabel(
            hex: "#000000", locale: english
        ) == "Background color: Custom")
        #expect(StoryComposerAccessibilityPolicy.selectionValue(
            isSelected: true, locale: english
        ) == "Selected")
        #expect(StoryComposerAccessibilityPolicy.selectionValue(
            isSelected: false, locale: english
        ) == "Not selected")
    }

    @Test("Create story reveal is continuous and snaps only near completion")
    func createStoryRevealPolicy() {
        let rest = StoryCreateRevealPolicy.restOffset

        #expect(StoryCreateRevealPolicy.revealProgress(
            for: rest + 100
        ) == 0)
        #expect(StoryCreateRevealPolicy.revealProgress(for: rest) == 0)
        #expect(abs(
            StoryCreateRevealPolicy.revealProgress(for: rest / 2) - 0.5
        ) < 0.0001)
        #expect(StoryCreateRevealPolicy.revealProgress(for: 0) == 1)
        #expect(StoryCreateRevealPolicy.revealProgress(for: -100) == 1)

        let incompleteOffset = rest * (1 - 0.71)
        let committedOffset = rest * (1 - 0.72)
        #expect(
            StoryCreateRevealPolicy.settledOffset(
                for: incompleteOffset
            ) == rest
        )
        #expect(
            StoryCreateRevealPolicy.settledOffset(
                for: committedOffset
            ) == 0
        )

        #expect(
            StoryCreateRevealPolicy.visualProgress(phaseValue: -1) == 0
        )
        #expect(
            StoryCreateRevealPolicy.visualProgress(phaseValue: -0.5) == 0.5
        )
        #expect(
            StoryCreateRevealPolicy.visualProgress(phaseValue: 0) == 1
        )
        #expect(
            StoryCreateRevealPolicy.minimumContentWidth(
                viewportWidth: 390
            ) == 390 + rest
        )
    }

    @Test("Story viewer tap zones move backward and forward")
    func viewerTapZones() {
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: .zero,
                predictedEndTranslation: .zero,
                startX: 40,
                width: 390
            ) == .previous
        )
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: .zero,
                predictedEndTranslation: .zero,
                startX: 350,
                width: 390
            ) == .next
        )
    }

    @Test("Story viewer resolves horizontal swipes without stealing dismissal")
    func viewerDirectionalSwipes() {
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: CGSize(width: -28, height: 3),
                predictedEndTranslation: CGSize(width: -112, height: 8),
                startX: 300,
                width: 390
            ) == .next
        )
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: CGSize(width: 76, height: 5),
                predictedEndTranslation: CGSize(width: 92, height: 8),
                startX: 80,
                width: 390
            ) == .previous
        )
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: CGSize(width: 18, height: 104),
                predictedEndTranslation: CGSize(width: 24, height: 150),
                startX: 180,
                width: 390
            ) == .dismiss
        )
    }

    @Test("Story viewer locks one gesture axis after the dead zone")
    func viewerGestureAxisLock() {
        #expect(
            StoryViewerGestureResolver.lockedAxis(
                current: .undetermined,
                translation: CGSize(width: 5, height: 7)
            ) == .undetermined
        )
        #expect(
            StoryViewerGestureResolver.lockedAxis(
                current: .undetermined,
                translation: CGSize(width: 10, height: 0)
            ) == .undetermined
        )
        #expect(
            StoryViewerGestureResolver.lockedAxis(
                current: .undetermined,
                translation: CGSize(width: 11, height: 28)
            ) == .vertical
        )
        #expect(
            StoryViewerGestureResolver.lockedAxis(
                current: .vertical,
                translation: CGSize(width: 140, height: 2)
            ) == .vertical
        )
        #expect(
            StoryViewerGestureResolver.lockedAxis(
                current: .undetermined,
                translation: CGSize(width: -32, height: 8)
            ) == .horizontal
        )
    }

    @Test("Story pull presentation follows with resistance and bounded depth")
    func viewerPullPresentation() {
        #expect(
            StoryViewerGestureResolver.pullPresentation(
                translationY: -.infinity,
                viewportHeight: 844
            ) == .identity
        )
        #expect(
            StoryViewerGestureResolver.pullPresentation(
                translationY: -40,
                viewportHeight: 844
            ) == .identity
        )

        let partial = StoryViewerGestureResolver.pullPresentation(
            translationY: 60,
            viewportHeight: 844
        )
        #expect(partial.displayedOffset > 0)
        #expect(partial.displayedOffset < 60)
        #expect(partial.progress > 0 && partial.progress < 1)
        #expect(partial.scale < 1 && partial.scale > 0.948)
        #expect(partial.cornerRadius > 14 && partial.cornerRadius < 32)
        #expect(partial.backgroundOpacity < 1)

        let extreme = StoryViewerGestureResolver.pullPresentation(
            translationY: 2_000,
            viewportHeight: 844
        )
        #expect(extreme.progress == 1)
        #expect(extreme.displayedOffset <= 844 * 0.42)
        #expect(abs(extreme.scale - 0.948) < 0.0001)
        #expect(abs(extreme.backgroundOpacity - 0.54) < 0.0001)
    }

    @Test("Story dismissal accepts intentional velocity but rejects tiny flicks")
    func viewerDismissalVelocity() {
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: CGSize(width: 4, height: 31),
                predictedEndTranslation: CGSize(width: 8, height: 180),
                startX: 180,
                width: 390,
                height: 844,
                lockedAxis: .vertical
            ) == .dismiss
        )
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: CGSize(width: 2, height: 18),
                predictedEndTranslation: CGSize(width: 5, height: 220),
                startX: 180,
                width: 390,
                height: 844,
                lockedAxis: .vertical
            ) == .none
        )
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: CGSize(width: 3, height: 82),
                predictedEndTranslation: CGSize(width: 4, height: 96),
                startX: 180,
                width: 390,
                height: 844,
                lockedAxis: .vertical
            ) == .none
        )
        #expect(
            StoryViewerGestureResolver.resolve(
                translation: CGSize(width: 20, height: 130),
                predictedEndTranslation: CGSize(width: 200, height: 150),
                startX: 180,
                width: 390,
                height: 844,
                lockedAxis: .vertical
            ) == .dismiss
        )
    }

    @Test("Story swipe presentation follows the finger with bounded depth")
    func viewerSwipePresentation() {
        #expect(
            StoryViewerGestureResolver.presentation(
                translationX: .infinity
            ) == .identity
        )

        let forward = StoryViewerGestureResolver.presentation(
            translationX: -400
        )
        #expect(forward.xOffset == -64)
        #expect(abs(forward.scale - 0.982) < 0.0001)
        #expect(forward.rotationDegrees == -1.8)
        #expect(forward.contentParallaxOffset == 10)
        #expect(forward.chromeParallaxOffset == 4)
        #expect(abs(forward.contentScale - 1.008) < 0.0001)

        let backward = StoryViewerGestureResolver.presentation(
            translationX: 100
        )
        #expect(backward.xOffset == 42)
        #expect(backward.scale < 1)
        #expect(backward.scale >= 0.982)
        #expect(backward.rotationDegrees > 0)
        #expect(backward.rotationDegrees <= 1.8)
        #expect(abs(backward.contentParallaxOffset + 5.5) < 0.0001)
        #expect(abs(backward.chromeParallaxOffset + 2.2) < 0.0001)
        #expect(backward.contentScale > 1)
        #expect(backward.contentScale <= 1.008)

        let reduced = StoryViewerGestureResolver.presentation(
            translationX: 100,
            reduceMotion: true
        )
        #expect(reduced.xOffset == 42)
        #expect(reduced.scale == 1)
        #expect(reduced.rotationDegrees == 0)
        #expect(reduced.contentParallaxOffset == 0)
        #expect(reduced.chromeParallaxOffset == 0)
        #expect(reduced.contentScale == 1)
    }

    @Test("Story hold owns the gesture until deliberate horizontal scrub")
    func viewerHoldGestureArbitration() {
        #expect(
            StoryViewerGestureResolver.canActivateHold(
                maximumTravel: 0,
                axis: .undetermined
            )
        )
        #expect(
            StoryViewerGestureResolver.canActivateHold(
                maximumTravel: 13.9,
                axis: .undetermined
            )
        )
        #expect(
            !StoryViewerGestureResolver.canActivateHold(
                maximumTravel: 14,
                axis: .undetermined
            )
        )
        #expect(
            !StoryViewerGestureResolver.canActivateHold(
                maximumTravel: 4,
                axis: .horizontal
            )
        )
        #expect(
            StoryViewerGestureResolver.shouldBeginScrubbing(
                whileHolding: CGSize(width: 12, height: 0)
            )
        )
        #expect(
            StoryViewerGestureResolver.shouldBeginScrubbing(
                whileHolding: CGSize(width: -20, height: 10)
            )
        )
        #expect(
            !StoryViewerGestureResolver.shouldBeginScrubbing(
                whileHolding: CGSize(width: 10, height: 30)
            )
        )
        #expect(
            !StoryViewerGestureResolver.shouldBeginScrubbing(
                whileHolding: CGSize(width: 20, height: 18)
            )
        )
    }

    @Test("Story scrub mapping is continuous and clamps to media bounds")
    func viewerScrubMapping() {
        #expect(
            StoryViewerGestureResolver.scrubProgress(
                startProgress: 0.5,
                translationX: 97.5,
                width: 390
            ) == 0.75
        )
        #expect(
            StoryViewerGestureResolver.scrubProgress(
                startProgress: 0.1,
                translationX: -390,
                width: 390
            ) == 0
        )
        #expect(
            StoryViewerGestureResolver.scrubProgress(
                startProgress: 0.9,
                translationX: 390,
                width: 390
            ) == 1
        )
    }
}

private actor RecordingStoriesHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var requests: [APIRequest] = []
    private(set) var fileBodies: [Data] = []

    init(responses: [HTTPResponse]) { self.responses = responses }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        if let fileBody = request.fileBody {
            fileBodies.append(try Data(contentsOf: fileBody.fileURL))
        }
        guard !responses.isEmpty else {
            return HTTPResponse(statusCode: 500, headers: [:], body: Data())
        }
        return responses.removeFirst()
    }
}

private actor StoriesAPISpy: NexusStoriesAPI {
    let page: StoryPage
    let fetchError: StoriesContractError?
    let viewError: StoriesContractError?
    private(set) var viewedIDs: [String] = []
    private(set) var createdDrafts: [StoryCreateDraft] = []

    init(
        page: StoryPage,
        fetchError: StoriesContractError? = nil,
        viewError: StoriesContractError? = nil
    ) {
        self.page = page
        self.fetchError = fetchError
        self.viewError = viewError
    }

    func fetchActiveStories(
        limit: Int,
        cursor: String?
    ) async throws -> StoryPage {
        if let fetchError { throw fetchError }
        return page
    }
    func fetchStories(userID: String) async throws -> StoryGroup {
        guard let group = page.groups.first else {
            throw StoriesContractError.malformedResponse
        }
        return group
    }
    func createStory(_ draft: StoryCreateDraft) async throws -> StoryItem {
        createdDrafts.append(draft)
        return fixtureStory()
    }
    func uploadStoryMedia(fileURL: URL, mimeType: String) async throws -> URL {
        URL(string: "https://cdn.nexus.test/story.jpg")!
    }
    func markViewed(storyID: String) async throws {
        viewedIDs.append(storyID)
        if let viewError { throw viewError }
    }
    func setReaction(storyID: String, emoji: String) async throws -> StoryItem {
        fixtureStory()
    }
    func deleteReaction(storyID: String) async throws -> StoryItem { fixtureStory() }
    func reply(storyID: String, text: String) async throws {}
    func deleteStory(storyID: String) async throws {}
}

private func response(_ body: String, statusCode: Int = 200) -> HTTPResponse {
    HTTPResponse(
        statusCode: statusCode,
        headers: [:],
        body: Data(body.utf8)
    )
}

private func body(_ request: APIRequest) throws -> [String: Any] {
    guard let data = request.body,
          let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { throw StoriesContractError.malformedResponse }
    return result
}

private func storyJSON(
    kind: String = "image",
    mediaURL: String? = "https://cdn.nexus.test/story.jpg",
    reaction: String?
) -> String {
    let media = mediaURL.map { #", "media_url":"\#($0)""# } ?? ""
    let reaction = reaction.map { #", "my_reaction":"\#($0)""# } ?? ""
    return """
    {
      "id":"story-1", "user_id":"peer", "media_type":"\(kind)"\(media),
      "caption":"Status", "created_at":"2026-07-15T10:00:00Z",
      "expires_at":"2026-07-16T10:00:00Z"\(reaction)
    }
    """
}

private func fixtureStory() -> StoryItem {
    StoryItem(
        id: "story-1",
        userID: "peer",
        mediaURL: URL(string: "https://cdn.nexus.test/story.jpg"),
        mediaKind: .image,
        createdAt: Date(timeIntervalSince1970: 1_752_596_400),
        expiresAt: Date(timeIntervalSince1970: 1_752_682_800)
    )
}
