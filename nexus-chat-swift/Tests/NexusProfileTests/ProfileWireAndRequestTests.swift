import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusProfile

@Suite("Profile wire compatibility and request contracts")
struct ProfileWireAndRequestTests {
    @Test("Two-factor setup uses the exact authenticated TOTP contract")
    func twoFactorSetupContract() async throws {
        let accountID = UserID("4f78cc27-a688-4d02-84dc-941616c87091")
        let secret = "JBSWY3DPEHPK3PXP"
        let uri = "otpauth://totp/Nexus:test?secret=\(secret)&issuer=Nexus"
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                #"{"secret":"\#(secret)","provisioning_uri":"\#(uri)"}"#
            ),
            jsonResponse(200, #"{"enabled":true}"#),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let setup = try await api.generateTwoFactorSetup()
        try await api.enableTwoFactor(
            accountID: accountID,
            setup: setup,
            code: " 123456 "
        )

        #expect(setup.secret == secret)
        #expect(setup.provisioningURL.absoluteString == uri)
        let requests = await client.recordedRequests
        #expect(requests.count == 2)
        #expect(requests[0].method == .post)
        #expect(requests[0].path == "/users/2fa/generate")
        #expect(requests[0].body == nil)
        #expect(!requests[0].allowsAuthenticationRetry)
        #expect(requests[1].path == "/users/2fa/enable")
        #expect(!requests[1].allowsAuthenticationRetry)
        #expect(requests[1].expectedAccountID == AccountID(accountID.rawValue))
        let payload = try object(requests[1])
        #expect(payload["user_id"] as? String == accountID.rawValue)
        #expect(payload["secret"] as? String == secret)
        #expect(payload["code"] as? String == "123456")
    }

