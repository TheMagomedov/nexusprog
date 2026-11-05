# AUTH-03 / DEL-02: current recovery and open v2 contract

Source audit: 2026-10-23. This document describes gaps, not implemented resume
endpoints or authorization to deploy them. Do not advertise either acceptance ID
as complete. Existing OTP single-use and session revocation must remain intact.

## AUTH-03 — lost verify/set-profile response

`app/api/auth.py:verify_code` consumes the email OTP before SQL work. After a
successful commit, a lost response cannot be recovered by submitting that same
OTP: it is intentionally spent. An incomplete profile receives a short-lived
temporary enrollment credential; a complete profile receives session tokens.

`set_profile` locks the user row and consumes enrollment by setting username.
After commit the same temporary credential returns
`409 registration_already_completed`, rather than creating another session.
There is no registration-attempt record binding a request payload to a bounded
replay result. An operation ID or email lookup alone is not proof of ownership.

Safe **existing** fallback: request a **new** email OTP using `/send-code` with
`is_login=true`, then `/verify-code`. If username is still unset, resume profile
completion using the newly issued temporary credential. If profile completion
already committed, continue as a normal login; fetch current profile instead of
re-registering or reapplying the previous set-profile payload. Honor rate limits,
email availability, bans and deleted-account denial. Preserve local drafts/outbox
while reauthenticating; this is reauthentication, not idempotent response replay.

Before implementing v2, agree with the client on:

- A high-entropy, purpose-bound attempt possession proof issued **before** the
  ambiguous operation; persist only its verifier, never log the proof/OTP/tokens.
- Durable account/attempt/payload binding and atomic result commit. Same attempt
  plus same payload returns one authorized result; another payload conflicts.
- Explicit expiry, rate limits, session-family ownership and replay behavior
  after logout, revocation, password/factor change, retry from another device and
  restore. A stolen old temp token must not become a permanent login method.
- Tests for lost verify and set-profile responses, precommit rollback, concurrent
  same/different payloads, expired/stolen/cross-account proofs, email reauth and
  independent session revocation. Real client fixtures and capability negotiation
  precede enabling the new contract.

## DEL-02 — confirm committed, response lost, session revoked

`app/api/users.py:confirm_account_deletion` requires normal current-user/session
authentication and atomically consumes its Redis challenge before SQL deletion.
`_perform_account_deletion` revokes the access token before SQL commit, then
commits user tombstoning and session revocation. It returns `status=deleted`
only after that commit (not a misleading queued/202 success).

However, no durable deletion-operation receipt/job is recorded. Delivery,
connection closing and Redis cleanup occur after commit and can fail before the
HTTP response. A repeat then fails normal auth because the account/session/token
is revoked. Before-commit failure can also leave a consumed challenge or already
blacklisted access token. These are separate failure boundaries, not proof that
the deletion did or did not commit. **There is no current client-side safe receipt
lookup; a 401 must not be interpreted as confirmed deletion.** New-OTP login is
not a deletion receipt and must not silently create a replacement account.

Required versioned design before implementation:

- Issue a narrow, high-entropy deletion-operation possession proof before confirm.
  A separate receipt endpoint may validate this proof after normal auth revocation,
  but it must not authenticate chat access or resurrect a deleted JWT/session.
- In the same authoritative SQL transaction, record the terminal deletion receipt,
  disabled account/session/capability state and durable cleanup/deletion job.
  Return separate committed-account-disable and asynchronous-purge states; never
  claim physical purge complete merely because the job was accepted.
- Bind account, operation, request and proof verifier; define exact proof TTL,
  receipt/job retention, retry semantics and privacy-safe terminal fields.
  Public lookup by email/user ID/operation UUID is forbidden.
- Define irreversible product policy, retained authorship/tombstones, physical
  purge scope, and deletion-ledger replay before reopening a restored backup.
- Acceptance: lost confirm response + revoked JWT still gets the correct scoped
  receipt; wrong/cross-account/expired proof is denied; rollback never reports
  deleted; postcommit cleanup is retried; concurrent confirms have one terminal
  result; restore re-applies the deletion ledger before traffic.

Do not solve either gap by making OTP reusable, accepting a revoked JWT globally,
returning session tokens from a public status lookup, or indefinitely replaying
the old enrollment credential. No such relaxation was implemented in this work.
