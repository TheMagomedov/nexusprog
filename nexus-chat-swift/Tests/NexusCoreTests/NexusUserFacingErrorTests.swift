import Foundation
import Testing
@testable import NexusCore

@Suite("Safe user-facing error mapping")
struct NexusUserFacingErrorTests {
    private static let secret =
        "Bearer secret-token /private/user/nexus.sqlite SELECT * FROM users"

    @Test("Nexus invalid input and invariant diagnostics never become copy")
    func nexusDiagnosticTextIsIgnored() throws {
        let values: [NexusError] = [
            .invalidInput(field: "token", message: Self.secret),
            .invariantViolation(Self.secret),
        ]

        for error in values {
            let presentation = try #require(
                NexusUserFacingError.presentation(for: error)
            )
            #expect(!presentation.message.contains(Self.secret))
            #expect(!presentation.message.contains("/private/"))
            #expect(!presentation.message.contains("Bearer"))
        }

        #expect(
            NexusUserFacingError.presentation(for: values[0])?.code
                == .invalidInput
        )
        #expect(
            NexusUserFacingError.presentation(for: values[1])?.code
                == .generic
        )
    }

    @Test("Server codes and messages remain recovery-only metadata")
    func serverPayloadTextIsIgnored() throws {
        let statusesAndCodes: [(Int, NexusUserFacingErrorCode)] = [
            (400, .invalidInput),
            (401, .authenticationRequired),
            (403, .permissionDenied),
            (404, .notFound),
            (408, .timeout),
            (409, .conflict),
            (410, .notFound),
            (413, .payloadTooLarge),
            (422, .invalidInput),
            (426, .updateRequired),
            (429, .rateLimited),
            (503, .serviceUnavailable),
        ]

        for (status, expectedCode) in statusesAndCodes {
            let error = NexusError.server(
                status: status,
                code: Self.secret,
                message: Self.secret
            )
            let presentation = try #require(
                NexusUserFacingError.presentation(for: error)
            )
            #expect(presentation.code == expectedCode)
            #expect(!presentation.message.contains(Self.secret))
            #expect(!presentation.message.contains("SELECT"))
        }
    }

    @Test("Arbitrary LocalizedError descriptions are not trusted")
    func localizedDescriptionIsIgnored() throws {
        let presentation = try #require(
            NexusUserFacingError.presentation(
                for: UnsafeLocalizedError(description: Self.secret)
            )
        )

        #expect(presentation.code == .generic)
        #expect(!presentation.message.contains(Self.secret))
        #expect(!presentation.message.contains("Bearer"))
    }

    @Test("Opt-in errors select only closed client-owned copy")
    func codeOnlyOptInCannotInjectText() throws {
        let presentation = try #require(
            NexusUserFacingError.presentation(
                for: OptedInError(
                    nexusUserFacingErrorCode: .permissionDenied,
                    unsafeDescription: Self.secret
                )
            )
        )

        #expect(presentation.code == .permissionDenied)
        #expect(presentation.kind == .permission)
        #expect(!presentation.message.contains(Self.secret))
    }

    @Test("CFNetwork NSError mapping reads code but never userInfo")
    func bridgedNetworkErrorDoesNotLeakUserInfo() throws {
        let error = NSError(
            domain: "kCFErrorDomainCFNetwork",
            code: URLError.timedOut.rawValue,
            userInfo: [
                NSLocalizedDescriptionKey: Self.secret,
                NSLocalizedFailureReasonErrorKey: Self.secret,
                NSFilePathErrorKey: "/private/user/nexus.sqlite",
            ]
        )
        let presentation = try #require(
            NexusUserFacingError.presentation(for: error)
        )

        #expect(presentation.code == .timeout)
        #expect(!presentation.message.contains(Self.secret))
        #expect(!presentation.message.contains("/private/"))
    }

    @Test("Unknown NSError domains use fixed context code")
    func unknownNSErrorUsesSafeContext() throws {
        let error = NSError(
            domain: "NexusPersistence.DatabaseError",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: Self.secret]
        )
        let presentation = try #require(
            NexusUserFacingError.presentation(
                for: error,
                unknownCode: .storageUnavailable
            )
        )

        #expect(presentation.code == .storageUnavailable)
        #expect(presentation.kind == .storage)
        #expect(!presentation.message.contains(Self.secret))
        #expect(!presentation.message.contains("NexusPersistence"))
    }

    @Test("Cancellation never creates a presentation")
    func cancellationIsSilent() {
        #expect(
            NexusUserFacingError.presentation(for: CancellationError()) == nil
        )
        #expect(
            NexusUserFacingError.presentation(
                for: URLError(.cancelled)
            ) == nil
        )
        #expect(
            NexusUserFacingError.presentation(
                for: NSError(
                    domain: NSURLErrorDomain,
                    code: URLError.cancelled.rawValue
                )
            ) == nil
        )
        #expect(
            NexusUserFacingError.presentation(for: NexusError.cancelled)
                == nil
        )
    }

    @Test("URL failures map by typed code")
    func urlErrorsUseStableCopy() throws {
        let offline = try #require(
            NexusUserFacingError.presentation(
                for: URLError(.notConnectedToInternet)
            )
        )
        let certificate = try #require(
            NexusUserFacingError.presentation(
                for: URLError(.serverCertificateUntrusted)
            )
        )

        #expect(offline.code == .offline)
        #expect(offline.isRetryable)
        #expect(certificate.code == .serviceUnavailable)
        #expect(!certificate.message.contains("NSURLError"))
    }
}

private struct UnsafeLocalizedError: LocalizedError, Sendable {
    let description: String

    var errorDescription: String? { description }
}

private struct OptedInError: NexusUserPresentableError, LocalizedError {
    let nexusUserFacingErrorCode: NexusUserFacingErrorCode
    let unsafeDescription: String

    var errorDescription: String? { unsafeDescription }
}
