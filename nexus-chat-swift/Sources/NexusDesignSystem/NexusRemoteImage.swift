import Foundation
import ImageIO
import NexusNetworking
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A small `AsyncImage`-compatible phase that is backed by the same hardened
/// URLSession configuration as the rest of Nexus. This matters in Simulator:
/// Happ exposes a local HTTP proxy while its packet-tunnel DNS is unavailable
/// to Network.framework. Physical devices continue to use the direct stack.
public enum NexusRemoteImagePhase {
    case empty
    case success(Image)
    case failure(any Error)
}

public struct NexusRemoteImage<Content: View>: View {
    @Environment(\.displayScale) private var displayScale
    @StateObject private var loader = NexusRemoteImageLoader()

    private let url: URL?
    private let transaction: Transaction
    private let targetSize: CGSize?
    private let content: (NexusRemoteImagePhase) -> Content

    public init(
        url: URL?,
        transaction: Transaction = Transaction(),
        targetSize: CGSize? = nil,
        @ViewBuilder content: @escaping (NexusRemoteImagePhase) -> Content
    ) {
        self.url = url
        self.transaction = transaction
        self.targetSize = targetSize
        self.content = content
    }

    public var body: some View {
        let maximumPixelDimension =
            NexusRemoteImageDecodeSizing.maximumPixelDimension(
                targetSize: targetSize,
                displayScale: displayScale
            )
        content(loader.phase)
            .transaction { current in current = transaction }
            .task(id: NexusRemoteImageLoadIdentity(
                url: url,
                maximumPixelDimension: maximumPixelDimension,
                displayScale: displayScale
            )) {
                await loader.load(
                    url,
                    maximumPixelDimension: maximumPixelDimension,
                    displayScale: displayScale
                )
            }
            .onDisappear { loader.unload() }
    }
}

/// Keeps a view task tied to both the resource and its rendered pixel budget.
/// Internal visibility lets deterministic tests prove that a layout-size change
/// restarts decoding instead of reusing an undersized or legacy 2048 px task.
struct NexusRemoteImageLoadIdentity: Hashable {
    let url: URL?
    let maximumPixelDimension: Int
    let displayScale: CGFloat
}

#if canImport(UIKit)
public enum NexusRemoteAnimatedImagePlaceholderPhase: Sendable {
    case loading
    case failure
}

/// Memory-only animated-image renderer for direct provider GIFs. Network
/// admission and byte caching are shared with `NexusRemoteImage`; the decoded
/// frame set is bounded and never written to a persistent URL cache.
public struct NexusRemoteAnimatedImage<Placeholder: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var loader = NexusRemoteAnimatedImageLoader()

    private let url: URL?
    private let contentMode: ContentMode
    private let placeholder:
        (NexusRemoteAnimatedImagePlaceholderPhase) -> Placeholder

    public init(
        url: URL?,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: @escaping (
            NexusRemoteAnimatedImagePlaceholderPhase
        ) -> Placeholder
    ) {
        self.url = url
        self.contentMode = contentMode
        self.placeholder = placeholder
    }

    public var body: some View {
        Group {
            if let image = loader.image {
                NexusAnimatedUIImageView(
                    image: image,
                    contentMode: contentMode,
                    reduceMotion: reduceMotion
                )
            } else if loader.didFail {
                placeholder(.failure)
            } else {
                placeholder(.loading)
            }
        }
        .task(id: url) { await loader.load(url) }
        .onDisappear { loader.unload() }
    }
}

