# P10 readiness — historical design proposal from P9

**Current implementation:** see [PHASE10_BOUNDARY.md](PHASE10_BOUNDARY.md).
The t4/t7 read provider has bounded local-preview qualification in
[PHASE10_VERIFICATION.md](PHASE10_VERIFICATION.md); this note
preserves the earlier P9 inspection and its line references. Its proposal to
avoid complete in-memory snapshots was adapted because existing native accessors
cannot throw safely inside a mutation. P10 instead prepares a complete verified
decoded cache before the caller, capped at 128 MiB of key/value bytes and 1,000,000
rows; that byte cap is not an RSS bound. Atomic live draft/history/outbox enqueue
and transfer of sender ownership below remain pending, not implemented by P10.

Inspected against P9 working sources on 2026-10-22. This is a proposed next implementation, not a completed cutover. P9 captures committed native transactions in NXH1; native history queries, decoding, views and sending retain their current behavior.

The smallest useful next milestone is **actual committed reads of the message index and history rows (t4 and t7) from Rust**, including scrolling. Keep native decoding and mutation logic for this milestone. Independent outbox ownership requires a later, separately qualified transition.

Paths are repository-relative. Line references describe the inspected P9 sources.

| Inspected seam | Required handling |
| --- | --- |
| telegram-ios/submodules/Postbox/Sources/Postbox.swift:824, :4780 | Public getMessage delegates through the index and history table. Replacing only this accessor misses direct table consumers. |
| telegram-ios/submodules/Postbox/Sources/MessageHistoryTable.swift:758, :790, :805, :3253 | Top message, point lookup, groups and scrolling use different ValueBox reads. Fetch also uses tag/custom-tag/thread indices. Promote every read of a selected table, including ranges, key enumeration and counts. |
| telegram-ios/submodules/Postbox/Sources/MessageHistoryIndexTable.swift:202, :282, :345 | Message ID → timestamp/index and namespace discovery are separate. Invalidate the namespace cache on promotion and external commits; preserve timestamp rekeys. |
| telegram-ios/submodules/Postbox/Sources/MessageHistoryViewState.swift:43, :1385 | Windows fetch by anchor, namespace, tags and threads. Point-lookup parity does not qualify scrolling or hole boundaries. |
| telegram-ios/submodules/Postbox/Sources/MessageHistoryTable.swift:2414, :2650 | Native decoding/rendering interprets attributes, media, peers and associated content. Reading Rust bytes through this decoder preserves the UI; it does not establish independent codecs. |
| telegram-ios/submodules/Postbox/Sources/ChatListTable.swift:376, :404 | Chat-list replay reads the top message during the native transaction. It needs staged read-your-writes before Rust acknowledges that commit. |
| telegram-ios/submodules/Postbox/Sources/Postbox.swift:2750, :2864, :2965, :3551 | Replay, table flushing, NXJ capture and NXH seal precede native commit. Current durable publication gating belongs to P8 drafts; P9 history draining is asynchronous. History authority needs its own completion/publication gate. |
| telegram-ios/submodules/Postbox/Sources/ViewTracker.swift:230, :290, :545, :629 | History/unsent views have cached state, replay, external refresh and immediate subscription emissions. Fence all four paths. |
| telegram-ios/submodules/Postbox/Sources/MessageHistoryUnsentTable.swift:35, :40, :45; telegram-ios/submodules/TelegramCore/Sources/Account/Account.swift:1413 | t11 stores only message-ID membership. Its view feeds the existing pending-message manager; it is not a standalone durable outbox. |
| telegram-ios/submodules/TelegramCore/Sources/State/PendingMessageManager.swift:409, :474, :593, :1938, :2272 | Newly observed IDs begin sending. Payload lookup, media upload, protocol requests and acknowledgement handling remain native. |
| telegram-ios/submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift:572, :581, :680, :1314 | Enqueue transforms media, constructs records and commits native additions. All producers must converge on the same durable operation boundary. |
| telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:3411, :8181; telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift:4811 | Visible composer clearing and persistent interface-state saving are scheduled separately from enqueue. NXH draft cursor witnesses preserve order, not atomic send semantics. |

**P10.1: implement a real Rust read provider.**

