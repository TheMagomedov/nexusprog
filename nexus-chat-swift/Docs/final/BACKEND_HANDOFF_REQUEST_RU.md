# Что запросить у backend-команды после UI-этапа

Передайте один версионированный, проверяемый и очищенный от секретов пакет:

1. `openapi.json`/`openapi.yaml` с номером версии, датой и SHA-256: все request/response/error schemas, required/nullable, enum, auth scope, pagination, rate limits и idempotency.
2. Отдельный каталог WebSocket-событий: main WS, calls и новые функции; payload schema, version/sequence, ordering, duplicate/replay, ACK, reconnect и REST reconciliation.
3. Sanitized fixtures без персональных данных: success, empty, pagination, 400/401/403/404/409/410/422/429/5xx, expired, duplicate-idempotency и out-of-order events.
4. Публичные staging REST/WS origins, minimum supported build/version и способ получить тестовые аккаунты через защищённый канал. Пароли и токены в чат/репозиторий не присылать.
5. Матрицу ролей/прав для personal/group/channel/bot, protected content, media, moderation и privacy.
6. Точные новые контракты, в порядке приоритета:
   - Bots/Mini Apps: identity/verification, Start, commands/actions, reply keyboard, origin-bound launch session и revoke;
   - Gifts/Wallet/Stars: catalog, balance/ledger, inventories, ownership, send/manage, craft quote/commit;
   - chat folders CRUD/order/membership/sync;
   - typed contact/location/live-location/poll/checklist/sticker messages;
   - channel comments/threads: identity, access, pagination and realtime ordering;
   - GIF/custom emoji catalog/search/send/status;
   - idempotent resumable upload/download resume;
   - durable realtime replay/reconciliation;
   - scheduled/recurring personal messages.
7. Для media: MIME/size/checksum, signed URL lifetime/renewal, Range/ETag, encryption/protected-media policy, cleanup и CDN redirect allowlist.
8. Для каждой новой операции: observability correlation ID без контента, migration/version policy и backend acceptance tests.

Не нужно передавать исходники backend. Не присылайте `.env`, production dump, APNs `.p8`, Firebase service-account JSON, private keys, signing files, реальные сообщения, access/refresh tokens или delivery secrets.

Подробный порядок: [BACKEND_IMPLEMENTATION_PLAN.md](BACKEND_IMPLEMENTATION_PLAN.md). Текущие подтверждённые и отсутствующие возможности: [BACKEND_GAPS_FINAL.md](BACKEND_GAPS_FINAL.md).