@MainActor
private final class NexusRemoteAnimatedImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var didFail = false
    /// A permit is retained for the lifetime of the decoded frame set, not
    /// merely while ImageIO is running. Otherwise several completed loaders
    /// can each retain the per-image ceiling and defeat the process bound.
    private var residentPermitID: UUID?
    private var activeGeneration: UUID?

    init() {
        _ = NexusRemoteImageMemoryWarningObserver.shared
    }

    func load(_ url: URL?) async {
        let generation = UUID()
        activeGeneration = generation
        let previousPermitID = residentPermitID
        residentPermitID = nil
        image = nil
        didFail = false
        if let previousPermitID {
            await NexusAnimatedImageDecodeGate.shared.release(
                previousPermitID
            )
        }
        guard activeGeneration == generation, let url else { return }
        let permitID = UUID()
        do {
            // Admission precedes the encoded download. Waiting loaders then
            // retain neither a decoded frame set nor a private 25 MiB `Data`
            // while the two resident permits are occupied.
            try await NexusAnimatedImageDecodeGate.shared.acquire(permitID)
            do {
                guard activeGeneration == generation else {
                    throw CancellationError()
                }
                let data = try await NexusRemoteImageRepository.shared.data(
                    for: url
                )
                try Task.checkCancellation()
                guard activeGeneration == generation else {
                    throw CancellationError()
                }
                let decoding = Task.detached(priority: .userInitiated) {
                    try NexusBoundedAnimatedImageDecoder.decode(data)
                }
                let box: NexusDecodedAnimatedImageBox
                do {
                    box = try await withTaskCancellationHandler {
                        try await decoding.value
                    } onCancel: {
                        decoding.cancel()
                    }
                } catch {
                    decoding.cancel()
                    throw error
                }
                // Ownership transfers to `residentPermitID` only after this
                // cancellation point. Until then every exit must release the
                // acquired process permit.
                try Task.checkCancellation()
                guard activeGeneration == generation else {
                    throw CancellationError()
                }
                residentPermitID = permitID
                image = box.image
            } catch {
                await NexusAnimatedImageDecodeGate.shared.release(permitID)
                throw error
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, activeGeneration == generation
            else { return }
            didFail = true
        }
    }

    /// SwiftUI lazy containers may retain offscreen StateObjects. Visibility,
    /// not deallocation, is therefore the ownership boundary for a decoded
    /// animated frame set.
    func unload() {
        activeGeneration = nil
        let permitID = residentPermitID
        residentPermitID = nil
        image = nil
        didFail = false
        guard let permitID else { return }
        Task {
            await NexusAnimatedImageDecodeGate.shared.release(permitID)
        }
    }

    deinit {
        guard let residentPermitID else { return }
        Task {
            await NexusAnimatedImageDecodeGate.shared.release(
                residentPermitID
            )
        }
    }
}

private struct NexusAnimatedUIImageView: UIViewRepresentable {
    let image: UIImage
    let contentMode: ContentMode
    let reduceMotion: Bool

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.clipsToBounds = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        view.contentMode = contentMode == .fit
            ? .scaleAspectFit : .scaleAspectFill
        view.image = reduceMotion ? image.images?.first ?? image : image
        if reduceMotion {
            view.stopAnimating()
        } else {
            view.startAnimating()
        }
    }

    static func dismantleUIView(_ view: UIImageView, coordinator: Void) {
        view.stopAnimating()
        view.image = nil
    }
}

private final class NexusDecodedAnimatedImageBox: @unchecked Sendable {
    let image: UIImage

    init(_ image: UIImage) { self.image = image }
}

/// A process-wide resident-image bound prevents several visible or retained
/// message bubbles from each consuming the per-image decoded-frame ceiling at
/// the same time. A loader holds its permit until its `UIImage` is discarded.
/// Waiting requests are cancellation-aware, and a cancelled view never leaves
/// a detached decoder running without ownership.
private actor NexusAnimatedImageDecodeGate {
    static let shared = NexusAnimatedImageDecodeGate(maximumConcurrent: 2)

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let maximumConcurrent: Int
    private var granted: Set<UUID> = []
    private var waiters: [Waiter] = []
    private var cancelledBeforeRegistration: Set<UUID> = []

    init(maximumConcurrent: Int) {
        self.maximumConcurrent = max(1, maximumConcurrent)
    }

    func acquire(_ id: UUID) async throws {
        try Task.checkCancellation()
        if granted.count < maximumConcurrent {
            granted.insert(id)
        } else {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<Void, any Error>) in
                    if cancelledBeforeRegistration.remove(id) != nil {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        waiters.append(Waiter(
                            id: id,
                            continuation: continuation
                        ))
                    }
                }
            } onCancel: {
                Task { await self.cancel(id) }
            }
        }
        do {
            try Task.checkCancellation()
        } catch {
            release(id)
            throw error
        }
    }

    func release(_ id: UUID) {
        guard granted.remove(id) != nil else { return }
        while !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            if cancelledBeforeRegistration.remove(waiter.id) != nil {
                waiter.continuation.resume(throwing: CancellationError())
                continue
            }
            // Transfer the existing permit directly to the next waiter.
            granted.insert(waiter.id)
            waiter.continuation.resume()
            return
        }
    }

    private func cancel(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            let waiter = waiters.remove(at: index)
            waiter.continuation.resume(throwing: CancellationError())
        } else if !granted.contains(id) {
            cancelledBeforeRegistration.insert(id)
        }
    }
}

private enum NexusBoundedAnimatedImageDecoder {
    private static let maximumFrames = 180
    private static let maximumDimension = 4_096
    // Roughly 32 MiB of RGBA frames per image. The process-wide two-permit
    // lifetime gate therefore caps retained decoded frames near 64 MiB before
    // encoded bytes and framework overhead.
    private static let maximumDecodedPixels = 8_000_000
    private static let defaultFrameDuration = 0.1