    @Test("Two-factor setup rejects mismatched secrets and invalid codes")
    func twoFactorSetupFailsClosed() async throws {
        let malformedClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                #"{"secret":"JBSWY3DPEHPK3PXP","provisioning_uri":"otpauth://totp/Nexus?secret=AAAAAAAAAAAAAAAA"}"#
            ),
        ])
        await #expect(throws: ProfileRemoteError.malformedResponse) {
            _ = try await LiveProfileRemoteAPI(client: malformedClient)
                .generateTwoFactorSetup()
        }

        let setup = try ProfileTwoFactorSetup(
            secret: "JBSWY3DPEHPK3PXP",
            provisioningURL: URL(
                string: "otpauth://totp/Nexus?secret=JBSWY3DPEHPK3PXP"
            )!
        )
        let client = RecordingProfileHTTPClient(responses: [])
        await #expect(throws: (any Error).self) {
            try await LiveProfileRemoteAPI(client: client).enableTwoFactor(
                accountID: UserID("4f78cc27-a688-4d02-84dc-941616c87091"),
                setup: setup,
                code: "12ab56"
            )
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("GET users/me decodes Flutter aliases and relative media")
    func loadMeWireAliases() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {
                  "id": 42,
                  "email": "mira@nexus.test",
                  "username": "mira",
                  "display_name": "Mira",
                  "localName": "Local Mira",
                  "avatar_url": "/avatars/mira.png",
                  "isOnline": true,
                  "peer_last_seen": 1710000000000,
                  "bio": "hello",
                  "status": "🎮 Playing",
                  "isBlocked": true,
                  "blocked_me": true
                }
                """
            ),
        ])
        let api = LiveProfileRemoteAPI(
            client: client,
            configuration: ProfileAPIConfiguration(
                mediaBaseURL: URL(string: "https://api.nexus.test/api")
            )
        )

        let profile = try await api.loadMe()
        let requests = await client.recordedRequests

        #expect(profile.userID == UserID("42"))
        #expect(profile.displayName == "Mira")
        #expect(profile.localName == "Local Mira")
        #expect(profile.avatarURL?.absoluteString ==
            "https://api.nexus.test/avatars/mira.png")
        #expect(profile.isOnline)
        #expect(profile.lastSeenAt == Date(timeIntervalSince1970: 1_710_000_000))
        #expect(profile.status == "Playing")
        #expect(profile.isBlocked)
        #expect(profile.blockedMe)
        #expect(requests.count == 1)
        #expect(requests[0].method == .get)
        #expect(requests[0].path == "/users/me")
        #expect(requests[0].requiresAuthentication)
        #expect(requests[0].allowsAuthenticationRetry)
        #expect(requests[0].timeout == LiveProfileRemoteAPI.currentUserTimeout)
    }

    @Test("Profile store presents the authenticated seed while refresh is offline")
    @MainActor
    func authenticatedSeedSurvivesOfflineRefresh() async {
        let profile = UserProfile(
            userID: UserID("user-1"),
            email: "user@example.test",
            username: "nexus_user",
            displayName: "Nexus User",
            bio: "Cached bio",
            status: "Available"
        )
        let client = RecordingProfileHTTPClient(responses: [])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: profile.userID,
            initialProfile: profile
        )

        #expect(store.profile == profile)
        #expect(store.profilePhase == .loaded)
        #expect(store.usernameDraft == "nexus_user")
        #expect(store.bioDraft == "Cached bio")

        store.loadProfile()
        await store.waitForProfileOperation()

        #expect(store.profile == profile)
        #expect(store.profilePhase == .loaded)
        #expect(store.errorMessage?.contains("обновить профиль") == true)
    }

    @Test("Profile refresh is single-flight, TTL-bound, and publishes owned changes")
    @MainActor
    func profileRefreshCoalescesAndPublishes() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON(displayName: "Fresh One")),
            jsonResponse(200, userJSON(displayName: "Fresh Two")),
        ])
        var publications: [UserProfile] = []
        let seed = UserProfile(
            userID: UserID("user-1"),
            email: "seed@example.test",
            username: "seed_user",
            displayName: "Seed"
        )
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: seed.userID,
            initialProfile: seed,
            onProfileChanged: { publications.append($0) }
        )

        // The seed is immediately visible but is not presented as a newly
        // confirmed remote change.
        #expect(store.profile?.displayName == "Seed")
        #expect(publications.isEmpty)

        store.loadProfile()
        store.loadProfile()
        #expect(store.profile?.displayName == "Seed")
        #expect(store.profilePhase == .loaded)
        await store.waitForProfileOperation()

        #expect(store.profile?.displayName == "Fresh One")
        #expect(publications.map(\.displayName) == ["Fresh One"])
        #expect(await client.recordedRequests.count == 1)

        // A normal Settings reappearance within the TTL does no network work.
        store.loadProfile()
        await store.waitForProfileOperation()
        #expect(await client.recordedRequests.count == 1)

        // Explicit refresh bypasses TTL, but still uses the same ownership gate.
        store.refreshProfile()
        await store.waitForProfileOperation()
        #expect(store.profile?.displayName == "Fresh Two")
        #expect(publications.map(\.displayName) == ["Fresh One", "Fresh Two"])
        #expect(await client.recordedRequests.count == 2)
    }

    #if DEBUG
    @Test("Development profile preview stays network-free on Settings appear")
    @MainActor
    func developmentPreviewIsFreshAndNetworkFree() async {
        let client = RecordingProfileHTTPClient(responses: [])
        let profile = UserProfile(
            userID: UserID("preview-user"),
            email: "preview@example.test",
            username: "preview",
            displayName: "Preview"
        )
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: profile.userID
        )

        store.activateDevelopmentPreview(profile: profile)
        store.loadProfile()
        store.loadProfilePhotos()
        store.loadSessions()
        store.loadEntitlements()
        await store.waitForProfileOperation()
        await store.waitForPhotoOperation()
        await store.waitForSessionOperation()
        await store.waitForEntitlementsOperation()

        #expect(await client.recordedRequests.isEmpty)
        #expect(store.profile == profile)
        #expect(store.errorMessage == nil)
    }
    #endif

    @Test("A newer profile mutation cannot be rolled back by an older GET")
    @MainActor
    func profileMutationSupersedesOlderGET() async {
        let client = DelayedFirstProfileGETHTTPClient(
            mutationResponse: jsonResponse(
                200,
                userJSON(username: "new_name", displayName: "Mutation")
            ),
            subsequentGETResponses: [
                jsonResponse(
                    200,
                    userJSON(username: "newest", displayName: "Newest")
                ),
            ]
        )
        let seed = UserProfile(
            userID: UserID("user-1"),
            email: "seed@example.test",
            username: "seed_name",
            displayName: "Seed"
        )
        var publications: [String] = []
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: seed.userID,
            initialProfile: seed,
            onProfileChanged: { publications.append($0.displayName) }
        )

        store.loadProfile()
        await client.waitUntilFirstGETStarts()
        store.usernameDraft = "new_name"
        store.saveUsername()
        await store.waitForMutation()

        #expect(store.profile?.displayName == "Mutation")
        await client.resolveFirstGET(
            jsonResponse(
                200,
                userJSON(username: "stale", displayName: "Stale GET")
            )
        )
        await store.waitForProfileOperation()

        #expect(store.profile?.displayName == "Mutation")
        #expect(publications == ["Mutation"])

        // The superseded task must release its single-flight handle so a later
        // explicit authoritative refresh can run normally.
        store.refreshProfile()
        await store.waitForProfileOperation()
        #expect(store.profile?.displayName == "Newest")
        #expect(publications == ["Mutation", "Newest"])
        #expect(await client.recordedRequests.count == 3)
    }

    @Test("Background profile refresh preserves edits made after it starts")
    @MainActor
    func profileRefreshPreservesDirtyDrafts() async {
        let client = DelayedFirstProfileGETHTTPClient(
            mutationResponse: jsonResponse(500, #"{"detail":"unused"}"#)
        )
        let seed = UserProfile(
            userID: UserID("user-1"),
            email: "seed@example.test",
            username: "seed_name",
            displayName: "Seed",
            bio: "Seed bio",
            status: "Seed status"
        )
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: seed.userID,
            initialProfile: seed
        )

        store.loadProfile()
        await client.waitUntilFirstGETStarts()
        store.displayNameDraft = "My unsaved edit"
        await client.resolveFirstGET(
            jsonResponse(
                200,
                userJSON(
                    username: "server_name",
                    displayName: "Server Fresh",
                    bio: "Server bio",
                    status: "Server status"
                )
            )
        )
        await store.waitForProfileOperation()

        #expect(store.profile?.displayName == "Server Fresh")
        #expect(store.displayNameDraft == "My unsaved edit")
        #expect(store.usernameDraft == "server_name")
        #expect(store.bioDraft == "Server bio")
        #expect(store.statusDraft == "Server status")
    }

    @Test("A failed initial profile attempt does not start a freshness TTL")
    @MainActor
    func failedProfileLoadCanRetryImmediately() async {
        let client = RecordingProfileHTTPClient(responses: [])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )

        store.loadProfile()
        await store.waitForProfileOperation()
        if case .failed = store.profilePhase {
            // Expected first transport failure.
        } else {
            Issue.record("Initial transport failure must be visible")
        }

        await client.enqueue(jsonResponse(200, userJSON(displayName: "Retry")))
        store.loadProfile()
        await store.waitForProfileOperation()

        #expect(store.profile?.displayName == "Retry")
        #expect(store.profilePhase == .loaded)
        #expect(await client.recordedRequests.count == 2)
    }

    @Test("A partial avatar merge does not freshen the users/me projection")
    @MainActor
    func partialAvatarMergeDoesNotSuppressProfileGET() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
            jsonResponse(200, #"{"items":[]}"#),
            jsonResponse(200, userJSON(displayName: "Canonical Fresh")),
        ])
        let seed = UserProfile(
            userID: UserID("user-1"),
            email: "seed@example.test",
            username: "seed_name",
            displayName: "Seed"
        )
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: seed.userID,
            initialProfile: seed
        )
        let photo = ProfilePhoto(
            id: "photo-2",
            avatarURL: try #require(URL(string: "https://cdn.nexus.test/two.jpg")),
            isCurrent: false,
            createdAt: nil
        )

        store.setCurrentPhoto(photo)
        await store.waitForMutation()
        store.loadProfile()
        await store.waitForProfileOperation()

        #expect(store.profile?.displayName == "Canonical Fresh")
        #expect(await client.recordedRequests.map(\.path) == [
            "/users/me/profile-photos/photo-2/current",
            "/users/me/profile-photos",
            "/users/me",
        ])
    }

    @Test("Entitlements refresh is shared across root and Settings appearances")
    @MainActor
    func entitlementsRefreshCoalesces() async {
        let payload = #"{"plan":"plus","hiddenChats":true}"#
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, payload),
            jsonResponse(200, payload),
        ])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )

        store.loadEntitlements()
        store.loadEntitlements()
        await store.waitForEntitlementsOperation()
        #expect(await client.recordedRequests.count == 1)
        #expect(store.entitlements?.plan == .plus)

        store.loadEntitlements()
        await store.waitForEntitlementsOperation()
        #expect(await client.recordedRequests.count == 1)

        store.refreshEntitlements()
        await store.waitForEntitlementsOperation()
        #expect(await client.recordedRequests.count == 2)
    }

    @Test("Photo and session summaries coalesce until explicitly refreshed")
    @MainActor
    func secondaryProfileLoadsCoalesce() async {
        let photoClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"items":[]}"#),
            jsonResponse(200, #"{"items":[]}"#),
        ])
        let photoStore = ProfileStore(
            api: LiveProfileRemoteAPI(client: photoClient),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )

        photoStore.loadProfilePhotos()
        photoStore.loadProfilePhotos()
        await photoStore.waitForPhotoOperation()
        photoStore.loadProfilePhotos()
        await photoStore.waitForPhotoOperation()
        #expect(await photoClient.recordedRequests.count == 1)

        photoStore.refreshProfilePhotos()
        await photoStore.waitForPhotoOperation()
        #expect(await photoClient.recordedRequests.count == 2)

        let sessionClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"sessions":[]}"#),
            jsonResponse(200, #"{"sessions":[]}"#),
        ])
        let sessionStore = ProfileStore(
            api: LiveProfileRemoteAPI(client: sessionClient),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )

        sessionStore.loadSessions()
        sessionStore.loadSessions()
        await sessionStore.waitForSessionOperation()
        sessionStore.loadSessions()
        await sessionStore.waitForSessionOperation()
        #expect(await sessionClient.recordedRequests.count == 1)

        sessionStore.refreshSessions()
        await sessionStore.waitForSessionOperation()
        #expect(await sessionClient.recordedRequests.count == 2)
    }

    @Test("Loaded empty profile collections survive a failed refresh")
    @MainActor
    func loadedEmptyCollectionsStayLoadedAfterRefreshFailure() async {
        let photoClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"items":[]}"#),
        ])
        let photoStore = ProfileStore(
            api: LiveProfileRemoteAPI(client: photoClient),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )
        photoStore.loadProfilePhotos()
        await photoStore.waitForPhotoOperation()
        #expect(photoStore.photoPhase == .loaded)
        #expect(photoStore.profilePhotos.isEmpty)

        photoStore.refreshProfilePhotos()
        await photoStore.waitForPhotoOperation()
        #expect(photoStore.photoPhase == .loaded)
        #expect(photoStore.profilePhotos.isEmpty)
        #expect(await photoClient.recordedRequests.count == 2)

        let sessionClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"sessions":[]}"#),
        ])
        let sessionStore = ProfileStore(
            api: LiveProfileRemoteAPI(client: sessionClient),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )
        sessionStore.loadSessions()
        await sessionStore.waitForSessionOperation()
        #expect(sessionStore.sessionsPhase == .loaded)
        #expect(sessionStore.sessions.isEmpty)

        sessionStore.refreshSessions()
        await sessionStore.waitForSessionOperation()
        #expect(sessionStore.sessionsPhase == .loaded)
        #expect(sessionStore.sessions.isEmpty)
        #expect(await sessionClient.recordedRequests.count == 2)
    }

    @Test("Profile store rejects a cross-account initial seed")
    @MainActor
    func crossAccountSeedFailsClosed() {
        let foreign = UserProfile(
            userID: UserID("account-a"),
            email: "a@example.test",
            username: "account_a",
            displayName: "Account A"
        )
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(
                client: RecordingProfileHTTPClient(responses: [])
            ),
            currentDeviceName: "Test iPhone",
            accountID: UserID("account-b"),
            initialProfile: foreign
        )

        #expect(store.profile == nil)
        #expect(store.profilePhase == .idle)
        #expect(store.usernameDraft.isEmpty)
    }

    @Test("A live scoped cancellation cannot leave profile loading forever")
    @MainActor
    func scopedCancellationResolvesProfilePhase() async {
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: CancelledProfileHTTPClient()),
            currentDeviceName: "Test iPhone",
            accountID: UserID("account-a")
        )

        store.loadProfile()
        await store.waitForProfileOperation()

        if case .failed = store.profilePhase {
            // Expected: a completed ownership cancellation is visible/retryable.
        } else {
            Issue.record("Scoped cancellation must resolve the loading phase")
        }
    }

    @Test("Self-profile account IDs use the exact shared byte boundary")
    func selfProfileIdentifierBoundary() async throws {
        let invalidIDs = [
            " padded-account ",
            "account\ncontrol",
            String(repeating: "a", count: 161),
        ]
        for invalidID in invalidIDs {
            let client = RecordingProfileHTTPClient(responses: [
                jsonResponse(200, userJSON(id: invalidID)),
            ])
            await #expect(throws: ProfileRemoteError.invalidIdentifier) {
                _ = try await LiveProfileRemoteAPI(client: client).loadMe()
            }
        }

        let boundary = String(repeating: "b", count: 160)
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON(id: boundary)),
        ])
        let profile = try await LiveProfileRemoteAPI(client: client).loadMe()
        #expect(profile.userID == UserID(boundary))
    }

    @Test("Username PATCH decodes the authoritative UserResponse")
    func usernameRequestShape() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON(username: "my_name")),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let profile = try await api.updateUsername("  My_Name  ")
        let requests = await client.recordedRequests
        let body = try object(requests[0])

        #expect(profile.username == "my_name")
        #expect(requests.map(\.path) == ["/users/me"])
        #expect(requests.map(\.method) == [.patch])
        #expect(requests[0].headers["Content-Type"] == "application/json")
        #expect(requests[0].allowsAuthenticationRetry == true)
        #expect(body.count == 1)
        #expect(body["username"] as? String == "my_name")
    }

    @Test("Username collisions map both current 400 and compatible 409")
    func usernameCollisionStatuses() async {
        let responses = [
            jsonResponse(400, #"{"detail":"Username already taken"}"#),
            jsonResponse(
                409,
                #"{"detail":{"code":"username_taken"}}"#
            ),
        ]

        for response in responses {
            let client = RecordingProfileHTTPClient(responses: [response])
            await #expect(throws: ProfileRemoteError.usernameTaken) {
                _ = try await LiveProfileRemoteAPI(client: client)
                    .updateUsername("my_name")
            }
        }
    }

    @Test("Invalid username never reaches transport")
    func invalidUsernameFailsBeforeRequest() async {
        let client = RecordingProfileHTTPClient(responses: [])
        let api = LiveProfileRemoteAPI(client: client)

        await #expect(throws: NexusError.self) {
            _ = try await api.updateUsername("ab/../../")
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Display-name PATCH is enabled by the authoritative UserUpdate schema")
    func displayNameConfirmedShape() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON(displayName: "New Name")),
        ])
        let api = LiveProfileRemoteAPI(client: client)
        let profile = try await api.updateDisplayName("  New Name  ")
        let request = try #require(await client.recordedRequests.first)
        let body = try object(request)

        #expect(api.capabilities.displayNameEditing.isAvailable)
        #expect(profile.displayName == "New Name")
        #expect(request.method == .patch)
        #expect(request.path == "/users/me")
        #expect(body.count == 1)
        #expect(body["display_name"] as? String == "New Name")
    }

    @Test("Bio PATCH keeps the exact observed field and decodes full user")
    func bioRequestShape() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON(bio: "Native Nexus")),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let profile = try await api.updateBio("  Native Nexus  ")
        let request = try #require(await client.recordedRequests.first)
        let body = try object(request)

        #expect(profile.bio == "Native Nexus")
        #expect(request.method == .patch)
        #expect(request.path == "/users/me")
        #expect(body.count == 1)
        #expect(body["bio"] as? String == "Native Nexus")
    }

    @Test("Status PATCH uses confirmed UserUpdate field and enforces 50 characters")
    func statusRequestShape() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON(status: "На связи")),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let profile = try await api.updateStatus("  На связи  ")
        let request = try #require(await client.recordedRequests.first)
        let body = try object(request)

        #expect(profile.status == "На связи")
        #expect(request.method == .patch)
        #expect(request.path == "/users/me")
        #expect(body.count == 1)
        #expect(body["status"] as? String == "На связи")
        #expect(throws: NexusError.self) {
            try ProfileInputPolicy.status(String(repeating: "x", count: 51))
        }
    }

    @Test("Profile QR accepts server aliases and resolves the optional image")
    func profileQRContract() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {
                  "deep_link":"https://app.nexus-corp.ru/profile/mira",
                  "qr_base64":"\(png)",
                  "image_url":"/qr/mira.png"
                }
                """
            ),
        ])
        let api = LiveProfileRemoteAPI(
            client: client,
            configuration: ProfileAPIConfiguration(
                mediaBaseURL: URL(string: "https://api.nexus.test/api")
            )
        )

        let value = try await api.loadQRCode(for: UserID("mira"))
        let request = try #require(await client.recordedRequests.first)

        #expect(value.value == "https://app.nexus-corp.ru/profile/mira")
        #expect(value.pngData == Data([0x89, 0x50, 0x4E, 0x47]))
        #expect(value.imageURL?.absoluteString ==
            "https://api.nexus.test/qr/mira.png")
        #expect(request.method == .get)
        #expect(request.path == "/users/me/qr")
        #expect(request.expectedAccountID == AccountID("mira"))
    }

    @Test("Profile QR consumes the current raw PNG contract")
    func profileQRRawPNGContract() async throws {
        let png = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x01,
        ])
        let client = RecordingProfileHTTPClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: ["content-type": "image/png"],
                body: png
            ),
        ])

        let value = try await LiveProfileRemoteAPI(client: client)
            .loadQRCode(for: UserID("user-42"))
        let request = try #require(await client.recordedRequests.first)

        #expect(value.value == "nexus://user/user-42")
        #expect(value.pngData == png)
        #expect(value.imageURL == nil)
        #expect(request.expectedAccountID == AccountID("user-42"))
    }

    @Test("Profile QR rejects unconfirmed hosts, routes and oversized payloads")
    func profileQRValidationFailsClosed() async {
        let invalidValues = [
            "https://example.com/profile/mira",
            "https://app.nexus-corp.ru/invite/mira",
            "nexus://join/mira",
            "nexus://profile/mira?redirect=https://example.com",
            "nexus://profile/" + String(repeating: "a", count: 513),
        ]

        for invalid in invalidValues {
            let data = try! JSONSerialization.data(withJSONObject: [
                "deep_link": invalid,
            ])
            let client = RecordingProfileHTTPClient(responses: [
                HTTPResponse(statusCode: 200, headers: [:], body: data),
            ])
            await #expect(throws: ProfileRemoteError.malformedResponse) {
                _ = try await LiveProfileRemoteAPI(client: client)
                    .loadQRCode(for: UserID("mira"))
            }
        }

        let validClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"deep_link":"nexus://profile/mira"}"#),
        ])
        let value = try? await LiveProfileRemoteAPI(client: validClient)
            .loadQRCode(for: UserID("mira"))
        #expect(value?.value == "nexus://profile/mira")

        let crossAccountClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"deep_link":"nexus://user/other-user"}"#),
        ])
        await #expect(throws: ProfileRemoteError.malformedResponse) {
            _ = try await LiveProfileRemoteAPI(client: crossAccountClient)
                .loadQRCode(for: UserID("mira"))
        }

        let oversizedClient = RecordingProfileHTTPClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: ["Content-Type": "image/png"],
                body: Data(repeating: 0, count: 3 * 1_024 * 1_024 + 1)
            ),
        ])
        await #expect(throws: ProfileRemoteError.malformedResponse) {
            _ = try await LiveProfileRemoteAPI(client: oversizedClient)
                .loadQRCode(for: UserID("mira"))
        }
    }

    @Test("Entitlements, billing products and HTTPS checkout stay server authoritative")
    func subscriptionContracts() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {
                  "plan":"business_creator",
                  "maxFileSizeMb":4096,
                  "max_bio_length":500,
                  "advancedAnalyticsEnabled":true,
                  "expires_at":"2027-01-15T00:00:00Z"
                }
                """
            ),
            jsonResponse(
                200,
                """
                {"products":[
                  {
                    "product_id":"nexus.plus.monthly",
                    "name":"Nexus Plus",
                    "plan":"plus",
                    "description":"Больше места по условиям сервера",
                    "formatted_price":"299 ₽",
                    "billing_period":"в месяц"
                  },
                  {
                    "id":"nexus.business.yearly",
                    "title":"Creator Business",
                    "plan":"business_creator"
                  }
                ]}
                """
            ),
            jsonResponse(
                200,
                #"{"checkout_url":"https://pay.nexus.test/order/42"}"#
            ),
        ])
        let api = LiveProfileRemoteAPI(
            client: client,
            configuration: ProfileAPIConfiguration(
                webCheckout: .backendAndLegalConfirmed
            )
        )

        let entitlements = try await api.loadEntitlements()
        let products = try await api.loadBillingProducts()
        let checkout = try await api.createSubscriptionCheckout(
            productID: "nexus.plus.monthly"
        )
        let requests = await client.recordedRequests

        #expect(entitlements.plan == .businessCreator)
        #expect(entitlements.maximumFileSizeBytes == 4 * 1_024 * 1_024 * 1_024)
        #expect(entitlements.maximumBioLength == 500)
        #expect(entitlements.allows("advanced_analytics"))
        #expect(products.map(\.plan) == [.plus, .businessCreator])
        #expect(products[0].details == "Больше места по условиям сервера")
        #expect(products[0].priceText == "299 ₽")
        #expect(products[0].billingPeriod == "в месяц")
        #expect(checkout.absoluteString == "https://pay.nexus.test/order/42")
        #expect(requests.map(\.path) == [
            "/users/me/entitlements",
            "/billing/products",
            "/billing/web/checkout",
        ])
        #expect(try object(requests[2])["product_id"] as? String ==
            "nexus.plus.monthly")
    }

    @Test("Billing catalog decodes backend priceRub and amount objects")
    func billingBackendPriceShapes() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {"products":[
                  {
                    "productId":"nexus.plus.monthly",
                    "title":"Nexus Plus",
                    "plan":"plus",
                    "priceRub":299,
                    "periodLabel":"1 месяц"
                  },
                  {
                    "productId":"nexus.business.monthly",
                    "title":"Business",
                    "plan":"business_creator",
                    "amount":{"value":"999.00","currency":"RUB"},
                    "periodLabel":"1 месяц"
                  }
                ]}
                """
            ),
        ])

        let products = try await LiveProfileRemoteAPI(client: client)
            .loadBillingProducts()

        #expect(products.map(\.priceText) == ["299 ₽", "999 ₽"])
        #expect(products.map(\.billingPeriod) == ["1 месяц", "1 месяц"])
    }

    @Test("Web checkout is disabled unless backend and legal gate is explicit")
    func webCheckoutDefaultsToDisabled() async {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                #"{"checkout_url":"https://pay.nexus-corp.ru/order/42"}"#
            ),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        #expect(!api.capabilities.webCheckout.isAvailable)
        await #expect(throws: NexusError.forbidden) {
            _ = try await api.createSubscriptionCheckout(productID: "plus")
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Premium plan never grants omitted or malformed capability flags")
    func entitlementCapabilitiesFailClosed() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {
                  "plan":"business_creator",
                  "canUseAnimatedAvatar":"enabled",
                  "hiddenChats":true,
                  "broadcastsEnabled":true,
                  "teamRolesEnabled":2,
                  "advancedAnalyticsEnabled":-1
                }
                """
            ),
        ])
        let value = try await LiveProfileRemoteAPI(client: client)
            .loadEntitlements()

        #expect(value.plan == .businessCreator)
        #expect(value.hasPlus)
        #expect(value.enabledCapabilities == ["broadcasts"])
        #expect(!value.allows("animated_avatar"))
        #expect(!value.allows("hidden_chats"))
        #expect(!value.allows("team_roles"))
        #expect(!value.allows("advanced_analytics"))
        #expect(value.maximumFileSizeBytes == 0)
        #expect(value.maximumBioLength == 0)
    }

    @Test("Unknown plan and garbage authority fields remain unverified")
    func malformedEntitlementsCannotElevateAccount() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {
                  "plan":"diamond_unlimited",
                  "plus_active":"definitely",
                  "business_creator_active":-1,
                  "max_file_size_bytes":"unlimited",
                  "max_bio_length":-10,
                  "canUseAnimatedAvatar":99,
                  "publicPageEnabled":"active"
                }
                """
            ),
        ])
        let value = try await LiveProfileRemoteAPI(client: client)
            .loadEntitlements()

        #expect(value.plan == .unverified)
        #expect(!value.hasPlus)
        #expect(!value.hasBusinessCreator)
        #expect(value.enabledCapabilities.isEmpty)
        #expect(value.maximumFileSizeBytes == 0)
        #expect(value.maximumBioLength == 0)
    }

    @Test("Billing catalog does not infer a premium tier from marketing text")
    func billingProductPlanFailsClosed() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {"products":[{
                  "id":"mystery.business.unlimited",
                  "title":"Ultimate Business Plus",
                  "description":"Описание, опубликованное сервером",
                  "price_label":"По запросу"
                }]}
                """
            ),
        ])
        let products = try await LiveProfileRemoteAPI(client: client)
            .loadBillingProducts()
        let product = try #require(products.first)

        #expect(product.plan == .unspecified)
        #expect(product.details == "Описание, опубликованное сервером")
        #expect(product.priceText == "По запросу")
    }

    @Test("App-lock endpoints validate PIN locally and never add it to a URL")
    func appLockContracts() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"enabled":false,"pin_length":4}"#),
            jsonResponse(200, #"{"enabled":true,"pinLength":6}"#),
            jsonResponse(
                200,
                #"{"valid":true,"enabled":true,"pin_length":6}"#
            ),
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let initial = try await api.loadAppLockState()
        let enabled = try await api.setAppLockPIN("123456")
        let verification = try await api.verifyAppLockPIN("123456")
        let disabled = try await api.disableAppLock(pin: "123456")
        let requests = await client.recordedRequests

        #expect(!initial.isEnabled)
        #expect(enabled == ProfileAppLockState(isEnabled: true, pinLength: 6))
        #expect(verification.isValid)
        #expect(verification.state == enabled)
        #expect(!disabled.isEnabled)
        #expect(requests.map(\.path) == [
            "/users/me/app-lock",
            "/users/me/app-lock",
            "/users/me/app-lock/verify",
            "/users/me/app-lock/disable",
        ])
        #expect(requests[1].method == .put)
        #expect(requests[1].query.isEmpty)
        #expect(try object(requests[1])["pin"] as? String == "123456")
        #expect(try object(requests[1])["pin_length"] as? Int == 6)
        #expect(requests[2].query.isEmpty)
        #expect(try object(requests[2])["pin"] as? String == "123456")
        #expect(requests[3].query.isEmpty)

        let rejectingClient = RecordingProfileHTTPClient(responses: [])
        let rejectingAPI = LiveProfileRemoteAPI(client: rejectingClient)
        await #expect(throws: NexusError.self) {
            _ = try await rejectingAPI.setAppLockPIN("12ab")
        }
        #expect(await rejectingClient.recordedRequests.isEmpty)
    }

    @Test("Startup app-lock prefetch cannot refresh or invalidate auth")
    func startupAppLockPrefetchIsNonInvalidating() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"enabled":false,"pin_length":4}"#),
            jsonResponse(200, #"{"enabled":false,"pin_length":4}"#),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        _ = try await api.loadAppLockStateForStartupPrefetch()
        _ = try await api.loadAppLockState()
        let requests = await client.recordedRequests

        #expect(requests.count == 2)
        #expect(requests[0].requiresAuthentication)
        #expect(!requests[0].allowsAuthenticationRetry)
        #expect(
            requests[0].timeout
                == LiveProfileRemoteAPI.startupAppLockPrefetchTimeout
        )
        #expect(requests[1].allowsAuthenticationRetry)
        #expect(requests[1].timeout == LiveProfileRemoteAPI.appLockTimeout)
    }

    @Test("Profile store verifies app-lock PIN transiently and fails closed")
    @MainActor
    func appLockStoreVerificationFailsClosed() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                #"{"valid":false,"enabled":true,"pin_length":4}"#
            ),
            jsonResponse(200, #"{"valid":true}"#),
        ])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )

        let rejected = await store.verifyAppLockPIN("1234")
        #expect(!rejected)
        #expect(store.appLockState == ProfileAppLockState(
            isEnabled: true,
            pinLength: 4
        ))
        #expect(store.appLockPhase == .loaded)
        #expect(store.errorMessage == nil)

        let malformed = await store.verifyAppLockPIN("1234")
        #expect(!malformed)
        #expect(store.errorMessage != nil)
        #expect(!store.isAppLockMutationRunning)

        let requests = await client.recordedRequests
        #expect(requests.count == 2)
        #expect(requests.allSatisfy {
            $0.path == "/users/me/app-lock/verify" && $0.query.isEmpty
        })
        #expect(try object(requests[0])["pin"] as? String == "1234")
        #expect(try object(requests[1])["pin"] as? String == "1234")
    }

    @Test("App-lock retry drops startup work and sends a fresh bounded GET")
    @MainActor
    func appLockRetryStartsFreshRequest() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"enabled":false,"pin_length":4}"#),
        ])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )
        let startupLookup = ProfileAppLockStartupLookup(
            accountID: UserID("user-1")
        ) {
            try await Task.sleep(for: .seconds(60))
            return ProfileAppLockState(isEnabled: true, pinLength: 4)
        }

        #expect(store.installAppLockStartupLookup(startupLookup))
        store.loadAppLockState()
        store.refreshAppLockState()
        await store.waitForAppLockOperation()
        let requests = await client.recordedRequests

        #expect(store.appLockState == ProfileAppLockState(
            isEnabled: false,
            pinLength: 4
        ))
        #expect(store.appLockPhase == .loaded)
        #expect(requests.count == 1)
        #expect(requests[0].path == "/users/me/app-lock")
        #expect(requests[0].timeout == LiveProfileRemoteAPI.appLockTimeout)
    }

    @Test("Expired startup app-lock auth retries once after bootstrap rotation")
    @MainActor
    func appLockStartupAuthFailureRetriesWithCurrentCredential() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"enabled":false,"pin_length":4}"#),
        ])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )
        let startupLookup = ProfileAppLockStartupLookup(
            accountID: UserID("user-1")
        ) {
            throw NexusError.unauthenticated
        }

        #expect(store.installAppLockStartupLookup(startupLookup))
        store.loadAppLockState()
        await store.waitForAppLockOperation()
        let requests = await client.recordedRequests

        #expect(store.appLockState == ProfileAppLockState(
            isEnabled: false,
            pinLength: 4
        ))
        #expect(store.appLockPhase == .loaded)
        #expect(requests.count == 1)
        #expect(requests[0].path == "/users/me/app-lock")
        #expect(requests[0].allowsAuthenticationRetry)
        #expect(requests[0].timeout == LiveProfileRemoteAPI.appLockTimeout)
    }

    @Test("Startup app-lock transport failure stays bounded and fail closed")
    @MainActor
    func appLockStartupTransportFailureDoesNotAmplifyRequests() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"enabled":false,"pin_length":4}"#),
        ])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )
        let startupLookup = ProfileAppLockStartupLookup(
            accountID: UserID("user-1")
        ) {
            throw NexusError.transport
        }

        #expect(store.installAppLockStartupLookup(startupLookup))
        store.loadAppLockState()
        await store.waitForAppLockOperation()

        #expect(store.appLockState == nil)
        guard case .failed = store.appLockPhase else {
            Issue.record("Transport failure must keep app-lock unavailable")
            return
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("A late app-lock GET cannot overwrite a newer PIN mutation")
    @MainActor
    func appLockMutationWinsAgainstLateGET() async throws {
        let client = DelayedAppLockGETHTTPClient()
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )

        store.loadAppLockState()
        await client.waitUntilGETStarts()
        store.setAppLockPIN("1234")
        await store.waitForAppLockMutation()
        await client.resolveGET(
            jsonResponse(200, #"{"enabled":false,"pin_length":4}"#)
        )
        await store.waitForAppLockOperation()

        #expect(store.appLockState == ProfileAppLockState(
            isEnabled: true,
            pinLength: 4
        ))
        #expect(store.appLockPhase == .loaded)
        #expect(await client.recordedRequests.map(\.method) == [.get, .put])
    }

    @Test("Profile mutation accepts only documented 200 and server limits")
    func exactProfileStatusAndLimits() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(201, userJSON(displayName: "Unexpected")),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        await #expect(throws: NexusError.self) {
            _ = try await api.updateDisplayName("Unexpected")
        }
        #expect(try ProfileInputPolicy.displayName(
            String(repeating: "a", count: 100)
        ).count == 100)
        #expect(try ProfileInputPolicy.bio(
            String(repeating: "b", count: 500)
        ).count == 500)
        #expect(throws: NexusError.self) {
            try ProfileInputPolicy.displayName(
                String(repeating: "a", count: 101)
            )
        }
        #expect(throws: NexusError.self) {
            try ProfileInputPolicy.bio(String(repeating: "b", count: 501))
        }
    }

    @Test("Compact profile editor commits changed fields through verified routes")
    @MainActor
    func compactProfileEditorCommit() async throws {
        let final = userJSON(
            username: "mira_new",
            displayName: "Mira Nexus",
            bio: "Swift",
            status: "На связи"
        )
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON()),
            jsonResponse(200, final),
            jsonResponse(200, final),
            jsonResponse(200, final),
            jsonResponse(200, final),
        ])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("user-1")
        )

        store.loadProfile()
        await store.waitForProfileOperation()
        store.displayNameDraft = "Mira Nexus"
        store.usernameDraft = "mira_new"
        store.bioDraft = "Swift"
        store.statusDraft = "На связи"
        store.saveProfileDrafts()
        await store.waitForMutation()

        #expect(store.profile?.displayName == "Mira Nexus")
        #expect(store.profile?.username == "mira_new")
        #expect(store.profile?.bio == "Swift")
        #expect(store.profile?.status == "На связи")
        #expect(store.noticeMessage == "Профиль сохранён")
        #expect(store.errorMessage == nil)

        let requests = await client.recordedRequests
        #expect(requests.map(\.path) == Array(repeating: "/users/me", count: 5))
        #expect(requests.map(\.method) == [.get, .patch, .patch, .patch, .patch])
        #expect(try object(requests[1])["display_name"] as? String == "Mira Nexus")
        #expect(try object(requests[2])["username"] as? String == "mira_new")
        #expect(try object(requests[3])["bio"] as? String == "Swift")
        #expect(try object(requests[4])["status"] as? String == "На связи")
    }

    @Test("A response cannot publish or retarget local data in a B store")
    @MainActor
    func crossAccountSelfProfileIsRejectedBeforeLocalEffects() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, userJSON(id: "account-a")),
        ])
        let preferences = RecordingProfilePreferences()
        let dataManager = RecordingProfileDataManager()
        var appearancePublications = 0
        var languagePublications = 0
        var profilePublications = 0
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            preferences: preferences,
            dataManager: dataManager,
            currentDeviceName: "Test iPhone",
            accountID: UserID("account-b"),
            onProfileChanged: { _ in profilePublications += 1 },
            onAppearanceChanged: { _ in appearancePublications += 1 },
            onLanguageChanged: { _ in languagePublications += 1 }
        )

        store.loadProfile()
        await store.waitForProfileOperation()

        #expect(store.profile == nil)
        if case .failed = store.profilePhase {
            // Expected: the mismatched principal was not published.
        } else {
            Issue.record("Cross-account profile response must fail closed")
        }
        store.loadPreferences()
        store.setAppearance(.light)
        store.setLanguage(.english)
        store.loadDataSnapshot()
        await store.waitForDataOperation()
        store.clearData(.messageCache)
        store.clearAllData()
        let cancellationBarrier = store.beginCancellationBarrier()
        await cancellationBarrier.value

        #expect(await preferences.events.isEmpty)
        #expect(await dataManager.events.isEmpty)
        #expect(appearancePublications == 0)
        #expect(languagePublications == 0)
        #expect(profilePublications == 0)
        #expect(store.dataSnapshot == nil)
        #expect(store.noticeMessage == nil)
    }

    @Test("Avatar upload uses multipart file contract and nested URL alias")
    func avatarMultipartContract() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                #"{"photo":{"avatarUrl":"/files/new-avatar.png"}}"#
            ),
        ])
        let api = LiveProfileRemoteAPI(
            client: client,
            configuration: ProfileAPIConfiguration(
                mediaBaseURL: URL(string: "https://api.nexus.test/api/")
            )
        )
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF])
        let upload = try AvatarUpload(
            data: bytes,
            fileName: "/tmp/original.png"
        )

        let url = try await api.uploadAvatar(upload)
        let request = try #require(await client.recordedRequests.first)
        let body = try #require(request.body)
        let header = try #require(request.headers["Content-Type"])
        let text = String(decoding: body, as: UTF8.self)

        #expect(url.absoluteString ==
            "https://api.nexus.test/files/new-avatar.png")
        #expect(request.method == .post)
        #expect(request.path == "/files/avatar")
        #expect(header.hasPrefix("multipart/form-data; boundary=NexusBoundary"))
        #expect(text.contains("name=\"file\"; filename=\"original.png\""))
        #expect(text.contains("Content-Type: image/png"))
        #expect(body.range(of: bytes) != nil)
        #expect(request.timeout == .seconds(45))
        #expect(request.allowsAuthenticationRetry == true)
    }

    @Test("Animated-avatar entitlement error stays typed")
    func animatedAvatarEntitlement() async throws {
        let upload = try AvatarUpload(
            data: Data([0x47, 0x49, 0x46]),
            fileName: "animated.gif"
        )

        let payloads = [
            #"{"detail":{"code":"subscription_required","feature":"animated_avatar","plan":"plus"}}"#,
            #"{"code":"subscription_required","feature":"animated_avatar"}"#,
        ]
        for payload in payloads {
            let client = RecordingProfileHTTPClient(responses: [
                jsonResponse(403, payload),
            ])
            await #expect(
                throws: ProfileRemoteError.animatedAvatarRequiresSubscription
            ) {
                _ = try await LiveProfileRemoteAPI(client: client)
                    .uploadAvatar(upload)
            }
        }
    }

    @Test("Photo wrappers, current mutation and delete paths match Flutter")
    func photoHistoryContracts() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {"items":[{
                  "photo_id":"photo-1",
                  "photo_url":"https://cdn.nexus.test/one.jpg",
                  "current":true,
                  "createdAt":"2026-07-15T10:30:00Z"
                }]}
                """
            ),
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
            jsonResponse(
                200,
                #"{"current_photo":{"id":"photo-2","url":"https://cdn.nexus.test/two.jpg","is_current":true}}"#
            ),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let photos = try await api.loadProfilePhotos()
        let current = try await api.setCurrentProfilePhoto("photo-1")
        let deleted = try await api.deleteProfilePhoto("photo-1")
        let requests = await client.recordedRequests

        #expect(photos.count == 1)
        #expect(photos[0].id == "photo-1")
        #expect(photos[0].isCurrent)
        #expect(current == ProfilePhotoMutationResult())
        #expect(deleted.currentPhoto?.id == "photo-2")
        #expect(requests.map(\.path) == [
            "/users/me/profile-photos",
            "/users/me/profile-photos/photo-1/current",
            "/users/me/profile-photos/photo-1",
        ])
        #expect(requests.map(\.method) == [.get, .post, .delete])
    }

    @Test("Session aliases and current-device query preserve wire behavior")
    func sessionContracts() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {"sessions":[{
                  "sessionId":"session-1",
                  "deviceName":"Safari",
                  "platform":"web",
                  "ip":"203.0.113.10",
                  "ua":"Safari/26",
                  "signed_in_at":1710000000,
                  "lastSeenAt":1710000000000,
                  "pushTokenLinked":false,
                  "pushStatus":"missing_token",
                  "currentDevice":true
                }]}
                """
            ),
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let sessions = try await api.loadSessions(currentDeviceName: "Mira iPhone")
        try await api.revokeSession("session-1")
        try await api.revokeOtherSessions(currentDeviceName: "Mira iPhone")
        let requests = await client.recordedRequests

        let session = try #require(sessions.first)
        #expect(session.deviceName == "Safari")
        #expect(session.deviceType == "web")
        #expect(session.createdAt == Date(timeIntervalSince1970: 1_710_000_000))
        #expect(session.lastActiveAt == Date(timeIntervalSince1970: 1_710_000_000))
        #expect(session.notificationStatus == .browserNotEnabled)
        #expect(session.isCurrent)
        #expect(requests[0].query == [
            URLQueryItem(name: "current_device_name", value: "Mira iPhone"),
        ])
        #expect(requests[1].path == "/users/me/sessions/session-1")
        #expect(requests[2].path == "/users/me/sessions/revoke-others")
        #expect(requests[2].headers["Content-Type"] == "application/json")
    }

    @Test("Unsafe opaque IDs are refused instead of changing route structure")
    func unsafeIdentifierFailsClosed() async {
        let client = RecordingProfileHTTPClient(responses: [])
        let api = LiveProfileRemoteAPI(client: client)

        await #expect(throws: ProfileRemoteError.invalidIdentifier) {
            try await api.revokeSession("session/../../users")
        }
        #expect(await client.recordedRequests.isEmpty)
    }

    @Test("Privacy GET and PUT use exact categories and fail closed on invalid groups")
    func privacyContracts() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                {
                  "last_seen":"contacts",
                  "profile_photo":"nobody",
                  "bio":"everyone",
                  "status":"contacts",
                  "calls":"nobody",
                  "groups":"contacts",
                  "read_receipts":"everyone",
                  "block_unknown":true,
                  "hide_my_online":false
                }
                """
            ),
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
            HTTPResponse(statusCode: 200, headers: [:], body: Data()),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let settings = try await api.loadPrivacy()
        try await api.updatePrivacy(
            .visibility(category: .lastSeen, value: .nobody)
        )
        try await api.updatePrivacy(.reset)
        let requests = await client.recordedRequests
        let patch = try object(requests[1])
        let reset = try object(requests[2])

        #expect(settings.lastSeen == .contacts)
        #expect(settings.profilePhoto == .nobody)
        #expect(settings.groups == .contacts)
        #expect(settings.blockUnknown)
        #expect(patch.count == 1)
        #expect(patch["last_seen"] as? String == "nobody")
        #expect(reset["groups"] as? String == "everyone")
        #expect(reset["read_receipts"] as? String == "everyone")
        #expect(reset["block_unknown"] as? Bool == false)
        #expect(reset["hide_my_online"] as? Bool == false)

        await #expect(throws: NexusError.self) {
            try await api.updatePrivacy(
                .visibility(category: .groups, value: .nobody)
            )
        }
        #expect(await client.recordedRequests.count == 3)
    }

    @Test("Unknown privacy values are decoding errors, never broadened silently")
    func unknownPrivacyFailsClosed() async {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"last_seen":"premium_only"}"#),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        await #expect(throws: NexusError.decoding) {
            _ = try await api.loadPrivacy()
        }
    }

    @Test("Partial privacy payload and missing flags fail closed")
    func partialPrivacyFailsClosed() async {
        let payloads = [
            """
            {
              "last_seen":"contacts",
              "profile_photo":"nobody",
              "bio":"everyone",
              "status":"contacts",
              "calls":"nobody",
              "groups":"contacts",
              "block_unknown":true,
              "hide_my_online":false
            }
            """,
            """
            {
              "last_seen":"contacts",
              "profile_photo":"nobody",
              "bio":"everyone",
              "status":"contacts",
              "calls":"nobody",
              "groups":"contacts",
              "read_receipts":"everyone",
              "hide_my_online":false
            }
            """,
            """
            {
              "last_seen":"contacts",
              "profile_photo":"nobody",
              "bio":"everyone",
              "status":"contacts",
              "calls":"nobody",
              "groups":"contacts",
              "read_receipts":"everyone",
              "block_unknown":"false",
              "hide_my_online":false
            }
            """,
        ]

        for payload in payloads {
            let client = RecordingProfileHTTPClient(responses: [
                jsonResponse(200, payload),
            ])
            await #expect(throws: NexusError.decoding) {
                _ = try await LiveProfileRemoteAPI(client: client).loadPrivacy()
            }
        }
    }

    @Test("Privacy store clears stale state and blocks mutation after partial reload")
    @MainActor
    func privacyStoreBlocksMutationWithoutCompleteSnapshot() async throws {
        let complete = """
        {
          "last_seen":"contacts",
          "profile_photo":"nobody",
          "bio":"everyone",
          "status":"contacts",
          "calls":"nobody",
          "groups":"contacts",
          "read_receipts":"everyone",
          "block_unknown":true,
          "hide_my_online":false
        }
        """
        let partial = #"{"last_seen":"everyone"}"#
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, complete),
            jsonResponse(200, partial),
        ])
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone"
        )

        store.loadPrivacy()
        await store.waitForPrivacyOperation()
        #expect(store.privacy != nil)
        #expect(store.privacyPhase == .loaded)

        store.loadPrivacy()
        #expect(store.privacy == nil)
        await store.waitForPrivacyOperation()
        #expect(store.privacy == nil)
        if case .failed = store.privacyPhase {
            // Expected: no permissive UI snapshot remains.
        } else {
            Issue.record("Partial privacy response must fail loading")
        }

        store.updatePrivacy(.reset)
        #expect(await client.recordedRequests.count == 2)
        #expect(!store.isPrivacyMutationRunning)
    }

    @Test("Blocked list is a raw array and unblock uses exact route")
    func blockedUserContracts() async throws {
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                200,
                """
                [{"id":"blocked-1","email":"","username":"blocked","display_name":"Blocked"}]
                """
            ),
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
        ])
        let api = LiveProfileRemoteAPI(client: client)

        let users = try await api.loadBlockedUsers()
        try await api.unblockUser("blocked-1")
        let requests = await client.recordedRequests

        #expect(users.first?.userID == UserID("blocked-1"))
        #expect(requests[0].path == "/users/me/blocked")
        #expect(requests[1].method == .delete)
        #expect(requests[1].path == "/users/blocked-1/block")
    }

    @Test("Appearance and language retain exact account-scoped Flutter keys")
    func accountScopedPreferences() async throws {
        let suite = "NexusProfileTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "theme_dark")
        defaults.set("en", forKey: "language")
        let preferences = UserDefaultsProfilePreferences(suiteName: suite)
        let accountID = UserID("account-7")

        let migrated = try await preferences.load(accountID: accountID)
        #expect(migrated.appearance == .light)
        #expect(migrated.language == .english)
        #expect(defaults.object(forKey: "theme_dark_account-7") as? Bool == false)
        #expect(defaults.string(forKey: "language_account-7") == "en")

        try await preferences.saveAppearance(.dark, accountID: accountID)
        try await preferences.saveLanguage(.russian, accountID: accountID)
        let saved = try await preferences.load(accountID: accountID)
        #expect(saved == ProfileLocalPreferences(
            appearance: .dark,
            language: .russian
        ))
        #expect(defaults.bool(forKey: "theme_dark_account-7"))
        #expect(defaults.string(forKey: "language_account-7") == "ru")
    }

    @Test("Local profile keys reject aliases and honor the 160-byte boundary")
    func exactLocalProfilePreferenceIdentifiers() async throws {
        let suite = "NexusProfileBoundaryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "theme_dark")
        defaults.set("en", forKey: "language")
        let preferences = UserDefaultsProfilePreferences(suiteName: suite)
        let victim = "victim-\(UUID().uuidString.lowercased())"
        let invalidIDs = [
            " \(victim) ",
            "account\u{0000}control",
            String(repeating: "x", count: 161),
        ]

        for invalidID in invalidIDs {
            await #expect(throws: NexusError.self) {
                _ = try await preferences.load(accountID: UserID(invalidID))
            }
            await #expect(throws: NexusError.self) {
                try await preferences.saveAppearance(
                    .light,
                    accountID: UserID(invalidID)
                )
            }
            await #expect(throws: NexusError.self) {
                try await preferences.saveLanguage(
                    .english,
                    accountID: UserID(invalidID)
                )
            }
        }
        #expect(defaults.object(forKey: "theme_dark_\(victim)") == nil)
        #expect(defaults.object(forKey: "language_\(victim)") == nil)

        let boundary = String(repeating: "y", count: 160)
        try await preferences.saveAppearance(.light, accountID: UserID(boundary))
        try await preferences.saveLanguage(.english, accountID: UserID(boundary))
        #expect(defaults.object(forKey: "theme_dark_\(boundary)") as? Bool == false)
        #expect(defaults.string(forKey: "language_\(boundary)") == "en")
    }

    @Test("Default data manager cannot delete unowned app storage")
    func dataManagerFailsClosed() async {
        let manager = UnavailableProfileDataManager()
        await #expect(throws: ProfileRemoteError.dataOwnershipNotConfigured) {
            _ = try await manager.snapshot(accountID: UserID("account"))
        }
        await #expect(throws: ProfileRemoteError.dataOwnershipNotConfigured) {
            try await manager.clearAll(accountID: UserID("account"))
        }
    }

    @Test("Biometric app unlock requires account-scoped local consent")
    func biometricAppLockConsentIsScoped() {
        let first = "profile-lock-\(UUID().uuidString)"
        let second = "profile-lock-\(UUID().uuidString)"

        #expect(!ProfileAppLockLocalPolicy.biometricsEnabled(for: first))
        #expect(!ProfileAppLockLocalPolicy.biometricsEnabled(for: second))

        ProfileAppLockLocalPolicy.setBiometricsEnabled(true, for: first)
        #expect(ProfileAppLockLocalPolicy.biometricsEnabled(for: first))
        #expect(!ProfileAppLockLocalPolicy.biometricsEnabled(for: second))

        ProfileAppLockLocalPolicy.setBiometricsEnabled(false, for: first)
        #expect(!ProfileAppLockLocalPolicy.biometricsEnabled(for: first))
        #expect(!ProfileAppLockLocalPolicy.biometricsEnabled(for: "\n"))

        let aliased = "alias-lock-\(UUID().uuidString.lowercased())"
        ProfileAppLockLocalPolicy.setBiometricsEnabled(
            true,
            for: " \(aliased) "
        )
        #expect(!ProfileAppLockLocalPolicy.biometricsEnabled(for: aliased))
        ProfileAppLockLocalPolicy.setBiometricsEnabled(
            true,
            for: String(repeating: "z", count: 161)
        )
        #expect(!ProfileAppLockLocalPolicy.biometricsEnabled(
            for: String(repeating: "z", count: 161)
        ))

        let boundary = String(repeating: "q", count: 160)
        ProfileAppLockLocalPolicy.setBiometricsEnabled(true, for: boundary)
        #expect(ProfileAppLockLocalPolicy.biometricsEnabled(for: boundary))
        ProfileAppLockLocalPolicy.setBiometricsEnabled(false, for: boundary)
    }

    @Test("Profile presentation redacts arbitrary diagnostics")
    func profileErrorPresentationIsClosed() {
        let arbitrary = ProfileStore.userFacingMessage(
            for: LeakyProfileLocalizedError()
        )
        let cfNetwork = ProfileStore.userFacingMessage(
            for: NSError(
                domain: "kCFErrorDomainCFNetwork",
                code: URLError.notConnectedToInternet.rawValue,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "internal.example access_token=top-secret",
                ]
            )
        )

        #expect(arbitrary == "Не удалось выполнить действие. Попробуйте ещё раз.")
        #expect(!arbitrary.contains("access_token"))
        #expect(cfNetwork == "Нет подключения. Проверьте интернет и повторите.")
        #expect(!cfNetwork.contains("internal.example"))
        #expect(
            ProfileStore.userFacingMessage(
                for: ProfileRemoteError.usernameTaken
            ) == "Этот username уже занят"
        )
    }
}

