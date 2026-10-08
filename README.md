# Nexus

The active Nexus iOS client lives in [`telegram-ios`](telegram-ios), with native
chats, calls, media tools and settings alongside Nexus email authentication
and Feed. Source provenance and third-party licenses are recorded separately.

Start with [`telegram-integration/README.md`](telegram-integration/README.md) for
the reproducible bootstrap, simulator build and launch commands.

Debug simulator builds open the local messenger directly, without sign-in or a
server connection. Email sign-in and registration remain in the source and are
available through the internal `--nexus-auth` launch argument. Ordinary Release
builds cannot create local fixture sessions. The explicit `NEXUS_LOCAL_PREVIEW`
TestFlight flavour opens an isolated offline fixture on physical devices, ignores
authentication launch overrides, and does not connect to messaging services. See
[`telegram-integration/TESTFLIGHT.md`](telegram-integration/TESTFLIGHT.md). Connecting the native
messaging engine and its Postbox storage to Nexus messaging, calls and account
services is still required; this source migration is not a production release.

`nexus-chat-swift` remains the source for the preserved Auth/Feed modules and the
previous client. Its chat, call and settings implementations are not linked into
the new native shell. No existing account database is migrated or erased
by the preview launcher.

See [`PROJECT_MANIFEST.md`](PROJECT_MANIFEST.md) for the separate development and
release boundaries and [`telegram-integration/PROVENANCE.md`](telegram-integration/PROVENANCE.md)
for source revisions and licenses.
