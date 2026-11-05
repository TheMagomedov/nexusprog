# Story audience v2: explicit selected recipients

Source implementation only; deployment, a real-device iOS test and cross-client
acceptance are separate gates. No live data or schema migration is required by
this change. AI services are outside this contract and remain removed.

## Why this contract exists

The iOS handoff dated 2026-10-22 (B30.6) describes an old adapter encoding
"selected" as `audience=contacts` plus `include_user_ids`. The legacy server
discarded those IDs and published to its ordinary contacts/shared-chat audience.
That request must not silently produce a wider audience.

`POST /stories/` now rejects an unversioned/v1 nonempty include list with HTTP 409,
`detail.code=story_audience_version_required`, before creating a story. Upgrade
the adapter explicitly; do not retry that error after dropping include IDs.

## Request

```json
{
  "caption": "Synthetic selected story",
  "media_type": "text",
  "audience": "contacts",
  "audience_version": 2,
  "audience_mode": "selected",
  "include_user_ids": ["10000000-0000-0000-0000-000000000002"],
  "exclude_user_ids": []
}
```

`audience_version` is the request contract version, not a mutable-object revision.
It defaults to 1. Supported explicit modes for version 2 are `contacts`,
`selected`, and `global`; version 2 requires a mode. A supplied legacy `audience`
must agree: selected maps to legacy contacts, the other modes map to themselves.
Unknown versions/modes fail validation. `close_friends` is not implemented.

- `contacts`: preserves the existing policy: the owner's contacts **or people
  sharing an undeleted chat**, less excluded/blocked users. This is not a new
  stricter address-book-only audience. Include IDs are rejected, not added.
- `selected`: only explicitly selected existing, nondeleted accounts, less
  exclusions and either-direction blocks. A selected noncontact is allowed.
  Contact/shared-chat relationships never enlarge this mode. Duplicates and
  owner IDs are removed; the owner retains access. At least one non-owner ID
  must remain after exclusions. If all selected users later block the owner,
  no fallback broadening occurs.
- `global`: remains reserved for the already-authorized official news channel;
  this change does not grant publishing rights or expose personal stories.
  Channel requests with audience filters or a restricted v2 mode are rejected,
  not silently converted into global stories.

Include/exclude limits remain 200 entries each; source media/lifetime/size checks
are unchanged. The existing `user_stories.audience` string and include/exclude
JSON fields store the result (`selected` for explicit selection).

## Responses, events and old clients

Every story response and `story_created` event includes additive fields
`audience_version: 2` and `audience_mode`. For selected stories, the historical
`audience` field remains `contacts` to preserve older enum decoders. Upgraded
clients must display `audience_mode`, never infer selection from include counts
or the compatibility field. Counts remain owner/admin-only; recipient IDs are
not exposed by the response/event.

Existing Android source uses a string audience and an unknown-field-tolerant
JSON decoder; its publisher sends empty include IDs and therefore retains the
old path. No client source is changed here. This is not proof that every old
build is compatible: verify the particular iOS/Android/Web build before rollout.
An old iOS adapter encoding selected without version 2 must show the explicit
unsupported/update error; it must not claim the selected action succeeded.

## Precedence and errors

For selected story REST reads, media authorization and realtime recipient
selection: owner access; otherwise either-direction block denies; exclude denies;
an include ID grants; all others deny. Empty/corrupt include state therefore
grants nobody except the owner. Existing expiry/deletion checks apply at entry
points before exposing an active story. A previously downloaded copy cannot be
erased remotely; signed-media expiry and revocation are separate existing media
delivery constraints, not a guarantee introduced by audience version 2.

| HTTP | `detail.code` | Meaning |
| --- | --- | --- |
| 409 | `story_audience_version_required` | Legacy request contains include IDs or a new mode |
| 400 | `story_audience_mode_required` | v2 request omitted mode |
| 409 | `story_audience_conflict` | Explicit legacy field contradicts the mode |
| 409 | `story_include_requires_selected_audience` | Include IDs used with contacts |
| 409 | `story_channel_audience_conflict` | Channel request attempts recipient restrictions |
| 400 | `story_selected_audience_empty` | No effective non-owner selected recipient |

Existing unknown-user (400), personal-global (403), channel authorization and
schema-validation errors remain in force. Errors contain no private user list.

## Verification and rollout gate

`tests/test_stories_audience_v2.py` covers ambiguous input rejection, unknown
versions/modes, selected noncontacts, contacts/shared peers outside selection,
include/exclude overlap, block precedence, metadata/media guard parity,
realtime recipients, compatible responses and commit/no-commit behavior.
These tests use synthetic users and mocks, not the production database.

Still required before enabling this in a client: advertise support through the
approved capability manifest; update iOS publishing/display/error handling;
run real PostgreSQL/Redis staging tests and two-account/device media, expiry,
blocking and WS delivery acceptance. Do not claim runtime readiness from unit
tests, do not change existing user data, and do not enable this solely because
the old backend already stores an `audience` string.
