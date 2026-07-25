# Media Pipeline Map

Status: `IN_PROGRESS`  
Snapshot date: 2026-07-15  
Legacy source: `../../../nexus-chat-flutter`  
Security dependencies: `U-008`, `U-009`; performance dependency: `U-013`

## 1. Evidence and safety boundary

This is a static map of ordinary attachments, recording, editing, transfers,
playback, stories, browser/documents, Twitch, PiP, protected media, and native
iOS bridges. `VERIFIED_SOURCE` proves visible code and integration points, not a
successful production upload/playback or an authoritative media contract.

- `PARTIAL` means a pipeline has real components but a Noop/default adapter,
  backend capability, security primitive, or integration path is unresolved.
- `DISABLED` means the legacy app explicitly prevents the feature.
- `UNKNOWN` requires authoritative runtime/backend/product/security evidence.
- `ASSUMPTION` is a reversible native planning choice only.

Normal media, protected/timed media, and one-time recorded notes are three
different security domains. They must not share plaintext cache, player
restoration, share/export, PiP, or cleanup policy.

## 2. End-to-end lifecycle model

```text
source/capture
    -> permission + source validation
    -> operation-scoped local draft
    -> inspect/decode/downsample/edit/transcode
    -> final immutable upload input + metadata/checksum
    -> durable transfer checkpoint + idempotent server operation
    -> server asset ID/revision + signed locator
    -> optimistic message/story reconciliation
    -> versioned cache/download
    -> one owner for decode/player/render
    -> revoke/replace/consume/logout/cache-pressure cleanup
```

At every arrow, cancellation and account switch must have an explicit owner.
Raw bytes do not pass through SwiftUI view state, JSON, logs, or analytics.

## 3. Pipeline inventory and maturity

