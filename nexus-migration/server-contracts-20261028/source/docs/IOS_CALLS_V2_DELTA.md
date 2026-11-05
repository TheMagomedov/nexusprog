# iOS calls / PushKit: additive delta, 23 October 2026

Status: source implementation and isolated unit tests; **not deployed and not
physical-device acceptance**. No database migration, user mutation or key
rotation is required by this delta. This is a bounded implementation of B29,
not a claim that every B29/B31 requirement is complete.

## ICE and authoritative setup

`GET /calls/ice-servers` retains `iceServers` for installed Web/Android clients
and additionally returns the identical array as `ice_servers`. `ttl` remains
seconds. If TURN is not configured, the existing STUN-only fallback remains;
this must NOT be reported as a successful forced-relay qualification.

`GET /calls/{id}/setup` adds:

- `revision`: positive integer from the persisted call record (legacy fallback 1).
- `ice_servers`: the same user-scoped ICE configuration, or `[]` for terminal calls.
- `ice_servers_ttl`: seconds, or 0 for terminal calls.

Existing offer/answer/ICE/status fields are unchanged. Responses remain
`Cache-Control: private, no-store`. Terminal setup does not mint TURN credentials.
`revision` is a **call state revision, not an ordered stream cursor/watermark**.
Remote ICE is still bounded Redis state; it is not made durable by this change.
Snapshot/subscribe gaps and complete ICE-restart recovery still need an agreed
client protocol and integration tests.

## APNs deadline

Each VoIP attempt sets `apns-expiration` to the earlier of the committed
`expires_at` and server-now + 5 seconds, rounded down to a whole Unix second.
An absent/malformed/timezone-less/elapsed deadline suppresses the send. The
deadline is checked again before each provider attempt, including after a slow
previous request. This does not retract an already accepted provider push;
clients still need CallKit presentation and terminal reconciliation.

## Delivery capability v2 (additive client opt-in)

For each active iOS VoIP session, the server sends an individual PushKit payload
with optional `delivery_capability_v2`, alongside existing `delivery_secret`
and `call_delivery_secret`. Never batch one v2 bearer across different sessions.
The bearer is opaque to clients; its current version is `ncd2`. It is signed
with a domain-separated existing server HMAC helper and binds:

- call ID and recipient account;
- authoritative `UserSession.id` (the device-session boundary);
- an HMAC fingerprint of the exact normalized VoIP token registration;
- the absolute ringing deadline.

No raw provider token is embedded in it. Do not log, persist in analytics or
put it in a URL. No new server signing key is introduced or rotated.
The field is also redacted from structured Sentry spans, context, tags,
breadcrumbs and mistakenly supplied URL/query diagnostics.

A supporting client selects v2 by posting the exact `delivery_capability_v2`
JSON field to the existing `POST /calls/{id}/native-delivered` or
`POST /calls/{id}/native-reject`. Presentation fields (`source`, `displayed`,
`surface`) retain their existing contract. A v2 bearer never authorizes
`setup`, `answer`, call history or arbitrary API operations.

When the v2 field is present, the server validates signature, call/recipient,
ringing status and deadline, then reads the exact live session and compares its
current token registration. Wrong/revoked/missing/rotated bindings fail with
generic 403. **Malformed or expired v2 never falls back to a simultaneously
supplied legacy secret.** Terminal/active calls reject v2 presentation/reject;
clients should reconcile through authenticated setup, not retry the invitation.

The implementation does not require an authenticated network fetch before
reporting an incoming call to CallKit: the additive bearer is in the push.
Provider rejection only invalidates the exact account/session/token binding
used by the attempt, preserving a replacement token or another session.

## Explicit compatibility / remaining gaps

1. Legacy requests without the v2 field still use the original per-call secret.
   Keeping that path is intentional installed-client compatibility. This is
   **not** system-wide removal of the weaker legacy capability. A later
   negotiated minimum-client-version/registration cutover is required before
   omitting legacy secrets or refusing the legacy route. No global security
   claim may ignore that path.
2. The registration fingerprint is not a persisted monotonic installation
   counter. Rotating away and back to the identical token in the same still-live
   session can restore the same fingerprint within the short call lifetime.
   Distinct account/session IDs and ordinary token changes are fenced.
3. Session validation is an authoritative pre-action check; it is not an atomic
   transaction shared with a concurrent account revoke and the call transition.
   The existing call status/revision CAS still arbitrates terminal call races.
   Stronger cross-domain revocation fencing needs a separately reviewed protocol.
4. v2 currently ships through direct iOS VoIP push. WebSocket/ordinary FCM callers
   retain their existing contract. There is no new iOS client implementation in
   this Windows backend checkout; the iOS developer must opt in and test it.
5. Physical iOS/TestFlight signing, FCM/APNs credentials/environment, two-device
   answer races, background/terminated/force-quit behavior, TURN and actual
   bidirectional media have not been qualified by these unit tests.

## Reproducible isolated tests

Run the repository's `tools/run_isolated_tests.py` with the development Python
environment against:

- `tests/test_call_delivery_capabilities.py`
- `tests/test_call_apns_deadlines.py`
- `tests/test_call_setup_cache_policy.py`
- `tests/test_call_push_delivery.py`
- `tests/test_push_recipient_contract.py`
- `tests/test_call_capability_telemetry.py`

The runner uses a clean environment/empty working directory and blocks outbound
connections. The tests mock database/provider boundaries, use synthetic tokens
and do not access deployment credentials, production users, APNs or TURN.
