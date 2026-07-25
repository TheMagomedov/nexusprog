# Источники контрактов

Снимок собран `2026-07-18` из локального backend head
`0050_media_documents`. Каталог повторно сверен после backend KLIPY library
compliance. Перед ZIP 0035 Flutter compliance source зафиксирован: targeted
tests — `35/35`, `flutter analyze` clean. На deployed production web build с
SHA-256 prefix `50fe006f` проверены light/dark logo, Search/Powered markers и
memory-only KLIPY source policy; client API/HMAC secret отсутствует.

## Backend

Корень: `C:\NexusChat\backend-master\nexus-api`.

| Контракт | Источник |
|---|---|
| FastAPI app и routing | `app/main.py` |
| Email-code auth, native refresh, Web cookie auth | `app/api/auth.py` |
| Web/native policy, cookie и CSRF | `app/web_auth.py` |
| JWT/session validation и rotation | `app/auth.py`, `app/services/session_rotation.py` |
| Native logout, push и VoIP tokens | `app/api/users.py` |
| HTTP request/response schemas | `app/schemas.py` и Pydantic models в `app/api/*` |
| Main WebSocket | `app/api/ws.py` |
| Durable operation ACK, cursor, replay и library invalidations | `app/services/ws_reliability.py`, `app/services/reliable_events.py` |
| WS persistence models | `app/models.py` (`WsEventJournal`, `WsEventCursor`, `WsOperation`) |
| Calls, PushKit delivery, server call status, signaling WS | `app/api/calls.py` |
| E2EE prekeys/devices | `app/api/prekeys.py` |
| Ciphertext messages | `app/api/e2ee.py` |
| Closed-chat reports | `app/api/chats.py`, `app/services/moderation_reports.py` |
| Draft sync | `app/api/drafts.py` |
| Chat folders | `app/api/chat_folders.py` |
| Scheduled messages/reminders | `app/api/scheduled_messaging.py` |
| Message location/edit history | `app/api/messages.py` |
| Communities: topics, polls, events, publications | `app/api/community_features.py` |
| Business settings, quick replies and labels | `app/api/business_productivity.py` |
| Channel business/autoposting | `app/api/chat_business.py` |
| Call links, waiting room and handoff | `app/api/call_collaboration.py` |
| GIF search, providers, sync, favorites/recent и reselect | `app/api/gifs.py`, `app/services/gif_provider.py`, `app/services/gif_library.py`, `app/gif_schemas.py` |
| GIF download/transcode/document pipeline | `app/services/gif_documents.py`, `app/services/gif_transcoder.py` |
| Sticker sync/search/order/packs/favorites/recent | `app/api/stickers.py`, `app/services/sticker_sync.py`, `app/schemas_sticker_sync.py`, `app/schemas.py` |
| Canonical media documents и signed variants | `app/api/media_documents.py`, `app/services/media_documents.py`, `app/schemas_media.py` |
| GIF/sticker message commit | `app/api/messages.py`, `app/models.py` |
| Included media migrations | `alembic/versions/0046_sticker_gif_library.py` … `0050_media_documents.py` |
| Trace ID/version gate | `app/main.py` |

`KLIPY_GIF_IOS.md` сверен с этими GIF routes/schemas и message contract. В нём
нет прямого вызова provider API: внешняя policy-ссылка используется только для
release-ограничений attribution/cache/library:
`https://klipy.com/support/api-terms`.

### Official KLIPY branding assets

KLIPY API Overview ведёт на официальный provider folder `KLIPY Brand
Attributions`:

- API Overview: `https://klipy.com/api-overview`;
- официальный Google Drive folder:
  `https://drive.google.com/drive/folders/1ix5_5221kgbJHPqhCxwPsqHlHexhQP2w`.

Из provider pack через проверенный Flutter asset staging
`C:\NexusChat\nexus-chat-flutter-master\nexus_chat\assets\branding\klipy`
включены byte-for-byte:

| Handoff asset | Размер | SHA-256 |
|---|---:|---|
| `branding/klipy/powered_by_klipy_yellow_black_horizontal.png` | 640×137, 9495 bytes | `774f72f8295917580102b93f32cd30b0edc56ce76f40f31fc200a1685b194524` |
| `branding/klipy/powered_by_klipy_yellow_white_horizontal.png` | 640×137, 9864 bytes | `82b3ecafbcbe1ac892e1503cec5612905d42e85a079264b505b34260c326a324` |

PNG не resize/recompress/recolor. Black-wordmark используется на light
surface, white-wordmark — на dark surface; точный contract находится в
`branding/klipy/README.md`.

Точный KLIPY library enforcement дополнительно сверен с
`app/api/messages.py`, `app/api/gifs.py`, `app/services/gif_library.py` и
`tests/test_gif_sync.py`: provider guard до write, skip recent на send,
server-side library/sync filters и exact favorite error. Targeted result:
`66 passed`; live KLIPY library rows: `0`.

Relevant migrations:

