import Foundation
import NexusCore
import NexusNetworking
import Testing
@testable import NexusSettings

@Suite("Secure account deletion")
struct AccountDeletionTests {
    private let testChallengeID = "challenge-1234567890"

    @Test("DELETE phrase and six ASCII digits are exact")
    func strictInputValidation() throws {
        try AccountDeletionPolicy.validatePhrase("DELETE")
        try AccountDeletionPolicy.validateCode("012345")

        #expect(throws: AccountDeletionValidationError.invalidConfirmationPhrase) {
            try AccountDeletionPolicy.validatePhrase(" delete ")
        }
        #expect(throws: AccountDeletionValidationError.invalidConfirmationPhrase) {
            try AccountDeletionPolicy.validatePhrase("Delete")
        }
        #expect(throws: AccountDeletionValidationError.invalidCode) {
            try AccountDeletionPolicy.validateCode("12345")
        }
        #expect(throws: AccountDeletionValidationError.invalidCode) {
            try AccountDeletionPolicy.validateCode("12a456")
        }
        #expect(throws: AccountDeletionValidationError.invalidCode) {
            try AccountDeletionPolicy.validateCode("١٢٣٤٥٦")
        }
    }

    @Test("Deletion presentation names only confirmed teardown consequences")
    func truthfulDeletionConsequences() {
        let consequences = AccountDeletionPresentation.consequences

        #expect(consequences.map(\.id) == ["profile", "sessions", "email"])
        #expect(Set(consequences.map(\.id)).count == consequences.count)
        #expect(consequences.allSatisfy { !$0.systemImage.isEmpty })
        #expect(consequences[0].text.contains("анонимизирован"))
        #expect(consequences[1].text.contains("сессии"))
        #expect(consequences[1].text.contains("E2EE"))
        #expect(consequences[2].text.contains("одноразовый код"))
    }

    @Test("Challenge is capped to five minutes, one minute and five attempts")
    @MainActor
    func conservativeChallengeLimits() async {
        let start = Date(timeIntervalSince1970: 10_000)
        let clock = MutableDeletionClock(now: start)
        let api = AccountDeletionAPIStub(
            challenge: AccountDeletionChallenge(
                challengeID: testChallengeID,
                expiresAt: start.addingTimeInterval(3_600),
                resendAvailableAt: start,
                maximumAttempts: 99
            )
        )
        let store = AccountDeletionStore(api: api, clock: clock)
        store.confirmationPhrase = "DELETE"

        store.requestCode()
        await store.waitForCurrentOperation()

        #expect(store.step == .verification)
        #expect(store.codeExpiresAt == start.addingTimeInterval(300))
        #expect(store.resendAvailableAt == start.addingTimeInterval(60))
        #expect(store.attemptsRemaining == 5)
        #expect(await api.requestCount == 1)
    }

    @Test("Resend is blocked for sixty seconds and replaces the challenge")
    @MainActor
    func resendCooldown() async {
        let start = Date(timeIntervalSince1970: 20_000)
        let clock = MutableDeletionClock(now: start)
        let api = AccountDeletionAPIStub(
            challenge: .backendPolicy(
                from: start,
                challengeID: testChallengeID
            )
        )
        let store = AccountDeletionStore(api: api, clock: clock)
        store.confirmationPhrase = "DELETE"
        store.requestCode()
        await store.waitForCurrentOperation()

        store.resendCode()
        #expect(await api.requestCount == 1)
        #expect(store.errorMessage != nil)

        clock.advance(by: 60)
        store.resendCode()
        await store.waitForCurrentOperation()
        #expect(await api.requestCount == 2)
        #expect(store.resendAvailableAt == start.addingTimeInterval(120))
        #expect(store.attemptsRemaining == 5)
    }

    @Test("Expired challenge never reaches the confirm endpoint")
    @MainActor
    func expiredCodeFailsClosed() async {
        let start = Date(timeIntervalSince1970: 30_000)
        let clock = MutableDeletionClock(now: start)
        let api = AccountDeletionAPIStub(
            challenge: .backendPolicy(
                from: start,
                challengeID: testChallengeID
            )
        )
        let store = AccountDeletionStore(api: api, clock: clock)
        store.confirmationPhrase = "DELETE"
        store.requestCode()
        await store.waitForCurrentOperation()

        clock.advance(by: 301)
        store.verificationCode = "123456"
        store.confirmDeletion()

        #expect(await api.confirmCount == 0)
        #expect(store.step == .verification)
        #expect(store.errorMessage?.contains("истёк") == true)
    }

    @Test("A sixth confirmation attempt is never sent")
    @MainActor
    func maximumFiveAttempts() async {
        let start = Date(timeIntervalSince1970: 40_000)
        let clock = MutableDeletionClock(now: start)
        let api = AccountDeletionAPIStub(
            challenge: .backendPolicy(
                from: start,
                challengeID: testChallengeID
            ),
            confirmBehavior: .invalidCode(serverRemaining: nil)
        )
        let store = AccountDeletionStore(api: api, clock: clock)
        store.confirmationPhrase = "DELETE"
        store.requestCode()
        await store.waitForCurrentOperation()

        for _ in 0..<5 {
            store.verificationCode = "654321"
            store.confirmDeletion()
            await store.waitForCurrentOperation()
        }
        #expect(store.attemptsRemaining == 0)
        #expect(await api.confirmCount == 5)

        store.verificationCode = "654321"
        store.confirmDeletion()
        #expect(await api.confirmCount == 5)
        #expect(store.errorMessage?.contains("исчерпаны") == true)
    }

    @Test("A transport ambiguity consumes an attempt but not local data")
    @MainActor
    func transportFailureDoesNotTeardown() async {
        let start = Date(timeIntervalSince1970: 50_000)
        let clock = MutableDeletionClock(now: start)
        let api = AccountDeletionAPIStub(
            challenge: .backendPolicy(
                from: start,
                challengeID: testChallengeID
            ),
            confirmBehavior: .transportFailure
        )
        let spy = ReceiptSpy()
        let store = AccountDeletionStore(
            api: api,
            clock: clock,
            onDeletionConfirmed: { spy.record($0) }
        )
        store.confirmationPhrase = "DELETE"
        store.requestCode()
        await store.waitForCurrentOperation()
        store.verificationCode = "123456"
        store.confirmDeletion()
        await store.waitForCurrentOperation()

        #expect(store.step == .verification)
        #expect(store.attemptsRemaining == 4)
        #expect(store.deletionReceipt == nil)
        #expect(spy.receipts.isEmpty)
    }

    @Test("Authoritative already-completed response resumes local teardown")
    @MainActor
    func alreadyCompletedResumesTeardown() async {
        let start = Date(timeIntervalSince1970: 55_000)
        let clock = MutableDeletionClock(now: start)
        let api = AccountDeletionAPIStub(
            challenge: .backendPolicy(
                from: start,
                challengeID: testChallengeID
            ),
            confirmBehavior: .alreadyCompleted
        )
        let spy = ReceiptSpy()
        let store = AccountDeletionStore(
            api: api,
            clock: clock,
            onDeletionConfirmed: { spy.record($0) }
        )
        store.confirmationPhrase = "DELETE"
        store.requestCode()
        await store.waitForCurrentOperation()
        store.verificationCode = "123456"
        store.confirmDeletion()
        await store.waitForCurrentOperation()

        let receipt = AccountDeletionReceipt(confirmedAt: start)
        #expect(store.step == .completed)
        #expect(store.deletionReceipt == receipt)
        #expect(spy.receipts == [receipt])
        #expect(await api.confirmCount == 1)
    }

    @Test("Confirmed deletion clears inputs and emits teardown exactly once")
    @MainActor
    func confirmedDeletionIsOneTime() async {
        let start = Date(timeIntervalSince1970: 60_000)
        let clock = MutableDeletionClock(now: start)
        let receipt = AccountDeletionReceipt(confirmedAt: start)
        let api = AccountDeletionAPIStub(
            challenge: .backendPolicy(
                from: start,
                challengeID: testChallengeID
            ),
            confirmBehavior: .success(receipt)
        )
        let spy = ReceiptSpy()
        let store = AccountDeletionStore(
            api: api,
            clock: clock,
            onDeletionConfirmed: { spy.record($0) }
        )
        store.confirmationPhrase = "DELETE"
        store.requestCode()
        await store.waitForCurrentOperation()
        store.verificationCode = "123456"
        store.confirmDeletion()
        await store.waitForCurrentOperation()

        #expect(store.step == .completed)
        #expect(store.deletionReceipt == receipt)
        #expect(store.confirmationPhrase.isEmpty)
        #expect(store.verificationCode.isEmpty)
        #expect(spy.receipts == [receipt])
        #expect(await api.confirmCount == 1)

        store.confirmationPhrase = "DELETE"
        store.verificationCode = "123456"
        store.confirmDeletion()
        #expect(await api.confirmCount == 1)
        #expect(spy.receipts == [receipt])
    }

    @Test("Cancellation invalidates a late request generation")
    @MainActor
    func cancellationDropsLateResult() async throws {
        let start = Date(timeIntervalSince1970: 70_000)
        let clock = MutableDeletionClock(now: start)
        let api = AccountDeletionAPIStub(
            challenge: .backendPolicy(
                from: start,
                challengeID: testChallengeID
            ),
            requestDelay: .milliseconds(100)
        )
        let store = AccountDeletionStore(api: api, clock: clock)
        store.confirmationPhrase = "DELETE"
        store.requestCode()
        store.cancel()
        try await Task.sleep(for: .milliseconds(150))

        #expect(store.step == .confirmation)
        #expect(store.codeExpiresAt == nil)
        #expect(store.isWorking == false)
    }

    @Test("Deletion flow never presents arbitrary localized diagnostics")
    @MainActor
    func localizedDiagnosticsAreRedacted() async {
        let store = AccountDeletionStore(api: LeakyAccountDeletionAPI())
        store.confirmationPhrase = "DELETE"

        store.requestCode()
        await store.waitForCurrentOperation()

        #expect(
            store.errorMessage
                == "Не удалось выполнить действие. Попробуйте ещё раз."
        )
        #expect(store.errorMessage?.contains("access_token") == false)
        #expect(store.errorMessage?.contains("internal.example") == false)
        #expect(store.step == .confirmation)
    }

    @Test("Live transport uses exact production paths, challenge and fields")
    func productionLiveTransport() async throws {
        let now = Date(timeIntervalSince1970: 80_000)
        let client = RecordingDeletionHTTPClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    #"{"status":"code_sent","challenge_id":"challenge-1234567890","expires_in_seconds":300,"resend_after_seconds":60,"max_attempts":5}"#.utf8
                )
            ),
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(#"{"status":"deleted"}"#.utf8)
            ),
        ])
        let api = LiveAccountDeletionAPI(
            client: client,
            endpoints: .production,
            clock: FixedNexusClock(now: now)
        )

        let challenge = try await api.requestDeletionCode(
            confirmationPhrase: "DELETE"
        )
        let receipt = try await api.confirmDeletion(
            challengeID: challenge.challengeID,
            confirmationPhrase: "DELETE",
            code: "123456"
        )
        let requests = await client.recordedRequests

        #expect(requests.map(\.path) == [
            "/users/me/account/deletion/request",
            "/users/me/account/deletion/confirm",
        ])
        #expect(requests.allSatisfy { $0.method == .post })
        #expect(requests.allSatisfy { $0.requiresAuthentication })
        #expect(requests.allSatisfy { $0.allowsAuthenticationRetry })
        #expect(challenge == .backendPolicy(
            from: now,
            challengeID: "challenge-1234567890"
        ))
        #expect(receipt == AccountDeletionReceipt(confirmedAt: now))

        let firstBody = try #require(requests[0].body)
        let secondBody = try #require(requests[1].body)
        let firstJSON = try #require(
            JSONSerialization.jsonObject(with: firstBody) as? [String: String]
        )
        let secondJSON = try #require(
            JSONSerialization.jsonObject(with: secondBody) as? [String: String]
        )
        #expect(firstJSON == ["confirmation": "DELETE"])
        #expect(secondJSON == [
            "challenge_id": "challenge-1234567890",
            "confirmation": "DELETE",
            "code": "123456",
        ])
    }

    @Test("Endpoint configuration rejects guessed or unsafe contracts")
    func unsafeEndpointConfiguration() {
        #expect(throws: AccountDeletionConfigurationError.invalidEndpoint) {
            try AccountDeletionEndpointConfiguration(
                requestCodePath: "request-code",
                confirmDeletionPath: "/confirm",
                requestConfirmationField: "confirmation",
                confirmConfirmationField: "confirmation",
                confirmationCodeField: "code",
                alreadyCompletedStatusCodes: []
            )
        }
        #expect(throws: AccountDeletionConfigurationError.invalidWireField) {
            try AccountDeletionEndpointConfiguration(
                requestCodePath: "/request-code",
                confirmDeletionPath: "/confirm",
                requestConfirmationField: "confirmation\nInjected",
                confirmConfirmationField: "confirmation",
                confirmationCodeField: "code",
                alreadyCompletedStatusCodes: []
            )
        }
        #expect(
            throws: AccountDeletionConfigurationError
                .invalidAlreadyCompletedStatus
        ) {
            try AccountDeletionEndpointConfiguration(
                requestCodePath: "/request-code",
                confirmDeletionPath: "/confirm",
                requestConfirmationField: "confirmation",
                confirmConfirmationField: "confirmation",
                confirmationCodeField: "code",
                alreadyCompletedStatusCodes: [500]
            )
        }
    }

    @Test("A 5xx body can never authorize destructive local teardown")
    func alreadyCompletedBodyOnServerFailureIsNotAuthoritative() async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "code": "deletion_already_completed",
        ])
        let client = RecordingDeletionHTTPClient(responses: [
            HTTPResponse(statusCode: 500, headers: [:], body: body),
        ])
        let endpoints = try AccountDeletionEndpointConfiguration(
            requestCodePath: "/request-code",
            confirmDeletionPath: "/confirm",
            requestConfirmationField: "confirmation",
            confirmConfirmationField: "confirmation",
            confirmationCodeField: "code",
            alreadyCompletedStatusCodes: [409]
        )
        let api = LiveAccountDeletionAPI(client: client, endpoints: endpoints)

        do {
            _ = try await api.confirmDeletion(
                challengeID: "challenge-1234567890",
                confirmationPhrase: "DELETE",
                code: "123456"
            )
            Issue.record("A 5xx response must not confirm deletion")
        } catch let error as NexusError {
            #expect(error == .server(
                status: 500,
                code: "deletion_already_completed",
                message: nil
            ))
        } catch {
            Issue.record("Unexpected error type")
        }
    }

    @Test("Canonical nested error preserves invalid-code attempts")
    func structuredDeletionError() async throws {
        let client = RecordingDeletionHTTPClient(responses: [
            HTTPResponse(
                statusCode: 400,
                headers: [:],
                body: Data(
                    #"{"error":{"code":"account_deletion_code_invalid","message":"Invalid code","details":{"remaining_attempts":3}}}"#.utf8
                )
            ),
        ])
        let api = LiveAccountDeletionAPI(
            client: client,
            endpoints: .production
        )

        await #expect(
            throws: AccountDeletionRemoteError.invalidCode(
                attemptsRemaining: 3
            )
        ) {
            _ = try await api.confirmDeletion(
                challengeID: "challenge-1234567890",
                confirmationPhrase: "DELETE",
                code: "123456"
            )
        }
    }

    @Test("Canonical deletion error catalog maps without server prose")
    func canonicalDeletionErrorAliases() async throws {
        let fixtures: [(String, AccountDeletionRemoteError)] = [
            (
                "account_deletion_code_expired",
                .codeExpired
            ),
            (
                "account_deletion_challenge_invalid",
                .codeExpired
            ),
            (
                "account_deletion_attempts_exceeded",
                .attemptsExhausted
            ),
        ]
        for (code, expected) in fixtures {
            let body = try JSONSerialization.data(withJSONObject: [
                "error": ["code": code, "message": "must not drive mapping"],
            ])
            let client = RecordingDeletionHTTPClient(responses: [
                HTTPResponse(statusCode: 400, headers: [:], body: body),
            ])
            let api = LiveAccountDeletionAPI(
                client: client,
                endpoints: .production
            )

            await #expect(throws: expected) {
                _ = try await api.confirmDeletion(
                    challengeID: "challenge-1234567890",
                    confirmationPhrase: "DELETE",
                    code: "123456"
                )
            }
        }
    }

    @Test("Malformed deletion confirmation success fails closed")
    func malformedConfirmationSuccess() async throws {
        let malformedBodies = [
            Data(),
            Data(#"{}"#.utf8),
            Data(#"{"status":"deleting"}"#.utf8),
            Data(#"{"status":true}"#.utf8),
            Data("not-json".utf8),
        ]
        for body in malformedBodies {
            let client = RecordingDeletionHTTPClient(responses: [
                HTTPResponse(statusCode: 200, headers: [:], body: body),
            ])
            let api = LiveAccountDeletionAPI(
                client: client,
                endpoints: .production
            )
            await #expect(
                throws: AccountDeletionRemoteError.malformedResponse
            ) {
                _ = try await api.confirmDeletion(
                    challengeID: "challenge-1234567890",
                    confirmationPhrase: "DELETE",
                    code: "123456"
                )
            }
        }
    }

    @Test("Request response without a bounded challenge id fails closed")
    func malformedChallengeResponse() async throws {
        for body in [
            #"{"challenge_id":"challenge-1234567890","expires_in_seconds":300}"#,
            #"{"status":"pending","challenge_id":"challenge-1234567890","expires_in_seconds":300}"#,
            #"{"status":"code_sent","expires_in_seconds":300}"#,
            #"{"status":"code_sent","challenge_id":"short","expires_in_seconds":300}"#,
        ] {
            let client = RecordingDeletionHTTPClient(responses: [
                HTTPResponse(
                    statusCode: 200,
                    headers: [:],
                    body: Data(body.utf8)
                ),
            ])
            let api = LiveAccountDeletionAPI(
                client: client,
                endpoints: .production
            )
            await #expect(
                throws: AccountDeletionRemoteError.malformedResponse
            ) {
                _ = try await api.requestDeletionCode(
                    confirmationPhrase: "DELETE"
                )
            }
        }
    }
}

