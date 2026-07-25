# Native Auth and Registration Vertical Slice

This fills the auth-specific gap in the supplied rewrite prompt pack.

## Scope

1. Bootstrap an existing session without network-forced logout.
2. Email-code sign in.
3. Email-code registration.
4. Pending challenge restoration and expiration.
5. New-profile setup (`username`, `display_name`).
6. Single-flight token refresh and one retry after HTTP 401.
7. Native Keychain storage and migration of legacy Flutter Keychain values.
8. Account snapshot and active account pointer for up to the backend/product
   approved count (legacy currently uses three).
9. Logout, server revocation, local cleanup and next-account selection.
10. Loading, offline, rate-limit, blocked, invalid/expired code, conflict and
    retry states in Russian and English.

## State machine

`bootstrapping → signedOut | challenge(email, mode, expiry) | authenticated`

`signedOut → sendingCode → challenge | error`

`challenge → verifying → profileSetup(tempToken) | authenticated | error`

`profileSetup → submitting → authenticated | conflict/error`

`authenticated → refreshing (background) → authenticated | signedOut(auth
failure) | authenticated(transport failure)`

Transport failure never logs the user out. Only explicit invalid/revoked
credentials do. UI actions are idempotent and disabled while the same operation
is in flight.

## Client-derived API contract

- `POST /send-code`: `{email, is_login}`; 200 includes optional `ttl`; 403
  blocked; 404 missing login account; 409 duplicate registration.
- `POST /verify-code`: `{email, code, device_name, device_type}`; 200 includes
  `is_new`, `user_id`, and either temp or access/refresh tokens; 400 invalid or
  expired code.
- `POST /set-profile` with bearer temp token: `{temp_token, username,
  display_name, device_name, device_type}`; 409 username conflict.
- `POST /refresh-token`: `{refresh_token}`; returns access token and optionally
  rotated refresh token.
- `GET /users/me`; `POST /users/logout`.

These shapes require backend fixtures before production activation.

## Security

- Normalize email for transport but never log it or a code/token.
- Store credentials in Keychain with device-only accessibility selected by the
  approved background/auth policy.
- Separate temporary registration tokens from durable session tokens.
- Clear pending challenge on completion/cancel/expiry.
- Migrate legacy generic-password items once; verify new storage before deleting
  legacy values. Rollback can continue reading legacy values during dual-run.
- Reject non-HTTPS API configuration outside explicitly signed debug builds.
- Redact response bodies and sensitive URLs from logs/crash reports.

## UI acceptance

- Navigation and input remain responsive while requests run.
- Keyboard, selection and entered email/code survive expected view transitions.
- Code input supports paste and one-time-code autofill without per-digit focus
  traps.
- Error message is inline, localized and announced by VoiceOver.
- All actions are at least 44 pt; large Dynamic Type scrolls instead of clipping.
- Reduce Transparency yields an opaque, high-contrast auth panel; Reduce Motion
  removes ambient/morph animation.
- iOS 26 uses native Liquid Glass controls; earlier supported versions preserve
  layout with material fallback.

## Required tests

Domain validation, every HTTP mapping, duplicate tap suppression, refresh
single-flight, transport failure without logout, invalid refresh logout, pending
challenge restore/expiry, new/existing user branching, username conflict,
Keychain migration/rollback, Russian/English localization, VoiceOver focus,
Dynamic Type, Reduce Motion/Transparency, UI navigation, and cold-launch session
restore.

## Feature flag and rollback

Flag: `native_auth_v1`. During canary, legacy and native apps share compatible
credentials but never mutate the same local draft store concurrently. Remote
kill switch returns new launches to the approved legacy build; native migration
does not delete legacy Keychain values until the rollout deletion gate.

