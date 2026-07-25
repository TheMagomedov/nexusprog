# Performance report

Snapshot: 2026-07-19.

## Status

`PERFORMANCE_ACCEPTANCE_NOT_RUN`.

No Instruments capture or production-representative benchmark set is present for the final integrated tree. Therefore this report does not claim 60/120 fps, launch latency, bounded memory under long timelines, or energy acceptance.

## Static implementation evidence

- Swift 6 strict-concurrency boundaries are enabled.
- Network, persistence, credential, realtime, call and media-resource ownership is actor-based.
- Chat list and message identity use stable server/client IDs.
- Chat timeline uses `ScrollView` plus `LazyVStack`; no `UICollectionView` benchmark has proven it for 10k/100k histories.
- Ordinary document preparation is bounded to eight prepared resources and 256 MiB aggregate, with a 128 MiB per-document cap.
- Call ICE buffers are bounded.
- Bot web content uses one nonpersistent `WKWebView` per presented application surface.
- Composer/transient accessory state is centralized rather than creating simultaneous recorders/pickers.

## Provisional resource budgets

These are architectural guardrails, not measured acceptance results:

- one active camera capture session;
- one active foreground video/story player lease per experience;
- one active web view surface;
- cancelable, display-size-downsampled thumbnail decoding;
- transfer progress UI at no more than 10 visible updates per second per transfer;
- no synchronous network/database work inside SwiftUI view bodies;
- no full chat-list invalidation for one progress tick.

## Required final measurements

Run Time Profiler, Allocations, Leaks, Animation Hitches, Core Animation/SwiftUI, Network, File Activity and Energy Log on the oldest supported iPhone, a median device and a ProMotion device. Record cold/warm launch, time-to-interactive, chat-list tap, 1k/10k/100k timeline scroll, keyboard/composer transitions, image decode, first video frame, recorder start, send latency, network switch, background/foreground, memory warning and sustained call/media sessions.

Acceptance budgets and exact thresholds must be approved before a `PASS`; none are inferred from Simulator screenshots.