    static func decode(_ data: Data) throws -> NexusDecodedAnimatedImageBox {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) else { throw NexusRemoteImageError.invalidImage }
        let count = CGImageSourceGetCount(source)
        guard count > 0, count <= maximumFrames else {
            throw NexusRemoteImageError.imageTooLarge
        }

        var frames: [UIImage] = []
        frames.reserveCapacity(count)
        var duration = 0.0
        var decodedPixels = 0
        for index in 0..<count {
            try Task.checkCancellation()
            let properties = CGImageSourceCopyPropertiesAtIndex(
                source,
                index,
                nil
            ) as? [CFString: Any]
            guard let width = integer(properties?[kCGImagePropertyPixelWidth]),
                  let height = integer(properties?[kCGImagePropertyPixelHeight]),
                  width > 0, height > 0,
                  width <= maximumDimension, height <= maximumDimension,
                  width <= Int.max / height
            else { throw NexusRemoteImageError.invalidImage }
            let pixels = width * height
            guard decodedPixels <= maximumDecodedPixels - pixels else {
                throw NexusRemoteImageError.imageTooLarge
            }
            decodedPixels += pixels
            guard let frame = CGImageSourceCreateImageAtIndex(
                source,
                index,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            ) else { throw NexusRemoteImageError.invalidImage }
            frames.append(UIImage(cgImage: frame))
            duration += frameDuration(properties)
        }

