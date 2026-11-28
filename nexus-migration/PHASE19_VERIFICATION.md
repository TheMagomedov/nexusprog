# P19: selected-media accessibility and selection continuity

Source candidate prepared 9 November 2026; active integration and application
qualification resumed 27 November. Parent: `6df5da6d6e404e9388a1a053eec9daadd95a8be0`.
This is a correction to the selected-media accessibility failure retained in
[P17](PHASE17_VERIFICATION.md), not completion of the independent client.

## Change

The existing selected-media header button exposes its localized selection count
and Open hint only when selection is nonempty and the all-media grid is active.
Selected previews expose Photo/Video, localized creation time, spoiler status
where present, and the actual ordinal/total from the current selection. Their
accessibility activation uses the existing open callback and checks selection,
visibility and enabled ancestors. The underlying grid is hidden from accessibility
in selected mode and restored on Back. External previews are excluded.

The two changed native files are `MediaPickerScreen.swift` and
`MediaPickerSelectedListNode.swift`. Layout, rendering, animation, ordinary touch
handling and the selection/send operations are unchanged. The accessibility area
uses the existing non-hit-testing overlay. Grid-checkbox accessibility, reordering,
non-glass branches and actual VoiceOver traversal remain separate requirements.

## Verified source and component evidence

The actual MediaPicker component test baseline had one pass and eight failures;
the candidate passed all nine unchanged cases, with no skips. This covers the
backing header and selected-item classes; it does not establish full-application
remote accessibility reachability. An earlier missing-resource harness crash is
retained separately and is not counted as a semantic baseline.

The private integration proposal passed 195 boundary/security/history/extractor
tests, full P6–P19 replay and canonical source snapshot apply/reverse. Root actually
applied its ten-file patch in a temporary tree and verified every resulting byte
hash and mode before applying the same patch and the two native changes to the
active tree. Active P19 tests (18), prefetch boundary and working-tree native replay
passed. The release boundary/secret checks also passed. Prior approval generations,
the E2EE correction and the native gitlink remain unchanged.

| Reviewed source | SHA256 |
| --- | --- |
| P19 approval | `ee425b06c7b481bd67cce9b601d702a9df8afddb0554a303a836881f95631647` |
| Cumulative native patch | `890c753ded50c894214ba9cf72082410465b59cc65b6aec6ebc10faa9f867359` |
| MediaPickerScreen.swift | `3211fc48c071dcfe524e1c63c94467e95c4f2f9ca3638d677eb3091ab7cd0598` |
| MediaPickerSelectedListNode.swift | `473ef67cd8662ebc5d3dbf3d6bfc8e66f8a63715e325cdd0c9c88caf03ed8596` |

## Application qualification

The full simulator build completed on 28 November. All 54 frozen Rust files and
six native source files matched the reviewed inputs. The 891-file signed bundle
passed strict verification and has content SHA256
`f3ac168d36f22edc8d69c807b98cefb50d578dae8b7ac02624601bc6bc20aec1`.
The P19 application includes the frozen Rust inputs from its build. Later Rust
history and account-catalog work has separate test evidence.

The existing P18 installation upgraded in place. All shared-container files and
all app files outside the OS launch-screen cache matched byte for byte. The
installer relocated the app data container. The retained store had 16 history
rows, 16 index rows, three editors with ru-RU input, seven local media files and
five feed files.

The full application UI case failed on its first visit to the selected preview.
The single exposed button matched the selected photo, its date and its ordinal
`1 of 1`. The underlying grid was absent from accessibility. The button occupied
the visible photo frame (312 × 207.7 points). XCTest found it could not be hit.
The screenshot and the accessibility tree agree on the position. The accessibility
node and the view handling the photo's tap are separate. Selection continuity
after Back and the second visit still require a run with a corrected hit target.

The post-test preservation check passed, including the retained media and feed.
No send or call occurred. The original failed xcresult and its attachments are
retained in the runtime evidence directory.

Evidence directories: `.local/phase19-media-accessibility-20261109/`,
`.local/phase19-integration-proposal-20261109/`, and
`.local/phase19-integration-20261109/`. Native auth remains off. No live login,
server delivery, physical-device qualification or TestFlight upload is implied.
