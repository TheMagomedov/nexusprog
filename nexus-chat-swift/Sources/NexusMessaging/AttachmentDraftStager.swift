import Foundation
import NexusDomain
import UniformTypeIdentifiers

enum AttachmentImportError: Error, Sendable {
    case tooLarge
    case unreadable
}

struct PendingFileAttachment: Identifiable, Sendable {
    let id = UUID()
    let kind: MessagingFileAttachmentKind
    let fileURL: URL
    let mimeType: String
    let fileName: String
    let byteCount: Int64
    var width: Int?
    var height: Int?
    var durationSeconds: Int?
    var waveformSamples: [Double]

    init(
        kind: MessagingFileAttachmentKind,
        fileURL: URL,
        mimeType: String,
        fileName: String,
        byteCount: Int64,
        width: Int? = nil,
        height: Int? = nil,
        durationSeconds: Int? = nil,
        waveformSamples: [Double] = []
    ) {
        self.kind = kind
        self.fileURL = fileURL
        self.mimeType = mimeType
        self.fileName = fileName
        self.byteCount = byteCount
        self.width = width
        self.height = height
        self.durationSeconds = durationSeconds
        self.waveformSamples = waveformSamples
    }
}

/// Owns temporary attachment files so SwiftUI views only coordinate selection
/// and presentation. Cleanup accepts only direct, non-symlink descendants of
/// the exact draft directories below the app's temporary directory. A caller
/// supplied file in another directory (even one with the same last component)
/// is never removed.
enum AttachmentDraftStager {
    enum OwnedDirectory: String, CaseIterable, Sendable {
        case attachment = "NexusAttachmentDrafts"
        case voice = "NexusVoiceDrafts"
        case videoNote = "NexusVideoNoteDrafts"
    }

    static func stageDocument(from source: URL) throws -> PendingFileAttachment {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [
            .isRegularFileKey, .fileSizeKey, .contentTypeKey,
        ])
        guard values.isRegularFile == true,
              let byteCount = values.fileSize,
              byteCount > 0
        else { throw AttachmentImportError.unreadable }
        guard Int64(byteCount) <= MessagingAttachmentLimits.maximumUploadBytes
        else { throw AttachmentImportError.tooLarge }

