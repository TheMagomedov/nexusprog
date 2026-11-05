# Feed media and ordinary-chat forwarding (2026-10-23)

Source implementation only. `FEED_ENABLED` defaults to false. No production
database, key, Docker container or running deployment was changed by this work.
Feed tables must be migrated and rollout rehearsed before enabling the flag.

## Upload bridge and downloads

1. Upload using the existing ordinary media API.
2. `POST /feed/media/prepare` with `{ "filename": "<owned-upload-uuid>.png" }`.
   This accepts a filename, never a filesystem path, external URL or client
   metadata. The authoritative registry must belong to the caller and be ready.
   Expired, deleting, protected E2EE/view-once and quarantined assets fail closed.
   The shared antivirus provider must return a clean verdict; disabled or
   unavailable scanning returns 503, not success. Size, hash and media format
   are validated off the event loop, with bounded input and probe timeout.
3. Use returned `document_id` and optional decimal-string `expected_revision`
   in a Feed command. Attachment creation verifies ownership, status, scan,
   content hash and revision again. Input order is retained. Canonical metadata
   and normalized `FeedMediaReference` rows are persisted in that transaction.
4. `GET`/`HEAD /feed/media/{document_id}/content` requires authentication and a
   currently visible Feed reference accessible to the viewer. This is not an
   impersonated uploader grant. A deleted/moderated source or Feed-only author
   block cannot supply a new grant. Responses are private/no-store; GET supports
   one bounded byte range and uses a secure no-follow regular-file descriptor.
   Missing/replaced files return a safe unavailable response, not a local path.

Reference registry pin `status=referenced, reference_kind=feed` protects accepted
media from orphan cleanup. Sticker GC also checks exact Feed references when
enabled; while disabled it conservatively retains that pin without querying new
Feed tables. Disabling the feature does not authorize deleting accepted blobs.

Cross-owner content dedup currently returns an explicit ownership/storage
conflict; it does not silently transfer another user's MediaDocument ownership.

## `POST /feed/forward`

```json
{
  "operation_id": "forward-example-1",
  "target_chat_id": "11111111-1111-4111-8111-111111111111",
  "client_message_id": "forward-example-1",
  "source": {
    "kind": "feed_comment",
    "post_id": "22222222-2222-4222-8222-222222222222",
    "comment_id": "33333333-3333-4333-8333-333333333333",
    "expected_revision": "3"
  },
  "include_author": true,
  "commentary": null
}
```

For `kind=feed_post`, omit `comment_id`. UUIDs above are schema examples, not
deployable fixture identifiers. Extra fields, client author/text/URL snapshots,
missing source revision and `include_author=false` are rejected. Commentary is
a separate optional prefix, never a replacement for canonical source content.

The server locks the post, comment if applicable, sorted media filenames and
documents, then the target. It checks the current source revision and visibility,
target membership, sanctions, channel permissions, personal-chat blocking,
publication approval and slow-mode policy. New commands consume the ordinary
message rate quota before media scanning; exact committed retries do not.
Secret/closed chat targets reject with `e2ee_required`; no plaintext fallback.

A successful transaction contains one Message, ordered MessageMedia references,
chat summary/unread updates, recipient journal/outbox rows and a global
account-scoped operation receipt. The receipt contains IDs only, not source
plaintext. Exact retry returns the same receipt after subsequent source removal;
different intent with the same operation ID conflicts. Reusing a client message
ID under another operation cannot create another copy.

Public channel posts expose the channel actor, not the private human publisher.
Media ownership is proven by normalized server-created MessageMedia/document/blob
rows, not by putting a private uploader ID into the public attribution DTO.
Ordinary HTTP/WS sends cannot inject `forward_info`; legacy forward only copies
it from an authorized source row.

Copy policy: authenticated-public Feed content becomes an immutable ordinary
chat copy. Later source edits, deletion or loss of Feed access do not erase an
already accepted chat copy. Recipients need current target-chat/message access
for a new media URL grant, not membership in the original source. A source link
is a read-only API `source_path`; client universal/deep-link navigation is not
claimed. Poll copies are read-only snapshots. Comment author and exact anchor
are retained. An immutable quote is included only if its source is still visible;
otherwise the copy contains an unavailable identity without cached quote text.

This endpoint does not accept topic or TTL overrides: the copy is in the main
chat, `ttl_seconds=null`, as ordinary message creation without a TTL. Receipt
`revision="1"` means creation receipt version, **not** plaintext `edit_revision`
(which starts at 0). Reject rather than truncate source text beyond the ordinary
message limit of 16,384 characters. Initial channel view count is zero; views
continue through the existing authenticated view endpoint.

## Evidence and remaining boundaries

The focused isolated run passed 122 unit/regression tests covering Feed inputs,
disabled guards, existing media authorization/TTL/view-once/sticker behavior.
A new runner-owned PostgreSQL cluster passed 27 media/forward tests: real
references, garbage-collection pins, unavailable files, ordered copies,
same-operation concurrency, immutable receipts, source revision/deletion/block,
target ACL, channel privacy, canonical poll/quotes and receiver media grants.
The antivirus provider, Redis quota, personal-privacy cache and live delivery
are mocked in these database tests. No deployed antivirus or device playback
claim follows from them. All owned test clusters were stopped after execution.

Still not complete B28 parity:

- Multi-recipient UI must currently send one unique operation and client-message
  ID per target and track individual receipts. No server parent-batch command.
- Existing ordinary-chat media uses bounded-expiry signed URLs. A **new** grant
  rechecks target membership, but an already-issued URL can work until expiry.
  Feed `/content` itself rechecks each new request; an already-open stream cannot
  retract bytes sent before revocation.
- GET checks the descriptor and recorded length, not a new full content hash on
  every request. Same-length out-of-band disk corruption after attachment is not
  detected there; attachment/forward scans do validate the hash.
- No trusted voice waveform, richer video/sticker preview pipeline or measured
  iOS/native playback proof yet. Voice duration is available.
- New forward events have durable WebSocket delivery, but this endpoint does not
  independently enqueue offline APNs/FCM notifications.
- Tombstone-reference retention is conservative; later Feed retention GC must
  explicitly remove expired references before reclaiming their blobs.
- Production migration, capacity/load tests and client adapter/deep-link/render
  acceptance remain separate release work.