        guard let first = frames.first else {
            throw NexusRemoteImageError.invalidImage
        }
        if frames.count == 1 {
            return NexusDecodedAnimatedImageBox(first)
        }
        let boundedDuration = max(
            defaultFrameDuration,
            min(duration, Double(frames.count) * 10)
        )
        guard let animated = UIImage.animatedImage(
            with: frames,
            duration: boundedDuration
        ) else { throw NexusRemoteImageError.invalidImage }
        return NexusDecodedAnimatedImageBox(animated)
    }

    private static func integer(_ value: Any?) -> Int? {
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? Int { return value }
        return nil
    }

    private static func frameDuration(
        _ properties: [CFString: Any]?
    ) -> Double {
        guard let gif = properties?[kCGImagePropertyGIFDictionary]
                as? [CFString: Any]
        else { return defaultFrameDuration }
        let raw = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?
            .doubleValue
            ?? (gif[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue
            ?? defaultFrameDuration
        guard raw.isFinite else { return defaultFrameDuration }
        // Very small delays are commonly encoder placeholders and can consume
        // excessive CPU if honored literally.
        return max(0.02, min(raw, 10))
    }
}
#endif

@MainActor
private final class NexusRemoteImageLoader: ObservableObject {
    @Published private(set) var phase: NexusRemoteImagePhase = .empty
    private var activeGeneration: UUID?

    init() {
        #if canImport(UIKit)
        _ = NexusRemoteImageMemoryWarningObserver.shared
        #endif
    }

    func load(
        _ url: URL?,
        maximumPixelDimension: Int,
        displayScale: CGFloat
    ) async {
        let generation = UUID()
        activeGeneration = generation
        phase = .empty
        guard let url else { return }

        do {
            let decoded = try await NexusRemoteDecodedImageRepository.shared
                .image(
                    for: url,
                    maximumPixelDimension: maximumPixelDimension
                )
            try Task.checkCancellation()
            guard activeGeneration == generation else {
                throw CancellationError()
            }
            #if canImport(UIKit)
            phase = .success(Image(uiImage: UIImage(
                cgImage: decoded.image,
                scale: max(1, displayScale),
                orientation: .up
            )))
            #elseif canImport(AppKit)
            let scale = max(1, displayScale)
            phase = .success(Image(nsImage: NSImage(
                cgImage: decoded.image,
                size: NSSize(
                    width: CGFloat(decoded.image.width) / scale,
                    height: CGFloat(decoded.image.height) / scale
                )
            )))
            #else
            throw NexusRemoteImageError.unsupportedPlatform
            #endif
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, activeGeneration == generation
            else { return }
            phase = .failure(error)
        }
    }

    func unload() {
        activeGeneration = nil
        phase = .empty
    }
}

enum NexusRemoteImageDecodeSizing {
    static let legacyMaximumPixelDimension = 2_048

    /// Groups nearby presentation sizes so avatars shared by several surfaces
    /// reuse one decoded bitmap without ever decoding below the requested size.
    static func maximumPixelDimension(
        targetSize: CGSize?,
        displayScale: CGFloat
    ) -> Int {
        guard let targetSize,
              targetSize.width.isFinite, targetSize.height.isFinite,
              targetSize.width > 0, targetSize.height > 0,
              displayScale.isFinite, displayScale > 0
        else { return legacyMaximumPixelDimension }

        let requested = max(targetSize.width, targetSize.height) * displayScale
        guard requested.isFinite, requested > 0 else {
            return legacyMaximumPixelDimension
        }
        let bounded = Int(
            min(
                CGFloat(legacyMaximumPixelDimension),
                max(1, requested)
            ).rounded(.up)
        )
        let quantum = bounded <= 512 ? 64 : 128
        let bucketed = ((bounded + quantum - 1) / quantum) * quantum
        return min(legacyMaximumPixelDimension, bucketed)
    }
}

struct NexusRemoteDecodedImageKey: Hashable, Sendable {
    let url: URL
    let maximumPixelDimension: Int
}

final class NexusDecodedStillImageBox: @unchecked Sendable {
    let image: CGImage
    let decodedByteCost: Int

    init(_ image: CGImage) {
        self.image = image
        if image.height > 0,
           image.bytesPerRow <= Int.max / image.height
        {
            decodedByteCost = image.bytesPerRow * image.height
        } else {
            decodedByteCost = Int.max
        }
    }
}

actor NexusRemoteDecodedImageRepository {
    typealias DataLoader = @Sendable (URL) async throws -> Data
    typealias Decoder =
        @Sendable (Data, Int) throws -> NexusDecodedStillImageBox

    static let shared = NexusRemoteDecodedImageRepository()
    private static let sharedDecodeAdmissionGate =
        NexusRemoteImageDownloadAdmissionGate(maximumConcurrentDownloads: 3)

    private struct CacheEntry {
        let image: NexusDecodedStillImageBox
        var access: UInt64
    }

    private struct InFlightRequest {
        let id: UUID
        let cacheGeneration: UInt64
        let task: Task<Void, Never>
        var waiters: [
            UUID: CheckedContinuation<NexusDecodedStillImageBox, any Error>
        ]
    }

    private static let defaultMaximumCacheBytes = 64 * 1_024 * 1_024

    private let maximumCacheBytes: Int
    private let dataLoader: DataLoader
    private let decoder: Decoder
    private let decodeAdmissionGate: NexusRemoteImageDownloadAdmissionGate
    private var cache: [NexusRemoteDecodedImageKey: CacheEntry] = [:]
    private var inFlight: [NexusRemoteDecodedImageKey: InFlightRequest] = [:]
    private var accessCounter: UInt64 = 0
    private var cacheGeneration: UInt64 = 0
    private var cachedBytes = 0

    init(
        maximumCacheBytes: Int =
            NexusRemoteDecodedImageRepository.defaultMaximumCacheBytes,
        dataLoader: DataLoader? = nil,
        decoder: Decoder? = nil,
        decodeAdmissionGate: NexusRemoteImageDownloadAdmissionGate? = nil
    ) {
        self.maximumCacheBytes = max(1, maximumCacheBytes)
        self.dataLoader = dataLoader ?? { url in
            try await NexusRemoteImageRepository.shared.data(for: url)
        }
        self.decoder = decoder ?? { data, maximumPixelDimension in
            try NexusBoundedStillImageDecoder.decode(
                data,
                maximumPixelDimension: maximumPixelDimension
            )
        }
        self.decodeAdmissionGate = decodeAdmissionGate
            ?? NexusRemoteDecodedImageRepository.sharedDecodeAdmissionGate
    }

    func image(
        for url: URL,
        maximumPixelDimension: Int
    ) async throws -> NexusDecodedStillImageBox {
        try Task.checkCancellation()
        let key = NexusRemoteDecodedImageKey(
            url: url,
            maximumPixelDimension: max(
                1,
                min(
                    maximumPixelDimension,
                    NexusRemoteImageDecodeSizing.legacyMaximumPixelDimension
                )
            )
        )
        if var entry = cache[key] {
            accessCounter &+= 1
            entry.access = accessCounter
            cache[key] = entry
            return entry.image
        }

        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            let value = try await withCheckedThrowingContinuation {
                (
                    continuation: CheckedContinuation<
                        NexusDecodedStillImageBox,
                        any Error
                    >
                ) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                registerWaiter(continuation, id: waiterID, for: key)
            }
            try Task.checkCancellation()
            return value
        } onCancel: {
            Task {
                await self.cancelWaiter(waiterID, for: key)
            }
        }
    }

    func removeAllCachedImages() {
        cacheGeneration &+= 1
        cache.removeAll(keepingCapacity: false)
        cachedBytes = 0
    }

    func cachedImageCount() -> Int { cache.count }

    func cachedByteCount() -> Int { cachedBytes }

    func inFlightRequestCount() -> Int { inFlight.count }

    func inFlightWaiterCount(
        for url: URL,
        maximumPixelDimension: Int
    ) -> Int {
        inFlight[NexusRemoteDecodedImageKey(
            url: url,
            maximumPixelDimension: maximumPixelDimension
        )]?.waiters.count ?? 0
    }

    private func registerWaiter(
        _ continuation: CheckedContinuation<
            NexusDecodedStillImageBox,
            any Error
        >,
        id waiterID: UUID,
        for key: NexusRemoteDecodedImageKey
    ) {
        if var current = inFlight[key] {
            current.waiters[waiterID] = continuation
            inFlight[key] = current
            return
        }

        let requestID = UUID()
        let requestGeneration = cacheGeneration
        let task = Task { [weak self] in
            guard let self else { return }
            let result: Result<NexusDecodedStillImageBox, any Error>
            do {
                result = .success(try await self.loadImage(for: key))
            } catch {
                result = .failure(error)
            }
            await self.completeRequest(
                id: requestID,
                generation: requestGeneration,
                for: key,
                with: result
            )
        }
        inFlight[key] = InFlightRequest(
            id: requestID,
            cacheGeneration: requestGeneration,
            task: task,
            waiters: [waiterID: continuation]
        )
    }

    private func cancelWaiter(
        _ waiterID: UUID,
        for key: NexusRemoteDecodedImageKey
    ) {
        guard var current = inFlight[key],
              let continuation = current.waiters.removeValue(forKey: waiterID)
        else { return }

        continuation.resume(throwing: CancellationError())
        if current.waiters.isEmpty {
            inFlight.removeValue(forKey: key)
            current.task.cancel()
        } else {
            inFlight[key] = current
        }
    }

    private func completeRequest(
        id requestID: UUID,
        generation: UInt64,
        for key: NexusRemoteDecodedImageKey,
        with result: Result<NexusDecodedStillImageBox, any Error>
    ) {
        guard let current = inFlight[key], current.id == requestID else {
            return
        }
        inFlight.removeValue(forKey: key)
        if case let .success(image) = result,
           generation == cacheGeneration,
           current.cacheGeneration == generation
        {
            insertIntoCache(image, for: key)
        }
        for continuation in current.waiters.values {
            continuation.resume(with: result)
        }
    }

    private func loadImage(
        for key: NexusRemoteDecodedImageKey
    ) async throws -> NexusDecodedStillImageBox {
        let data = try await dataLoader(key.url)
        try Task.checkCancellation()
        let permitID = UUID()
        try await decodeAdmissionGate.acquire(permitID)
        do {
            try Task.checkCancellation()
            let image = try await decodeImage(data, for: key)
            await decodeAdmissionGate.release(permitID)
            return image
        } catch {
            await decodeAdmissionGate.release(permitID)
            throw error
        }
    }

    private func decodeImage(
        _ data: Data,
        for key: NexusRemoteDecodedImageKey
    ) async throws -> NexusDecodedStillImageBox {
        let decoder = decoder
        let decoding = Task.detached(priority: .userInitiated) {
            try decoder(data, key.maximumPixelDimension)
        }
        do {
            let image = try await withTaskCancellationHandler {
                try await decoding.value
            } onCancel: {
                decoding.cancel()
            }
            try Task.checkCancellation()
            return image
        } catch {
            decoding.cancel()
            throw error
        }
    }

    private func insertIntoCache(
        _ image: NexusDecodedStillImageBox,
        for key: NexusRemoteDecodedImageKey
    ) {
        let cost = image.decodedByteCost
        guard cost > 0, cost <= maximumCacheBytes else { return }
        accessCounter &+= 1
        let prior = cache.updateValue(
            CacheEntry(image: image, access: accessCounter),
            forKey: key
        )
        if let prior {
            cachedBytes = max(
                0,
                cachedBytes - prior.image.decodedByteCost
            )
        }
        cachedBytes += cost
        trimCacheIfNeeded()
    }

    private func trimCacheIfNeeded() {
        while cachedBytes > maximumCacheBytes,
              let oldest = cache.min(by: {
                  $0.value.access < $1.value.access
              })
        {
            cache.removeValue(forKey: oldest.key)
            cachedBytes = max(
                0,
                cachedBytes - oldest.value.image.decodedByteCost
            )
        }
    }
}

