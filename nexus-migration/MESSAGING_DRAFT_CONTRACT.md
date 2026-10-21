# Rich composer drafts: independent storage contract

Status: P5 foundation, 21 October 2026. The current native composer and its
existing storage remain authoritative. This phase does not switch a screen,
send a message, enable a server, or claim complete chat migration. New code is
written from the behavioral requirements below; no legacy implementation is
translated into Rust. Legacy names in the inventory identify migration inputs,
not types imported by the independent runtime.

## Inventory of the current public state

Reviewed sources: `telegram-ios/submodules/ChatInterfaceState/Sources/ChatInterfaceState.swift`,
`telegram-ios/submodules/AccountContext/Sources/ChatController.swift`,
`telegram-ios/submodules/TelegramCore/Sources/ChatInputContent/ChatInputContentModel.swift`,
and `telegram-ios/submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift`.
Paths refer to the preserved native presentation boundary.

| Public field | Information which must survive export and restoration |
| --- | --- |
| `timestamp` | Source timestamp without rounding or substitution by import time. |
| `composeInputState` | Structural content tree and structural selection; plain text and UTF-16 ranges are additional projections, not replacements. |
| `composeDisableUrlPreviews` | Ordered list of excluded preview URLs. |
| `replyMessageSubject` | Full message identity; optional quote text, entities, media and offset; optional todo-item or poll-option inner subject. |
| `forwardMessageIds` | Ordered complete message identities, preserving missing versus empty. |
| `forwardOptionsState` | `hideNames`, `hideCaptions`, and live `unhideNamesOnCaptionChange`. |
| `editMessage` | Message identity, separate rich input state, disabled previews, optional maximum length and caption-above-media setting. |
| `selectionState` | Selected message identities. This is distinct from text selection. |
| `messageActionsState` | Closed keyboard message, dismissed keyboard message, processed setup reply, closed pinned message, closed peer-specific pack setup, dismissed contact phone number. |
| `historyScrollState` | Full message index and relative offset, not just a message timestamp. |
| `mediaRecordingMode` | Audio/video selection. |
| `mediaDraftState` | Audio or video draft metadata and references described below. |
| `silentPosting` | Boolean preference of this composer. |
| `inputLanguage` | Optional language identifier. |
| `sendMessageEffect` | Optional exact 64-bit effect identity. |
| `postSuggestionState` | Optional edited-original identity, currency amount and scheduled timestamp. |

`effectiveInputState`, `historyScrollMessageIndex` and
`synchronizeableInputState` are derived projections. An export may record them
for parity checks but must not use them to overwrite the structural source.
The synchronizeable projection can be text/entities **or a structured page**.
Media-only and table-only drafts are real content even when plain text is empty.

### Rich input subfields

- Input: `content` and `selection`. Content has a schema version and ordered
  blocks. Selection has start/end positions; each position has a tree path of
  `{blockIndex, slot}` steps and an offset. Preserve direction and paths.
- Runs: exact Unicode text and inline bold, italic, monospace, strikethrough,
  underline, spoiler, optional formula and optional entity. Entities include
  mention, URL, date and custom emoji with identity/animation setting.
- Paragraph: style (body or heading), list membership (bullet/ordered/checklist,
  indentation, optional checked state) and runs. Code: optional language/runs.
  Pull quote: runs/author runs. Block quote: nested content/collapsed/author runs.
- Media block: ordered items, optional display width, alignment, display mode,
  caption runs. Each item includes media descriptor, kind, natural size and
  spoiler state. Binary content must use account-owned resource references.
- Table: column widths; rows with optional height; cells with runs, optional
  RGBA background, horizontal/vertical alignment, header state, colspan/rowspan.
- Preserve unknown block/entity fields. The P5 store transports and retains
  structural data; it does not claim to implement the editor's layout algorithm.

### Recording and resource subfields

Audio has local resource identity, byte size, duration, waveform, optional trim
range and optional resume data. Video has duration, preview frames, frame-update
timestamp and optional trim range. UIKit images, media objects and local paths
must be exported through a platform adapter to owned resources/descriptors;
they cannot be converted to text or treated as safely imported file paths.

There are important limits in the existing persisted representation:

- `forwardOptionsState.unhideNamesOnCaptionChange` is live state but is not
  written by its legacy Codable implementation.
- Video preview `frames` are live UIImage values and are not encoded there.
- A custom emoji's resolved file object is not part of its encoded identity.

Therefore a database-only exporter cannot promise recovery of those transient
objects. A future live-state export must capture them before transition, or
explicitly identify reconstructible/missing values. P5 does not fabricate them.

## Independent envelope and scope requirements

The owner is explicit. Scope is `(account ID, actor ID, conversation ID, optional
thread ID)`; a missing thread and an empty string must not alias. IDs are opaque and
must not be narrowed to 32-bit numbers. Draft identities and message identities
are different. An identity mapping keeps original namespace components until
their own mapping is proven reversible.

