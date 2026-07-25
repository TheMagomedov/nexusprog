# Performance Baseline

Status: `UNKNOWN — instrumentation data not supplied`.

## Verified build baseline

- Xcode 26.5 / iOS 26.5 simulator is installed.
- The legacy `Runner` package graph resolves.
- The legacy simulator build fails before compilation because its scheme calls
  `/private/tmp/flutter-sdk/packages/flutter_tools/bin/xcode_backend.sh`, which
  no longer exists.
- Flutter analyze/test could not run because no usable Flutter executable is
  currently available at the paths recorded by the project.

## Metrics required before comparative claims

Cold/warm launch, time to interactive, auth response UI latency, chat-list tap
latency, FPS/hitch ratio, 1k/10k/100k message scroll, memory per major screen,
story/video first frame, recorder start, send visual latency, DB p50/p95/p99,
transfer success/throughput, network/disk/battery, crash-free sessions and hang
rate. Measurements need oldest supported iPhone, median device, ProMotion
device, iPad, Low Power Mode, Low Data Mode, and adverse network profiles.

## Initial native budgets (ASSUMPTION, not acceptance targets)

- No synchronous network/file/database work on MainActor.
- One active camera capture session.
- One active inline video/story player lease per foreground experience.
- One active WKWebView; inactive tabs persist state and release heavy runtime.
- Thumbnail decode is bounded, cancelable and downsampled to display size.
- Transfer progress UI is throttled to at most 10 updates/second per visible
  transfer and never invalidates the entire chat list.
- Custom Liquid Glass effects are grouped in the smallest practical number of
  containers and are not applied to repeated content rows.