#if canImport(UIKit)
@MainActor
private final class NexusRemoteImageMemoryWarningObserver {
    static let shared = NexusRemoteImageMemoryWarningObserver()

    private var token: NSObjectProtocol?

    private init() {
        token = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task {
                await NexusRemoteImageRepository.shared
                    .removeAllCachedData()
                await NexusRemoteDecodedImageRepository.shared
                    .removeAllCachedImages()
            }
        }
    }

    // This observer intentionally has process lifetime through `shared`.
    // Keeping the registration alive avoids crossing MainActor isolation from
    // Swift 6's nonisolated deinitializer with a non-Sendable observer token.
}
#endif

private enum NexusRemoteImageError: Error {
    case unsupportedURL
    case invalidResponse
    case imageTooLarge
    case invalidImage
    case unsupportedPlatform
}

enum NexusBoundedStillImageDecoder {
    private static let maximumOriginalDimension = 16_384
    private static let maximumOriginalPixels = 64_000_000
    // A 2048px edge is sufficient for current chat/picker presentation while
    // capping one immediately-decoded RGBA bitmap near 16 MiB instead of 64.
    private static let maximumRenderedDimension =
        NexusRemoteImageDecodeSizing.legacyMaximumPixelDimension

    private static func thumbnail(
        _ data: Data,
        maximumPixelDimension: Int
    ) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), CGImageSourceGetCount(source) > 0,
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any],
        let width = integer(properties[kCGImagePropertyPixelWidth]),
        let height = integer(properties[kCGImagePropertyPixelHeight]),
        width > 0, height > 0,
        width <= maximumOriginalDimension,
        height <= maximumOriginalDimension,
        width <= Int.max / height,
        width * height <= maximumOriginalPixels
        else { throw NexusRemoteImageError.imageTooLarge }

        try Task.checkCancellation()
        let renderedDimension = max(
            1,
            min(maximumPixelDimension, maximumRenderedDimension)
        )
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: renderedDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        ) else { throw NexusRemoteImageError.invalidImage }
        return image
    }

    private static func integer(_ value: Any?) -> Int? {
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? Int { return value }
        return nil
    }

    static func decode(
        _ data: Data,
        maximumPixelDimension: Int
    ) throws -> NexusDecodedStillImageBox {
        NexusDecodedStillImageBox(
            try thumbnail(
                data,
                maximumPixelDimension: maximumPixelDimension
            )
        )
    }
}