        let originalName = source.lastPathComponent.isEmpty
            ? "document" : source.lastPathComponent
        let destination = try ownedDirectory(.attachment).appendingPathComponent(
            "\(UUID().uuidString)-\(originalName)"
        )
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            try applyCompleteFileProtection(toOwnedFile: destination)
        } catch {
            discardOwnedFile(at: destination)
            throw error
        }
        return PendingFileAttachment(
            kind: .document,
            fileURL: destination,
            mimeType: values.contentType?.preferredMIMEType
                ?? "application/octet-stream",
            fileName: originalName,
            byteCount: Int64(byteCount)
        )
    }

    /// Copies a Photos/FileRepresentation result without first materializing
    /// the complete asset as `Data`. The resource byte count is checked before
    /// copy and verified again afterwards to fail closed if the provider swaps
    /// or mutates its temporary file during import.
    static func stageMedia(
        from source: URL,
        kind: MessagingFileAttachmentKind,
        maximumBytes: Int64 = MessagingAttachmentLimits.maximumUploadBytes
    ) throws -> PendingFileAttachment {
        guard kind == .photo || kind == .video else {
            throw AttachmentImportError.unreadable
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [
            .isRegularFileKey, .isReadableKey, .fileSizeKey, .contentTypeKey,
        ])
        guard values.isRegularFile == true,
              values.isReadable != false,
              let sourceByteCount = values.fileSize,
              sourceByteCount > 0
        else { throw AttachmentImportError.unreadable }

        let maximum = max(1, maximumBytes)
        guard Int64(sourceByteCount) <= maximum else {
            throw AttachmentImportError.tooLarge
        }

        let fallbackType: UTType = kind == .photo ? .jpeg : .quickTimeMovie
        let contentType = values.contentType
            ?? UTType(filenameExtension: source.pathExtension)
            ?? fallbackType
        let expectedType: UTType = kind == .photo ? .image : .movie
        guard contentType.conforms(to: expectedType) else {
            throw AttachmentImportError.unreadable
        }
        let fileExtension = contentType.preferredFilenameExtension
            ?? (kind == .photo ? "jpg" : "mov")
        let fileName = "media-\(UUID().uuidString).\(fileExtension)"
        let destination = try ownedDirectory(.attachment)
            .appendingPathComponent(fileName)

        do {
            try FileManager.default.copyItem(at: source, to: destination)
            let copiedByteCount = fileByteCount(destination)
            guard copiedByteCount == Int64(sourceByteCount),
                  copiedByteCount <= maximum
            else { throw AttachmentImportError.unreadable }
            try applyCompleteFileProtection(toOwnedFile: destination)
            return PendingFileAttachment(
                kind: kind,
                fileURL: destination,
                mimeType: contentType.preferredMIMEType
                    ?? (kind == .photo ? "image/jpeg" : "video/quicktime"),
                fileName: fileName,
                byteCount: copiedByteCount
            )
        } catch {
            discardOwnedFile(at: destination)
            throw error
        }
    }

    static func stage(data: Data, fileName: String) throws -> URL {
        guard !fileName.isEmpty,
              fileName != ".",
              fileName != "..",
              URL(fileURLWithPath: fileName).lastPathComponent == fileName
        else { throw AttachmentImportError.unreadable }
        let destination = try ownedDirectory(.attachment)
            .appendingPathComponent(fileName)
        #if os(iOS)
        try data.write(
            to: destination,
            options: [.atomic, .completeFileProtection]
        )
        #else
        // `completeFileProtection` is an iOS data-protection contract. On the
        // macOS SwiftPM test host it can make Foundation's atomic sibling file
        // creation fail with EPERM, while providing no production protection.
        try data.write(to: destination, options: .atomic)
        #endif
        return destination
    }

    static func makeVoiceDraftURL() throws -> URL {
        try ownedDirectory(.voice).appendingPathComponent(
            "voice-\(UUID().uuidString).m4a"
        )
    }

    static func makeVideoNoteDraftURL() throws -> URL {
        try ownedDirectory(.videoNote).appendingPathComponent(
            "video-note-\(UUID().uuidString).mov"
        )
    }

    static func fileByteCount(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    static func discard(_ attachment: PendingFileAttachment) {
        discardOwnedFile(at: attachment.fileURL)
    }

    static func discardOwnedFile(at source: URL) {
        guard isOwnedDraftFile(source),
              !AttachmentDraftLeaseRegistry.shared.deferDeletionIfLeased(source) else { return }
        try? FileManager.default.removeItem(at: source.standardizedFileURL)
    }

    static func isOwnedDraftFile(_ source: URL) -> Bool {
        guard source.isFileURL else { return false }
        let url = source.standardizedFileURL
        let parent = url.deletingLastPathComponent()
        guard OwnedDirectory.allCases.contains(where: {
            parent == expectedDirectory($0)
        }) else { return false }

        // Resolving a symlink must not escape the owned directory. Checking
        // both the directory and the file also prevents deleting a foreign
        // target through an app-directory symlink.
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

    static func applyCompleteFileProtection(toOwnedFile url: URL) throws {
        guard isOwnedDraftFile(url) else { return }
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        #endif
    }

    static func errorCopy(_ error: any Error) -> String {
        if let value = error as? AttachmentImportError {
            return switch value {
            case .tooLarge: "Файл превышает допустимые 100 МБ"
            case .unreadable: "Не удалось прочитать выбранный файл"
            }
        }
        return (error as? LocalizedError)?.errorDescription
            ?? "Не удалось подготовить вложение"
    }

    private static func ownedDirectory(_ value: OwnedDirectory) throws -> URL {
        let directory = expectedDirectory(value)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let values = try directory.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard values.isDirectory == true,
              values.isSymbolicLink != true,
              directory.resolvingSymlinksInPath().deletingLastPathComponent()
                == FileManager.default.temporaryDirectory.standardizedFileURL
                    .resolvingSymlinksInPath()
        else { throw AttachmentImportError.unreadable }
        #if os(iOS)
        let expected = FileProtectionType.complete
        try FileManager.default.setAttributes(
            [.protectionKey: expected],
            ofItemAtPath: directory.path
        )
        #if !targetEnvironment(simulator)
        // CoreSimulator accepts Complete protection but omits protectionKey
        // from attributesOfItem. Require readback on physical devices; the
        // attribute write and all directory ownership checks still run in
        // the simulator so genuine filesystem failures remain errors.
        let attributes = try FileManager.default.attributesOfItem(
            atPath: directory.path
        )
        guard attributes[.protectionKey] as? FileProtectionType == expected
        else { throw AttachmentImportError.unreadable }
        #endif
        #else
        // Repair directories created by older cross-platform test builds that
        // incorrectly applied the iOS-only Complete protection attribute.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.none],
            ofItemAtPath: directory.path
        )
        #endif
        return directory
    }

    private static func expectedDirectory(_ value: OwnedDirectory) -> URL {
        FileManager.default.temporaryDirectory.standardizedFileURL
            .appendingPathComponent(value.rawValue, isDirectory: true)
            .standardizedFileURL
    }
}