| ID | Pipeline | Legacy source -> processing -> transport -> render | Maturity and critical gap | Native destination |
|---|---|---|---|---|
| MP-001 | Photo attachment | gallery/camera -> preview, image editor/compression, caption/album -> file upload -> image bubble/gallery | `VERIFIED_SOURCE`; exact formats, quality, metadata stripping and upload protocol are `UNKNOWN` | PhotosUI/AVCapture + ImageIO/Core Image + unified transfer + downsampled image renderer |
| MP-002 | Video attachment | gallery/camera -> preview/trim-or-editor hooks/compression -> upload -> AV/video bubble/gallery/rate/PiP | `VERIFIED_SOURCE`; export presets/HDR/orientation/server constraints require fixtures | PhotosUI/AVFoundation + `AVAssetExportSession` + `AVPlayer` |
| MP-003 | Album/multi-media send | multi-select -> ordered drafts/captions/placement -> per-asset uploads -> album message -> grid/gallery | `PARTIAL`; atomic/partial failure, edit/reorder and protected combinations need server proof | media draft aggregate + dependency-aware transfer group |
| MP-004 | File/document attachment | document picker -> local validation/name/size -> upload -> file bubble/download/open | `VERIFIED_SOURCE`; MIME/malware/size/security-scoped URL rules are `UNKNOWN` | `UIDocumentPickerViewController`, staged copy, validator, background URLSession |
| MP-005 | Location attachment | native location/search/map -> typed draft -> structured send -> map bubble | `PARTIAL`: CoreLocation/MapKit delegate exists, but typed production transport rejects send | direct CoreLocation/MapKit behind server capability flag |
| MP-006 | Poll attachment | editor -> typed draft -> structured send -> poll message | `PARTIAL`: UI/domain exists; transport unavailable | disabled native module until authoritative DTO/events exist |
| MP-007 | Checklist attachment | editor -> typed draft -> structured send -> checklist message | `PARTIAL`: UI/domain exists; transport unavailable | disabled native module until authoritative DTO/events exist |
| MP-008 | Contact attachment | contact selector -> selected phones/emails -> structured send -> contact card | `PARTIAL`: delegate/UI exists; transport unavailable and Contacts privacy is unresolved | Contacts framework only after explicit permission/API/privacy acceptance |
| MP-009 | Voice message | mic -> segmented recorder/pause/resume/draft recovery/composition/waveform -> upload -> bubble/global player/seek/rates | `VERIFIED_SOURCE`; codec/sample rate/waveform/listened semantics need fixtures | AVAudioSession + AVAudioEngine/AVAudioRecorder actor, composition/export, AVPlayer owner |
| MP-010 | Video note/circle | camera+mic -> circular preview, segments, pause/resume, camera/flash -> composition/export -> upload -> circle bubble/player/send transition | `VERIFIED_SOURCE`; orientation/mirroring/codec/black-frame requirements need measurement | AVFoundation capture actor + segment composer + bounded circular renderer |
| MP-011 | Ordinary image/video download | signed URL/revision -> download/checksum/cache -> viewer/open/share/forward/PiP where allowed | `VERIFIED_SOURCE`; generic manager ownership is fragmented | one download actor, versioned asset cache, capability policy |
| MP-012 | Story photo/video/text | picker/camera/text -> overlays/animation/editor/privacy -> upload -> rail/viewer/profile/archive | `VERIFIED_SOURCE`; new/legacy models overlap and export/backend schema are unresolved | story draft/export/upload actor + one active playback coordinator |
| MP-013 | Media message edit | existing revision -> edit/caption/asset add/remove/reorder -> upload replacement first -> expected-revision commit -> cache invalidation | `PARTIAL`; atomic replacement/conflict and unsupported combinations require backend proof | message revision coordinator + media draft/transfer dependency graph |
| MP-014 | Timed/view-once protected attachment | eligible encrypted asset -> lease/key agreement/download/decrypt -> protected native viewer -> consume/delete/tombstone | `PARTIAL`; atomic lease/multi-device claim blocked by `U-008` | isolated protected-media actor/store/viewer; unavailable until security gate |
| MP-015 | One-time voice/video note | secure record -> encrypted upload/recovery -> lease -> first sample/frame -> native protected playback -> consume/delete/tombstone | `PARTIAL`; backend lease/key lifecycle blocked by `U-008`/`U-009` | isolated one-time-note state machine and protected native renderers |
| MP-016 | Secret-chat/E2EE media | intended encryption-shaped service paths | `DISABLED`: `SecretChatService.isAvailable == false`, unsupported errors | no implementation until a separately approved E2EE protocol (`U-009`) |
| MP-017 | Browser/document | URL or message document -> WKWebView/Quick View extraction or versioned download -> PDFKit/QuickLook/text -> offline/search/PiP for eligible video | `VERIFIED_SOURCE` with `PARTIAL` safe-browsing/default-download ownership | native WebKit/document workspace, security validator and shared transfer actor |
| MP-018 | Twitch | parsed official URL -> metadata/OAuth -> retained WKWebView embed -> full/mini/restore | `VERIFIED_SOURCE`; official credentials/terms/runtime behavior are `UNKNOWN` | retained native WKWebView coordinator and Keychain OAuth |
| MP-019 | Standard video PiP | eligible AV source -> native player -> `AVPictureInPictureController` -> restore/revalidate | `VERIFIED_SOURCE`; resource/device/revocation matrix needs proof | shared PiP coordinator; one active system PiP session |
| MP-020 | Calls/group calls | PushKit/CallKit/signaling -> WebRTC/LiveKit/media sessions -> call UI/background/PiP/audio route | `PARTIAL` for rewrite planning; final media engine ownership is `U-010` | separate RTC program; never route call frames through message media stack |

## 4. Source acquisition map

