# Ordinary media reliability slice — 2026-07-15

This slice covers replayable chat image, video, audio and document resources.
Protected and view-once resources are explicitly excluded and fail before any
refresh or ordinary-download request.

Implemented contract:

- exact authenticated `POST /files/media-url/refresh` with JSON `{"url": ...}`;
- `expectedAccountID` ownership gate on every refresh request;
- legacy refresh timing: missing/invalid expiry, five-minute margin, and URLs
  whose advertised lifetime is over two hours;
- HTTPS-only Nexus host and legacy media-path allowlist for source, refreshed,
  redirect and final URLs;
- 16 KiB refresh-response limit, 4,096-character URL limit and 128 MiB
  foreground document limit;
- one automatic refresh after an image/AVFoundation failure, then explicit
  retry to avoid loops;
- user-initiated document download to an account-scoped temporary file,
  followed by native Quick Look/share; account teardown cancels tasks and
  purges prepared documents.

Background/resumable document download remains blocked. The available backend
contract does not define `Range` support, ETag or immutable asset version,
partial-file checksum, signed-URL renewal during resume, or whether a resumed
request may reuse a pre-refresh capability. Implementing background URLSession
reattachment without those rules could mix versions, replay an expired signed
URL, or expose an account capability after account switching. The current
foreground flow intentionally performs no speculative Range/resume behavior.
