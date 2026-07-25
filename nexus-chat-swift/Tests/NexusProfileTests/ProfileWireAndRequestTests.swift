import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusProfile

@Suite("Profile wire compatibility and request contracts")
struct ProfileWireAndRequestTests {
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

        let value = try await api.loadQRCode()
        let request = try #require(await client.recordedRequests.first)

        #expect(value.value == "https://app.nexus-corp.ru/profile/mira")
        #expect(value.pngData == Data([0x89, 0x50, 0x4E, 0x47]))
        #expect(value.imageURL?.absoluteString ==
            "https://api.nexus.test/qr/mira.png")
        #expect(request.method == .get)
        #expect(request.path == "/users/me/qr")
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
                _ = try await LiveProfileRemoteAPI(client: client).loadQRCode()
            }
        }

        let validClient = RecordingProfileHTTPClient(responses: [
            jsonResponse(200, #"{"deep_link":"nexus://profile/mira"}"#),
        ])
        let value = try? await LiveProfileRemoteAPI(client: validClient)
            .loadQRCode()
        #expect(value?.value == "nexus://profile/mira")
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
            currentDeviceName: "Test iPhone"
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
            currentDeviceName: "Test iPhone"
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
        let client = RecordingProfileHTTPClient(responses: [
            jsonResponse(
                403,
                #"{"code":"subscription_required","feature":"animated_avatar"}"#
            ),
        ])
        let api = LiveProfileRemoteAPI(client: client)
        let upload = try AvatarUpload(
            data: Data([0x47, 0x49, 0x46]),
            fileName: "animated.gif"
        )

        await #expect(
            throws: ProfileRemoteError.animatedAvatarRequiresSubscription
        ) {
            _ = try await api.uploadAvatar(upload)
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
    }
}

private actor RecordingProfileHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var recordedRequests: [APIRequest] = []

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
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
    username: String = "mira",
    displayName: String = "Mira",
    bio: String? = nil,
    status: String? = nil
) -> String {
    var value: [String: Any] = [
        "id": "user-1",
        "email": "mira@nexus.test",
        "username": username,
        "display_name": displayName,
    ]
    if let bio { value["bio"] = bio }
    if let status { value["status"] = status }
    let data = try! JSONSerialization.data(withJSONObject: value)
    return String(decoding: data, as: UTF8.self)
}