| Flutter/plugin/current bridge | Current use | Direct Swift replacement | Required lifecycle |
|---|---|---|---|
| `image_picker`, camera entry points | photos/videos/profile/story/chat media | `PhotosPicker`/PHPicker and AVFoundation capture | request limited/full library access; import/copy only selected items; release item providers |
| `file_picker` | documents/files | `UIDocumentPickerViewController` | open security-scoped access only long enough to copy into owned staging; validate containment/type/size |
| `camera` | video notes, story/video capture and previews | actor-owned `AVCaptureSession`, device inputs and outputs | serialize configuration; stop/release on dismiss, interruption, background, account switch and pressure |
| `record` and native composition channel | voice/video segments and recovery | AVAudioSession + recorder/capture outputs + AV composition/export | operation ID owns segments, interruption recovery and finalization |
| attachment location MethodChannel | current location, map/search/geocoding | CoreLocation, MapKit, `MKLocalSearch`, reverse geocoder | one-shot/while-visible authorization; cancel requests on dismissal |
| contact attachment delegate | selected contact fields | Contacts framework | least-data fetch, explicit consent, no address-book sync assumption |
| mobile scanner/QR bridge | profile/invite/web login | VisionKit/DataScanner or AVCapture metadata, Core Image QR generation | camera permission, versioned payload validation, stop session before routing |

Picker URLs are not durable. Every selected source becomes an operation-scoped
owned copy before asynchronous editing/upload. The copy is associated with
account ID, draft ID, source type, original display name, content type, byte
count, creation/import time and cleanup state.

## 5. Draft, decode, edit, and export stages

### 5.1 Ordinary media drafts

The source has attachment draft stores, gallery/file modules, media-editor
drafts, caption document/placement, album ordering, reply integration and edit
draft recovery. Native parity requires one versioned draft aggregate rather
than several independently serialized UI states.

Minimum logical draft fields:

- account/chat/draft ID and schema version;
- ordered local asset IDs and source-owned file URLs;
- detected media type, MIME/UTType, byte count, dimensions, duration,
  orientation and checksum;
- caption rich document and placement;
- crop/trim/transform/filter/annotation instructions, without repeatedly
  re-encoding the source during UI editing;
- reply/thread/edit/forward context references;
- ordinary, timed or one-time send policy;
- processing/upload status and recoverable error;
- created/updated time and cleanup lease.

### 5.2 Processing rules

| Type | Native pipeline | Non-negotiable checks |
|---|---|---|
| Image | ImageIO metadata inspect -> thumbnail/downsample -> Core Image/render edit -> encode once at final size/quality | pixel bomb limits, orientation, color profile, alpha, metadata/privacy policy, memory-bounded decode |
| Video | `AVAsset` inspect -> composition/trim/orientation -> export preset selected by policy -> thumbnail | playable tracks, duration/size, HDR/SDR decision, audio presence, rotation/mirroring, cancelable export, no black first/final frame |
| Audio/voice | session/route setup -> segment recording -> composition/export -> waveform derived incrementally or off-main | interruption/route change, sample rate/channels/codec, silent/too-short validation, bounded waveform points |
| Video note | synchronized camera+mic segments -> orientation/mirroring normalization -> composition/export -> circular preview metadata | camera switch/flash, segment timestamp continuity, first/final frame, immediate capture release |
| Document | UTType/MIME sniff -> size/checksum -> optional safe preview | never execute content; extension is not authority; zip/archive policy is `UNKNOWN` |

Processing writes a new immutable upload input. It never overwrites the only
source/draft copy. Export is cancelable and records enough journal state to
clean partial outputs after crash.

### 5.3 Editor capability caveats

The Flutter editor exposes crop/draw/text/settings/caption/album concepts, but
some hooks and protected album/cross-chat/thread ephemeral combinations are
explicitly unavailable. Native UI must derive controls from a tested capability
matrix. Disabled combinations remain disabled until domain, backend and
security rules agree; hiding an error behind a polished control is not parity.

## 6. Upload and send pipeline

The legacy code contains optimistic sends, pending message queues, an outbox
worker, resumable upload abstractions, progress smoothing, encryption manifests,
background URLSession bridging, and a unified transfer coordinator. Integration
depth varies, and Noop/in-memory defaults exist.

### 6.1 Native ownership

