import Foundation
import NexusCore
import NexusDomain

/// The sole external media exception published by backend handoff 0035.
/// Requests built for these URLs never carry Nexus authentication or cookies.
public enum KlipyMediaURLPolicy {
    public static let host = "static.klipy.com"

    public static func validate(_ url: URL) throws -> URL {
        let raw = url.absoluteString
        guard !raw.isEmpty,
              raw.count <= OrdinaryMediaResourceLimits.maximumURLCharacters,
              !raw.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }),
              let components = URLComponents(
                  url: url,
                  resolvingAgainstBaseURL: false
              ),
              components.scheme?.lowercased() == "https",
              components.host?.lowercased() == host,
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              components.fragment == nil
        else { throw OrdinaryMediaResourceError.unsafeURL }
        return url.absoluteURL
    }

    public static func resolve(_ rawValue: String) throws -> URL {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value == rawValue, let url = URL(string: value), url.scheme != nil
        else { throw OrdinaryMediaResourceError.unsafeURL }
        return try validate(url)
    }
}

/// Strict decoder for the canonical `MediaDocumentResponse`. It uses explicit
/// wire keys rather than the app-wide snake-case strategy because fields such
/// as `duration_ms` intentionally map to the more descriptive domain name
/// `durationMilliseconds`.
enum MediaDocumentWireCodec {
    static let maximumResponseBytes = 256 * 1_024
    static let maximumVariants = 24
    static let maximumAttributes = 64

    static func decode(
        _ data: Data,
        relativeTo mediaBaseURL: URL
    ) throws -> MediaDocument {
        guard !data.isEmpty, data.count <= maximumResponseBytes else {
            throw NexusError.decoding
        }
        let raw: MediaDocument
        do {
            raw = try decoder().decode(MediaDocument.self, from: data)
        } catch {
            throw NexusError.decoding
        }
        return try validated(raw, relativeTo: mediaBaseURL)
    }

    static func decode(
        object: [String: Any],
        relativeTo mediaBaseURL: URL
    ) -> MediaDocument? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              data.count <= maximumResponseBytes
        else { return nil }
        return try? decode(data, relativeTo: mediaBaseURL)
    }

    private static func validated(
        _ document: MediaDocument,
        relativeTo mediaBaseURL: URL
    ) throws -> MediaDocument {
        guard isSafeIdentifier(document.id),
              isSafeToken(document.kind, maximumBytes: 64),
              isSafeToken(document.status, maximumBytes: 64),
              document.revision > 0,
              document.variants.count <= maximumVariants,
              document.attributes.count <= maximumAttributes,
              document.width.map({ $0 > 0 }) ?? true,
              document.height.map({ $0 > 0 }) ?? true,
              document.durationMilliseconds.map({ $0 >= 0 }) ?? true
        else { throw NexusError.decoding }

        let primary = try document.primary.map {
            try validated($0, relativeTo: mediaBaseURL)
        }
        let variants = try document.variants.map {
            try validated($0, relativeTo: mediaBaseURL)
        }
        return MediaDocument(
            id: document.id,
            kind: document.kind,
            status: document.status,
            revision: document.revision,
            width: document.width,
            height: document.height,
            durationMilliseconds: document.durationMilliseconds,
            codec: document.codec,
            hasAudio: document.hasAudio,
            attributes: document.attributes,
            primary: primary,
            variants: variants,
            createdAt: document.createdAt,
            updatedAt: document.updatedAt
        )
    }

    private static func validated(
        _ file: MediaDocumentFile,
        relativeTo mediaBaseURL: URL
    ) throws -> MediaDocumentFile {
        guard isSafeToken(file.role, maximumBytes: 64),
              isSafeToken(file.mimeType, maximumBytes: 128),
              file.byteSize > 0,
              file.sha256.count == 64,
              file.sha256.allSatisfy({
                  $0.isNumber || ("a"..."f").contains(String($0))
              }),
              file.width.map({ $0 > 0 }) ?? true,
              file.height.map({ $0 > 0 }) ?? true,
              file.durationMilliseconds.map({ $0 >= 0 }) ?? true
        else { throw NexusError.decoding }
        let resolved = try OrdinaryMediaURLPolicy.resolve(
            file.url.absoluteString,
            relativeTo: mediaBaseURL
        )
        return MediaDocumentFile(
            role: file.role,
            mimeType: file.mimeType,
            byteSize: file.byteSize,
            sha256: file.sha256,
            url: resolved,
            width: file.width,
            height: file.height,
            durationMilliseconds: file.durationMilliseconds
        )
    }

    private static func isSafeIdentifier(_ value: String) -> Bool {
        isSafeToken(value, maximumBytes: 256)
    }

    private static func isSafeToken(
        _ value: String,
        maximumBytes: Int
    ) -> Bool {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean == value
            && !clean.isEmpty
            && clean.utf8.count <= maximumBytes
            && !clean.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [
                .withInternetDateTime, .withFractionalSeconds,
            ]
            let standard = ISO8601DateFormatter()
            guard let date = fractional.date(from: value)
                    ?? standard.date(from: value)
            else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unsupported media-document date"
                )
            }
            return date
        }
        return decoder
    }
}
