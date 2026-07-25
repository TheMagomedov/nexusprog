import Foundation

public protocol NexusClock: Sendable {
    var now: Date { get }
    func sleep(for duration: Duration) async throws
}

public struct SystemNexusClock: NexusClock {
    public init() {}

    public var now: Date { Date() }

    public func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}

public struct FixedNexusClock: NexusClock {
    public let now: Date

    public init(now: Date) {
        self.now = now
    }

    public func sleep(for duration: Duration) async throws {
        _ = duration
        try Task.checkCancellation()
    }
}

