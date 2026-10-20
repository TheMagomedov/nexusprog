import Foundation
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusProfile

@Suite("Selected account storage cleanup", .serialized)
@MainActor
struct ProfileSelectedDataClearTests {
    @Test("Only selected owned categories clear and feedback uses actual remeasurement")
    func selectedCategoriesAndMeasuredDelta() async {
        let manager = SelectedDataManager()
        let store = makeStore(manager)
        store.loadDataSnapshot()
        await store.waitForDataOperation()
        store.clearSelectedData([.messageCache])
        await store.waitForDataClearOperation()
        #expect(await manager.cleared == [.messageCache])
        #expect(store.lastDataClearResult?.clearedCategories == [.messageCache])
        #expect(store.lastDataClearResult?.measuredReduction == 180)
        #expect(store.dataSnapshot?.items.first { $0.category == .messageCache }?.byteCount == 20)
        #expect(store.dataSnapshot?.items.first { $0.category == .chatCache }?.byteCount == 80)
        #expect(!store.isClearingAllData)
        #expect(store.clearingDataCategories.isEmpty)
    }

    @Test("Fresh ownership and partial failures are respected without claiming all data cleared")
    func partialFailureAndUnavailableCategory() async {
        let manager = SelectedDataManager(failsChat: true)
        let store = makeStore(manager)
        store.loadDataSnapshot()
        await store.waitForDataOperation()
        store.clearSelectedData([.messageCache, .chatCache, .documentsAndMedia])
        await store.waitForDataClearOperation()
        #expect(await manager.cleared == [.messageCache, .chatCache])
        #expect(store.lastDataClearResult?.clearedCategories == [.messageCache])
        #expect(store.lastDataClearResult?.failedCategories == [.chatCache, .documentsAndMedia])
        #expect(store.lastDataClearResult?.measuredReduction == 180)
        #expect(!store.isClearingAllData)
    }

    @Test("Failed or incomplete remeasurement never fabricates freed bytes")
    func noEstimatedSuccessAfterMeasurementFailure() async {
        for mode in [SelectedDataManager.Measurement.failure, .missingCategory] {
            let manager = SelectedDataManager(afterClear: mode)
            let store = makeStore(manager)
            store.loadDataSnapshot()
            await store.waitForDataOperation()
            store.clearSelectedData([.messageCache])
            await store.waitForDataClearOperation()
            #expect(store.lastDataClearResult?.clearedCategories == [.messageCache])
            #expect(store.lastDataClearResult?.measuredReduction == nil)
            #expect(!store.isClearingAllData)
        }
    }

    @Test("Late cleanup completion after cancellation cannot publish success or restart measurement")
    func cancellationKeepsOldAccountInert() async {
        let manager = SelectedDataManager(holdsClear: true)
        let store = makeStore(manager)
        store.loadDataSnapshot()
        await store.waitForDataOperation()
        store.clearSelectedData([.messageCache, .chatCache])
        await manager.waitForClear()
        let barrier = store.beginCancellationBarrier()
        await manager.releaseClear()
        await barrier.value
        #expect(await manager.cleared == [.messageCache])
        #expect(await manager.measurements == 2)
        #expect(store.lastDataClearResult == nil)
        #expect(store.noticeMessage == nil)
        #expect(!store.isClearingAllData)
    }

    private func makeStore(_ manager: SelectedDataManager) -> ProfileStore {
        let user = UserProfile(userID: UserID("storage-account"), email: "storage@example.test", username: "storage", displayName: "Storage")
        return ProfileStore(api: LiveProfileRemoteAPI(client: NoStorageHTTP()), dataManager: manager,
                            currentDeviceName: "Test", accountID: user.userID, initialProfile: user)
    }
}

private struct NoStorageHTTP: NexusHTTPClient {
    func send(_ request: APIRequest) async throws -> HTTPResponse {
        Issue.record("Storage cleanup must never call a remote API")
        throw URLError(.unsupportedURL)
    }
}

private actor SelectedDataManager: ProfileDataManaging {
    enum Measurement: Equatable, Sendable { case normal, failure, missingCategory }
    let failsChat: Bool
    let afterClear: Measurement
    let holdsClear: Bool
    private(set) var cleared: [ProfileDataCategory] = []
    private(set) var measurements = 0
    private var messageBytes: Int64 = 200
    private var gate: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    init(failsChat: Bool = false, afterClear: Measurement = .normal, holdsClear: Bool = false) {
        self.failsChat = failsChat
        self.afterClear = afterClear
        self.holdsClear = holdsClear
    }

    func snapshot(accountID: UserID) throws -> ProfileDataSnapshot {
        #expect(accountID == UserID("storage-account"))
        measurements += 1
        if !cleared.isEmpty && afterClear == .failure { throw URLError(.cannotOpenFile) }
        var items = [ProfileDataItem(category: .chatCache, byteCount: 80, canClear: true),
                     ProfileDataItem(category: .documentsAndMedia, byteCount: 500, canClear: false)]
        if cleared.isEmpty || afterClear != .missingCategory {
            items.append(ProfileDataItem(category: .messageCache, byteCount: messageBytes, canClear: true))
        }
        return ProfileDataSnapshot(items: items)
    }

    func clear(_ category: ProfileDataCategory, accountID: UserID) async throws {
        #expect(accountID == UserID("storage-account"))
        cleared.append(category)
        if holdsClear {
            await withCheckedContinuation { value in
                gate = value
                entered?.resume(); entered = nil
            }
        }
        if category == .chatCache && failsChat { throw URLError(.cannotWriteToFile) }
        if category == .messageCache { messageBytes = 20 }
    }

    func clearAll(accountID: UserID) throws {
        Issue.record("Selected cleanup must not call clearAll")
    }

    func waitForClear() async {
        guard cleared.isEmpty else { return }
        await withCheckedContinuation { entered = $0 }
    }
    func releaseClear() { gate?.resume(); gate = nil }
}
