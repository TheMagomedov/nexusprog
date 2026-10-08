# Nexus offline TestFlight preview

This flavour publishes the current native Nexus interface for intermediate testing
on physical iPhones/iPads. It is intentionally offline: the server adapter is not
connected, authentication is disabled, and sample chats, Feed publications and
comments remain on the device. UI availability does not imply remote delivery,
push notifications, live calls or working server services.

## Isolation

`NEXUS_LOCAL_PREVIEW` is an explicit Swift compilation condition, paired with the
Bazel `nexusLocalPreview=1` setting. It forces the local fixture regardless of
launch arguments and rejects simultaneous `DEBUG` compilation. Ordinary Release
and Debug simulator entry points retain their existing behaviour.

The beta stores its native database and shared Feed files below
`Application Support/nexus-testflight-preview-v1`. It does not migrate or clear
previous client data. It contains no app extensions and requests no App Groups,
APNs, Siri or iCloud entitlements. Messaging transport, real email authentication,
StoreKit, PushKit/APNs registration, analytics startup and automatic updates are
disabled in this flavour. System photo/camera/microphone permissions remain
available for local user actions.

The existing production bundle is used only for the explicitly requested
TestFlight update. Installing this beta replaces the installed app binary with
that bundle ID, while retaining its sandbox; its preview database is separate.
The simulator launcher continues to enforce its separate preview bundle.

## Build

Use an existing registered Nexus app, matching Apple Distribution identity and
App Store profile. Credentials, certificates, profiles and generated output must
stay outside version control. The helper does not create or revoke signing assets
and never uploads automatically.

```sh
python3 telegram-integration/scripts/nexus_telegram.py bootstrap
python3 telegram-integration/tests/check_local_preview_guards.py
python3 telegram-integration/scripts/verify_source_snapshot.py

python3 telegram-integration/scripts/nexus_testflight.py preflight \
  --version VERSION --build BUILD_NUMBER \
  --bundle-id REGISTERED_NEXUS_BUNDLE --team-id APPLE_TEAM_ID \
  --app-store-id APP_STORE_APP_ID \
  --profile /private/path/Nexus.mobileprovision \
  --identity APPLE_DISTRIBUTION_CERTIFICATE_SHA1
```

Run the same command with `build` in place of `preflight`. The helper verifies the
pinned Bazel binary, source mirror, profile expiry/permissions and private-key
availability. It builds optimized device arm64 with dSYMs, using separate Bazel
state, a private configuration repository and a private rc without machine-local
imports. Existing simulator configuration and artifacts are not replaced.

Outputs go to `telegram-integration/.local/testflight/VERSION-BUILD_NUMBER/`:

- `build.log` and `build-command.json` record the actual build.
- `Nexus.xcarchive` contains the signed app and matching debug symbols.
- `ExportOptions.plist` describes a manual App Store Connect export.

The archive verifier checks version/bundle identity, the offline mode marker,
physical iOS architecture/platform, distribution certificate, embedded profile,
entitlements and symbol UUIDs. Export with the printed `xcodebuild -exportArchive`
command. Upload through Xcode Organizer or a separately prepared export-options
file with `destination=upload`, using the existing authorized Apple account.
Do not change `manageAppVersionAndBuildNumber=false`: the reviewed version/build
must survive export. Apple validation and processing are separate from a local
build; only a processed, assigned TestFlight build is ready for testers.

## Privacy and validation scope

The preview-only privacy manifests declare no tracking or collected data. They
cover the app, five framework bundles, and separate Lottie, Abseil and BoringSSL
resource bundles. Required-reason API declarations cover local defaults, local file metadata,
elapsed/media timing, storage-capacity display/low-space checks, and keyboard
language restoration. Review those declarations when enabling any backend,
analytics, shared containers or new SDK. Production privacy declarations require
separate review against connected behaviour.

Source replay in `.github/workflows/native-source-ci.yml` checks clean patch
application/reversal, nested source pins and the shared module manifest. Existing
Swift CI still checks the shared modules/previous client; neither check replaces
a signed native device build or TestFlight processing. Simulator UI checks use
a disposable QA simulator and never reset the developer's app data.

## Current release record

Target version: **1.1.0 (258)**. Preparation started on 2026-10-08 after confirming
the previous TestFlight build **1.0.249 (257)**. Build, export and Apple processing
results are recorded below only after completion.

- Optimized iPhone arm64 compilation completed on 2026-10-08, with six matching
  executable/framework dSYMs. The assembled app was copied to private staging
  and distribution-signed there after fixing the build wrapper's certificate
  selection. The source build helper now selects the exact certificate from its
  single-certificate profile. The recovery signing commands are recorded locally
  in `signing-command.json`; immutable Bazel outputs were preserved.
- The signed app and `Nexus.xcarchive` passed strict recursive signature checks,
  certificate/profile/entitlement checks, device platform and UUID matching, and
  all nine packaged privacy manifest comparisons.
- All 17 release-helper tests and exact source snapshot replay passed. Native
  Swift CI passed for `d4edf67`; source replay passed for `d4edf67` and `3fa8b21`.
- Xcode uploaded **1.1.0 (258)** to the existing Nexus Chat app on 2026-10-08 at
  16:08:39 UTC and returned `EXPORT SUCCEEDED` (exit 0). Distribution is restricted
  to internal TestFlight testing. The private upload log and receipt remain in
  `.local/testflight/1.1.0-258/`; no credentials or signing assets are committed.
- Apple reported that the uploaded package was processing. Final processing and
  tester-group availability still require confirmation in App Store Connect.

### Apple delivery fixes — 1.1.0 (259)

- Added opaque 76, 152 and 167 pixel iPad variants for WhiteFilledIcon, Premium,
  PremiumBlack and PremiumTurbo. All twelve alternate icon records in the actual
  signed archive now resolve both required 152 and 167 pixel PNGs (ITMS-90892).
- Added `NSLocationAlwaysAndWhenInUseUsageDescription` and clarified the related
  location descriptions (ITMS-90683). This does not enable server/location sharing
  in the offline preview.
- Removed both bundled AremacFS/SFCamera fonts and their registration
  (ITMS-91198). The legacy camera now uses UIKit regular/semibold system fonts;
  existing Swift lookups safely fall back to system fonts. Latin Modern remains.
- The optimized device build completed in 33 seconds using 5,901 cached actions.
  Signature, device/platform, dSYM and privacy checks passed. All 22 release
  helper tests passed, including checks for these Apple delivery requirements
  against Xcode-optimized CgBI PNGs. Exact source replay also passed.
- Archive staging copies now retain owner-write permission for Xcode export;
  immutable Bazel outputs remain untouched.
- Xcode successfully uploaded **1.1.0 (259)** on 2026-10-08 at 16:33:12 UTC,
  returning `EXPORT SUCCEEDED` (exit 0). Apple reported that the package was
  processing. Final asynchronous Apple checks and tester availability are not
  implied by successful upload. Logs and validation receipts stay in
  `.local/testflight/1.1.0-259/`.