private struct LeakyProfileLocalizedError: LocalizedError, Sendable {
    var errorDescription: String? {
        "https://internal.example/profile?access_token=top-secret"
    }
}

private actor RecordingProfileHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var recordedRequests: [APIRequest] = []

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func enqueue(_ response: HTTPResponse) {
        responses.append(response)
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }
}

private actor DelayedFirstProfileGETHTTPClient: NexusHTTPClient {
    private let mutationResponse: HTTPResponse
    private var subsequentGETResponses: [HTTPResponse]
    private var firstGETContinuation:
        CheckedContinuation<HTTPResponse, Never>?
    private var didStartFirstGET = false
    private(set) var recordedRequests: [APIRequest] = []

    init(
        mutationResponse: HTTPResponse,
        subsequentGETResponses: [HTTPResponse] = []
    ) {
        self.mutationResponse = mutationResponse
        self.subsequentGETResponses = subsequentGETResponses
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        guard request.method == .get, request.path == "/users/me" else {
            return mutationResponse
        }
        if !didStartFirstGET {
            didStartFirstGET = true
            return await withCheckedContinuation { continuation in
                firstGETContinuation = continuation
            }
        }
        guard !subsequentGETResponses.isEmpty else {
            throw NexusError.transport
        }
        return subsequentGETResponses.removeFirst()
    }

    func waitUntilFirstGETStarts() async {
        while firstGETContinuation == nil {
            await Task.yield()
        }
    }

    func resolveFirstGET(_ response: HTTPResponse) {
        let continuation = firstGETContinuation
        firstGETContinuation = nil
        continuation?.resume(returning: response)
    }
}

