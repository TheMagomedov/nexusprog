# Decisions

Snapshot: 2026-07-19.

| ID | Decision | Consequence |
|---|---|---|
| D-001 | Use the 2026-07-19 structured local Figma export as the reproducible design source while MCP quota is unavailable. | 33 pages and 49 frames can be indexed; variable-library provenance remains unresolved. |
| D-002 | The production screen set is exactly the 49 unique top-level 402×874 frames with rendered references. | Component showcases and documentation frames are not counted as product screens. |
| D-003 | `IMPLEMENTED` means a native routed state exists, not pixel parity or backend completeness. | Matrix may show implemented UI with missing backend; parity remains separate. |
| D-004 | No parity `PASS` without deterministic reference/actual/diff evidence. | Current PASS count is 0. |
| D-005 | Build interactive UI natively; never use Figma screenshots as runtime screens. | Screenshot files are test references only. |
| D-006 | Preserve Nexus name/logo/URLs and replace Telegram identity. | Layout geometry may follow the kit; branding remains original. |
| D-007 | Do not ship unverified Community binary assets. | Use system/Nexus-owned assets until provenance is approved. |
| D-008 | Missing server capability fails closed in Release. | Debug mocks are explicit; production never returns fake success. |
| D-009 | Existing verified backend contracts remain authoritative; do not invent endpoints/events/fields. | Gaps require versioned contract delivery before enabling actions. |
| D-010 | Use SwiftUI for the shell/features and platform bridges where Apple frameworks require them. | UIKit/AVFoundation/CallKit/WebRTC/QuickLook/WebKit remain valid Swift implementation details. |
| D-011 | Shared mutable network, database, realtime, call and media resources use actor/service ownership. | Views own presentation state, not transport or persistence. |
| D-012 | Keep migration reversible and non-destructive until explicit release gates pass. | Legacy data/readers are not deleted after UI implementation alone. |
| D-013 | Keep the product shell at four tabs: Contacts, Calls, Chats, Settings. | Groups and channels are discovered through chat/community flows rather than a fifth bottom tab. |
| D-014 | Do not store design/backend credentials in source, docs, fixtures or logs. | Credentials shared through chat must be rotated and replaced through approved access channels. |
| D-015 | Promote the completed profile/channel and messaging/media/context slices only after their feature build/test reports arrived. | The consolidated matrix is now 41 `IMPLEMENTED` and 8 backend-gated Bot `PARTIAL`; all 49 still require visual review. |
