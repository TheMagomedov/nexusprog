# P14 — preserve the Rust-managed pending queue during native startup

Status: narrow source correction passed independent source review, a new native
Simulator build, the fresh ten-mode composer chain and aged-queue healthy,
missing-store, corrupt-store and exact-restore runtime checks. This is scoped
qualification of the startup guard, not full producer/release qualification.

## Failure and retained evidence

The missing-command-store test after the P13 ten-mode composer chain exposed a
separate native startup policy. Postbox automatically converted unsent messages
older than ten minutes to Failed before dispatch admission. All six synthetic
messages had flags 1 → 2 and stableVersion 0 → 1; their pending-index rows were
removed. Native history contents, original drafts, producer receipts and durable
Rust dispatch admissions remained preserved. The failed runtime report remains
failed; it must not be relabelled after this correction.

## Exact authorized change

The P14 parent is `dfe5176c098acf463f42953c79e573712dcb0234` with tree
`34eb43012f2efa263bbaf3aaaa84a42d5a1d15d3`. P0–P13 approval identities remain
unchanged, including P13 approval SHA-256
`b3a639c9ec40c7346f7f56adc94daaa85a21be8dcd8cd8f3b005c7eafe6afb33`.
The native gitlink remains pinned; no source or attribution is retired.

Only `submodules/Postbox/Sources/Postbox.swift` changes in the native tree.
The legacy startup aging loop now requires both `!isTemporary` and
`!self.nexusProducerReceipts.isInitialized`. An existing durable native marker
suppresses that loop for the account's entire pending queue, including imported
messages. The condition does not consult an optional runtime authority, open the
Rust store or decode an anchor. A missing or corrupt NXC store therefore cannot
re-enable the destructive fallback. Never-initialized accounts retain their
previous startup policy; temporary accounts retain their previous exemption.

This guard preserves bytes and pending status; it does not grant dispatch,
prove nonacceptance, retry an unknown send or repair an already changed row.
Rust recovery and existing dispatch admission remain separate requirements.

The root-reviewed exceptions are exactly the canonical native patch and
`.github/workflows/native-source-ci.yml`. The latter runs the new full historical
P6–P13 replay plus the exact P14 delta. The additive migration tools and tests do
not authorize neighbouring UI/auth/native files. README is unchanged. Existing
own-source extraction retains all previously approved P7–P13 source identities,
overlays the single P14 source and requires the current exact canonical patch.

## Acceptance boundaries

- Approval validation rejects parent/dependency changes, wildcard paths, extra
  native files, deletions, mode substitutions and server activation.
- Historical and current replay reject wrong bytes and unrelated native deltas;
  working-tree verification also compares the materialized patch to the checkout.
- Extraction tests reject rollback to the P13 patch while preserving extraction
  of the previously approved producer, draft, history and outbox sources.
- A new native build and isolated fresh-clone tests must separately prove that
  initialized queues older than ten minutes remain byte-exact with missing and
  corrupt NXC stores, without new dispatch admissions or network execution.
- The existing failed clone/report is historical evidence. It is not a fixture
  to rewrite and does not become a passing run after a source-only change.

## Current verification

- 86 boundary tests and 23 own-source extraction tests pass. Full historical
  P6–P13 replay plus the exact P14 working-tree delta passes.
- Independent source review confirms that removing the comment and additional
  guard reconstructs the P13 Postbox file byte-for-byte. Only the initialized
  account's startup expiration policy changes.
- P14 approval SHA-256:
  `d19fd6b1064db1b0fc4ceb75760f0341969521a190669fba9d911b3883bca1e0`.
- Canonical patch SHA-256:
  `8eb1d3c908350a1ab90ffc79ab66f2d759af90a3b5cfa1862c1f978c784ea3ca`.
- Native Simulator build completed successfully; strict recursive code-signature
  verification passed both before and after hashing. The artifact has 891
  regular files and no symlinks. Complete content SHA-256:
  `f985d9b2bf80abb4b73826a6e8b9a1ede2b5b27e14e74d41e02823ceb01dd1f8`.
  This is not a signed App Store archive or a server-connected qualification.
- The older post-chain fixture cannot be copied as a healthy fixture to a new
  container: its image lease contains an absolute path and correctly fails the
  existing ownership boundary. No stored path, fingerprint or receipt is
  rewritten to bypass this check. P14 uses a fresh pre-command-store baseline
  and new real UI sends in its own container. Backup/container relocation is a
  separate release requirement in the main goal.
- All ten composer modes pass on the new fixture. With all six own pending
  messages older than 600 seconds, a healthy restart preserves every checked
  native row and command/media byte. Missing/corrupt NXC launches, without a QA
  dispatch hold, withhold readiness, preserve the queue and never create an
  empty replacement or a new dispatch admission. Both exact restores pass.
  Healthy/restore launches explicitly use an observer dispatch hold to isolate
  startup preservation from otherwise legitimate sending. Actual times, scoped
  evidence and remaining checks are in [PHASE14_VERIFICATION.md](PHASE14_VERIFICATION.md).

No server connection, feature-parity completion or full native-source removal
is claimed by this stage.
