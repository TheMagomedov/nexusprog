# E2EE legacy storage compatibility regression

This test replays immutable synthetic data created by vodozemac0.10.0 through
the patched0.11.2 Nexus C ABI. It never loads, downloads, or builds the vulnerable
library. Keep the fixture: regenerating it with the patched library would lose
the upgrade regression coverage.

The three required test inputs are `validate_legacy_fixture.py`,
`e2ee_abi_support.py`, and `legacy-0.10.0-cabi.json`. Python uses only its standard
library. `--library` accepts an explicit Linux `.so` or macOS `.dylib` path.
Run Python without `-O` or `PYTHONOPTIMIZE`; the runner refuses disabled asserts.

## CI invocation (Linux)

From the repository root, with the repository-pinned Rust toolchain:

```sh
cargo build --locked --lib \
  --manifest-path nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.toml
python3 nexus-migration/e2ee-security/validate_legacy_fixture.py \
  --library nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/target/debug/libnexus_e2ee_core.so \
  --fixture nexus-migration/e2ee-security/legacy-0.10.0-cabi.json \
  --output /tmp/nexus-e2ee-legacy-compatibility.json
```

If `CARGO_TARGET_DIR` is set by CI, pass the `.so` in that directory instead.
Use an isolated runner or a unique output directory for concurrent jobs.
Each run requires a new output path and refuses existing results, including
symlinks. Always check the process exit status; an old JSON is not a new PASS.
Build only the current patched manifest. No old Rust sources or binaries belong
in this CI job. On 2026-11-09 both macOS arm64 replay and the Linux CI job at
checkpoint `d7be17e` passed with 52 C ABI calls. Linux runs in the separate
`Patched E2EE reads preserved legacy sessions` job.

## What fails the gate

The runner checks exact pinned core/API/algorithm versions; restored identity,
signed keys and used/unused one-time keys; pre-key and normal messages; explicit
normal chain index0 and127→128; stored skipped keys and out-of-order delivery;
ratchet continuity after repeated save/reload; replay/wrong-key/MAC/metadata/
commitment rejection; malformed Ed25519 key rejection; and legacy local-cache
decryption with AAD/key rejection. Each ABI response is freed by the same library
that allocated it. Any mismatch exits nonzero; the output JSON is written only
after all checks pass. A missing output file is not a successful test result.
The fixture SHA256 is checked before replay against the immutable value below.

When deliberately upgrading again, review the new dependency and then update
the expected version in the validator. Never weaken the assertions to accept an
unexplained failure, and do not regenerate this fixture for the new version.

## Fixture provenance and limits

Fixture SHA256:
`6f7e0aaa50794e1f608cee9d4601fe13f741940ac95993ad3f5c6d8344e8255f`.

Created2026-11-09 by267actual calls to the old0.10.0 public C ABI, using synthetic
Alice/Bob accounts and storage keys `[7;32]` and `[9;32]`. Crypto account keys were
generated solely for this test with the library CSPRNG. Fixture JSON contains no
production identity, credentials, host paths or server addresses. The old
library and one-time generator are not required for replay and are intentionally
not included here. The generator and original library hashes are retained as
fixture provenance, not as dependencies to obtain.

Independent one-time mixed-version probes also passed566calls, including wire
indices0..130 in both directions. New pickle readability by the old library was
observed for limited synthetic examples; it is not a supported rollback
guarantee and never authorizes use of the vulnerable release.

This is host protocol/storage compatibility evidence. It does not prove memory
zeroization, real Android/iOS runtime behavior, production data migration or
product E2EE readiness. Existing E2EE qualification and release gates remain.
The relevant upstream advisory is
[RUSTSEC-2026-0451](https://rustsec.org/advisories/RUSTSEC-2026-0451.html).
