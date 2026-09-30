import Foundation
import NexusDomain

/// Server-stable identifier for a bot. It must come from the Nexus contract;
/// the client never derives it from a display name or a row index.
public struct BotID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public enum BotExperienceCapability: String, CaseIterable, Sendable {
    case descriptor
    case start
    case command
    case webApplication
    case miniApplication
    case profileAction
}

public enum BotExperienceError: Error, Equatable, Sendable {
    case unavailable(BotExperienceCapability)
    case invalidApplicationURL
    case disallowedApplicationHost
    case blockedNavigation
    case malformedPresentation
}

extension BotExperienceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .unavailable(capability):
            "Серверная возможность \(capability.rawValue) пока недоступна"
        case .invalidApplicationURL:
            "Приложение передало небезопасный адрес"
        case .disallowedApplicationHost:
            "Домен приложения не разрешён сервером"
        case .blockedNavigation:
            "Переход заблокирован политикой безопасности Nexus"
        case .malformedPresentation:
            "Сервер вернул некорректное описание бота"
        }
    }
}

public enum BotActionRole: String, Codable, Equatable, Sendable {
    case standard
    case destructive
}

public enum BotActionIntent: Equatable, Hashable, Sendable {
    case start
    case command(String)
    case webApplication(applicationID: String)
    case miniApplication(applicationID: String)
}

public struct BotAction: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let icon: String?
    public let role: BotActionRole
    public let intent: BotActionIntent

    public init(
        id: String,
        title: String,
        icon: String? = nil,
        role: BotActionRole = .standard,
        intent: BotActionIntent
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.role = role
        self.intent = intent
    }
}

/// A row-major keyboard model. IDs are server-owned and remain stable while
/// the keyboard changes shape or moves between inline and detached surfaces.
public struct BotActionLayout: Equatable, Sendable {
    public let rows: [[BotAction]]

    public init(rows: [[BotAction]]) {
        self.rows = rows
    }

    public var actions: [BotAction] { rows.flatMap { $0 } }

    public var hasUniqueStableIDs: Bool {
        Set(actions.map(\.id)).count == actions.count
            && actions.allSatisfy { !$0.id.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty }
    }
}

public struct BotMediaPreview: Equatable, Identifiable, Sendable {
    public let id: String
    public let thumbnailURL: URL
    public let duration: TimeInterval?

    public init(
        id: String,
        thumbnailURL: URL,
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.thumbnailURL = thumbnailURL
        self.duration = duration
    }
}

public struct BotPresentation: Equatable, Identifiable, Sendable {
    public let id: BotID
    public let chatID: ChatID
    public let displayName: String
    public let username: String?
    public let about: String
    public let isVerified: Bool
    public let avatarURL: URL?
    public let introductionArtworkURL: URL?
    public let actionLayout: BotActionLayout
    public let commands: [BotAction]
    public let previews: [BotMediaPreview]
    public let applicationID: String?

    public init(
        id: BotID,
        chatID: ChatID,
        displayName: String,
        username: String? = nil,
        about: String,
        isVerified: Bool = false,
        avatarURL: URL? = nil,
        introductionArtworkURL: URL? = nil,
        actionLayout: BotActionLayout = BotActionLayout(rows: []),
        commands: [BotAction] = [],
        previews: [BotMediaPreview] = [],
        applicationID: String? = nil
    ) {
        self.id = id
        self.chatID = chatID
        self.displayName = displayName
        self.username = username
        self.about = about
        self.isVerified = isVerified
        self.avatarURL = avatarURL
        self.introductionArtworkURL = introductionArtworkURL
        self.actionLayout = actionLayout
        self.commands = commands
        self.previews = previews
        self.applicationID = applicationID
    }
}

public enum BotWebPresentationStyle: String, Codable, Sendable {
    case browser
    case miniApplication
}

/// A launch descriptor must be server-signed/verified by the future backend
/// adapter before it reaches the renderer. `allowedHosts` is intentionally
/// explicit; redirects are not granted trust merely because the first URL was
/// HTTPS.
public struct BotWebApplicationDescriptor: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let launchURL: URL
    public let allowedHosts: Set<String>
    public let style: BotWebPresentationStyle

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        launchURL: URL,
        allowedHosts: Set<String>,
        style: BotWebPresentationStyle
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.launchURL = launchURL
        self.allowedHosts = Set(allowedHosts.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        self.style = style
    }
}

public struct BotActionReceipt: Equatable, Sendable {
    public let operationID: String
    public let acceptedAt: Date

    public init(operationID: String, acceptedAt: Date) {
        self.operationID = operationID
        self.acceptedAt = acceptedAt
    }
}

public enum BotWebSecurityPolicy {
    static let maximumAllowedHostCount = 16
    static let maximumHostUTF8Bytes = 253
    static let maximumLaunchURLUTF8Bytes = 4_096
    static let maximumDescriptorIDUTF8Bytes = 128
    static let maximumContentDispositionUTF8Bytes = 1_024

    /// Nexus never injects an access token, cookies, or a guessed endpoint into
    /// a bot URL. Only the exact HTTPS host authorized by the descriptor may
    /// become a top-level navigation.
    public static func validate(
        _ descriptor: BotWebApplicationDescriptor
    ) throws {
        let descriptorID = descriptor.id.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !descriptorID.isEmpty,
              descriptorID.utf8.count <= maximumDescriptorIDUTF8Bytes
        else { throw BotExperienceError.malformedPresentation }

        guard descriptor.launchURL.absoluteString.utf8.count
                <= maximumLaunchURLUTF8Bytes,
              let host = canonicalHTTPSHost(for: descriptor.launchURL)
        else {
            throw BotExperienceError.invalidApplicationURL
        }

        guard let allowedHosts = validatedAllowedHosts(
            descriptor.allowedHosts
        ) else { throw BotExperienceError.malformedPresentation }

        guard allowedHosts.contains(host) else {
            throw BotExperienceError.disallowedApplicationHost
        }
    }

