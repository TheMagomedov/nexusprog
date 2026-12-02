import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusSecurity

/// The final ownership check and Rust commit must share one actor turn with no
/// suspension point at which a sign-out or account switch could win the race.
protocol MessagingRecoveryVault: Actor, CredentialVault {
    func messagingCredential() throws -> ActiveCredential?
}

extension InMemoryCredentialVault: MessagingRecoveryVault {
    func messagingCredential() -> ActiveCredential? { activeCredential() }
}

extension KeychainCredentialVault: MessagingRecoveryVault {
    func messagingCredential() throws -> ActiveCredential? { try activeCredential() }
}

private extension MessagingRecoveryVault {
    func ifCurrent<T: Sendable>(_ expected: ActiveCredential, perform: @Sendable () throws -> T) throws -> T {
        try Task.checkCancellation()
        guard let current = try messagingCredential(),
              current.accountID == expected.accountID,
              current.tokenPair.accessToken.utf8.elementsEqual(expected.tokenPair.accessToken.utf8),
              current.tokenPair.refreshToken.utf8.elementsEqual(expected.tokenPair.refreshToken.utf8) else {
            throw NexusError.cancelled
        }
        return try perform()
    }
}

enum MessagingOperationResult: Equatable, Sendable {
    case noEligibleAttempt, awaitingReconciliation, rejectedForOperation, accepted
}

/// Reconcile a durable WS send after its outcome became unknown. Both GETs
/// use the same credential vault and the actual account-scoped HTTP pipeline.
struct MessagingOperationRecovery: Sendable {
    let store: MessagingStoreBridge
    private let vault: any MessagingRecoveryVault
    private let client: LiveAPIClient

    init(store: MessagingStoreBridge, vault: any MessagingRecoveryVault, environment: AppEnvironment,
         session: URLSession = NexusURLSessionFactory.liveSession()) {
        self.store = store
        self.vault = vault
        self.client = LiveAPIClient(environment: environment, session: session, vault: vault)
    }

    struct RecoveredRow: Sendable {
        let messageKey: String
        let result: MessagingOperationResult
    }

    /// Start with a nil cursor on open or foreground. Each call inspects at
    /// most limit local rows and performs only the eligible account's GETs.
    func resumePage(afterKey: String? = nil, limit: Int = 32) async throws
        -> (results: [RecoveredRow], nextKey: String?) {
        let page = try await store.recoveryPage(afterKey: afterKey, limit: limit)
        var results: [RecoveredRow] = []
        for candidate in page.candidates {
            let result = try await reconcile(scope: candidate.scope, messageKey: candidate.messageKey)
            results.append(RecoveredRow(messageKey: candidate.messageKey, result: result))
        }
        return (results, page.nextKey)
    }

    func reconcile(scope: MessagingStoreScope, messageKey: String) async throws -> MessagingOperationResult {
        guard let operationID = try await store.recoveryOperation(scope: scope, messageKey: messageKey) else {
            return .noEligibleAttempt
        }
        let owner = AccountID(scope.accountID)
        guard let credential = try await vault.messagingCredential(), credential.accountID == owner else {
            throw NexusError.cancelled
        }
        let http = AccountScopedHTTPClient(base: client, accountID: owner)
        let lookup = try await http.send(APIRequest(method: .get, path: "/operations/status",
            query: [URLQueryItem(name: "operation_id", value: operationID)], allowsAuthenticationRetry: false))
        try await vault.ifCurrent(credential) {}
        guard let code = UInt16(exactly: lookup.statusCode) else { return .awaitingReconciliation }
        let decision = try await store.readOperationStatus(scope: scope, messageKey: messageKey,
            operationID: operationID, requestAccountID: owner.rawValue, statusCode: code, body: lookup.body)
        switch decision {
        case .awaitReconciliation: return .awaitingReconciliation
        case .rejectedForOperation: return try await vault.ifCurrent(credential) { .rejectedForOperation }
        case let .refetchMessage(id, expectedChatID):
            guard expectedChatID == scope.chatID else { return .awaitingReconciliation }
            let projection = try await http.send(APIRequest(method: .get, path: "/messages/window/\(id)",
                query: [URLQueryItem(name: "before_limit", value: "0"), URLQueryItem(name: "after_limit", value: "0")],
                allowsAuthenticationRetry: false))
            guard projection.statusCode == 200, projection.body.count <= 2 * 1024 * 1024,
                  let window = String(data: projection.body, encoding: .utf8),
                  let receipt = String(data: lookup.body, encoding: .utf8) else { return .awaitingReconciliation }
            let confirm = try await store.prepareWindowConfirmation(scope: scope, messageKey: messageKey,
                operationID: operationID, accountID: owner.rawValue, receipt: receipt, window: window)
            return try await vault.ifCurrent(credential, perform: confirm) ? .accepted : .awaitingReconciliation
        }
    }
}