| Revision | Назначение |
|---|---|
| `0026_ws_reliable_delivery` | WS event journal, cursor и operation journal |
| `0027_settings_and_draft_sync` | settings/draft sync |
| `0028_passkeys` | Web passkey storage |
| `0029_chat_folders` | папки чатов |
| `0030_session_rotation` | device session rotation |
| `0031_scheduled_direct_messages` | scheduled direct messages/reminders |
| `0032_message_edit_history` | immutable edit history |
| `0033_reliable_outbox_retention` | retention cleanup/index для durable outbox |
| `0034_reliable_event_retention_linkage` | linkage/retention для durable server events |
| `0035_call_collaboration` | call links, waiting room и handoff между устройствами |
| `0036_business_state_durability` | durable business/channel state и autopost tokens |
| `0037_community_features` | topics, polls, events и publications |
| `0038_business_productivity` | business settings, quick replies и customer labels |
| `0039_direct_call_sessions` | авторитетные PostgreSQL call sessions |
| `0040_operation_tracing` | privacy-safe trace IDs для операций и звонков |
| `0041_message_idempotency_security` | message fingerprints и terminal call redaction |
| `0042_ws_operation_fencing` | lease fencing для конкурентной обработки WS operations |
| `0043_media_upload_registry` | транзакционный registry загруженных media |
| `0044_message_full_text_search` | PostgreSQL FTS для сообщений |
| `0045_chat_join_requests` | durable moderated join requests |
| `0046_sticker_gif_library` | sticker packs/install/favorites/recent и GIF library |
| `0047_seed_nexus_essentials` | официальный набор Nexus Essentials |
| `0048_seed_nexus_gifs` | встроенный first-party GIF-каталог Nexus |
| `0049_expand_nexus_essentials` | расширение официального sticker pack Nexus Essentials |
| `0050_media_documents` | canonical media documents, variants и user library revisions |

Пять revision-файлов `0046`–`0050` включены в пакет byte-for-byte в каталоге
`backend-migrations/`. Они предназначены для server deployment review и не
являются частью iOS-клиента. Revision `0046` — финальный schema-aware вариант,
совместимый с PostgreSQL production и SQLite contract tests.

Проверка head:

```text
alembic heads
0050_media_documents (head)
```

## E2EE artifacts

Корень: `C:\NexusChat\nexus-chat-flutter-master\nexus_chat`.

| Файл пакета | Канонический источник |
|---|---|
| `e2ee-ios/INTEROP_VECTORS.json` | `docs/ios_e2ee_handoff/INTEROP_VECTORS.json` |
| `e2ee-ios/native/nexus_e2ee_core_v2/Cargo.toml` | `native/nexus_e2ee_core_v2/Cargo.toml` |
| `Cargo.lock` | `native/nexus_e2ee_core_v2/Cargo.lock` |
| `IOS_BUILD.md` | `native/nexus_e2ee_core_v2/IOS_BUILD.md` |
| `include/nexus_e2ee.h` | `native/nexus_e2ee_core_v2/include/nexus_e2ee.h` |
| `src/lib.rs` | `native/nexus_e2ee_core_v2/src/lib.rs` |
| `scripts/build_ios_xcframework.sh` | `native/nexus_e2ee_core_v2/scripts/build_ios_xcframework.sh` |
| `interop_vectors/android_ios_v2.json` | `native/nexus_e2ee_core_v2/interop_vectors/android_ios_v2.json` |

В пакет не копировались iOS/Swift implementation files, Flutter services,
тестовые аккаунты или runtime secrets.

## Экспорт OpenAPI

`openapi.json` получен непосредственно из текущего `app.main:app` через
`app.openapi()` с `ensure_ascii=false` и `indent=2`. При импорте генератор
временно подавляет startup directory creation; он не запускает сервер, не
подключается к production и не изменяет backend source.

Результат экспорта:

- title: `Nexus Chat API`;
- version: `1.0.0`;
- paths: `231`;
- component schemas: `147`.

После KLIPY compliance patch экспорт повторён в памяти: JSON object и bytes
byte-for-byte совпали с приложенным `openapi.json`; SHA-256 остался
`eb360874bb4ad4ec11500399508ab2f839c9f1d79029013e7f1e8d53f3261347`.
Новый error detail является поведенческим контрактом route и не меняет
Pydantic/OpenAPI schema.

Снимок `0050` включает server-owned KLIPY/Nexus GIF search, legacy-декодирование
Tenor, прямую доставку KLIPY media без хранения, Nexus/legacy hash/ETag sync,
media documents/variants и полный sticker library contract. Устаревшего path
`/chats/autopost/{token}` нет; актуальный `POST /chats/autopost` принимает
capability только через `X-Nexus-Autopost-Token`.

## Почему не использован старый create_ios_handoff.ps1

`C:\NexusChat\nexus-chat-flutter-master\nexus_chat\tools\create_ios_handoff.ps1`
изучен, но не запускался. Он архивирует Flutter `lib`, `ios`, assets и tests в
общий project handoff. Для backend-контракта это лишнее и добавило бы Swift/
Flutter implementation material, которого в данном пакете быть не должно.

## Проверка целостности

`PACKAGE_MANIFEST.json` перечисляет payload files, размер и SHA-256.
`PACKAGE_SHA256SUMS.txt` дополнительно содержит SHA-256 manifest. Сам checksum
файл не включает себя, чтобы избежать рекурсивного hash.

Перед передачей проверяются:

- JSON parse для OpenAPI, manifest, fixtures и обоих vector files;
- соответствие OpenAPI текущему `app.openapi()`;
- сверка платформенно-нейтральных документов с перечисленными backend routes,
  schemas и services;
- byte-for-byte соответствие `backend-migrations/0046...0050` backend-источникам;
- отсутствие `.swift` и fenced Swift examples;
- отсутствие тестовых аккаунтов и credential-like значений;
- отсутствие KLIPY/Tenor provider keys и примеров прямого вызова provider API;
- byte-for-byte соответствие двух KLIPY branding PNG staging-источникам;
- отсутствие устаревших/несуществующих routes в документации;
- повторный расчёт каждого SHA-256.