private actor DelayedAppLockGETHTTPClient: NexusHTTPClient {
    private var getContinuation: CheckedContinuation<HTTPResponse, Never>?
    private(set) var recordedRequests: [APIRequest] = []

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        if request.method == .get {
            return await withCheckedContinuation { continuation in
                getContinuation = continuation
            }
        }
        return HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"enabled":true,"pin_length":4}"#.utf8)
        )
    }

    func waitUntilGETStarts() async {
        while getContinuation == nil { await Task.yield() }
    }

    func resolveGET(_ response: HTTPResponse) {
        let continuation = getContinuation
        getContinuation = nil
        continuation?.resume(returning: response)
    }
}

private struct CancelledProfileHTTPClient: NexusHTTPClient {
    func send(_ request: APIRequest) async throws -> HTTPResponse {
        _ = request
        throw NexusError.cancelled
    }
}

private actor RecordingProfilePreferences: ProfilePreferences {
    private(set) var events: [String] = []

    func load(accountID: UserID) -> ProfileLocalPreferences {
        events.append("load:\(accountID.rawValue)")
        return ProfileLocalPreferences()
    }

    func saveAppearance(
        _ appearance: ProfileAppearance,
        accountID: UserID
    ) {
        events.append("appearance:\(accountID.rawValue):\(appearance.rawValue)")
    }

    func saveLanguage(
        _ language: ProfileLanguage,
        accountID: UserID
    ) {
        events.append("language:\(accountID.rawValue):\(language.rawValue)")
    }
}