`ASSUMPTION(MP-ASM-001)`: one `UnifiedTransferCoordinator` actor owns all
ordinary message/story/document upload and download state. Protected media uses
a separate security actor but may consume a restricted byte-transfer protocol.

| Stage | Durable state | Completion condition |
|---|---|---|
| validate source | file identity, account, UTType, size/checksum, policy | immutable readable staging file exists |
| prepare asset | processing job, output path, metadata, encryption classification | final upload input and checksum committed |
| create upload | stable transfer ID, client operation/idempotency key, server upload/session ID | authoritative session accepted |
| transfer chunks/background task | bytes sent, ranges/checkpoint, task identifier, attempts, next retry | server confirms all required bytes |
| complete asset | server asset ID/revision/checksum/signed locator | response validates against operation and local checksum policy |
| submit/revise message or story | stable client message/draft ID and asset dependencies | authoritative object accepted once |
| reconcile | server ID/version, event dedupe and optimistic identity | local placeholder becomes server object without a duplicate |
| cleanup | reference counts and rollback state | staging removed only when no retry/draft needs it |

Progress is a projection of durable transfer state, not mutable state owned by
each bubble. UI subscribes by stable transfer/asset identity. Progress updates
are throttled/coalesced; list rows do not rebuild the entire conversation.

### 6.2 Retry, cancellation, and failure semantics

- Retry reuses the original client message ID and idempotency key.
- Before server acceptance, cancellation may remove the placeholder and upload;
  after acceptance it becomes an explicit server delete/cancel operation.
- Background task completion is reattached after cold launch before UI resumes.
- Missing/corrupt staging file becomes a recoverable user-facing failure; it
  never triggers a zero-byte or duplicate upload.
- Account switch suspends or continues according to approved background policy,
  but cross-account progress cannot leak into the visible store.
- Priority must distinguish active-view playback/voice send, visible message
  media, user-requested download, background prefetch and offline Quick View.
- Low Data Mode, Low Power Mode, thermal state and network type affect policy,
  never data correctness.

Backend session/chunk/range/idempotency contracts remain `UNKNOWN(U-003/U-005)`.

## 7. Download, cache, and signed-locator pipeline

The target asset key is `(accountID, assetID, revision, checksum/securityClass)`.
A signed URL is a replaceable locator with expiry, not a cache key or identity.

1. Resolve current asset version and access capability.
2. Reuse a verified cache entry or join the existing transfer for the same key.
3. Stream to a temporary file; never buffer large documents/media in memory.
4. Validate HTTP result, declared/actual size, type and checksum/malware status.
5. Atomically move into the correct ordinary or protected store.
6. Publish availability to all observers.
7. On asset replacement/revocation, cancel matching work, stop playback,
   invalidate decoded/file caches and display a safe placeholder.

The generic Flutter `NexusDownloadManager` defaults to memory state and a Noop
transport. The browser workspace injects a production document transport. The
native rewrite must not infer that one production-grade global manager already
exists; ownership and deduplication are part of the new transfer slice.

## 8. Playback and active-resource ownership

| Media class | Legacy behavior | Native owner | Resource invariant |
|---|---|---|---|
| Voice/audio | global player, waveform, seek and rates, Now Playing/remote commands | one `AudioPlaybackCoordinator` using AVPlayer/AVAudioSession | one audible message source; source route can disappear without losing identity |
| Ordinary video | inline/fullscreen, rates/seek, gallery rail and PiP | shared `VideoPlaybackCoordinator` + bounded player pool | visible/active players only; revalidate asset revision on restore |
| Video note | circular inline/fullscreen behavior and transition | video coordinator with video-note presentation adapter | off-screen decode/player released; preserve last valid frame when appropriate |
| Story video | one active item, progress pause/reaction/editor interactions | `StoryPlaybackCoordinator` | one active player, bounded adjacent prefetch, pause for modal/gesture/background |
| Twitch | retained WKWebView, full/mini restore | `TwitchPlaybackCoordinator` | bounded retained web view; navigation allowlist; suspend when budget requires |
| Browser video | WebKit/source bridge and PiP | browser coordinator + shared PiP arbiter | one system PiP owner; source tab restoration validated |
| Protected/timed | native protected renderer | protected media actor/viewer | no ordinary cache, share, forward, seek/rate or PiP unless policy explicitly proves otherwise |
| One-time voice/video | native protected audio/video renderer | one-time note coordinator | first sample/frame is irreversible consumption start; no replay |
| Calls | active RTC audio/video and CallKit audio session | separate call/RTC coordinator | call audio-session priority arbitrates with players/recorders |

