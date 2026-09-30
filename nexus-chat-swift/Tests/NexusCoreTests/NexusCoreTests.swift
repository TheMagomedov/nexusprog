import Foundation
import Testing
@testable import NexusCore

@Suite("NexusCore invariants")
struct NexusCoreTests {
    @Test("Production refuses insecure REST")
    func productionRejectsHTTP() {
        #expect(throws: EnvironmentValidationError.insecureRESTURL) {
            _ = try AppEnvironment(
                restBaseURL: #require(URL(string: "http://example.test/api")),
                realtimeURL: #require(URL(string: "wss://example.test/ws")),
                callSignalingURL: #require(URL(string: "wss://example.test/call")),
                isProduction: true
            )
        }
    }

    @Test("Production endpoints match the deployed backend contract")
    func productionEndpointsAreCanonical() {
        let environment = AppEnvironment.production

        #expect(environment.isProduction)
        #expect(environment.clientPlatform == "ios")
        #expect(
            environment.restBaseURL.absoluteString
                == "https://api.nexus-corp.ru/api"
        )
        #expect(
            environment.realtimeURL.absoluteString
                == "wss://api.nexus-corp.ru/api/ws"
        )
        #expect(
            environment.callSignalingURL.absoluteString
                == "wss://api.nexus-corp.ru/api/calls/signal"
        )
    }

    @Test("Feature flags default closed")
    func flagsDefaultClosed() {
        let snapshot = FeatureFlagSnapshot()
        #expect(snapshot[.nativeAuthV1] == .disabled)
        #expect(snapshot[.nativeBotExperiencesV1] == .disabled)
        #expect(snapshot[.nativeGiftsV1] == .disabled)
        #expect(snapshot[.nativeChatFoldersV1] == .disabled)
        #expect(snapshot[.nativeCustomEmojiV1] == .disabled)
    }

    @Test(
        "Server diagnostics never expose raw backend text",
        arguments: [
            (
                400,
                "Bad Request",
                "Сервер отклонил запрос. "
                    + "Проверьте данные и попробуйте ещё раз."
            ),
            (
                400,
                #"{"detail":"Bad Request"}"#,
                "Сервер отклонил запрос. "
                    + "Проверьте данные и попробуйте ещё раз."
            ),
            (
                422,
                "body.email: Field required",
                "Сервер отклонил запрос. "
                    + "Проверьте данные и попробуйте ещё раз."
            ),
            (
                500,
                "Internal Server Error",
                "Ошибка сервера. Попробуйте позже."
            ),
        ]
    )
    func serverErrorsAreLocalized(
        status: Int,
        rawMessage: String,
        expectedMessage: String
    ) {
        let error = NexusError.server(
            status: status,
            code: nil,
            message: rawMessage
        )

        #expect(error.errorDescription == expectedMessage)
        guard case let .server(storedStatus, _, storedMessage) = error else {
            Issue.record("Expected a server error")
            return
        }
        #expect(storedStatus == status)
        #expect(storedMessage == rawMessage)
    }
}
