import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusAppFeature

@MainActor
@Suite("Mini-player navigation request ownership")
struct AudioMessageRouteControllerTests {
    @Test("An abandoned lookup cannot reopen a chat even if its resolver ignores cancellation")
    func cancelledLookupIgnoresLateSuccess() async throws {
        let controller = AudioMessageRouteController()
        let lookup = SuspendedAudioChatLookup()
        var opened: [ChatID] = []
        var failures: [AudioMessageRouteController.Failure] = []
        let operation = controller.open(resolve: { try await lookup.resolve() }, isAuthorized: { true },
                        onOpen: { opened.append($0.chatID) }, onFailure: { failures.append($0) })
        await lookup.waitUntilStarted()
        // A different tab, lock, call or shell disappearance cancels the intent.
        controller.cancel()
        lookup.finish(.success(chat("old")))
        await operation?.value
        #expect(opened.isEmpty)
        #expect(failures.isEmpty)
    }

    @Test("The latest request survives a stale failure from a replaced lookup")
    func replacedLookupCannotCloseTheLatestRoute() async throws {
        let controller = AudioMessageRouteController()
        let old = SuspendedAudioChatLookup()
        let current = SuspendedAudioChatLookup()
        var opened: [ChatID] = []
        var failures: [AudioMessageRouteController.Failure] = []
        let oldOperation = controller.open(resolve: { try await old.resolve() }, isAuthorized: { true },
                        onOpen: { opened.append($0.chatID) }, onFailure: { failures.append($0) })
        await old.waitUntilStarted()
        controller.open(resolve: { try await current.resolve() }, isAuthorized: { true },
                        onOpen: { opened.append($0.chatID) }, onFailure: { failures.append($0) })
        await current.waitUntilStarted()
        old.finish(.failure(NexusError.notFound))
        await oldOperation?.value
        #expect(failures.isEmpty)
        current.finish(.success(chat("current")))
        await controller.waitForCurrentOperation()
        #expect(opened == [ChatID("current")])
        #expect(failures.isEmpty)
    }

    @Test("Live authorization is rechecked after a suspended lookup, before either result is delivered")
    func ownerLockCallOrTrackChangeRejectsCompletion() async throws {
        for succeeds in [true, false] {
            let controller = AudioMessageRouteController()
            let lookup = SuspendedAudioChatLookup()
            let authorization = AudioRouteTestAuthorization()
            var deliveries = 0
            controller.open(resolve: { try await lookup.resolve() }, isAuthorized: { authorization.isAllowed },
                            onOpen: { _ in deliveries += 1 }, onFailure: { _ in deliveries += 1 })
            await lookup.waitUntilStarted()
            authorization.isAllowed = false
            lookup.finish(succeeds ? .success(chat("late")) : .failure(NexusError.forbidden))
            await controller.waitForCurrentOperation()
            #expect(deliveries == 0)
        }
    }

    @Test("A denied initial request does not begin network work")
    func unauthorizedRequestDoesNotResolve() async {
        let controller = AudioMessageRouteController()
        var resolutions = 0
        var deliveries = 0
        controller.open(resolve: { resolutions += 1; return chat("denied") }, isAuthorized: { false },
                        onOpen: { _ in deliveries += 1 }, onFailure: { _ in deliveries += 1 })
        await controller.waitForCurrentOperation()
        #expect(resolutions == 0)
        #expect(deliveries == 0)
    }

    @Test("Temporary failures preserve audio; only explicit access loss permits closing it")
    func temporaryErrorsAreDistinctFromAccessLoss() async {
        let errors: [(any Error, AudioMessageRouteController.Failure?)] = [
            (NexusError.transport, .temporary), (URLError(.timedOut), .temporary),
            (NexusError.server(status: 503, code: nil, message: nil), .temporary),
            (NexusError.notFound, .accessUnavailable), (NexusError.forbidden, .accessUnavailable),
            (CancellationError(), nil), (NexusError.cancelled, nil),
        ]
        for (error, expected) in errors {
            let controller = AudioMessageRouteController()
            var failure: AudioMessageRouteController.Failure?
            var opened = false
            controller.open(resolve: { throw error }, isAuthorized: { true },
                            onOpen: { _ in opened = true }, onFailure: { failure = $0 })
            await controller.waitForCurrentOperation()
            #expect(failure == expected)
            #expect(!opened)
        }
    }

    private func chat(_ id: String) -> ChatSummary {
        ChatSummary(accountID: AccountID("account"), chatID: ChatID(id), kind: .personal,
                    title: id, role: .member, version: 1)
    }
}

@MainActor
private final class AudioRouteTestAuthorization {
    var isAllowed = true
}

@MainActor
private final class SuspendedAudioChatLookup {
    private var continuation: CheckedContinuation<ChatSummary, any Error>?
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    func resolve() async throws -> ChatSummary {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            for waiter in startWaiters { waiter.resume() }
            startWaiters.removeAll()
        }
    }

    func waitUntilStarted() async {
        guard continuation == nil else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func finish(_ result: Result<ChatSummary, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}