Audio-session arbitration must cover recording, voice playback, ordinary video,
Twitch/WebKit, call media, Bluetooth/AirPlay/proximity, route changes,
interruptions, Now Playing and background. The current mix of services and
native channels is evidence of requirements, not the target ownership model.

## 9. Protected and one-time lifecycle

### 9.1 Required state machine

```text
metadata-only
  -> eligibility confirmed
  -> server lease requested
  -> lease granted to this account/device
  -> encrypted bytes downloaded to protected store
  -> key installed for bounded operation
  -> plaintext render prepared without starting consumption
  -> first frame/sample atomically marks consumption started
  -> playing (restrictions enforced)
  -> consumed/pending-server-confirmation
  -> keys/plaintext/encrypted file deleted + durable tombstone
  -> server deletion/consumption confirmed
```

Backgrounding, capture/mirroring, interruption, renderer failure, crash or
process death after consumption starts must enter pending consumption/deletion,
not return to replayable state. No offline open is allowed without an accepted
lease. Screen-capture mitigation is best-effort and cannot promise prevention.

### 9.2 Required isolation

- Separate directory, File Protection class, database/journal and cache keys.
- Wrapped content key only; unwrapped material has bounded in-memory lifetime.
- No QuickLook, Photos export, ShareLink/share sheet, drag/drop, clipboard,
  thumbnail cache, ordinary URLCache, browser, Twitch path, AirPlay/PiP, or
  restoration snapshot.
- Message list stores only safe metadata/placeholders and a tombstone.
- Debug overlays, logs, crash reports and analytics contain no plaintext,
  locator query secrets, keys or lease tokens.

The existing CryptoKit/Secure Enclave-shaped bridge is valuable evidence, but
client cryptography cannot invent server atomicity or a complete E2EE protocol.
`U-008` and `U-009` block production activation.

## 10. Existing iOS native bridge replacement map

| Existing Swift file | Verified responsibility | Native rewrite disposition |
|---|---|---|
| `AppDelegate.swift` | platform channels for APNs, screen security/capture, native call service, protected recording directories/composition, QR/share/deep links, media session and Now Playing | split into app delegates and focused services; preserve behavior/tests, remove channel serialization |
| `IosNativeCallService.swift` | PushKit VoIP token, CallKit provider/actions/audio session, pending cold-start native action queue/headless engine | retain concepts in native CallCoordinator; audit queue persistence/signing and RTC ownership |
| `EphemeralMediaNativeBridge.swift` | CryptoKit encrypted containers, key agreement/wrapping, Secure Enclave/Keychain and protected-file operations | security-review and extract behind `NexusSecurity`; do not copy protocol assumptions without server spec |
| `NexusOneTimeMediaPlugin.swift` | protected audio/video rendering, encrypted upload and protected resource registry | turn into direct actor/controller APIs with security tests |
| `NexusMessageTransferPlugin.swift` | background URLSession upload tasks and restored events | reuse proven session behavior behind unified transfer actor |
| `NexusVideoPlaybackPlugin.swift` | AVPlayer, subtitles/rate, PiP, restore/background watchdog and access revocation | extract into direct playback/PiP coordinators |
| `NexusTwitchPlayerPlugin.swift` | retained WKWebView Twitch embed/session/security events | retain as native component with official navigation policy |
| `NexusBrowserWorkspaceBridge.swift` | WKWebView pool, PDFKit/QuickLook, search/outline/state/page analysis | direct native workspace services/controllers; retain measured pooling only |
| `NexusAttachmentLocationBridge.swift` | CoreLocation, MapKit search/geocoding/map | direct location attachment service/view after backend capability exists |
| `NexusGlassEnvironmentBridge.swift` | low-power/thermal/reduce-transparency events | replace with native notifications/environment source shared by design/resource policy |
| `NativeGlassEffectView.swift` | UITabBar and iOS 26 `UIGlassEffect` with fallback/accessibility behavior | prefer standard SwiftUI/UIKit system controls; reuse fallback geometry/tokens after visual audit |
| `SceneDelegate.swift` | deep-link and call bridge | typed scene/deep-link/call intents into app coordinator |

