import Foundation
import NexusCore
import NexusNetworking
import Observation

public enum CallHistoryDirection: String, Sendable {
    case incoming
    case outgoing
}

public enum CallHistoryMedia: String, Sendable {
    case audio
    case video
}

public struct CallHistoryRecord: Identifiable, Equatable, Sendable {
    public var id: CallID { callID }
    public let callID: CallID
    public let peerID: CallUserID
    public let peerName: String
    public let peerAvatarURL: URL?
    public let direction: CallHistoryDirection
    public let media: CallHistoryMedia
    public let status: String
    public let startedAt: Date?
    public let durationSeconds: Int?

    public init(
        callID: CallID,
        peerID: CallUserID,
        peerName: String,
        peerAvatarURL: URL?,
        direction: CallHistoryDirection,
        media: CallHistoryMedia,
        status: String,
        startedAt: Date?,
        durationSeconds: Int?
    ) {
        self.callID = callID
        self.peerID = peerID
        self.peerName = peerName
        self.peerAvatarURL = peerAvatarURL
        self.direction = direction
        self.media = media
        self.status = status
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
    }

    public var isMissed: Bool {
        ["missed", "declined", "canceled", "cancelled", "timeout"]
            .contains(status.lowercased())
    }
}

public protocol CallHistoryServing: Sendable {
    func history(limit: Int) async throws -> [CallHistoryRecord]
    func clearHistory() async throws
}

public actor LiveCallHistoryService: CallHistoryServing {
    private let client: any NexusHTTPClient
    private let decoder: CallHistoryWireDecoder

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = URL(string: "https://api.nexus-corp.ru")
    ) {
        self.client = client
        decoder = CallHistoryWireDecoder(mediaBaseURL: mediaBaseURL)
    }

    public func history(limit: Int = 50) async throws -> [CallHistoryRecord] {
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/calls/history",
                query: [
                    URLQueryItem(
                        name: "limit",
                        value: String(max(1, min(limit, 100)))
                    ),
                ]
            )
        )
        try response.requireSuccess()
        return try decoder.decode(response.body)
    }

    public func clearHistory() async throws {
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/calls/history",
                allowsAuthenticationRetry: true,
                timeout: .seconds(20)
            )
        )
        try response.requireSuccess()
    }
}

struct CallHistoryWireDecoder: Sendable {
    let mediaBaseURL: URL?

