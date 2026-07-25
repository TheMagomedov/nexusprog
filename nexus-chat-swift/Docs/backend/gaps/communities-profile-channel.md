# Communities profile and channel capability gaps

## Scope

The native profile and channel states are implemented. The current
`NexusCommunitiesAPI` confirms contacts, users, profile photos, communities,
members, search, create/update/remove, join/invites/join requests and member
management. The capabilities below were not found in that contract.

## Required contracts

### Contact shared content

- paginated user posts;
- shared chat media;
- shared files;
- shared links;
- authorization/privacy rules for every collection;
- stable item IDs, cursors and deletion/edit versions.

### Channel identity and publication content

- canonical public share URL (do not require the client to invent one from an
  ID);
- paginated channel post history;
- post detail/version and deletion state;
- channel shared media, files and links;
- search cursor and typed result anchors;
- read-only/protected-content policy.

### Reactions, comments and forwarding

- reaction summary and current-user reaction mutation with idempotency;
- comments/thread identity, pagination, access rules and realtime events;
- forwarding eligibility and idempotent forwarding mutation;
- realtime sequence/version fields so reconnect and duplicate events are safe.

### Channel notification state

- fetch authoritative mute policy;
- mute/unmute or timed-mute mutation;
- idempotency key;
- multi-device realtime synchronization;
- explicit permission/rate-limit error schema.

### Gifts/economy

- catalog/ownership and channel-visible gift collections;
- entitlement, privacy, transfer and ledger semantics;
- these must remain a separate economy service rather than fake data returned
  by the communities endpoint.

## Common requirements

For each capability provide:

- environment base URLs and API version;
- authentication and authorization rules;
- exact request, response and error JSON schemas;
- pagination/cursor semantics and stable IDs;
- idempotency behavior for every mutation;
- rate limits;
- REST and WebSocket event catalog with ordering/version fields;
- push behavior where relevant;
- media URL lifetime, refresh and encryption rules;
- staging fixtures and integration-test credentials with secrets excluded from
  source control.

## Client enablement criteria

Production unavailable states can be removed only after the contract is
documented, implemented in `NexusCommunitiesAPI`, verified against staging and
covered by decoding, authorization, duplicate-event and reconnect tests.
