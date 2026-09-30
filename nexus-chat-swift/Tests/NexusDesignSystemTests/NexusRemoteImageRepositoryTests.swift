import CoreGraphics
import Dispatch
import Foundation
import ImageIO
import Testing
@testable import NexusDesignSystem

@Suite("Remote image repository")
struct NexusRemoteImageRepositoryTests {
    @Test("A coalesced transfer survives one waiter and cancels at the last")
    func coalescedLastWaiterCancellation() async throws {
        let transport = ControlledRemoteImageTransport()
        let gate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 5
        )
        let repository = NexusRemoteImageRepository(
            admissionGate: gate,
            loader: { url, _ in
                try await transport.load(url)
            }
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/coalesced.jpg"
        ))

        let first = Task { try await repository.data(for: url) }
        #expect(await eventually {
            let startedCount = await transport.startedCount
            let waiterCount = await repository.inFlightWaiterCount(for: url)
            return startedCount == 1 && waiterCount == 1
        })

        let second = Task { try await repository.data(for: url) }
        #expect(await eventually {
            await repository.inFlightWaiterCount(for: url) == 2
        })
        #expect(await transport.startedCount == 1)

        first.cancel()
        await requireCancellation(first)
        #expect(await eventually {
            await repository.inFlightWaiterCount(for: url) == 1
        })
        #expect(await transport.cancelledCount == 0)
        #expect(await gate.snapshot().activeCount == 1)

        second.cancel()
        await requireCancellation(second)
        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let cancelledCount = await transport.cancelledCount
            let snapshot = await gate.snapshot()
            return requestCount == 0
                && cancelledCount == 1
                && snapshot == .init(
                    activeCount: 0,
                    waitingCount: 0
                )
        })

        // The cancelled transfer cannot leave either a cache entry or an
        // in-flight tombstone. A new consumer must start a new transport.
        let replacement = Task { try await repository.data(for: url) }
        #expect(await eventually { await transport.startedCount == 2 })
        replacement.cancel()
        await requireCancellation(replacement)
        #expect(await eventually {
            let cancelledCount = await transport.cancelledCount
            let requestCount = await repository.inFlightRequestCount()
            return cancelledCount == 2 && requestCount == 0
        })
    }

    @Test("Five distinct downloads bound admission and cancelled waiters vanish")
    func distinctDownloadAdmissionCancellation() async throws {
        let transport = ControlledRemoteImageTransport()
        let gate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 5
        )
        let repository = NexusRemoteImageRepository(
            admissionGate: gate,
            loader: { url, _ in
                try await transport.load(url)
            }
        )
        let urls = try (0..<12).map { index in
            try #require(URL(
                string:
                    "https://cdn.nexus-corp.ru/static/media/\(index).jpg"
            ))
        }
        let requests = urls.map { url in
            (url, Task { try await repository.data(for: url) })
        }

        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let startedCount = await transport.startedCount
            let snapshot = await gate.snapshot()
            return requestCount == urls.count
                && startedCount == 5
                && snapshot == .init(
                    activeCount: 5,
                    waitingCount: urls.count - 5
                )
        })

        let started = await transport.startedURLs
        let blocked = requests.filter { !started.contains($0.0) }
        #expect(blocked.count == urls.count - 5)
        for (_, task) in blocked { task.cancel() }
        for (_, task) in blocked { await requireCancellation(task) }

        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let snapshot = await gate.snapshot()
            return requestCount == 5
                && snapshot == .init(
                    activeCount: 5,
                    waitingCount: 0
                )
        })
        #expect(await transport.startedCount == 5)
        #expect(await transport.cancelledCount == 0)

        let active = requests.filter { started.contains($0.0) }
        for (_, task) in active { task.cancel() }
        for (_, task) in active { await requireCancellation(task) }
        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let cancelledCount = await transport.cancelledCount
            let snapshot = await gate.snapshot()
            return requestCount == 0
                && cancelledCount == 5
                && snapshot == .init(
                    activeCount: 0,
                    waitingCount: 0
                )
        })
    }

    @Test("A cancelled waiter admitted during the race releases its permit")
    func cancelledAdmittedWaiterReleasesPermit() async throws {
        let waiterID = UUID()
        let probe = AdmissionRaceProbe(watchedID: waiterID)
        let gate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 1,
            admissionHook: { id in
                await probe.pauseIfWatched(id)
            }
        )
        let holderID = UUID()
        try await gate.acquire(holderID)

        let racedWaiter = Task { try await gate.acquire(waiterID) }
        #expect(await eventually {
            await gate.snapshot() == .init(
                activeCount: 1,
                waitingCount: 1
            )
        })

        await gate.release(holderID)
        #expect(await eventually { await probe.isPaused })
        racedWaiter.cancel()
        await probe.resume()
        await requireVoidCancellation(racedWaiter)
        #expect(await eventually {
            await gate.snapshot() == .init(
                activeCount: 0,
                waitingCount: 0
            )
        })

        // A leaked permit would leave this request queued forever.
        let nextID = UUID()
        let next = Task { try await gate.acquire(nextID) }
        let nextWasAdmitted = await eventually {
            await gate.snapshot() == .init(
                activeCount: 1,
                waitingCount: 0
            )
        }
        #expect(nextWasAdmitted)
        if nextWasAdmitted {
            await gate.release(nextID)
        } else {
            next.cancel()
        }
        _ = await next.result
        #expect(await gate.snapshot() == .init(
            activeCount: 0,
            waitingCount: 0
        ))
    }

    @Test("Still images downsample to a display-size cache bucket")
    func targetSizeDownsampling() throws {
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: nil,
                displayScale: 3
            ) == 2_048
        )
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: CGSize(width: 25, height: 25),
                displayScale: 3
            ) == 128
        )
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: CGSize(width: 300, height: 100),
                displayScale: 2
            ) == 640
        )
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: CGSize(width: 290, height: 320),
                displayScale: 3
            ) == 1_024
        )
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: CGSize(width: 184, height: 184),
                displayScale: 3
            ) == 640
        )
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: CGSize(width: 147, height: 136),
                displayScale: 3
            ) == 448
        )
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: CGSize(width: 290, height: 210),
                displayScale: 3
            ) == 896
        )
        #expect(
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: CGSize(
                    width: CGFloat.greatestFiniteMagnitude,
                    height: 1
                ),
                displayScale: 1
            ) == 2_048
        )

        let data = try encodedTestImage(width: 800, height: 400)
        let decoded = try NexusBoundedStillImageDecoder.decode(
            data,
            maximumPixelDimension: 128
        )
        #expect(max(decoded.image.width, decoded.image.height) == 128)
        #expect(decoded.image.width == 128)
        #expect(decoded.image.height == 64)
    }

    @Test("Load identity changes with URL, decode bucket and display scale")
    func loadIdentityTracksRenderedResource() throws {
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/photo.jpg"
        ))
        let otherURL = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/other.jpg"
        ))
        let identity = NexusRemoteImageLoadIdentity(
            url: url,
            maximumPixelDimension: 1_024,
            displayScale: 3
        )

        #expect(identity == NexusRemoteImageLoadIdentity(
            url: url,
            maximumPixelDimension: 1_024,
            displayScale: 3
        ))
        #expect(identity != NexusRemoteImageLoadIdentity(
            url: otherURL,
            maximumPixelDimension: 1_024,
            displayScale: 3
        ))
        #expect(identity != NexusRemoteImageLoadIdentity(
            url: url,
            maximumPixelDimension: 896,
            displayScale: 3
        ))
        #expect(identity != NexusRemoteImageLoadIdentity(
            url: url,
            maximumPixelDimension: 1_024,
            displayScale: 2
        ))
    }

    @Test("Decoded requests coalesce, cache by size and purge deterministically")
    func decodedImageCacheCoalescingAndPurge() async throws {
        let transport = CompletingRemoteImageTransport()
        let decodeProbe = LockedDecodeProbe()
        let decodedImage = NexusDecodedStillImageBox(
            try testCGImage(width: 16, height: 16)
        )
        let repository = NexusRemoteDecodedImageRepository(
            maximumCacheBytes: 4_096,
            dataLoader: { url in try await transport.load(url) },
            decoder: { _, _ in
                decodeProbe.record()
                return decodedImage
            }
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/avatar.jpg"
        ))

        let first = Task {
            try await repository.image(
                for: url,
                maximumPixelDimension: 128
            )
        }
        #expect(await eventually {
            await repository.inFlightWaiterCount(
                for: url,
                maximumPixelDimension: 128
            ) == 1
        })
        let second = Task {
            try await repository.image(
                for: url,
                maximumPixelDimension: 128
            )
        }
        #expect(await eventually {
            await repository.inFlightWaiterCount(
                for: url,
                maximumPixelDimension: 128
            ) == 2
        })
        await transport.waitUntilStarted(count: 1)
        #expect(await transport.startedCount == 1)

        await transport.succeed(Data([0x01]))
        let firstImage = try await first.value
        let secondImage = try await second.value
        #expect(firstImage === secondImage)
        #expect(decodeProbe.count == 1)
        #expect(await repository.cachedImageCount() == 1)

        let cached = try await repository.image(
            for: url,
            maximumPixelDimension: 128
        )
        #expect(cached === firstImage)
        #expect(decodeProbe.count == 1)

        await repository.removeAllCachedImages()
        #expect(await repository.cachedImageCount() == 0)
        #expect(await repository.cachedByteCount() == 0)
    }

    @Test("A coalesced decode cancels its transport only at the last waiter")
    func decodedLastWaiterCancellation() async throws {
        let transport = ControlledRemoteImageTransport()
        let decodeGate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 1
        )
        let repository = NexusRemoteDecodedImageRepository(
            maximumCacheBytes: 4_096,
            dataLoader: { url in try await transport.load(url) },
            decoder: { _, _ in
                Issue.record("Cancelled transport must not reach decoding")
                throw CancellationError()
            },
            decodeAdmissionGate: decodeGate
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/decode-cancel.jpg"
        ))

        let first = Task {
            try await repository.image(
                for: url,
                maximumPixelDimension: 128
            )
        }
        #expect(await eventually {
            let startedCount = await transport.startedCount
            let waiterCount = await repository.inFlightWaiterCount(
                for: url,
                maximumPixelDimension: 128
            )
            return startedCount == 1 && waiterCount == 1
        })
        let second = Task {
            try await repository.image(
                for: url,
                maximumPixelDimension: 128
            )
        }
        #expect(await eventually {
            await repository.inFlightWaiterCount(
                for: url,
                maximumPixelDimension: 128
            ) == 2
        })

        first.cancel()
        await requireDecodedImageCancellation(first)
        #expect(await eventually {
            await repository.inFlightWaiterCount(
                for: url,
                maximumPixelDimension: 128
            ) == 1
        })
        #expect(await transport.cancelledCount == 0)

        second.cancel()
        await requireDecodedImageCancellation(second)
        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let cancelledCount = await transport.cancelledCount
            return requestCount == 0 && cancelledCount == 1
        })
        #expect(await decodeGate.snapshot() == .init(
            activeCount: 0,
            waitingCount: 0
        ))
    }

    @Test("Still-image decode admission is bounded and cancellation-aware")
    func decodedImageAdmissionAndCancellation() async throws {
        let decodedImage = NexusDecodedStillImageBox(
            try testCGImage(width: 16, height: 16)
        )
        let decoder = BlockingStillImageDecoder(image: decodedImage)
        let decodeGate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 1
        )
        let repository = NexusRemoteDecodedImageRepository(
            maximumCacheBytes: 4_096,
            dataLoader: { _ in Data([0x01]) },
            decoder: { _, _ in decoder.decode() },
            decodeAdmissionGate: decodeGate
        )
        let firstURL = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/decode-first.jpg"
        ))
        let secondURL = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/decode-second.jpg"
        ))

        let first = Task {
            try await repository.image(
                for: firstURL,
                maximumPixelDimension: 128
            )
        }
        #expect(await eventually {
            let snapshot = await decodeGate.snapshot()
            return decoder.startedCount == 1
                && snapshot == .init(
                    activeCount: 1,
                    waitingCount: 0
                )
        })

        let queued = Task {
            try await repository.image(
                for: secondURL,
                maximumPixelDimension: 128
            )
        }
        #expect(await eventually {
            let snapshot = await decodeGate.snapshot()
            return decoder.startedCount == 1
                && snapshot == .init(
                    activeCount: 1,
                    waitingCount: 1
                )
        })

        queued.cancel()
        await requireDecodedImageCancellation(queued)
        #expect(await eventually {
            await decodeGate.snapshot() == .init(
                activeCount: 1,
                waitingCount: 0
            )
        })
        #expect(decoder.startedCount == 1)

        decoder.release()
        #expect(try await first.value === decodedImage)
        #expect(await eventually {
            await decodeGate.snapshot() == .init(
                activeCount: 0,
                waitingCount: 0
            )
        })
    }

    @Test("The same URL keeps independent decoded entries by size")
    func decodedImageCacheSeparatesSizes() async throws {
        let decodeProbe = LockedDecodeProbe()
        let decodedImage = NexusDecodedStillImageBox(
            try testCGImage(width: 16, height: 16)
        )
        let repository = NexusRemoteDecodedImageRepository(
            maximumCacheBytes: 4_096,
            dataLoader: { _ in Data([0x01]) },
            decoder: { _, _ in
                decodeProbe.record()
                return decodedImage
            }
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/two-sizes.jpg"
        ))

        _ = try await repository.image(
            for: url,
            maximumPixelDimension: 128
        )
        _ = try await repository.image(
            for: url,
            maximumPixelDimension: 256
        )
        _ = try await repository.image(
            for: url,
            maximumPixelDimension: 128
        )

        #expect(decodeProbe.count == 2)
        #expect(await repository.cachedImageCount() == 2)
    }

    @Test("Memory-pressure purge releases encoded image data")
    func encodedImageCachePurge() async throws {
        let loadProbe = LockedDecodeProbe()
        let repository = NexusRemoteImageRepository(
            maximumImageBytes: 1_024,
            maximumCacheBytes: 4_096,
            loader: { _, _ in
                loadProbe.record()
                return Data(repeating: 0x01, count: 64)
            }
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/purge.jpg"
        ))

        _ = try await repository.data(for: url)
        _ = try await repository.data(for: url)
        #expect(loadProbe.count == 1)
        #expect(await repository.cachedDataCount() == 1)
        #expect(await repository.cachedDataByteCount() == 64)

        await repository.removeAllCachedData()
        #expect(await repository.cachedDataCount() == 0)
        #expect(await repository.cachedDataByteCount() == 0)

        _ = try await repository.data(for: url)
        #expect(loadProbe.count == 2)
    }

    @Test("An encoded request completing after purge cannot refill the cache")
    func encodedInFlightCompletionDoesNotRefillPurgedCache() async throws {
        let transport = CompletingRemoteImageTransport()
        let repository = NexusRemoteImageRepository(
            maximumImageBytes: 1_024,
            maximumCacheBytes: 4_096,
            loader: { url, _ in try await transport.load(url) }
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/purge-race.jpg"
        ))

        let prePurgeRequest = Task {
            try await repository.data(for: url)
        }
        await transport.waitUntilStarted(count: 1)
        await repository.removeAllCachedData()
        await transport.succeed(Data(repeating: 0x01, count: 64))
        _ = try await prePurgeRequest.value
        #expect(await repository.cachedDataCount() == 0)
        #expect(await repository.cachedDataByteCount() == 0)

        let postPurgeRequest = Task {
            try await repository.data(for: url)
        }
        await transport.waitUntilStarted(count: 2)
        await transport.succeed(Data(repeating: 0x02, count: 64))
        _ = try await postPurgeRequest.value
        #expect(await repository.cachedDataCount() == 1)
        #expect(await repository.cachedDataByteCount() == 64)
    }

    @Test("A decoded request completing after purge cannot refill the cache")
    func decodedInFlightCompletionDoesNotRefillPurgedCache() async throws {
        let transport = CompletingRemoteImageTransport()
        let decodeProbe = LockedDecodeProbe()
        let decodedImage = NexusDecodedStillImageBox(
            try testCGImage(width: 16, height: 16)
        )
        let repository = NexusRemoteDecodedImageRepository(
            maximumCacheBytes: 4_096,
            dataLoader: { url in try await transport.load(url) },
            decoder: { _, _ in
                decodeProbe.record()
                return decodedImage
            }
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/decode-purge-race.jpg"
        ))

        let prePurgeRequest = Task {
            try await repository.image(
                for: url,
                maximumPixelDimension: 128
            )
        }
        await transport.waitUntilStarted(count: 1)
        await repository.removeAllCachedImages()
        await transport.succeed(Data([0x01]))
        _ = try await prePurgeRequest.value
        #expect(decodeProbe.count == 1)
        #expect(await repository.cachedImageCount() == 0)
        #expect(await repository.cachedByteCount() == 0)

        let postPurgeRequest = Task {
            try await repository.image(
                for: url,
                maximumPixelDimension: 128
            )
        }
        await transport.waitUntilStarted(count: 2)
        await transport.succeed(Data([0x02]))
        _ = try await postPurgeRequest.value
        #expect(decodeProbe.count == 2)
        #expect(await repository.cachedImageCount() == 1)
        #expect(
            await repository.cachedByteCount()
                == decodedImage.decodedByteCost
        )
    }

    @Test("Decoded cache evicts the least-recently-used entry within its cap")
    func decodedImageCacheEviction() async throws {
        let decodeProbe = LockedDecodeProbe()
        let decodedImage = NexusDecodedStillImageBox(
            try testCGImage(width: 16, height: 16)
        )
        let repository = NexusRemoteDecodedImageRepository(
            maximumCacheBytes: decodedImage.decodedByteCost * 2 + 1,
            dataLoader: { _ in Data([0x01]) },
            decoder: { _, _ in
                decodeProbe.record()
                return decodedImage
            }
        )
        let firstURL = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/first.jpg"
        ))
        let secondURL = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/second.jpg"
        ))
        let thirdURL = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/third.jpg"
        ))

        _ = try await repository.image(
            for: firstURL,
            maximumPixelDimension: 128
        )
        _ = try await repository.image(
            for: secondURL,
            maximumPixelDimension: 128
        )
        // Touch the first entry so inserting the third must evict the second.
        _ = try await repository.image(
            for: firstURL,
            maximumPixelDimension: 128
        )
        _ = try await repository.image(
            for: thirdURL,
            maximumPixelDimension: 128
        )
        #expect(decodeProbe.count == 3)
        _ = try await repository.image(
            for: firstURL,
            maximumPixelDimension: 128
        )
        #expect(decodeProbe.count == 3)
        _ = try await repository.image(
            for: secondURL,
            maximumPixelDimension: 128
        )

        #expect(decodeProbe.count == 4)
        #expect(await repository.cachedImageCount() == 2)
        #expect(
            await repository.cachedByteCount()
                <= decodedImage.decodedByteCost * 2 + 1
        )
    }
}

