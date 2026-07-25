# Asset Licenses and Shipping Caveats

Source audited: `/Users/amirmagomedov/Desktop/Telegram-iOS-UI-Kit-Figma-Export-2026-07-19`.

This is an engineering shipping register, not legal advice. The export contains design structure and binary media, but it does **not** contain per-asset ownership or license grants. Presence in a `.fig` archive is not permission to ship an asset.

## Structured inventory

| Item | Evidence in export | Quantity / size | Provenance status | Shipping policy |
|---|---|---:|---|---|
| Community UI Kit | `source/Telegram IOS UI Kit (Community).fig`, `source/file-full.json` | 33 pages, 49,770 nodes | No embedded license text or approval record found | Internal reference only until the exact Community license and project-owner approval are archived |
| Rendered screen references | `screens/*.png` | 49 files, each 582×1274 | Derived from the unverified Community file | Visual comparison only; never use as an app background or interactive UI |
| Figma archive raster media | `assets/fig-archive/images/` and `reports/fig-archive-images.json` | 1,019 files; 1,235,785,641 bytes; 661 PNG, 109 JPEG, 249 GIF | Hash, MIME, byte count, and SHA-256 exist; creator/source/license do not | `DO_NOT_SHIP` until each selected asset has provenance and approval |
| REST image references | `reports/image-refs.txt`, `source/file-full.json` | 634 unique `imageRef` values | Structural reference only; an archive file hash does not prove ownership | Do not infer rights from an `imageRef` or matching hash |
| Explicit SVG export settings | `reports/export-settings.json` | 719 settings | Separate SVG binaries were not rendered due the documented Figma 429 limit | Geometry can guide native/vector reconstruction; exported third-party artwork still needs licensing |
| Explicit PNG export settings | `reports/export-settings.json` | 27 settings | Export intent exists, but not per-asset license evidence | Same review as raster media |
| Figma vector geometry | `source/file-full.json`, `source/fig-unpacked/canvas.fig` | Present in document structure | Geometry provenance follows the source artwork and is not automatically cleared | Rebuild generic UI shapes natively; review distinctive illustrations and logos separately |
| Font names | `reports/fonts.txt` | 18 names, including SF Pro families and `iostgico` | No font binaries or redistribution grants found | Use Apple system fonts through iOS APIs; do not bundle `iostgico` without its license and source |
| Telegram names, marks, URLs and identity | Text/vector instances throughout the source | Multiple | Third-party branding | Replace with Nexus branding and owned URLs; never ship Telegram marks as Nexus assets |
| Example avatars, photos, backgrounds, emoji, stickers, gifts and decorative art | Raster archive and source pages | Numerous | No model release, creator attribution, or commercial-use proof | Replace with owned/licensed Nexus fixtures before release |
| Apple UI and SF Symbols | System-oriented component references | Multiple | Governed by Apple platform terms, not by this export | Prefer supported system APIs/SF Symbols; verify release usage for the target platform |
| Nexus app branding already in the repository | `NexusApp/Assets.xcassets` | Existing project assets | Separate from the Figma export | Preserve the project's internal provenance record |
| `NightLifeWallpaper` | User-provided `Background=Night Life.png`, 402x692 RGBA | One template wallpaper mask | The project owner explicitly requested app inclusion on 2026-07-19; original author/source and redistribution terms remain unresolved | May be used as the selectable/default Nexus dark-chat wallpaper during development; archive provenance approval or replace with a Nexus-owned equivalent before public distribution |

## Critical distinctions

1. The 1,019 archive images are more numerous than the 634 unique REST `imageRef` values. The archive may contain unused, historical, or deduplicated assets; no one-to-one product-use assumption is valid without node-level tracing.
2. A full-screen PNG is a parity reference, not a distributable UI asset. Production UI must remain native and interactive.
3. `file-full.json` provides enough structure to inspect geometry, fills, effects, text and component instances, but it does not grant rights to distinctive artwork.
4. Hashes and checksums prove byte identity only. They do not prove author, license, model release, or allowed modifications.
5. The access token supplied outside the export is a secret credential. It is intentionally not recorded in documentation, source code, logs, fixtures, or asset manifests.

## Required record before a binary may enter `Assets.xcassets`

For every non-system binary selected for shipping, record:

- Nexus asset identifier and target asset-catalog name;
- source node ID and original filename/hash;
- author or rights holder;
- source URL or internal source record;
- license/permission identifier and captured terms;
- allowed platforms, redistribution and modification rights;
- attribution requirements;
- SHA-256 of the exact shipped binary;
- reviewer and approval date;
- replacement plan if approval is revoked.

Until that record exists, the asset remains `REFERENCE_ONLY_UNVERIFIED` or `DO_NOT_SHIP` even if it visually matches Figma 1:1.