private actor RecordingProfileDataManager: ProfileDataManaging {
    private(set) var events: [String] = []

    func snapshot(accountID: UserID) -> ProfileDataSnapshot {
        events.append("snapshot:\(accountID.rawValue)")
        return ProfileDataSnapshot(items: [
            ProfileDataItem(
                category: .messageCache,
                byteCount: 1,
                canClear: true
            ),
        ])
    }

    func clear(
        _ category: ProfileDataCategory,
        accountID: UserID
    ) {
        events.append("clear:\(accountID.rawValue):\(category.rawValue)")
    }

    func clearAll(accountID: UserID) {
        events.append("clear-all:\(accountID.rawValue)")
    }
}

private func jsonResponse(_ statusCode: Int, _ json: String) -> HTTPResponse {
    HTTPResponse(
        statusCode: statusCode,
        headers: ["Content-Type": "application/json"],
        body: Data(json.utf8)
    )
}

private func object(_ request: APIRequest) throws -> [String: Any] {
    let body = try #require(request.body)
    return try #require(
        JSONSerialization.jsonObject(with: body) as? [String: Any]
    )
}

private func userJSON(
    id: String = "user-1",
    username: String = "mira",
    displayName: String = "Mira",
    bio: String? = nil,
    status: String? = nil
) -> String {
    var value: [String: Any] = [
        "id": id,
        "email": "mira@nexus.test",
        "username": username,
        "display_name": displayName,
    ]
    if let bio { value["bio"] = bio }
    if let status { value["status"] = status }
    let data = try! JSONSerialization.data(withJSONObject: value)
    return String(decoding: data, as: UTF8.self)
}