private actor ControlledRemoteImageTransport {
    private struct Pending {
        let url: URL
        let continuation: CheckedContinuation<Data, any Error>
    }

    private var pending: [UUID: Pending] = [:]
    private(set) var startedURLs: Set<URL> = []
    private(set) var startedCount = 0
    private(set) var cancelledCount = 0

    func load(_ url: URL) async throws -> Data {
        let id = UUID()
        startedCount += 1
        startedURLs.insert(url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Data, any Error>) in
                if Task.isCancelled {
                    cancelledCount += 1
                    continuation.resume(throwing: CancellationError())
                } else {
                    pending[id] = Pending(
                        url: url,
                        continuation: continuation
                    )
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let value = pending.removeValue(forKey: id) else { return }
        _ = value.url
        cancelledCount += 1
        value.continuation.resume(throwing: CancellationError())
    }
}

private actor CompletingRemoteImageTransport {
    private struct StartWaiter {
        let count: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private var continuations: [
        CheckedContinuation<Data, any Error>
    ] = []
    private var startWaiters: [StartWaiter] = []
    private(set) var startedCount = 0

    func load(_ url: URL) async throws -> Data {
        _ = url
        startedCount += 1
        let ready = startWaiters.filter { $0.count <= startedCount }
        startWaiters.removeAll { $0.count <= startedCount }
        for waiter in ready { waiter.continuation.resume() }
        return try await withCheckedThrowingContinuation {
            continuations.append($0)
        }
    }

    func waitUntilStarted(count: Int) async {
        if startedCount >= count { return }
        await withCheckedContinuation {
            startWaiters.append(StartWaiter(
                count: count,
                continuation: $0
            ))
        }
    }

    func succeed(_ data: Data) {
        let current = continuations
        continuations.removeAll()
        for continuation in current {
            continuation.resume(returning: data)
        }
    }
}

private final class LockedDecodeProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func record() {
        lock.lock()
        value += 1
        lock.unlock()
    }
}

private final class BlockingStillImageDecoder: @unchecked Sendable {
    private let image: NexusDecodedStillImageBox
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var started = 0

    init(image: NexusDecodedStillImageBox) {
        self.image = image
    }

    var startedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    func decode() -> NexusDecodedStillImageBox {
        lock.lock()
        started += 1
        lock.unlock()
        semaphore.wait()
        return image
    }

    func release() {
        semaphore.signal()
    }
}

private actor AdmissionRaceProbe {
    private let watchedID: UUID
    private var paused = false
    private var continuation: CheckedContinuation<Void, Never>?

    init(watchedID: UUID) {
        self.watchedID = watchedID
    }

    var isPaused: Bool { paused }

    func pauseIfWatched(_ id: UUID) async {
        guard id == watchedID else { return }
        paused = true
        await withCheckedContinuation {
            (continuation: CheckedContinuation<Void, Never>) in
            self.continuation = continuation
        }
        paused = false
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

private func requireCancellation(
    _ task: Task<Data, any Error>,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    do {
        _ = try await task.value
        Issue.record(
            "Expected cancellation",
            sourceLocation: sourceLocation
        )
    } catch is CancellationError {
        return
    } catch {
        Issue.record(
            "Expected CancellationError, received \(error)",
            sourceLocation: sourceLocation
        )
    }
}

private func requireDecodedImageCancellation(
    _ task: Task<NexusDecodedStillImageBox, any Error>,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    do {
        _ = try await task.value
        Issue.record(
            "Expected cancellation",
            sourceLocation: sourceLocation
        )
    } catch is CancellationError {
        return
    } catch {
        Issue.record(
            "Expected CancellationError, received \(error)",
            sourceLocation: sourceLocation
        )
    }
}

private func requireVoidCancellation(
    _ task: Task<Void, any Error>,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    do {
        try await task.value
        Issue.record(
            "Expected cancellation",
            sourceLocation: sourceLocation
        )
    } catch is CancellationError {
        return
    } catch {
        Issue.record(
            "Expected CancellationError, received \(error)",
            sourceLocation: sourceLocation
        )
    }
}

private func eventually(
    attempts: Int = 10_000,
    _ condition: @escaping @Sendable () async -> Bool
) async -> Bool {
    for _ in 0..<attempts {
        if await condition() { return true }
        await Task.yield()
    }
    return false
}

private enum RemoteImageTestError: Error {
    case imageCreationFailed
    case imageEncodingFailed
}

private func testCGImage(width: Int, height: Int) throws -> CGImage {
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw RemoteImageTestError.imageCreationFailed
    }
    context.setFillColor(
        CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    )
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else {
        throw RemoteImageTestError.imageCreationFailed
    }
    return image
}

private func encodedTestImage(width: Int, height: Int) throws -> Data {
    let image = try testCGImage(width: width, height: height)
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        "public.png" as CFString,
        1,
        nil
    ) else {
        throw RemoteImageTestError.imageEncodingFailed
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw RemoteImageTestError.imageEncodingFailed
    }
    return data as Data
}