1. Add cursor-pinned beginRead/get/exists/ordered-range/scan/count/endRead APIs. Requests identify the exact source, epoch, committed cursor and versioned key policy. Bound pages/bytes; stale cursors, corruption and missing storage are errors, never “message absent.”
2. NXH currently pages by (table, keyBase64), at nexus-core/src/storage/native_history.rs:711. **Base64 order is not native decoded-key order.** Add an audited derivable query index over decoded BLOB keys and signed INTEGER keys. t4/t7 composite BLOB keys retain their exact byte order; do not reinterpret signed components. Preserve direction and each API’s inclusive/exclusive bounds; native range reads and range deletes differ. Do not sort whole accounts in RAM or compare encoded keys.
3. Introduce a scoped ValueBox read adapter at t4/t7 construction, covering every read path. Keep physical native access separate for capture/parity/recovery. Other tables remain explicitly native under the same verified native transaction version; this scope is not “all history independent.”
4. Implement a transaction overlay for staged updates, deletions and rekeys; merge it into Rust ranges/counts. Never fall back to an entire native table because one key changed. Native chat-list replay and derived indices must continue to see their own staged writes.
5. Fence entry against native version and NXH/NXJ witnesses under the source lock. After native commit, drain the complete history transaction, install the new read cursor and invalidate caches before views/subscriber success. Preserve the caller result and retry publication, not the mutation closure. Carry forward P8 protections for external writers and reentrant callbacks. Use a queue-owned transport, not a synchronous wait on a worker that needs Postbox.
6. Emit promotion/read receipts naming the exact tables and cursor. Retain native rows as recovery projections. A missing promoted Rust database must not silently reopen a native-only provider.

Acceptance requires actual provider-read proof using temporary projection suppression/restoration in isolated QA, then point/range/group/top-message checks, restart, injected storage failure, external commits and reentrant subscribers. Exercise equal timestamps, signed-ID boundaries, server-ID/timestamp rekeys, deletion, albums, threads, holes, tags, edits, associated media and chat-list previews. Measure first-open and scrolling on a large fixture. P9 byte parity is a prerequisite, not this test.

**P10.2: make live draft consumption + enqueue one Rust operation.**

The independent store already implements enqueue_from_draft/outbox transitions (nexus-core/src/storage/messaging.rs:253, :421, :479), but does not own live NXJ/NXH data. NXJ1, NXH1 and the independent message store are separate databases. Sequential calls to them are not one atomic transaction.

Define a live command with durable operation ID, exact draft revision/raw witness, complete normalized payloads, stable client IDs, grouping/reply/thread/schedule data and retained media references. One canonical Rust transaction must consume the draft, create history/outbox records and persist idempotency. Preserve unknown attributes losslessly; stale drafts must fail without clearing newer input.

Persist the command and projection intent before native mutation. Apply compatibility projection and its operation-ID receipt in one native transaction. Restart retries must find that receipt instead of duplicating messages. Acknowledge projection before exposing send-ready work or clearing the visible composer. Keep input/pending intent on errors. Current nonthrowing Postbox closures cannot retroactively abort a partially executed enqueue after a Rust error; preparation therefore belongs before mutation.

**t11 needs a persisted single-owner fence before dispatch ownership changes.** Its native subscription already starts sending. Inventory producers and acknowledgement writers: albums/uploads, forwarding, schedules/ephemeral sends, share extension, edits, secret operations, retries and server-ID reconciliation. Rust needs durable claim/lease, cancel/failure/retry, upload-resource state, deduplicated acknowledgements and restart recovery. Exactly one owner epoch may dispatch. First qualify against a fake transport with network disabled. An NXH ACK or paired draft/history cursor is not dispatch authorization.

The next implementation should complete P10.1 for t4/t7, then the live atomic enqueue/projection contract. Independent codecs, search semantics and remaining dependencies stay pending. No source retirement is justified by this note.

Existing source-corruption behavior also remains bounded: account opening still passes removeDatabaseOnError based on supplementary-process status (telegram-ios/submodules/TelegramCore/Sources/Account/Account.swift:268). P9 protects enabled sources from unsupported Postbox schema/drop paths after normal database opening; it does not change all lower-level corruption handling before Postbox initialization. Normal restart/missing-Rust tests cannot establish complete native-corruption recovery.