    func decode(_ data: Data) throws -> [CallHistoryRecord] {
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) }
        catch { throw NexusError.decoding }
        guard let rows = extractRows(root) else { throw NexusError.decoding }
        let records = rows.compactMap(record)
        guard rows.isEmpty || !records.isEmpty else { throw NexusError.decoding }
        return records
    }

    private func extractRows(_ value: Any, depth: Int = 0) -> [[String: Any]]? {
        guard depth < 4 else { return nil }
        if let rows = value as? [[String: Any]] { return rows }
        guard let object = value as? [String: Any] else { return nil }
        for key in ["calls", "history", "items", "results"] {
            if let rows = object[key] as? [[String: Any]] { return rows }
        }
        if let nested = object["data"] {
            return extractRows(nested, depth: depth + 1)
        }
        return nil
    }

    private func record(_ object: [String: Any]) -> CallHistoryRecord? {
        guard let id = text(object["call_id"] ?? object["id"]),
              let callID = try? CallID(id),
              let peer = text(object["peer_id"]),
              let peerID = try? CallUserID(peer)
        else { return nil }
        let incoming = text(object["direction"])?.lowercased() == "incoming"
        let peerName = firstText(object, keys: [
            "peer_display_name", "peer_name",
            incoming ? "from_display_name" : "to_display_name",
            incoming ? "caller_name" : "callee_name",
        ]) ?? "Пользователь"
        return CallHistoryRecord(
            callID: callID,
            peerID: peerID,
            peerName: peerName,
            peerAvatarURL: url(firstText(object, keys: [
                "peer_avatar_url",
                incoming ? "from_avatar_url" : "to_avatar_url",
            ])),
            direction: incoming ? .incoming : .outgoing,
            media: text(object["call_type"])?.lowercased() == "video"
                ? .video : .audio,
            status: text(object["status"]) ?? "initiated",
            startedAt: date(object["started_at"] ?? object["created_at"]),
            durationSeconds: integer(object["duration_seconds"])
        )
    }

    private func firstText(
        _ object: [String: Any],
        keys: [String]
    ) -> String? {
        for key in keys {
            if let value = text(object[key]), !value.isEmpty { return value }
        }
        return nil
    }

    private func text(_ value: Any?) -> String? {
        if let value = value as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private func integer(_ value: Any?) -> Int? {
        if let value = value as? NSNumber { return max(0, value.intValue) }
        return text(value).flatMap(Int.init).map { max(0, $0) }
    }

    private func date(_ value: Any?) -> Date? {
        if let value = value as? NSNumber {
            let raw = value.doubleValue
            return Date(timeIntervalSince1970: raw > 10_000_000_000 ? raw / 1_000 : raw)
        }
        guard let value = text(value) else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func url(_ value: String?) -> URL? {
        guard let value else { return nil }
        if let absolute = URL(string: value),
           ["https", "http"].contains(absolute.scheme?.lowercased())
        {
            if absolute.scheme?.lowercased() == "https" { return absolute }
            var components = URLComponents(url: absolute, resolvingAgainstBaseURL: false)
            components?.scheme = "https"
            return components?.url
        }
        guard let mediaBaseURL,
              var origin = URLComponents(
                  url: mediaBaseURL,
                  resolvingAgainstBaseURL: false
              ),
              origin.scheme != nil,
              origin.host != nil
        else { return nil }
        origin.path = ""
        origin.query = nil
        origin.fragment = nil
        guard let originURL = origin.url else { return nil }

        // Treat backend values as paths on the API origin, never as a
        // scheme-relative authority. URL(string:relativeTo:) preserves existing
        // percent encoding and signed query parameters instead of encoding them
        // as literal path characters.
        let path = "/" + String(value.drop(while: { $0 == "/" }))
        return URL(string: path, relativeTo: originURL)?.absoluteURL
    }
}

@MainActor
@Observable
public final class CallHistoryStore {
    public enum Filter: String, CaseIterable, Identifiable, Sendable {
        case all
        case missed
        public var id: Self { self }
        public var title: String { self == .all ? "Все" : "Пропущенные" }
    }

    public private(set) var records: [CallHistoryRecord] = []
    public private(set) var isLoading = false
    public private(set) var isClearing = false
    public private(set) var errorMessage: String?
    public var filter: Filter = .all
    private let service: any CallHistoryServing
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()

    public init(service: any CallHistoryServing) { self.service = service }

    deinit { task?.cancel() }

    public var visibleRecords: [CallHistoryRecord] {
        filter == .all ? records : records.filter(\.isMissed)
    }

    public func start() {
        guard records.isEmpty, task == nil else { return }
        refresh()
    }

    public func refresh() {
        task?.cancel()
        let operationID = UUID()
        generation = operationID
        isLoading = true
        isClearing = false
        errorMessage = nil
        task = Task { [weak self, service] in
            defer {
                if let self, self.generation == operationID {
                    self.isLoading = false
                    self.task = nil
                }
            }
            do {
                let values = try await service.history(limit: 50)
                guard !Task.isCancelled, let self,
                      self.generation == operationID
                else { return }
                self.records = values
            } catch {
                guard !Task.isCancelled, let self,
                      self.generation == operationID
                else { return }
                self.errorMessage = "Не удалось загрузить историю звонков"
            }
        }
    }

    public func clear() {
        guard !isClearing, !records.isEmpty else { return }
        task?.cancel()
        let operationID = UUID()
        generation = operationID
        isLoading = false
        isClearing = true
        errorMessage = nil
        task = Task { [weak self, service] in
            defer {
                if let self, self.generation == operationID {
                    self.isClearing = false
                    self.task = nil
                }
            }
            do {
                try await service.clearHistory()
                guard !Task.isCancelled, let self,
                      self.generation == operationID
                else { return }
                self.records = []
            } catch {
                guard !Task.isCancelled, self?.generation == operationID
                else { return }
                self?.errorMessage = "Не удалось очистить историю звонков"
            }
        }
    }

    public func waitForCurrentOperation() async { await task?.value }

    public func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        isLoading = false
        isClearing = false
    }

    public func beginCancellationBarrier() -> Task<Void, Never> {
        let task = task
        cancel()
        return Task { await task?.value }
    }
}
