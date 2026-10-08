# Source provenance

- Upstream: https://github.com/TelegramMessenger/Telegram-iOS
- Pinned revision: `6ad963e5b62d354da79040f388ae2b9132fb17b8` (app version 12.9.2).
- Local reference inspected read-only: `Telegram-iOS-Local-2026-10-04`.
- Source layout: upstream gitlink `telegram-ios` plus the patches in this directory.
- Bazel: 8.4.2, binary checksum comes from the pinned upstream `versions.json`.
- Nested Git dependencies: all 13 upstream gitlink revisions are retained.
- Nexus Auth, Feed and dependencies: the parent `nexus-chat-swift/Sources` tree,
  recorded per file in `telegram-ios/NexusBridge/source-manifest.json`.

The patch series contains the local simulator and explicit offline beta isolation, Nexus bridge, navigation,
branding and build changes. It must contain all changes required beyond the pinned
upstream checkout; generated module mirrors can be reproduced from their manifest
and the corresponding parent sources. Build outputs are not source dependencies.

Native interface translations come from the public iOS exports hosted on
Telegram's official translation platform, `https://translations.telegram.org/`.
The export URL for each language, import date, original export SHA256, generated
bundle SHA256, coverage and rejected format entries are recorded in
`localization-provenance.json`. Hosting on this platform does not imply that
every community translation is complete or that Telegram endorses Nexus.

The checked-in patch and provenance record pin the exact imported snapshot;
the live export URLs can change independently. The explicit
`scripts/import_native_localizations.py` tool creates a new snapshot when run.
Builds consume the bundled files without fetching translations. The native
catalogue offers only packs included in that snapshot, with the pinned upstream
English strings providing fallback for missing or incompatible entries.
Unavailable exports are recorded in the provenance file. Imported display copy
uses the Nexus name; upstream and third-party attribution is retained. The
bridged Nexus Feed/Auth modules currently provide RU/EN and use English for
other native language selections.

The QR monogram is an original, locally authored Nexus N vector. Its editable
source is `assets/nexus-qr-n.svg`; `scripts/generate_qr_monogram.py` encodes the
same four-point stroked geometry for the PDF used on screen and in exported QR
cards. The mark is static, including in Reduce Motion, so it is visible from
the first rendered frame. The monogram does not reuse the Telegram
paper-plane drawing. These generated assets are included in the source patch;
the generator is an explicit asset authoring tool, not a build dependency.

Twenty remaining bundled system character animations use original neutral blue
line icons authored in `scripts/generate_neutral_ui_animations.py`. Its explicit
resource mapping preserves each asset's canvas and playback interval; the
generated TGS files are pinned in the source patch. These system resources are
separate from user-provided sticker content.

The free personalization policy and seeded emoji statuses, stories and official
Nexus demo channel apply to the exact isolated local fixture in Debug simulator
and explicitly flagged offline TestFlight builds. They
do not grant Telegram Premium, collectible ownership or entitlements to real
accounts. Nexus Premium is an informational placeholder without purchasing.
Native UI availability is not evidence of working backend services: real
message delivery, calls, push, transcription, cloud storage and server-issued
profile links still require Nexus backend integration. Telegram transport
isolation remains in place, and the preview does not bypass payment or account
authorization on a third-party service.

Preserve the Telegram upstream attribution, source history/revision, existing
license headers and all third-party LICENSE/COPYING/NOTICE files. Telegram's
contribution and API requirements remain documented in its upstream README.
The combined Telegram-derived Nexus client is provided under GPL version 2;
third-party components retain their own applicable licenses and notices.
This integration notice does not change licenses for unrelated backend or Flutter
projects in the parent repository.

`licenses/GPL-2.0.txt` is an unmodified copy of the GNU GPL version 2 text already
present in the reference's FFmpeg source (`COPYING.GPLv2`). No reference API secrets,
signing profiles, cached account data or build artifacts belong in the patch series.
Nexus assets replace the app identity; the client must not present itself as an
official Telegram application.
