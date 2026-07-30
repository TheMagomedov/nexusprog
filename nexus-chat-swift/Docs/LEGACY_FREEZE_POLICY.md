# Legacy client freeze policy

Status: active  
Effective date: 2026-07-26  
Owner: native iOS release maintainers

## Purpose

The repository has one releasable client: `nexus-chat-swift/`. The Flutter tree
and root-level Dart prototypes are frozen so that backend-contract, security,
outbox, push, media, and call behavior cannot silently diverge across two active
implementations.

This policy freezes legacy executable code. It does not prohibit native Swift
compatibility adapters that safely migrate or purge data written by an already
installed legacy client.

## Frozen scope

Relative to the repository root:

- `nexus-chat-flutter/`
- `lib/`
- `test/`
- legacy root documentation in `docs/`
- `backend-contract-20260715/` as a historical contract snapshot

The canonical paths and verification entry points are listed in
[`../../PROJECT_MANIFEST.md`](../../PROJECT_MANIFEST.md).

## Default rule

Frozen paths are read-only historical inputs. In normal product work:

- do not add features, UI changes, backend adapters, dependency updates, build
  fixes, generated platform scaffolding, or release configuration;
- do not run a legacy build as part of native release qualification;
- do not copy a legacy implementation into Swift as an authority—use the
  current backend contract and native tests;
- do not backport a native fix to create a second supported implementation;
- do not commit generated output, caches, logs, credentials, or Firebase/APNs
  material;
- do not delete or rewrite historical evidence without explicit approval.

No legacy artifact may be linked, bundled, signed, uploaded, or referenced by
the native Xcode project or Swift package.

## Allowed exceptions

An exception is limited to one of these purposes:

1. Contain or document a security incident without exposing the secret.
2. Preserve or extract migration evidence required by native compatibility
   code.
3. Correct archival metadata so a dated release can be reproduced.
4. Move an approved legacy snapshot to controlled archival storage.
5. Remove frozen material after an explicit, reviewed retention decision.

The change description must record:

- owner and reviewer;
- exact paths and reason;
- whether runtime behavior changes;
- data-migration and rollback impact;
- security/privacy impact;
- expiry or archival destination.

An exception does not reactivate the legacy client and does not authorize
publishing it.

## Native compatibility boundary

Code such as legacy Keychain/UserDefaults/file migration or purge logic remains
canonical Swift code when all of the following hold:

- it lives under `nexus-chat-swift/Sources/`;
- it never imports or executes Flutter runtime code;
- input is treated as untrusted and bounded;
- account ownership is explicit;
- failure is safe and does not restore revoked credentials or deleted data;
- behavior has native Swift tests.

Once the approved migration window closes, removal of compatibility adapters is
a separate native change with retention and rollback review.

## Release and CI behavior

- Push CI is path-filtered to canonical Swift/Rust, current-contract, manifest,
  policy, script, or workflow changes. Pull-request and merge-queue checks run
  unconditionally so a required check always reaches a terminal status.
- Boundary and tracked-secret checks run on every pull request and merge-queue
  candidate.
- Swift and Rust checks must pass from a clean checkout.
- Historical numeric test totals are evidence for their dated run only. The
  current authority is the named CI run and its retained logs.
- A green CI run is not signing, staging, TestFlight, E2EE, or physical-device
  approval.

## Repository hygiene

The repository root Git index is the only source of truth. Nested `.git`
directories, independent branches over the same files, and release commands run
from a frozen subtree are prohibited. Removing an existing nested repository is
destructive and requires a separately approved history-preservation plan.