private struct LeakyAccountDeletionAPI: AccountDeletionAPI, Sendable {
    func requestDeletionCode(
        confirmationPhrase: String
    ) async throws -> AccountDeletionChallenge {
        _ = confirmationPhrase
        throw LeakyAccountDeletionError()
    }

    func confirmDeletion(
        challengeID: String,
        confirmationPhrase: String,
        code: String
    ) async throws -> AccountDeletionReceipt {
        _ = challengeID
        _ = confirmationPhrase
        _ = code
        throw LeakyAccountDeletionError()
    }
}

private struct LeakyAccountDeletionError: LocalizedError, Sendable {
    var errorDescription: String? {
        "https://internal.example/delete?access_token=top-secret"
    }
}

private actor AccountDeletionAPIStub: AccountDeletionAPI {
    enum ConfirmBehavior: Sendable {
        case success(AccountDeletionReceipt)
        case invalidCode(serverRemaining: Int?)
        case transportFailure
        case alreadyCompleted
    }

    private let challenge: AccountDeletionChallenge
    private let confirmBehavior: ConfirmBehavior
    private let requestDelay: Duration?
    private(set) var requestCount = 0
    private(set) var confirmCount = 0

    init(
        challenge: AccountDeletionChallenge,
        confirmBehavior: ConfirmBehavior = .success(
            AccountDeletionReceipt(confirmedAt: .distantPast)
        ),
        requestDelay: Duration? = nil
    ) {
        self.challenge = challenge
        self.confirmBehavior = confirmBehavior
        self.requestDelay = requestDelay
    }

    func requestDeletionCode(
        confirmationPhrase: String
    ) async throws -> AccountDeletionChallenge {
        _ = confirmationPhrase
        requestCount += 1
        if let requestDelay {
            try await Task.sleep(for: requestDelay)
        }
        return challenge
    }

    func confirmDeletion(
        challengeID: String,
        confirmationPhrase: String,
        code: String
    ) async throws -> AccountDeletionReceipt {
        _ = challengeID
        _ = confirmationPhrase
        _ = code
        confirmCount += 1
        switch confirmBehavior {
        case let .success(receipt): return receipt
        case let .invalidCode(serverRemaining):
            throw AccountDeletionRemoteError.invalidCode(
                attemptsRemaining: serverRemaining
            )
        case .transportFailure:
            throw NexusError.transport
        case .alreadyCompleted:
            throw AccountDeletionRemoteError.alreadyCompleted
        }
    }
}

private actor RecordingDeletionHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var recordedRequests: [APIRequest] = []

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }
}

private final class MutableDeletionClock: NexusClock, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(now: Date) {
        value = now
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(by interval: TimeInterval) {
        lock.lock()
        value = value.addingTimeInterval(interval)
        lock.unlock()
    }

    func sleep(for duration: Duration) async throws {
        _ = duration
        try Task.checkCancellation()
    }
}

@MainActor
private final class ReceiptSpy {
    private(set) var receipts: [AccountDeletionReceipt] = []

    func record(_ receipt: AccountDeletionReceipt) {
        receipts.append(receipt)
    }
}
