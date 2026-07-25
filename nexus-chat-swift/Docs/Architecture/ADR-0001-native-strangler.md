# ADR-0001: Side-by-side native strangler rewrite

Status: Accepted for development, not rollout  
Date: 2026-07-15

## Context

The canonical client has roughly two hundred thousand lines of Dart plus large
native bridges and partially server-backed advanced features. Replacing it in
place would erase the only executable specification, make rollback destructive,
and mix new Swift work with a heavily dirty Flutter tree.

## Decision

Build the native client in `nexus-chat-swift` as an independent Swift 6 project.
The Flutter tree remains unchanged and acts as the legacy path. Features move by
vertical slice behind a typed flag: legacy, native shadow, native canary, native.
Data/event ownership is explicit for every slice; destructive migration is not
allowed before parity and rollback rehearsal.

## Consequences

- Both clients coexist during development and TestFlight.
- Bundle/keychain/deep-link compatibility requires deliberate migration code.
- “Done” is measured by the acceptance matrix, not source-file count.
- Old code deletion is a launch-following phase, never part of first rollout.