This is a reuse audit, not permission to copy all bridge code unchanged. Each
file must pass Swift 6 strict-concurrency, lifecycle, privacy and test review.

## 11. Flutter/plugin-to-native framework map

| Flutter dependency/mechanism | Swift/iOS implementation |
|---|---|
| `image_picker`, `file_picker` | PhotosUI/PHPicker, `UIDocumentPickerViewController` |
| `camera`, `record` | AVFoundation capture/recording and AVAudioSession |
| `just_audio`, `video_player` | AVPlayer/AVQueuePlayer/AVAudioEngine as measured |
| image/video compression packages | ImageIO/Core Image and `AVAssetExportSession`/VideoToolbox where justified |
| `cached_network_image` | version-aware custom cache or reviewed Nuke dependency; downsampling required |
| `path_provider` | FileManager application support/cache/temp directories |
| Flutter WebRTC | reviewed native WebRTC package behind RTC protocol |
| `livekit_client` | native LiveKit SDK only if `U-010` confirms group-call ownership |
| platform MethodChannels | direct Swift actors/services/controllers |
| `url_launcher` | SwiftUI `openURL`, `SFSafariViewController`, or validated workspace route |

## 12. Performance and resource gates

Quantitative targets remain `UNKNOWN(U-013)`. The pipeline cannot claim
performance parity until the accepted device matrix measures at least:

- picker-to-preview, camera start, mic start, send-to-placeholder and
  tap-to-first-frame/sample latency;
- export/upload/download throughput, retry recovery and progress update rate;
- decoded image memory, player/WebView/capture-session count, file descriptors,
  cache size and temporary-file residue;
- scroll FPS/hitches with 1k/10k/100k messages and simultaneous visible
  transfers/playback;
- energy, thermal and Low Power/Data behavior during recording, export,
  transfer, story playback, Twitch, browser and calls;
- cancellation latency and resource return after dismiss, background, account
  switch, lock, memory pressure, revoke and logout.

Required implementation controls include thumbnail/downsample before decode,
disk streaming, bounded prefetch/player/WebView pools, coalesced progress,
structured-task cancellation, autorelease-aware processing, signposts and
MetricKit/Instruments scenarios.

## 13. Security, privacy, and App Store checks

- Camera, microphone, photo-library read/write, location and Contacts use must
  have purpose-specific copy and least-privilege behavior.
- Strip or preserve EXIF/location metadata only according to an approved user
  and privacy policy; this is `UNKNOWN(MP-UNK-005)`.
- Validate UTType/MIME/magic bytes, pixel/duration/size limits, checksums,
  traversal, archives and malicious document behavior.
- Never embed credentials, APNs keys or OAuth client secrets in media code or
  app resources. The repository APNs `.p8` finding remains stop-ship.
- Background audio/VoIP/processing modes and privacy manifest declarations must
  exactly match shipped behavior.
- Protected content restrictions are enforced in domain/services, not merely
  by hiding buttons.

## 14. Test matrix

