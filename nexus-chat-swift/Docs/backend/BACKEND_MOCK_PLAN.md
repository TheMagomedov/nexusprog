# Backend mock plan

## Правила

- Production adapter использует только подтверждённый contract и никогда не возвращает fake success.
- Mock/fixture разрешён только Debug/Demo/Test через явную dependency injection и feature flag.
- Для `UNKNOWN` и `MISSING` production показывает typed unavailable/error либо скрывает destructive action.
- Fixtures детерминированы и покрывают loading/success/empty/error/rate-limit/offline.
- Ни один mock не содержит настоящих email, tokens, delivery secrets, signed URLs, SDP, ICE или E2EE material.

## План по областям

| Feature | Production behavior | Debug/test adapter | Статус |
|---|---|---|---|
| Auth/profile/chat/messages/communities/stories/calls | live adapters | URLProtocol/service fixtures | EXISTS_AND_VERIFIED |
| Account deletion when contract flag off | explicit unavailable adapter | deterministic challenge fixture | EXISTS_AND_VERIFIED |
| QR login/2FA/group calls/story archive | explicit unavailable until wired | mock state machine allowed | EXISTS_BUT_INCOMPLETE |
| Resumable transfers | no false progress/success | local transfer simulator | MISSING |
| General scheduled messages | unavailable in production | deterministic clock/recurrence mock | MISSING |
| Structured message types with unknown schema | fail closed | renderer fixtures only | UNKNOWN |
| E2EE | fail closed while `clientBuildReady == false` | signed interop vectors/core stubs | EXISTS_BUT_INCOMPLETE |
| Web checkout | disabled unless backend+legal configuration confirmed | fake checkout URL only in isolated tests | EXISTS_BUT_INCOMPLETE |

## Feature-flag acceptance

A debug-only feature may become production-enabled only after: authoritative request/response schema, auth/authorization/errors, retry/idempotency rules, live adapter, integration tests and explicit removal of the mock binding from Release configuration.
