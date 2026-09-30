import Foundation
import NexusNetworking

/// A temporary multipart envelope assembled with bounded-memory file I/O.
/// The source bytes are copied in small chunks and the resulting body can be
/// reopened by `LiveAPIClient` for a token-refresh replay.
struct StoryMultipartFileBody: Sendable {
    private static let staleFileGrace: TimeInterval = 24 * 60 * 60

    let fileURL: URL
    let byteCount: Int64
    let boundary: String

    var requestBody: APIRequestFileBody? {
        APIRequestFileBody(fileURL: fileURL, byteCount: byteCount)
    }

    func removeTemporaryFile() {
        Self.discardOwnedFile(fileURL)
    }

    static func make(
        source: URL,
        filename: String,
        mimeType: String,
        boundary: String,
        maximumSourceBytes: Int
    ) throws -> StoryMultipartFileBody {
        try Task.checkCancellation()
        guard source.isFileURL,
              isValidBoundary(boundary),
              isValidMIMEType(mimeType)
        else { throw StoriesContractError.unsupportedMedia }

        let values: URLResourceValues
        do {
            values = try source.resourceValues(forKeys: [
                .isRegularFileKey,
                .isReadableKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
            ])
        } catch {
            throw StoriesContractError.unsupportedMedia
        }
        guard values.isRegularFile == true,
              values.isReadable != false,
              values.isSymbolicLink != true,
              let sourceByteCount = values.fileSize,
              sourceByteCount > 0
        else { throw StoriesContractError.unsupportedMedia }
        let byteLimit = max(1, maximumSourceBytes)
        guard sourceByteCount <= byteLimit else {
            throw StoriesContractError.fileTooLarge(maxBytes: byteLimit)
        }

        let safeFilename = sanitizedFilename(filename)
        let headerText = "--\(boundary)\r\n"
            + "Content-Disposition: form-data; name=\"file\"; "
            + "filename=\"\(safeFilename)\"\r\n"
            + "Content-Type: \(mimeType)\r\n\r\n"
        let header = Data(headerText.utf8)
        let footer = Data("\r\n--\(boundary)--\r\n".utf8)
        let directory = try ownedDirectory()
        let destination = directory
            .appendingPathComponent("multipart-\(UUID().uuidString)")
            .appendingPathExtension("body")

        guard FileManager.default.createFile(
            atPath: destination.path,
            contents: nil
        ) else { throw StoriesContractError.unsupportedMedia }

        do {
            #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: destination.path
            )
            #endif
            let input = try FileHandle(forReadingFrom: source)
            let output = try FileHandle(forWritingTo: destination)
            defer {
                try? input.close()
                try? output.close()
            }

            try output.write(contentsOf: header)
            var copiedByteCount = 0
            while let chunk = try input.read(upToCount: 256 * 1_024),
                  !chunk.isEmpty
            {
                try Task.checkCancellation()
                copiedByteCount += chunk.count
                guard copiedByteCount <= byteLimit else {
                    throw StoriesContractError.fileTooLarge(maxBytes: byteLimit)
                }
                try output.write(contentsOf: chunk)
            }
            guard copiedByteCount == sourceByteCount else {
                throw StoriesContractError.unsupportedMedia
            }
            try output.write(contentsOf: footer)
            try output.synchronize()
            try output.close()
            try input.close()

            let bodyValues = try destination.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
            ])
            let expectedByteCount = Int64(
                header.count + sourceByteCount + footer.count
            )
            guard bodyValues.isRegularFile == true,
                  bodyValues.isSymbolicLink != true,
                  Int64(bodyValues.fileSize ?? 0) == expectedByteCount
            else { throw StoriesContractError.unsupportedMedia }
            try applyCompleteFileProtection(to: destination)

            return StoryMultipartFileBody(
                fileURL: destination,
                byteCount: expectedByteCount,
                boundary: boundary
            )
        } catch is CancellationError {
            discardOwnedFile(destination)
            throw CancellationError()
        } catch let error as StoriesContractError {
            discardOwnedFile(destination)
            throw error
        } catch {
            discardOwnedFile(destination)
            throw StoriesContractError.unsupportedMedia
        }
    }

    static func isOwnedBodyFile(_ source: URL) -> Bool {
        guard source.isFileURL else { return false }
        let url = source.standardizedFileURL
        let parent = url.deletingLastPathComponent()
        guard parent == expectedDirectory(),
              isGeneratedBodyFilename(url.lastPathComponent)
        else { return false }
        let parentValues = try? parent.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard parentValues?.isDirectory == true,
              parentValues?.isSymbolicLink != true
        else { return false }
        if FileManager.default.fileExists(atPath: url.path) {
            let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
            ])
            guard values?.isRegularFile == true,
                  values?.isSymbolicLink != true,
                  url.resolvingSymlinksInPath().deletingLastPathComponent()
                    == parent.resolvingSymlinksInPath()
            else { return false }
        }
        return true
    }

    private static func isGeneratedBodyFilename(_ value: String) -> Bool {
        let filename = value as NSString
        let stem = filename.deletingPathExtension
        guard filename.pathExtension == "body",
              stem.hasPrefix("multipart-")
        else { return false }
        return UUID(uuidString: String(stem.dropFirst("multipart-".count)))
            != nil
    }

    private static func ownedDirectory() throws -> URL {
        let directory = expectedDirectory()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let values = try directory.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw StoriesContractError.unsupportedMedia
        }
        cleanupStaleOwnedFiles(in: directory)
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directory.path
        )
        #endif
        return directory
    }

    private static func cleanupStaleOwnedFiles(in directory: URL) {
        let cutoff = Date().addingTimeInterval(-staleFileGrace)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .contentModificationDateKey,
            ],
            options: [.skipsHiddenFiles]
        ) else { return }
        for child in children {
            let file = child.standardizedFileURL
            guard file.deletingLastPathComponent() == directory,
                  isGeneratedBodyFilename(file.lastPathComponent),
                  let values = try? file.resourceValues(forKeys: [
                      .isRegularFileKey,
                      .isSymbolicLinkKey,
                      .contentModificationDateKey,
                  ]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  (values.contentModificationDate ?? .distantFuture) < cutoff,
                  file.resolvingSymlinksInPath().deletingLastPathComponent()
                      == directory.resolvingSymlinksInPath()
            else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func expectedDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusStoryUploadBodies", isDirectory: true)
            .standardizedFileURL
    }

    private static func applyCompleteFileProtection(to url: URL) throws {
        guard isOwnedBodyFile(url) else {
            throw StoriesContractError.unsupportedMedia
        }
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        #endif
    }

    private static func discardOwnedFile(_ source: URL) {
        guard isOwnedBodyFile(source) else { return }
        try? FileManager.default.removeItem(at: source.standardizedFileURL)
    }

    private static func sanitizedFilename(_ value: String) -> String {
        let clean = value
            .replacingOccurrences(of: "\r", with: "_")
            .replacingOccurrences(of: "\n", with: "_")
            .replacingOccurrences(of: "\"", with: "_")
        let component = URL(fileURLWithPath: clean).lastPathComponent
        return component.isEmpty ? "story-media" : component
    }

    private static func isValidBoundary(_ value: String) -> Bool {
        (16...70).contains(value.utf8.count)
            && value.utf8.allSatisfy {
                (0x30...0x39).contains($0)
                    || (0x41...0x5A).contains($0)
                    || (0x61...0x7A).contains($0)
                    || $0 == 0x2D
            }
    }

    private static func isValidMIMEType(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 127
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
                    || CharacterSet.whitespaces.contains($0)
            })
    }
}