    public static func allowsNavigation(
        to url: URL,
        descriptor: BotWebApplicationDescriptor
    ) -> Bool {
        guard (try? validate(descriptor)) != nil,
              url.absoluteString.utf8.count <= maximumLaunchURLUTF8Bytes,
              let allowedHosts = validatedAllowedHosts(
                  descriptor.allowedHosts
              ),
              let host = canonicalHTTPSHost(for: url)
        else { return false }
        return allowedHosts.contains(host)
    }

    /// A main-frame response is renderable only when it remains on the exact
    /// descriptor host and is an ordinary HTML document. Redirect locations
    /// are evaluated again by `allowsNavigation`; 4xx/5xx bodies, downloads,
    /// PDFs and other active document types never enter the web surface.
    static func allowsTopLevelResponse(
        url: URL,
        statusCode: Int,
        mimeType: String?,
        canShowMIMEType: Bool,
        contentDisposition: String?,
        descriptor: BotWebApplicationDescriptor
    ) -> Bool {
        guard (200 ... 399).contains(statusCode),
              canShowMIMEType,
              allowsNavigation(to: url, descriptor: descriptor),
              let mimeType = mimeType?
                  .trimmingCharacters(in: .whitespacesAndNewlines)
                  .lowercased(),
              mimeType == "text/html"
                || mimeType == "application/xhtml+xml"
        else { return false }
        guard let contentDisposition else { return true }
        guard contentDisposition.utf8.count
                <= maximumContentDispositionUTF8Bytes,
              !contentDisposition.contains(","),
              !contentDisposition.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return false }
        let disposition = contentDisposition
            .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return disposition != "attachment"
    }

    /// Server trust remains entirely system-owned. Every method capable of
    /// sourcing a password, client certificate or stored credential is
    /// cancelled by the WKNavigationDelegate without consulting credential
    /// storage.
    static func allowsDefaultAuthenticationHandling(
        method: String
    ) -> Bool {
        method == NSURLAuthenticationMethodServerTrust
    }

    private static func validatedAllowedHosts(
        _ values: Set<String>
    ) -> Set<String>? {
        guard (1 ... maximumAllowedHostCount).contains(values.count) else {
            return nil
        }
        var result: Set<String> = []
        result.reserveCapacity(values.count)
        for value in values {
            guard let host = canonicalDNSHost(value), host == value else {
                return nil
            }
            result.insert(host)
        }
        return result.count == values.count ? result : nil
    }

    private static func canonicalHTTPSHost(for url: URL) -> String? {
        guard let components = URLComponents(
            url: url,
            resolvingAgainstBaseURL: false
        ),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let encodedHost = components.percentEncodedHost,
              !encodedHost.contains("%"),
              let rawHost = components.host,
              let host = canonicalDNSHost(rawHost)
        else { return nil }
        return host
    }

    /// Dynamic Mini Apps deliberately accept canonical DNS names only. This
    /// rejects every IP literal and alternate numeric spelling rather than
    /// trying to duplicate the OS resolver's evolving IPv4/IPv6 grammar.
    /// Host syntax validation cannot pin DNS answers or constrain arbitrary
    /// JavaScript/subresource connections, which is why the production
    /// service remains unavailable until a backend and network isolation
    /// contract exist.
    private static func canonicalDNSHost(_ rawValue: String) -> String? {
        let host = rawValue.lowercased()
        guard !host.isEmpty,
              host.utf8.count <= maximumHostUTF8Bytes,
              !host.hasSuffix("."),
              host.unicodeScalars.allSatisfy({ $0.isASCII })
        else { return nil }

        let labels = host.split(
            separator: ".",
            omittingEmptySubsequences: false
        )
        guard labels.count >= 2,
              labels.allSatisfy(isCanonicalDNSLabel),
              labels.contains(where: { label in
                  label.contains(where: isASCIILetter)
              }),
              labels.last?.contains(where: isASCIILetter) == true,
              !labels.contains(where: { $0.hasPrefix("xn--") }),
              !isSpecialUseName(labels: labels)
        else { return nil }
        return host
    }

    private static func isCanonicalDNSLabel(_ label: Substring) -> Bool {
        guard !label.isEmpty, label.utf8.count <= 63,
              let first = label.utf8.first,
              let last = label.utf8.last,
              isASCIIAlphaNumeric(first),
              isASCIIAlphaNumeric(last)
        else { return false }
        return label.utf8.allSatisfy {
            isASCIIAlphaNumeric($0) || $0 == 0x2D
        }
    }

    private static func isSpecialUseName(
        labels: [Substring]
    ) -> Bool {
        guard let finalLabel = labels.last else { return true }
        return [
            "arpa", "home", "internal", "invalid", "lan", "local",
            "localdomain", "localhost", "onion", "test",
        ].contains(finalLabel)
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        character.asciiValue.map {
            (0x61 ... 0x7A).contains($0)
        } ?? false
    }

    private static func isASCIIAlphaNumeric(_ value: UInt8) -> Bool {
        (0x61 ... 0x7A).contains(value) || (0x30 ... 0x39).contains(value)
    }
}
