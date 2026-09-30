# Backend handoff 0061 — нормализованный snapshot для iOS

Источник: `NexusChat_Backend_iOS_Handoff_0061_20260812.zip`.

- SHA-256 исходного ZIP: `711167a6d46d005981d341caae9c9d7a8bfd55dbfcb0af1f7ce7e09e2a56cab7`.
- Все 552 записи исходного `SHA256SUMS.txt` проверены успешно 2026-08-15.
- Contract ID: `nexus-native-backend-delta/1`, contract version: `1`.
- WebSocket protocol: `2`, event catalog: `catalog-v1`.
- OpenAPI SHA-256: `6afaeafb463abe8c8fc35b573a02c8d763581d8f1ba72030fbb18dc833b66db0`.
- Alembic head из handoff: `0061`.

## Статус доверия

Это проверенный snapshot контракта и исходного handoff, но **не доказательство
deployment**. В пакете нет привязки к Git commit, immutable OCI digest,
идентификатора staging/production environment, migration receipt и device
matrix. Сам acceptance-файл помечает состояние как
`implemented_not_deployed`.

Поэтому iOS может использовать этот каталог для additive wire-совместимости,
но не должен на его основании включать production E2EE, normal push/PushKit,
remote rollout или заявлять production-ready calls/resumable uploads.

## Состав

- `openapi.json` — canonical schema snapshot.
- `IOS_BACKEND_HANDOFF.md` и `IOS_BACKEND_ROUTE_CATALOG.md` — текущий wire
  контракт и каталог маршрутов.
- `IOS_BACKEND_ACCEPTANCE_STATUS.md` и `IOS_BACKEND_RELEASE_RUNBOOK.md` —
  ограничения evidence/release.
- `SOURCE_PACKAGE_MANIFEST.json` — manifest исходного архива.
- `evidence/` — только сводные non-secret результаты и известные gaps.

Backend source, бинарные `.so`, Compose и deployment-конфигурация намеренно не
импортированы в клиентский release boundary: их provenance/SBOM недостаточны
для production-сборки или выкладки.
