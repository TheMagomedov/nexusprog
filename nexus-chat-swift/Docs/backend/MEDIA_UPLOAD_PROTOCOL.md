# Media upload protocol

## Confirmed contract

| Operation | Contract | Статус |
|---|---|---|
| Avatar | `POST /files/avatar`, multipart field `file`, JPEG/PNG/WEBP/GIF, max 25 MiB; animated avatar may require entitlement | EXISTS_AND_VERIFIED |
| Message/story media | `POST /files/upload`, multipart field `file`; image/video/audio/document | EXISTS_AND_VERIFIED |
| Send message after upload | place returned attachment in `attachments` of `POST /messages/` with stable `client_temp_id` | EXISTS_AND_VERIFIED |

Upload response may include `url`, `type`, `name`, `size`, `mime`, dimensions, duration and thumbnail; optional fields may be absent. The current message client strictly requires only URL and supplies validated local metadata for the outgoing attachment.

## Safety and limitations

- Backend upload has no universal `Idempotency-Key`; retry after uncertain result can duplicate an asset: **MISSING**.
- Maximum generic upload size is entitlement/security-policy dependent; client must handle 413 and server `maxBytes`: **EXISTS_AND_VERIFIED**.
- Current multipart assembly is foreground and buffers the body in memory; background/resumable upload is not implemented: **EXISTS_BUT_INCOMPLETE**.
- Server contract for resumable chunks/checksum/commit/abort was not found: **MISSING**.
- Media URL is an opaque signed capability and must never be reconstructed or logged.
