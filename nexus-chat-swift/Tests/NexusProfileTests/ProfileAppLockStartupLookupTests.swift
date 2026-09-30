import NexusCore
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusProfile

@Suite("Profile app-lock startup prefetch")
struct ProfileAppLockStartupLookupTests {
    @Test("A matching current-launch lookup replaces the sequential request")
    @MainActor
    func matchingLookupIsConsumedOnce() async {
        let client = StartupLookupRecordingClient()
        let expected = ProfileAppLockState(isEnabled: true, pinLength: 6)
        let lookup = ProfileAppLockStartupLookup(
            accountID: UserID("account-a")
        ) {
            expected
        }
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: client),
            currentDeviceName: "Test iPhone",
            accountID: UserID("account-a")
        )

        #expect(store.installAppLockStartupLookup(lookup))
        store.loadAppLockState()
        await store.waitForAppLockOperation()

        #expect(store.appLockState == expected)
        #expect(store.appLockPhase == .loaded)
        #expect(await client.requestCount == 0)
    }

    @Test("A cross-account lookup is rejected before store publication")
    @MainActor
    func crossAccountLookupIsRejected() async {
        let lookup = ProfileAppLockStartupLookup(
            accountID: UserID("account-a")
        ) {
            ProfileAppLockState(isEnabled: false, pinLength: 4)
        }
        let store = ProfileStore(
            api: LiveProfileRemoteAPI(client: StartupLookupRecordingClient()),
            currentDeviceName: "Test iPhone",
            accountID: UserID("account-b")
        )

        #expect(!store.installAppLockStartupLookup(lookup))
        #expect(store.appLockState == nil)
        #expect(store.appLockPhase == .idle)
    }
}

private actor StartupLookupRecordingClient: NexusHTTPClient {
    private(set) var requestCount = 0

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        _ = request
        requestCount += 1
        throw NexusError.transport
    }
}
