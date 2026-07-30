# Vendored WebRTC provenance record

Last verified: 2026-07-26.

`Package.swift` consumes `Vendor/WebRTC.xcframework` as the local binary target
`WebRTC`. `WEBRTC_RELEASE_SHA256.txt` pins every regular file and symlink in the
XCFramework through a deterministic full-tree SHA-256 and repeats hashes for
the release-critical executables and metadata.

## Observed artifact metadata

- bundle identifier: `org.webrtc.WebRTC`;
- embedded bundle short/build version: `1.0` (not accepted as an upstream
  WebRTC source version);
- device slice build SDK: iPhoneOS 17.2 (`21C52`);
- embedded build tool: Xcode 15.2 (`15C500b`);
- embedded build machine OS: `22H123`;
- minimum device OS: iOS 13.0;
- packaged slices: iOS arm64, iOS Simulator arm64/x86_64, macOS
  arm64/x86_64 and Mac Catalyst arm64/x86_64;
- upstream license text is present at `WebRTC.xcframework/LICENSE`.

## Unknown provenance

The repository does not contain an authoritative upstream repository URL,
source revision/tag, patch set, build recipe/image, dependency lock, SBOM,
signature or reproducibility evidence for these bytes. The checksum gate
detects artifact drift; it does not prove which source produced the binary or
whether that source has received the required security review.

Any WebRTC artifact change must update the checksum manifest and this record in
the same reviewed change. A production calls release remains blocked until the
environment owner supplies the missing source/build provenance and signed
physical-device interoperability evidence.
