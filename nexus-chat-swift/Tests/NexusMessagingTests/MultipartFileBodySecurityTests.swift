import Foundation
@testable import NexusMessaging
import Testing

@Suite("Multipart file body security")
struct MultipartFileBodySecurityTests {
    @Test("Multipart serialization rejects header injection at its own boundary")
    func rejectsHeaderInjectionWithoutRelyingOnCallerValidation() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("multipart-security-\(UUID().uuidString).bin")
        try Data("payload".utf8).write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }

        for input in invalidInputs {
            #expect(throws: (any Error).self) {
                _ = try MultipartFileBody(
                    fieldName: input.fieldName,
                    fileName: input.fileName,
                    mimeType: input.mimeType,
                    fileURL: source,
                    expectedByteCount: 7
                )
            }
        }
    }

    @Test("Valid Unicode filename remains supported")
    func acceptsSafeUnicodeFilename() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("multipart-unicode-\(UUID().uuidString).bin")
        try Data("payload".utf8).write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }

        let body = try MultipartFileBody(
            fieldName: "file",
            fileName: "фотография 2026.jpg",
            mimeType: "image/jpeg",
            fileURL: source,
            expectedByteCount: 7
        )
        defer { body.removeTemporaryFile() }

        #expect(body.byteCount > 7)
        #expect(FileManager.default.fileExists(atPath: body.fileURL.path))
    }

    private var invalidInputs: [(
        fieldName: String,
        fileName: String,
        mimeType: String
    )] {
        [
            ("file\r\nX-Injected", "safe.bin", "application/octet-stream"),
            ("file", "safe.bin\r\nX-Injected: yes", "application/octet-stream"),
            ("file", "../escape.bin", "application/octet-stream"),
            ("file", "safe.bin", "application/octet-stream\r\nX-Injected: yes"),
            ("file", "safe.bin", "application/octet-stream; charset=utf-8"),
        ]
    }
}
