import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import Testing
@testable import NexusMessaging

@Suite("Backend handoff 0035 media documents")
struct BackendHandoff0035MediaTests {
    private let origin = URL(string: "https://api.nexus-corp.ru")!

    @Test("Canonical media document resolves only Nexus signed variants")
    func canonicalDocument() throws {
        let document = try MediaDocumentWireCodec.decode(
            Data(Self.documentJSON.utf8),
            relativeTo: origin
        )

        #expect(document.id == "11111111-1111-4111-8111-111111111111")
        #expect(document.revision == 3)
        #expect(document.isReady)
        #expect(document.primary?.mimeType == "video/mp4")
        #expect(
            document.primary?.url.absoluteString
                == "https://api.nexus-corp.ru/files/media/example.mp4?expires=9999999999&signature=REDACTED"
        )
        #expect(document.variant(role: "poster")?.mimeType == "image/jpeg")
    }

    @Test("Foreign media-document host is rejected")
    func foreignDocumentHost() {
        let unsafe = Self.documentJSON.replacingOccurrences(
            of: "/files/media/example.mp4?expires=9999999999&signature=REDACTED",
            with: "https://evil.example/example.mp4"
        )
        #expect(throws: (any Error).self) {
            try MediaDocumentWireCodec.decode(
                Data(unsafe.utf8),
                relativeTo: origin
            )
        }
    }

    @Test("KLIPY exception is exact HTTPS host only")
    func klipyHostBoundary() throws {
        let allowed = try KlipyMediaURLPolicy.resolve(
            "https://static.klipy.com/path/full.gif?token=opaque"
        )
        #expect(allowed.host == "static.klipy.com")

        for raw in [
            "http://static.klipy.com/path/full.gif",
            "https://cdn.static.klipy.com/path/full.gif",
            "https://static.klipy.com.evil.example/path/full.gif",
            "https://user:password@static.klipy.com/path/full.gif",
            "/path/full.gif",
        ] {
            #expect(throws: (any Error).self) {
                try KlipyMediaURLPolicy.resolve(raw)
            }
        }
    }

    @Test("Nexus GIF prefers ready muted MP4 document and retains legacy URL")
    func nexusGIFReceipt() throws {
        let attachment = try decodeAttachment(
            provider: "nexus",
            url: "/static/gifs/example.gif",
            nestedDocument: Self.documentJSON
        )

        #expect(attachment.kind == .gif)
        #expect(attachment.provider == "nexus")
        #expect(attachment.documentID
            == "11111111-1111-4111-8111-111111111111")
        #expect(attachment.documentRevision == 3)
        #expect(attachment.document?.hasAudio == false)
        #expect(attachment.remoteURL?.path == "/files/media/example.mp4")
        #expect(attachment.playbackURL == attachment.remoteURL)
        #expect(attachment.posterURL?.path == "/files/media/example-poster.jpg")
        #expect(attachment.legacyURL?.path == "/static/gifs/example.gif")
    }

    @Test("KLIPY GIF stays a direct provider reference without a document")
    func klipyGIFReceipt() throws {
        let attachment = try decodeAttachment(
            provider: "klipy",
            url: "https://static.klipy.com/example-full.gif",
            nestedDocument: nil
        )

        #expect(attachment.kind == .gif)
        #expect(attachment.isKlipyReference)
        #expect(attachment.documentID == nil)
        #expect(attachment.remoteURL?.host == "static.klipy.com")
        #expect(attachment.attribution == "Powered by KLIPY")
    }

    @Test("Legacy sticker image remains usable when document is absent")
    func legacyStickerFallback() throws {
        let attachment = try decodeAttachment(
            provider: "nexus",
            url: "/static/stickers/nexus_essentials/hello.png",
            nestedDocument: nil,
            type: "sticker"
        )

        #expect(attachment.kind == .sticker)
        #expect(attachment.document == nil)
        #expect(
            attachment.remoteURL?.absoluteString
                == "https://api.nexus-corp.ru/static/stickers/nexus_essentials/hello.png"
        )
    }

    @Test("Old cached attachment decodes with new optional fields absent")
    func cachedAttachmentCompatibility() throws {
        let data = Data(
            #"{"assetID":"old","kind":"photo","remoteURL":"https:\/\/api.nexus-corp.ru\/files\/media\/old.jpg","thumbnailURL":null,"fileName":null,"mimeType":"image\/jpeg","byteCount":12,"duration":null,"isProtected":false,"isViewOnce":false}"#.utf8
        )
        let value = try JSONDecoder().decode(MediaAttachment.self, from: data)
        #expect(value.assetID == AssetID("old"))
        #expect(value.documentID == nil)
        #expect(value.provider == nil)
    }

    private func decodeAttachment(
        provider: String,
        url: String,
        nestedDocument: String?,
        type: String = "gif"
    ) throws -> MediaAttachment {
        let documentFragment = nestedDocument ?? "null"
        let payload = """
        {
          "id":"message-1",
          "client_temp_id":"client-1",
          "chat_id":"chat-1",
          "sender_id":"user-1",
          "is_mine":true,
          "created_at":"2026-07-17T09:02:00Z",
          "server_sequence":7,
          "revision":2,
          "attachments":[{
            "id":"asset-1",
            "type":"\(type)",
            "provider":"\(provider)",
            "url":"\(url)",
            "thumbnail":"\(provider == "klipy" ? "https://static.klipy.com/example-preview.gif" : "/static/gifs/example-preview.gif")",
            "attribution":"\(provider == "klipy" ? "Powered by KLIPY" : "Nexus GIFs")",
            "document_id":\(nestedDocument == nil ? "null" : "\"11111111-1111-4111-8111-111111111111\""),
            "document_revision":\(nestedDocument == nil ? "null" : "3"),
            "document":\(documentFragment)
          }]
        }
        """
        let context = MessagingContext(
            accountID: AccountID("user-1"),
            chatID: ChatID("chat-1"),
            currentUserID: UserID("user-1")
        )
        let message = try LegacyMessageCodec.decodeReceipt(
            Data(payload.utf8),
            context: context,
            fallbackClientMessageID: ClientMessageID("client-1"),
            mediaBaseURL: origin
        )
        guard case let .media(_, attachments) = message.content,
              let attachment = attachments.first
        else { throw NexusError.decoding }
        return attachment
    }

    private static let documentJSON = #"""
    {
      "id":"11111111-1111-4111-8111-111111111111",
      "kind":"animation",
      "status":"ready",
      "revision":3,
      "width":480,
      "height":270,
      "duration_ms":2400,
      "codec":"h264",
      "has_audio":false,
      "attributes":{"loop":true,"provider":"nexus"},
      "primary":{
        "role":"primary",
        "mime_type":"video/mp4",
        "byte_size":245760,
        "sha256":"1111111111111111111111111111111111111111111111111111111111111111",
        "url":"/files/media/example.mp4?expires=9999999999&signature=REDACTED",
        "width":480,
        "height":270,
        "duration_ms":2400
      },
      "variants":[{
        "role":"poster",
        "mime_type":"image/jpeg",
        "byte_size":18432,
        "sha256":"2222222222222222222222222222222222222222222222222222222222222222",
        "url":"/files/media/example-poster.jpg?expires=9999999999&signature=REDACTED",
        "width":480,
        "height":270,
        "duration_ms":null
      }],
      "created_at":"2026-07-17T09:00:00Z",
      "updated_at":"2026-07-17T09:01:00Z"
    }
    """#
}