actor NexusRemoteImageDownloadAdmissionGate {
    typealias AdmissionHook = @Sendable (UUID) async -> Void

    static let shared = NexusRemoteImageDownloadAdmissionGate(
        maximumConcurrentDownloads: 5
    )

    struct Snapshot: Equatable, Sendable {
        let activeCount: Int
        let waitingCount: Int
    }

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let maximumConcurrentDownloads: Int
    private let admissionHook: AdmissionHook?
    private var active: Set<UUID> = []
    private var waiters: [Waiter] = []

    init(
        maximumConcurrentDownloads: Int = 5,
        admissionHook: AdmissionHook? = nil
    ) {
        self.maximumConcurrentDownloads = max(
            1,
            min(maximumConcurrentDownloads, 16)
        )
        self.admissionHook = admissionHook
    }

    func acquire(_ id: UUID) async throws {
        try Task.checkCancellation()
        if active.count < maximumConcurrentDownloads {
            active.insert(id)
        } else {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<Void, any Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else if active.count < maximumConcurrentDownloads {
                        active.insert(id)
                        continuation.resume()
                    } else {
                        waiters.append(Waiter(
                            id: id,
                            continuation: continuation
                        ))
                    }
                }
            } onCancel: {
                Task { await self.cancel(id) }
            }
        }

        if let admissionHook { await admissionHook(id) }
        do {
            try Task.checkCancellation()
        } catch {
            // A queued waiter can be promoted and resumed just before its
            // cancellation becomes visible. `acquire` owns the permit until it
            // returns successfully, so it must release that promoted slot on
            // every throwing exit instead of relying on the earlier handler.
            release(id)
            throw error
        }
    }

    func release(_ id: UUID) {
        guard active.remove(id) != nil else { return }
        admitNextWaiter()
    }

    func snapshot() -> Snapshot {
        Snapshot(
            activeCount: active.count,
            waitingCount: waiters.count
        )
    }

    private func cancel(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            let waiter = waiters.remove(at: index)
            waiter.continuation.resume(throwing: CancellationError())
            return
        }
        if active.remove(id) != nil {
            admitNextWaiter()
        }
    }

    private func admitNextWaiter() {
        guard active.count < maximumConcurrentDownloads,
              !waiters.isEmpty
        else { return }
        let waiter = waiters.removeFirst()
        active.insert(waiter.id)
        waiter.continuation.resume()
    }
}

