# Nexus media system

This repository is a Flutter/Dart client with an iOS Runner. Shared Dart contracts own transfer identity, policy and state; native URLSession/AVFoundation adapters and server APIs consume them.

`transferKey` is the sole owner of a full asset. Bubble, player, document viewer, browser and forwarding subscribe to one transfer; thumbnails are separate safe derivatives. `NexusResourceCoordinator` arbitrates network, thumbnail, player and disk pressure. `NexusDownloadManager` persists descriptors, deduplicates enqueue, and exposes pause/resume/retry/priority.

Forward drafts are single multi-destination operations. Protected/one-time media is excluded, hidden captions are removed from payload, and attribution/profile-link eligibility must be recomputed server-side from the author privacy rule. E2EE forwarding requires re-encryption; plaintext copying is not simulated.

Playback rate is selected separately from the player's actual rate, preserving position and pause state. PiP must reuse the same player. Playback can temporarily boost the existing transfer, released on pause/close.

Read-only Chat Peek uses cached/safe thumbnails, never starts full downloads or playback, and `ReadTrackingGate` rejects read advancement until a full-chat commit. Existing read coordinator remains the only read writer.

Production release gates: stable per-account background URLSession delegate restoration, Range/ETag/checkpoint server protocol, side-effect-free preview endpoint, server privacy attribution, E2EE key lifecycle, and real AVFoundation adapters. iOS cannot prevent ordinary screenshots; it can only observe capture and hide active protected content.