| Area | Mandatory scenarios |
|---|---|
| Acquisition | denied/limited permission, iCloud item delay/failure, huge/corrupt item, unsupported type, picker cancel, app background |
| Image/video processing | orientation, mirroring, HDR/SDR, alpha/wide color, long/4K media, cancel mid-export, low disk/memory, deterministic output metadata |
| Recording | phone/Siri/alarm interruption, route/Bluetooth change, pause/resume, crash restore, too-short/silent segment, camera switch, thermal pressure |
| Transfer | offline, flaky network, duplicate callback, out-of-order checkpoint, app kill/relaunch, server accepted but response lost, cancel before/after accept, account switch |
| Playback | rapid scroll/reuse, one active owner, rate/seek, interruption, route change, revoke/replace, memory pressure, restoration, subtitles/accessibility |
| Stories/Twitch/browser | one active player, adjacent prefetch, web process termination, navigation denial, source revision, mini/full restore, offline Quick View |
| Protected/one-time | concurrent devices, lease denial/expiry, capture/mirroring, background on first frame, crash at every state, no replay/share/PiP/cache leak, idempotent deletion |
| Migration | orphan staging, corrupt journal, legacy primary/backup mismatch, active background task, missing protected key, rollback without duplicate upload/send |

## 15. Local UNKNOWN and ASSUMPTION findings

| ID | Type | Question/statement | Required evidence/owner | Blocks |
|---|---|---|---|---|
| MP-UNK-001 | `UNKNOWN` | Authoritative upload/download session, chunk/range, completion, checksum, cancellation and idempotency contract | backend schema + traffic fixtures | Unified transfer production code |
| MP-UNK-002 | `UNKNOWN` | Accepted codecs, containers, MIME/UTTypes, duration/dimension/file limits and quality rules by entitlement | backend/product/media owner | Capture/export validation |
| MP-UNK-003 | `UNKNOWN` | Final 1:1/group RTC engine, signaling, ICE/TURN, encryption and CallKit ownership | RTC/backend (`U-010`) | Calls pipeline |
| MP-UNK-004 | `UNKNOWN` | Atomic protected-media lease/device claim, key rotation/recovery, consume/delete and multi-device semantics | backend/security (`U-008/U-009`) | Protected/one-time activation |
| MP-UNK-005 | `UNKNOWN` | Metadata stripping, Photos save/export, backup, cache retention and user deletion policy | privacy/legal/product | Media privacy behavior |
| MP-UNK-006 | `UNKNOWN` | Malware scanning source/status, safe-browsing provider, document allowlist and incident behavior | security/backend | Files/browser/Quick View |
| MP-UNK-007 | `UNKNOWN` | Production sizes, device matrix, latency/FPS/memory/energy baselines and resource limits | performance evidence (`U-013`) | Performance claims |
| MP-UNK-008 | `UNKNOWN` | Which transfer/editor/story implementations are actually active versus experimental/untracked architecture | Flutter owner + runtime traces | Port/reuse decision |
| MP-ASM-001 | `ASSUMPTION` | One ordinary unified transfer actor owns message/story/document operations; protected media wraps only a restricted byte transport | iOS/security review; expires before transfer schema freeze | Reversible behind repository protocols |
| MP-ASM-002 | `ASSUMPTION` | AVFoundation/ImageIO/Core Image/system PiP are preferred; third-party media libraries require measured need and security review | iOS lead | Dependency selection |
| MP-ASM-003 | `ASSUMPTION` | Existing native bridge engines can be extracted incrementally rather than rewritten blindly | bridge tests and Swift 6 audit | Implementation sequencing |

## 16. Completion gate

This map becomes complete only when every shipped media type has an approved
wire schema, capability/entitlement policy, accepted codec/limit matrix,
source-to-cleanup lifecycle owner, persistent checkpoint and migration policy,
security classification, cache/protection/backup/retention behavior, offline
and cancellation semantics, accessibility alternative, quantitative device
budget, integration/security/performance tests, feature flag, rollout cohort and
rollback path. Protected and one-time media additionally require an approved
server-backed lease/key protocol and penetration-test evidence.
