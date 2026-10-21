# Third-party dependencies of the independent core

Recorded 2026-10-20. These libraries are third-party code; they are not claimed as Nexus-authored implementations. The complete resolution is pinned by `Cargo.lock` and the phase-two dependency boundary. Some packages below are target-only Windows/Wasm dependencies and do not link into the iOS build.

Direct dependencies: rusqlite 0.40.2 (`bundled`), fs2 0.4.3, serde 1.0.228 (`derive`), serde_json 1.0.150 (`arbitrary_precision`). No dependency comes from the prior messaging client.

| Package | Declared licence | Project | Licence files |
| --- | --- | --- | --- |
| bitflags 2.13.2 | MIT OR Apache-2.0 | [source](https://github.com/bitflags/bitflags) | [LICENSE-APACHE](licenses/bitflags-2.13.2/LICENSE-APACHE), [LICENSE-MIT](licenses/bitflags-2.13.2/LICENSE-MIT) |
| bumpalo 3.20.3 | MIT OR Apache-2.0 | [source](https://github.com/fitzgen/bumpalo) | [LICENSE-APACHE](licenses/bumpalo-3.20.3/LICENSE-APACHE), [LICENSE-MIT](licenses/bumpalo-3.20.3/LICENSE-MIT) |
| cc 1.9.0 | MIT OR Apache-2.0 | [source](https://github.com/rust-lang/cc-rs) | [LICENSE-APACHE](licenses/cc-1.9.0/LICENSE-APACHE), [LICENSE-MIT](licenses/cc-1.9.0/LICENSE-MIT) |
| cfg-if 1.0.5 | MIT OR Apache-2.0 | [source](https://github.com/rust-lang/cfg-if) | [LICENSE-APACHE](licenses/cfg-if-1.0.5/LICENSE-APACHE), [LICENSE-MIT](licenses/cfg-if-1.0.5/LICENSE-MIT) |
| fallible-iterator 0.3.0 | MIT/Apache-2.0 | [source](https://github.com/sfackler/rust-fallible-iterator) | [LICENSE-APACHE](licenses/fallible-iterator-0.3.0/LICENSE-APACHE), [LICENSE-MIT](licenses/fallible-iterator-0.3.0/LICENSE-MIT) |
| fallible-streaming-iterator 0.1.9 | MIT/Apache-2.0 | [source](https://github.com/sfackler/fallible-streaming-iterator) | [LICENSE-APACHE](licenses/fallible-streaming-iterator-0.1.9/LICENSE-APACHE), [LICENSE-MIT](licenses/fallible-streaming-iterator-0.1.9/LICENSE-MIT) |
| find-msvc-tools 0.1.15 | MIT OR Apache-2.0 | [source](https://github.com/rust-lang/cc-rs) | [LICENSE-APACHE](licenses/find-msvc-tools-0.1.15/LICENSE-APACHE), [LICENSE-MIT](licenses/find-msvc-tools-0.1.15/LICENSE-MIT) |
| foldhash 0.2.0 | Zlib | [source](https://github.com/orlp/foldhash) | [LICENSE](licenses/foldhash-0.2.0/LICENSE) |
| fs2 0.4.3 | MIT/Apache-2.0 | [source](https://github.com/danburkert/fs2-rs) | [LICENSE-APACHE](licenses/fs2-0.4.3/LICENSE-APACHE), [LICENSE-MIT](licenses/fs2-0.4.3/LICENSE-MIT) |
| hashbrown 0.16.1 | MIT OR Apache-2.0 | [source](https://github.com/rust-lang/hashbrown) | [LICENSE-APACHE](licenses/hashbrown-0.16.1/LICENSE-APACHE), [LICENSE-MIT](licenses/hashbrown-0.16.1/LICENSE-MIT) |
| hashbrown 0.17.1 | MIT OR Apache-2.0 | [source](https://github.com/rust-lang/hashbrown) | [LICENSE-APACHE](licenses/hashbrown-0.17.1/LICENSE-APACHE), [LICENSE-MIT](licenses/hashbrown-0.17.1/LICENSE-MIT) |
| hashlink 0.12.2 | MIT OR Apache-2.0 | [source](https://github.com/djc/hashlink) | [LICENSE-APACHE](licenses/hashlink-0.12.2/LICENSE-APACHE), [LICENSE-MIT](licenses/hashlink-0.12.2/LICENSE-MIT) |
| itoa 1.0.18 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/itoa) | [LICENSE-APACHE](licenses/itoa-1.0.18/LICENSE-APACHE), [LICENSE-MIT](licenses/itoa-1.0.18/LICENSE-MIT) |
| js-sys 0.3.106 | MIT OR Apache-2.0 | [source](https://github.com/wasm-bindgen/wasm-bindgen/tree/master/crates/js-sys) | [LICENSE-APACHE](licenses/js-sys-0.3.106/LICENSE-APACHE), [LICENSE-MIT](licenses/js-sys-0.3.106/LICENSE-MIT) |
| libc 0.2.191 | MIT OR Apache-2.0 | [source](https://github.com/rust-lang/libc) | [LICENSE-APACHE](licenses/libc-0.2.191/LICENSE-APACHE), [LICENSE-MIT](licenses/libc-0.2.191/LICENSE-MIT) |
| libsqlite3-sys 0.38.2 | MIT | [source](https://github.com/rusqlite/rusqlite) | [LICENSE](licenses/libsqlite3-sys-0.38.2/LICENSE) |
| memchr 2.8.3 | Unlicense OR MIT | [source](https://github.com/BurntSushi/memchr) | [COPYING](licenses/memchr-2.8.3/COPYING), [LICENSE-MIT](licenses/memchr-2.8.3/LICENSE-MIT) |
| once_cell 1.21.4 | MIT OR Apache-2.0 | [source](https://github.com/matklad/once_cell) | [LICENSE-APACHE](licenses/once_cell-1.21.4/LICENSE-APACHE), [LICENSE-MIT](licenses/once_cell-1.21.4/LICENSE-MIT) |
| pkg-config 0.3.34 | MIT OR Apache-2.0 | [source](https://github.com/rust-lang/pkg-config-rs) | [LICENSE-APACHE](licenses/pkg-config-0.3.34/LICENSE-APACHE), [LICENSE-MIT](licenses/pkg-config-0.3.34/LICENSE-MIT) |
| proc-macro2 1.0.107 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/proc-macro2) | [LICENSE-APACHE](licenses/proc-macro2-1.0.107/LICENSE-APACHE), [LICENSE-MIT](licenses/proc-macro2-1.0.107/LICENSE-MIT) |
| quote 1.0.47 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/quote) | [LICENSE-APACHE](licenses/quote-1.0.47/LICENSE-APACHE), [LICENSE-MIT](licenses/quote-1.0.47/LICENSE-MIT) |
| rsqlite-vfs 0.1.1 | MIT | [source](https://crates.io/crates/rsqlite-vfs) |  |
| rusqlite 0.40.2 | MIT | [source](https://github.com/rusqlite/rusqlite) | [LICENSE](licenses/rusqlite-0.40.2/LICENSE) |
| rustversion 1.0.23 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/rustversion) | [LICENSE-APACHE](licenses/rustversion-1.0.23/LICENSE-APACHE), [LICENSE-MIT](licenses/rustversion-1.0.23/LICENSE-MIT) |
| serde 1.0.228 | MIT OR Apache-2.0 | [source](https://github.com/serde-rs/serde) | [LICENSE-APACHE](licenses/serde-1.0.228/LICENSE-APACHE), [LICENSE-MIT](licenses/serde-1.0.228/LICENSE-MIT) |
| serde_core 1.0.228 | MIT OR Apache-2.0 | [source](https://github.com/serde-rs/serde) | [LICENSE-APACHE](licenses/serde_core-1.0.228/LICENSE-APACHE), [LICENSE-MIT](licenses/serde_core-1.0.228/LICENSE-MIT) |
| serde_derive 1.0.228 | MIT OR Apache-2.0 | [source](https://github.com/serde-rs/serde) | [LICENSE-APACHE](licenses/serde_derive-1.0.228/LICENSE-APACHE), [LICENSE-MIT](licenses/serde_derive-1.0.228/LICENSE-MIT) |
| serde_json 1.0.150 | MIT OR Apache-2.0 | [source](https://github.com/serde-rs/json) | [LICENSE-APACHE](licenses/serde_json-1.0.150/LICENSE-APACHE), [LICENSE-MIT](licenses/serde_json-1.0.150/LICENSE-MIT) |
| shlex 2.0.1 | MIT OR Apache-2.0 | [source](https://github.com/comex/rust-shlex) | [LICENSE-APACHE](licenses/shlex-2.0.1/LICENSE-APACHE), [LICENSE-MIT](licenses/shlex-2.0.1/LICENSE-MIT) |
| smallvec 1.16.3 | MIT OR Apache-2.0 | [source](https://github.com/servo/rust-smallvec) | [LICENSE-APACHE](licenses/smallvec-1.16.3/LICENSE-APACHE), [LICENSE-MIT](licenses/smallvec-1.16.3/LICENSE-MIT) |
| sqlite-wasm-rs 0.5.5 | MIT | [source](https://github.com/Spxg/sqlite-wasm-rs) | [LICENSE](licenses/sqlite-wasm-rs-0.5.5/LICENSE) |
| syn 2.0.119 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/syn) | [LICENSE-APACHE](licenses/syn-2.0.119/LICENSE-APACHE), [LICENSE-MIT](licenses/syn-2.0.119/LICENSE-MIT) |
| syn 3.0.9 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/syn) | [LICENSE-APACHE](licenses/syn-3.0.9/LICENSE-APACHE), [LICENSE-MIT](licenses/syn-3.0.9/LICENSE-MIT) |
| thiserror 2.0.21 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/thiserror) | [LICENSE-APACHE](licenses/thiserror-2.0.21/LICENSE-APACHE), [LICENSE-MIT](licenses/thiserror-2.0.21/LICENSE-MIT) |
| thiserror-impl 2.0.21 | MIT OR Apache-2.0 | [source](https://github.com/dtolnay/thiserror) | [LICENSE-APACHE](licenses/thiserror-impl-2.0.21/LICENSE-APACHE), [LICENSE-MIT](licenses/thiserror-impl-2.0.21/LICENSE-MIT) |
| unicode-ident 1.0.27 | (MIT OR Apache-2.0) AND Unicode-3.0 | [source](https://github.com/dtolnay/unicode-ident) | [LICENSE-APACHE](licenses/unicode-ident-1.0.27/LICENSE-APACHE), [LICENSE-MIT](licenses/unicode-ident-1.0.27/LICENSE-MIT), [LICENSE-UNICODE](licenses/unicode-ident-1.0.27/LICENSE-UNICODE) |
| vcpkg 0.2.15 | MIT/Apache-2.0 | [source](https://github.com/mcgoo/vcpkg-rs) | [LICENSE-APACHE](licenses/vcpkg-0.2.15/LICENSE-APACHE), [LICENSE-MIT](licenses/vcpkg-0.2.15/LICENSE-MIT) |
| wasm-bindgen 0.2.129 | MIT OR Apache-2.0 | [source](https://github.com/wasm-bindgen/wasm-bindgen) | [LICENSE-APACHE](licenses/wasm-bindgen-0.2.129/LICENSE-APACHE), [LICENSE-MIT](licenses/wasm-bindgen-0.2.129/LICENSE-MIT) |
| wasm-bindgen-macro 0.2.129 | MIT OR Apache-2.0 | [source](https://github.com/wasm-bindgen/wasm-bindgen/tree/master/crates/macro) | [LICENSE-APACHE](licenses/wasm-bindgen-macro-0.2.129/LICENSE-APACHE), [LICENSE-MIT](licenses/wasm-bindgen-macro-0.2.129/LICENSE-MIT) |
| wasm-bindgen-macro-support 0.2.129 | MIT OR Apache-2.0 | [source](https://github.com/wasm-bindgen/wasm-bindgen/tree/main/crates/macro-support) | [LICENSE-APACHE](licenses/wasm-bindgen-macro-support-0.2.129/LICENSE-APACHE), [LICENSE-MIT](licenses/wasm-bindgen-macro-support-0.2.129/LICENSE-MIT) |
| wasm-bindgen-shared 0.2.129 | MIT OR Apache-2.0 | [source](https://github.com/wasm-bindgen/wasm-bindgen/tree/master/crates/shared) | [LICENSE-APACHE](licenses/wasm-bindgen-shared-0.2.129/LICENSE-APACHE), [LICENSE-MIT](licenses/wasm-bindgen-shared-0.2.129/LICENSE-MIT) |
| winapi 0.3.9 | MIT/Apache-2.0 | [source](https://github.com/retep998/winapi-rs) | [LICENSE-APACHE](licenses/winapi-0.3.9/LICENSE-APACHE), [LICENSE-MIT](licenses/winapi-0.3.9/LICENSE-MIT) |
| winapi-i686-pc-windows-gnu 0.4.0 | MIT/Apache-2.0 | [source](https://github.com/retep998/winapi-rs) |  |
| winapi-x86_64-pc-windows-gnu 0.4.0 | MIT/Apache-2.0 | [source](https://github.com/retep998/winapi-rs) |  |
| zmij 1.0.23 | MIT | [source](https://github.com/dtolnay/zmij) | [LICENSE-MIT](licenses/zmij-1.0.23/LICENSE-MIT) |

SQLite itself is included by libsqlite3-sys. Its authors dedicate the deliverable engine to the [public domain](https://sqlite.org/copyright.html). The Rust bindings have their separate licences listed above. See [rusqlite](https://github.com/rusqlite/rusqlite) for the bundled build configuration and [SQLite atomic commit documentation](https://sqlite.org/atomiccommit.html) for durability assumptions. SQLite and fs2 include platform/native code; `forbid(unsafe_code)` applies to Nexus-authored Rust, not to all transitive dependencies.

The licence copies are from the downloaded, checksum-verified crate archives.
Three target-only archives (`rsqlite-vfs`, `winapi-i686-pc-windows-gnu`,
`winapi-x86_64-pc-windows-gnu`) do not contain a standalone licence file. Their
table entries record the package manifest declarations, not a completed notice
bundle. They do not link into the iOS target; a future Wasm/Windows distribution
must obtain and verify the applicable notices before release.

This is a dependency/provenance record for the experimental core; it does not
relicense the existing application or certify an eventual distribution. System
SDK/toolchain terms are separate.

## Phase four additions — 2026-10-21

The prior phase-two graph above remains recorded. The active 56-package graph is pinned in `../nexus-migration/phase4-dependencies.json`. New direct dependencies are unicode-segmentation 1.13.3 for Swift-compatible grapheme limits, unicode-normalization 0.1.26 for canonical comparison keys, and sha2 0.10.9 (default features) for local media integrity and import receipts. No runtime/network service is added.

| Package | Declared licence | Project | Licence files |
| --- | --- | --- | --- |
| block-buffer 0.10.4 | MIT OR Apache-2.0 | [source](https://github.com/RustCrypto/utils) | [LICENSE-APACHE](licenses/block-buffer-0.10.4/LICENSE-APACHE), [LICENSE-MIT](licenses/block-buffer-0.10.4/LICENSE-MIT) |
| cpufeatures 0.2.17 | MIT OR Apache-2.0 | [source](https://github.com/RustCrypto/utils) | [LICENSE-APACHE](licenses/cpufeatures-0.2.17/LICENSE-APACHE), [LICENSE-MIT](licenses/cpufeatures-0.2.17/LICENSE-MIT) |
| crypto-common 0.1.7 | MIT OR Apache-2.0 | [source](https://github.com/RustCrypto/traits) | [LICENSE-APACHE](licenses/crypto-common-0.1.7/LICENSE-APACHE), [LICENSE-MIT](licenses/crypto-common-0.1.7/LICENSE-MIT) |
| digest 0.10.7 | MIT OR Apache-2.0 | [source](https://github.com/RustCrypto/traits) | [LICENSE-APACHE](licenses/digest-0.10.7/LICENSE-APACHE), [LICENSE-MIT](licenses/digest-0.10.7/LICENSE-MIT) |
| generic-array 0.14.7 | MIT | [source](https://github.com/fizyk20/generic-array.git) | [LICENSE](licenses/generic-array-0.14.7/LICENSE) |
| sha2 0.10.9 | MIT OR Apache-2.0 | [source](https://github.com/RustCrypto/hashes) | [LICENSE-APACHE](licenses/sha2-0.10.9/LICENSE-APACHE), [LICENSE-MIT](licenses/sha2-0.10.9/LICENSE-MIT) |
| typenum 1.20.1 | MIT OR Apache-2.0 | [source](https://github.com/paholg/typenum) | [LICENSE](licenses/typenum-1.20.1/LICENSE), [LICENSE-APACHE](licenses/typenum-1.20.1/LICENSE-APACHE), [LICENSE-MIT](licenses/typenum-1.20.1/LICENSE-MIT) |
| unicode-segmentation 1.13.3 | MIT OR Apache-2.0 | [source](https://github.com/unicode-rs/unicode-segmentation) | [COPYRIGHT](licenses/unicode-segmentation-1.13.3/COPYRIGHT), [LICENSE-APACHE](licenses/unicode-segmentation-1.13.3/LICENSE-APACHE), [LICENSE-MIT](licenses/unicode-segmentation-1.13.3/LICENSE-MIT) |
| version_check 0.9.5 | MIT/Apache-2.0 | [source](https://github.com/SergioBenitez/version_check) | [LICENSE-APACHE](licenses/version_check-0.9.5/LICENSE-APACHE), [LICENSE-MIT](licenses/version_check-0.9.5/LICENSE-MIT) |

The only new build script is generic-array 0.14.7 `build.rs`: it queries the Rust compiler version through version_check and emits the `relaxed_coherence` cfg for Rust >= 1.41. It performs no download or source generation. Its source and normalized package manifests are pinned before compilation. SHA-256 is used for data integrity, not as message encryption.

Canonical comparison keys additionally use unicode-normalization 0.1.26, without rewriting stored spellings. It adds tinyvec 1.13.3; neither package has a build script or procedural macro. Unicode data notices are retained.

| Package | Declared licence | Project | Licence files |
| --- | --- | --- | --- |
| tinyvec 1.13.3 | Zlib OR Apache-2.0 OR MIT | [source](https://github.com/Lokathor/tinyvec) | [LICENSE-APACHE.md](licenses/tinyvec-1.13.3/LICENSE-APACHE.md), [LICENSE-MIT.md](licenses/tinyvec-1.13.3/LICENSE-MIT.md), [LICENSE-ZLIB.md](licenses/tinyvec-1.13.3/LICENSE-ZLIB.md) |
| unicode-normalization 0.1.26 | (MIT OR Apache-2.0) AND Unicode-3.0 | [source](https://github.com/unicode-rs/unicode-normalization) | [COPYRIGHT](licenses/unicode-normalization-0.1.26/COPYRIGHT), [LICENSE-APACHE](licenses/unicode-normalization-0.1.26/LICENSE-APACHE), [LICENSE-MIT](licenses/unicode-normalization-0.1.26/LICENSE-MIT), [LICENSE-UNICODE](licenses/unicode-normalization-0.1.26/LICENSE-UNICODE) |
