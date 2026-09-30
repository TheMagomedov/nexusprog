import Foundation
import Testing
@testable import NexusProfile

@Suite("Profile avatar picker ownership")
@MainActor
struct ProfileAvatarImportControllerTests {
    @Test("Leaving the editor suppresses late picker success and failure", arguments: [false, true])
    func cancelledImportCannotPublish(fails: Bool) async throws {
        let controller = ProfileAvatarImportController()
        let read = SuspendedAvatarRead()
        var committed: [AvatarUpload] = []
        var failureCount = 0
        var finishCount = 0
        let task = controller.start {
            try await read.load()
        } commit: {
            committed.append($0)
        } onFailure: { _ in
            failureCount += 1
        } onFinish: {
            finishCount += 1
        }
        #expect(controller.isImporting)
        await read.waitUntilStarted()

        controller.cancel()
        #expect(!controller.isImporting)
        // Deliberately ignore Task cancellation to model a late Photos callback.
        if fails {
            read.resolve(.failure(AvatarReadFailure.unavailable))
        } else {
            read.resolve(.success(try upload(named: "cancelled.jpg")))
        }
        await task.value

        #expect(committed.isEmpty)
        #expect(failureCount == 0)
        #expect(finishCount == 0)
        #expect(!controller.isImporting)
    }

    @Test("A replaced photo cannot upload or clear the newer selection")
    func newerSelectionOwnsCompletion() async throws {
        let controller = ProfileAvatarImportController()
        let oldRead = SuspendedAvatarRead()
        let newRead = SuspendedAvatarRead()
        var committed: [String] = []
        var finished: [String] = []
        var failureCount = 0
        let oldTask = controller.start {
            try await oldRead.load()
        } commit: {
            committed.append($0.fileName)
        } onFailure: { _ in
            failureCount += 1
        } onFinish: {
            finished.append("old")
        }
        await oldRead.waitUntilStarted()
        let newTask = controller.start {
            try await newRead.load()
        } commit: {
            committed.append($0.fileName)
        } onFailure: { _ in
            failureCount += 1
        } onFinish: {
            finished.append("new")
        }
        await newRead.waitUntilStarted()
        #expect(controller.isImporting)

        oldRead.resolve(.success(try upload(named: "old.jpg")))
        await oldTask.value
        #expect(committed.isEmpty)
        #expect(finished.isEmpty)
        #expect(controller.isImporting)

        newRead.resolve(.success(try upload(named: "new.jpg")))
        await newTask.value
        #expect(committed == ["new.jpg"])
        #expect(finished == ["new"])
        #expect(failureCount == 0)
        #expect(!controller.isImporting)
    }

    @Test("A current picker failure is shown and releases its selection")
    func currentFailureIsReported() async {
        let controller = ProfileAvatarImportController()
        var commitCount = 0
        var failureCount = 0
        var finishCount = 0
        let task = controller.start {
            throw AvatarReadFailure.unavailable
        } commit: { _ in
            commitCount += 1
        } onFailure: { _ in
            failureCount += 1
        } onFinish: {
            finishCount += 1
        }
        #expect(controller.isImporting)
        await task.value
        #expect(commitCount == 0)
        #expect(failureCount == 1)
        #expect(finishCount == 1)
        #expect(!controller.isImporting)
    }

    private func upload(named name: String) throws -> AvatarUpload {
        try AvatarUpload(data: Data([1, 2, 3]), fileName: name, mediaType: .jpeg)
    }
}

private enum AvatarReadFailure: Error { case unavailable }

@MainActor
private final class SuspendedAvatarRead {
    private let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var continuation: CheckedContinuation<AvatarUpload, any Error>?

    func load() async throws -> AvatarUpload {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            started.continuation.yield(())
        }
    }

    func waitUntilStarted() async {
        var iterator = started.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func resolve(_ result: Result<AvatarUpload, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}
