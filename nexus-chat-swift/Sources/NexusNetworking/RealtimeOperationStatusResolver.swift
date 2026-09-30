import Foundation
import NexusCore
import NexusDomain

public enum RealtimeOperationLookupResult: Equatable, Sendable {
    case notFound
    case pending
    case resolved(RealtimeOperationAcknowledgement)
}

public protocol RealtimeOperationStatusResolving: Sendable {
    func resolve(
        operationID: String,
        expectedAccountID: AccountID
    ) async throws -> RealtimeOperationLookupResult
}

/// REST fallback for a durable WebSocket operation whose ACK was lost.
///
/// The lookup is explicitly account-bound and never treats a 404 as evidence
/// about another account's operation namespace.
public struct LiveRealtimeOperationStatusResolver:
    RealtimeOperationStatusResolving, Sendable
{
    private let client: any NexusHTTPClient

    public init(client: any NexusHTTPClient) {
        self.client = client
    }

    public func resolve(
        operationID: String,
        expectedAccountID: AccountID
    ) async throws -> RealtimeOperationLookupResult {
        guard NexusAccountIdentifierPolicy.isValid(
            expectedAccountID.rawValue
        ), RealtimeWireValue.isSafeString(
            operationID,
            maximumBytes: RealtimeProtocolLimits.maximumOperationIDBytes
        ) else {
            throw NexusError.invalidInput(
                field: "operation_id",
                message: "Некорректный идентификатор операции"
            )
        }

        let response = try await client.send(APIRequest(
            method: .get,
            path: "/ws/operation-status",
            query: [URLQueryItem(name: "operation_id", value: operationID)],
            expectedAccountID: expectedAccountID
        ))
        if response.statusCode == 404 { return .notFound }
        try response.requireSuccess()
        guard !response.body.isEmpty,
              response.body.count
                <= RealtimeProtocolLimits.maximumFrameBytes,
              let root = try? JSONSerialization.jsonObject(
                  with: response.body
              ) as? [String: Any],
              RealtimeWireValue.safeString(
                  root["operation_id"],
                  maximumBytes:
                      RealtimeProtocolLimits.maximumOperationIDBytes
              ) == operationID,
              let operation = RealtimeWireValue.safeString(
                  root["operation"],
                  maximumBytes: RealtimeProtocolLimits.maximumEventNameBytes,
                  normalized: true
              ),
              let status = RealtimeWireValue.safeString(
                  root["status"],
                  maximumBytes: 32,
                  normalized: true
              )
        else { throw NexusError.decoding }

        if let acknowledgement = RealtimeOperationAcknowledgement.parse(
            frame: response.body
        ) {
            guard acknowledgement.operationID == operationID,
                  acknowledgement.operation.rawValue == operation
            else { throw NexusError.decoding }
            return .resolved(acknowledgement)
        }
        guard status == "pending" || status == "processing" else {
            throw NexusError.decoding
        }
        return .pending
    }
}