actor NexusRemoteImageRepository {
    static let shared = NexusRemoteImageRepository()

    private struct CacheEntry {
        let data: Data
        var access: UInt64
    }

    private struct InFlightRequest {
        let id: UUID
        let cacheGeneration: UInt64
        let task: Task<Void, Never>
        var waiters:
            [UUID: CheckedContinuation<Data, any Error>]
    }

    typealias DataLoader =
        @Sendable (_ url: URL, _ maximumBytes: Int) async throws -> Data

    private static let defaultMaximumImageBytes = 25 * 1_024 * 1_024
    private static let defaultMaximumCacheBytes = 48 * 1_024 * 1_024

    private let maximumImageBytes: Int
    private let maximumCacheBytes: Int
    private let admissionGate: NexusRemoteImageDownloadAdmissionGate
    private let injectedLoader: DataLoader?
    private let nexusSession = NexusURLSessionFactory.liveSession()
    /// External provider media must not inherit cookies or a persistent
    /// URLCache. The bounded actor cache below is memory-only and disappears
    /// with the process, matching the KLIPY handoff restrictions.
    private let klipySession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()
    private var cache: [URL: CacheEntry] = [:]
    private var inFlight: [URL: InFlightRequest] = [:]
    private var accessCounter: UInt64 = 0
    private var cacheGeneration: UInt64 = 0
    private var cachedBytes = 0

    init(
        maximumImageBytes: Int =
            NexusRemoteImageRepository.defaultMaximumImageBytes,
        maximumCacheBytes: Int =
            NexusRemoteImageRepository.defaultMaximumCacheBytes,
        admissionGate: NexusRemoteImageDownloadAdmissionGate = .shared,
        loader: DataLoader? = nil
    ) {
        self.maximumImageBytes = max(1, maximumImageBytes)
        self.maximumCacheBytes = max(1, maximumCacheBytes)
        self.admissionGate = admissionGate
        injectedLoader = loader
    }

    func data(for url: URL) async throws -> Data {
        try Task.checkCancellation()
        if var entry = cache[url] {
            accessCounter &+= 1
            entry.access = accessCounter
            cache[url] = entry
            return entry.data
        }

        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            let value = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Data, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                registerWaiter(
                    continuation,
                    id: waiterID,
                    for: url
                )
            }
            try Task.checkCancellation()
            return value
        } onCancel: {
            Task {
                await self.cancelWaiter(waiterID, for: url)
            }
        }
    }

    func inFlightRequestCount() -> Int {
        inFlight.count
    }

    func inFlightWaiterCount(for url: URL) -> Int {
        inFlight[url]?.waiters.count ?? 0
    }

    func removeAllCachedData() {
        cacheGeneration &+= 1
        cache.removeAll(keepingCapacity: false)
        cachedBytes = 0
    }

    func cachedDataCount() -> Int { cache.count }

    func cachedDataByteCount() -> Int { cachedBytes }

    private func registerWaiter(
        _ continuation: CheckedContinuation<Data, any Error>,
        id waiterID: UUID,
        for url: URL
    ) {
        if var current = inFlight[url] {
            current.waiters[waiterID] = continuation
            inFlight[url] = current
            return
        }

        let requestID = UUID()
        let requestGeneration = cacheGeneration
        let task = Task { [weak self] in
            guard let self else { return }
            let result: Result<Data, any Error>
            do {
                result = .success(try await self.loadAdmittedData(for: url))
            } catch {
                result = .failure(error)
            }
            await self.completeRequest(
                id: requestID,
                generation: requestGeneration,
                for: url,
                with: result
            )
        }
        inFlight[url] = InFlightRequest(
            id: requestID,
            cacheGeneration: requestGeneration,
            task: task,
            waiters: [waiterID: continuation]
        )
    }

    private func cancelWaiter(_ waiterID: UUID, for url: URL) {
        guard var current = inFlight[url],
              let continuation = current.waiters.removeValue(forKey: waiterID)
        else { return }

        continuation.resume(throwing: CancellationError())
        if current.waiters.isEmpty {
            inFlight.removeValue(forKey: url)
            current.task.cancel()
        } else {
            inFlight[url] = current
        }
    }

    private func completeRequest(
        id requestID: UUID,
        generation: UInt64,
        for url: URL,
        with result: Result<Data, any Error>
    ) {
        guard let current = inFlight[url], current.id == requestID else {
            return
        }
        inFlight.removeValue(forKey: url)
        if case let .success(data) = result,
           generation == cacheGeneration,
           current.cacheGeneration == generation
        {
            insertIntoCache(data, for: url)
        }
        for continuation in current.waiters.values {
            continuation.resume(with: result)
        }
    }

    private func loadAdmittedData(for url: URL) async throws -> Data {
        let permitID = UUID()
        try await admissionGate.acquire(permitID)
        do {
            try Task.checkCancellation()
            let data: Data
            if let injectedLoader {
                data = try await injectedLoader(url, maximumImageBytes)
            } else {
                data = try await loadUncachedData(for: url)
            }
            try Task.checkCancellation()
            guard !data.isEmpty else {
                throw NexusRemoteImageError.invalidImage
            }
            guard data.count <= maximumImageBytes else {
                throw NexusRemoteImageError.imageTooLarge
            }
            await admissionGate.release(permitID)
            return data
        } catch {
            await admissionGate.release(permitID)
            throw error
        }
    }

    private func loadUncachedData(for url: URL) async throws -> Data {

        let data: Data
        if url.isFileURL {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values.fileSize, size > maximumImageBytes {
                throw NexusRemoteImageError.imageTooLarge
            }
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } else {
            let isNexus = NexusRemoteResourcePolicy.isAllowed(url)
            let isKlipy = NexusRemoteResourcePolicy.isAllowedKlipyMedia(url)
            guard isNexus || isKlipy else {
                throw NexusRemoteImageError.unsupportedURL
            }
            var request = URLRequest(
                url: url,
                cachePolicy: isKlipy
                    ? .reloadIgnoringLocalCacheData : .returnCacheDataElseLoad,
                timeoutInterval: 30
            )
            request.httpMethod = "GET"
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            request.httpShouldHandleCookies = !isKlipy
            let session = isKlipy ? klipySession : nexusSession
            let limiter = NexusRemoteImageDownloadDelegate(
                maximumBytes: Int64(maximumImageBytes),
                policy: isKlipy ? .klipy : .nexus
            )
            let temporaryURL: URL
            let response: URLResponse
            do {
                (temporaryURL, response) = try await session.download(
                    for: request,
                    delegate: limiter
                )
            } catch {
                if limiter.limitExceeded {
                    throw NexusRemoteImageError.imageTooLarge
                }
                throw error
            }
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let finalURL = http.url,
                  isKlipy
                    ? NexusRemoteResourcePolicy.isAllowedKlipyMedia(finalURL)
                    : NexusRemoteResourcePolicy.isAllowed(finalURL)
            else { throw NexusRemoteImageError.invalidResponse }
            if response.expectedContentLength > Int64(maximumImageBytes) {
                throw NexusRemoteImageError.imageTooLarge
            }
            if limiter.limitExceeded {
                throw NexusRemoteImageError.imageTooLarge
            }
            let values = try temporaryURL.resourceValues(forKeys: [.fileSizeKey])
            guard let byteCount = values.fileSize, byteCount > 0 else {
                throw NexusRemoteImageError.invalidImage
            }
            guard byteCount <= maximumImageBytes else {
                throw NexusRemoteImageError.imageTooLarge
            }
            data = try Data(contentsOf: temporaryURL, options: [.mappedIfSafe])
        }

        guard !data.isEmpty else {
            throw NexusRemoteImageError.invalidImage
        }
        guard data.count <= maximumImageBytes else {
            throw NexusRemoteImageError.imageTooLarge
        }

        return data
    }

    private func insertIntoCache(_ data: Data, for url: URL) {
        accessCounter &+= 1
        let prior = cache.updateValue(
            CacheEntry(data: data, access: accessCounter),
            forKey: url
        )
        if let prior {
            cachedBytes = max(0, cachedBytes - prior.data.count)
        }
        cachedBytes += data.count
        trimCacheIfNeeded()
    }

    private func trimCacheIfNeeded() {
        while cachedBytes > maximumCacheBytes,
              let oldest = cache.min(by: { $0.value.access < $1.value.access })
        {
            cache.removeValue(forKey: oldest.key)
            cachedBytes = max(0, cachedBytes - oldest.value.data.count)
        }
    }
}

private final class NexusRemoteImageDownloadDelegate:
    NSObject, URLSessionDownloadDelegate, @unchecked Sendable
{
    enum Policy: Sendable {
        case nexus
        case klipy
    }

    private let lock = NSLock()
    private let maximumBytes: Int64
    private let policy: Policy
    private var exceeded = false

    init(maximumBytes: Int64, policy: Policy) {
        self.maximumBytes = maximumBytes
        self.policy = policy
    }

    var limitExceeded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exceeded
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        _ = session
        _ = bytesWritten
        _ = totalBytesExpectedToWrite
        lock.lock()
        if totalBytesWritten > maximumBytes { exceeded = true }
        let shouldCancel = exceeded
        lock.unlock()
        if shouldCancel { downloadTask.cancel() }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        _ = session
        _ = downloadTask
        _ = location
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        _ = session
        _ = task
        _ = response
        guard let url = request.url else {
            completionHandler(nil)
            return
        }
        let allowed = switch policy {
        case .nexus: NexusRemoteResourcePolicy.isAllowed(url)
        case .klipy: NexusRemoteResourcePolicy.isAllowedKlipyMedia(url)
        }
        completionHandler(allowed ? request : nil)
    }
}