The independent document stores rich fields and extension metadata, plus a
UTF-16 text/selection/entities projection when supplied. Offsets count UTF-16
code units; emoji, combining characters and surrogate-pair boundaries are
tested explicitly. The projection never silently replaces the structural tree.
Unknown JSON objects, arrays, strings and arbitrary-precision numbers survive
read/write/reopen. Binary assets are out of band; storing their descriptor does
not certify that their bytes have been imported.

Each slot has a revision. Save, clear and consume compare an expected revision
and use explicit request identities. The same request can be reconciled without
executing twice; a changed payload under that identity is a conflict. Clear and
consume advance the slot even when its visible body becomes empty, preventing
an older asynchronous save from resurrecting a consumed draft. The consume
result is a retained draft payload and receipt; it is **not** a sent message,
server acknowledgement or a transaction with a future message outbox.

Durable storage commits before reporting success. Failed/ambiguous writes fence
the handle until reload; reload reconciles storage without replaying a mutation.
Closing a handle revokes it. A future UI adapter must also enforce account
generation ownership and cancel queued work before commit. No automatic
fallback to the old draft writer is allowed after a new write begins.

## Qualification boundary

The synthetic Swift → C ABI → Rust harness must cover complete rich payloads,
structural content, UTF-16 selection/entities, unknown metadata, account/chat/
thread isolation, restart, revisions, idempotent retries and late-save rejection
after consume/clear. Byte-size and malformed input failures must preserve the
previous durable value. This proves the foundation only. Native export,
resource-copy integrity, visible composer restoration, keyboard/IME behavior
and a production source switch need separate qualification before activation.

## P5 API (qualification only)

The additive C bridge keeps the existing four buffer functions and response
ownership rules. Requests still use `{version:1, command:{...}}`:

| Operation | Input | Result |
| --- | --- | --- |
| `messaging_draft_open` | Absolute private database `path`, `context:{accountID,actorID}` | Integer `session`. |
| `messaging_draft_execute` | `session`, `scope:{accountID,actorID,chatID,threadID?}`, `command_json` | `result_json`, a UTF-8 JSON string. |
| `messaging_draft_snapshot` | `session`, `scope` | `snapshot_json`, one scope's independent state including receipts. No media bytes. |
| `messaging_draft_reload` | `session` | `reloaded:true`; no mutation replay. |
| `messaging_draft_close` | `session` | `closed:true`; further use fails. |

The embedded command is one of:

```json
{"op":"read"}
{"op":"save","operationID":"UUID","expectedRevision":0,"atMilliseconds":1792550000123,"document":{"id":"UUID","text":"A😀B","selection":{"offset":1,"length":2}}}
{"op":"clear","operationID":"UUID","expectedRevision":1,"atMilliseconds":1792550000123,"draftID":"UUID"}
{"op":"consume","operationID":"UUID","expectedRevision":1,"atMilliseconds":1792550000123,"draftID":"UUID"}
```

`result_json` contains `{revision,draft}`; consume additionally returns
`consumed`. An idempotent replay can return an older receipt even when current
state has advanced: a future UI must not install that historic receipt as its
latest projection. Read the slot to reconcile. Large values remain JSON strings
at the Swift envelope boundary so Foundation never rounds their numeric values.
Malformed JSON and duplicate object keys are rejected before domain execution.
The object key `$serde_json::private::Number` is also rejected, including an
escaped spelling such as `\u0024serde_json::private::Number`. This prevents the
JSON library's internal arbitrary-precision marker from silently converting an
unknown object into a number. An ordinary string value containing that text is
allowed. A future importer must retain the original source and report this
unsupported key; it must not remove, rename or coerce it implicitly.

Known top-level `text`, optional UTF-16 `selection:{offset,length}` and
`entities:[{type,offset,length,...}]` are validated. The optional structural
`content`, `structuralSelection`, `composeInputState` and all richer fields are
retained without narrowing. This accepts a structural-only document without
requiring fictitious text. It does not certify the validity of every future
editor block or prove native media availability.

The dedicated SQLite database has its own application ID (`NXD1`), immutable
account/actor owner metadata and indexed per-scope rows. Opening one slot never
requires loading message history or every other slot. Existing app databases
and Feed databases are not accepted as this database. The Swift adapter is
located under `nexus-migration/swift-bridge/` and is not composed into the app.

## Capacity and production prerequisites

A draft document is limited to 8 MiB of serialized JSON. The complete persisted
state of one slot, including receipts and retired draft identities, is limited
to 64 MiB. Each slot accepts at most 65,536 operation receipts and 65,536 retired
draft identities. A limit failure leaves the previously committed state intact.
Receipts currently retain complete historical results, so frequent large-draft
autosaves can reach the byte limit before the receipt count limit.

Receipts and retired identities are not automatically pruned. Production
activation requires a qualified compaction policy with a durable acknowledged
operation watermark or session-generation fence that rejects every earlier
client, plus a recovery export and tests proving stale autosaves cannot revive
cleared or consumed drafts. Merely deleting old receipts or resetting slot
revisions would break the current retry and retirement guarantees. Until that
policy and the native exporter/restorer are qualified, this remains an isolated
foundation rather than the application's active composer storage.
