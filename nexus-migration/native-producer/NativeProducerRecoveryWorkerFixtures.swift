import Foundation
import SwiftSignalKit

struct MediaResourceId: Hashable { let value: String }
protocol MediaResource { var id: MediaResourceId { get } }
struct Resource: MediaResource { let id: MediaResourceId }
final class HarnessState: @unchecked Sendable {
    let lock = NSLock()
    var fetched = 0
    var cancelled = 0
    var projected: [String] = []
    var retainedSubscribers: [Subscriber<Int, NoError>] = []
    var fetchSubscribers: [Subscriber<Int, FetchError>] = []
    var resourceReady = false
    func read<T>(_ f: (HarnessState) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(self) }
}
enum FetchError { case unavailable }
final class MediaBox {
    let state: HarnessState
    init(_ state: HarnessState) { self.state = state }
    func fetchedResource(_ resource: MediaResource, parameters: Int?) -> Signal<Int, FetchError> {
        Signal { [state] subscriber in
            state.read { $0.fetched += 1; $0.fetchSubscribers.append(subscriber) }
            return ActionDisposable { state.read { $0.cancelled += 1 } }
        }
    }
    func resourceData(_ resource: MediaResource) -> Signal<Int, NoError> {
        if state.read({ $0.resourceReady }) { return .single(1) }
        return Signal { [state] subscriber in
            state.read { $0.retainedSubscribers.append(subscriber) }
            return EmptyDisposable
        }
    }
}
struct NexusProducerPreparation { let operationID: String; let photo: Bool }
final class Transaction {
    let records: [String: NexusProducerPreparation]
    init(_ records: [String: NexusProducerPreparation]) { self.records = records }
}
final class Postbox {
    let queue = Queue(name: "RecoveryHarness-Postbox")
    let records: [String: NexusProducerPreparation]
    let mediaBox: MediaBox
    init(_ state: HarnessState) {
        mediaBox = MediaBox(state)
        records = ["photo1": NexusProducerPreparation(operationID: "photo1", photo: true),
                   "photo2": NexusProducerPreparation(operationID: "photo2", photo: true),
                   "ready": NexusProducerPreparation(operationID: "ready", photo: false)]
    }
    func transaction<T>(_ f: @escaping (Transaction) -> T) -> Signal<T, NoError> {
        Signal { [queue, records] subscriber in
            queue.async { subscriber.putNext(f(Transaction(records))); subscriber.putCompletion() }
            return EmptyDisposable
        }
    }
}
public final class Account {
    let postbox: Postbox
    let nexusProducerRecoveryDisposable = MetaDisposable()
    init(_ state: HarnessState) { postbox = Postbox(state) }
    deinit { nexusProducerRecoveryDisposable.dispose() }
}
final class Logger: @unchecked Sendable {
    static let shared = Logger()
    func log(_ tag: String, _ value: String) {}
}
func nexusProducerEligible(_ account: Account) -> Bool { true }
func nexusPreparation(transaction: Transaction, operationID: String) throws -> NexusProducerPreparation? { transaction.records[operationID] }
private typealias NexusProducerSourceFetch = (MediaResource, MediaBox) -> Void
private func nexusExecutePreparation(account: Account, preparation: NexusProducerPreparation, composer: Int?, retainSourceFetch: NexusProducerSourceFetch? = nil) -> Signal<[Int?], NoError> {
    let mediaBox = account.postbox.mediaBox
    if preparation.photo {
        let resource = Resource(id: MediaResourceId(value: "same-large-photo"))
        retainSourceFetch?(resource, mediaBox)
        return mediaBox.resourceData(resource) |> map { [state = mediaBox.state] _ in
            state.read { $0.projected.append(preparation.operationID) }
            return [1]
        }
    }
    mediaBox.state.read { $0.projected.append(preparation.operationID) }
    return .single([1])
}
