# Nexus media integration

The shared Flutter layer owns transfer identity, download state, forwarding policy, playback-rate options and read-free peek semantics. Full assets use one transferKey; thumbnails are safe derivatives. Production adapters still require stable background URLSession, Range/ETag server support, AVFoundation, side-effect-free preview API, server privacy attribution and E2EE re-encryption. Screenshot prevention is impossible on iOS; only capture detection and hiding are supported.
