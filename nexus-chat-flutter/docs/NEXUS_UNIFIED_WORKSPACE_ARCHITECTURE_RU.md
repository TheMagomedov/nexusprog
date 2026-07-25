# Nexus: единая архитектура расписаний, редактирования и workspace

## Инварианты

- Нижняя навигация остаётся существующим виджетом с неизменной геометрией.
- Плановые события исполняет только backend. Клиент не использует timer/background task как источник истины.
- Редактирование создаёт новую revision того же `messageId`, а не новое сообщение.
- Web, Quick View и документы используют один `TabStore` и один switcher.
- Открытая document tab закреплена за конкретной asset revision и никогда не подменяется молча.
- Composer, reply, message edit, scheduled message и media editor имеют независимые drafts.
- Любой WebSocket event применяется идемпотентно по `eventId` и monotonic version/revision.

## Ownership coordinators

| Coordinator | Владеет | Не владеет |
|---|---|---|
| `ScheduledMessageCoordinator` | schedule draft, validation, optimistic cache, CRUD sync | фактическим будущим send |
| `MessageEditingCoordinator` | edit draft, upload sessions, expected revision, rollback | replies/reactions/thread identity |
| `NexusBrowserWorkspaceCoordinator` | tabs, active renderer, restoration, resource budget | browser cookies и download bytes напрямую |
| `DocumentTabCoordinator` | document state/snapshot/renderer lease | общим tab switcher |
| `NexusInteractionCoordinator` | совместимость жестов и modal permits | feature data |
| `NexusOverlayHost` | стабильный z-order и VoiceOver isolation | navigation state |
| `NexusGeometryRegistry` | только видимая source/destination geometry | snapshots и drafts |
| `MediaSessionCoordinator` | единственная активная playback/recording audio session | upload lifecycle |

## Domain relationships

`ScheduledMessage` является template. Каждое срабатывание создаёт immutable
`ScheduleOccurrence(scheduleId, sequence)` и после успешной доставки — обычный
`Message` с новым `messageId` и ссылкой на occurrence. Редактирование occurrence
по умолчанию меняет только его message revision. Обновление template выполняется
отдельной командой с явным подтверждением пользователя.

Scheduled media хранится как durable asset reference. При изменении template:

1. новый asset шифруется и полностью загружается;
2. server атомарно меняет schedule version;
3. после commit уменьшается reference count старого asset;
4. cleanup удаляет старые bytes только при нулевом reference count.

Та же последовательность используется при message edit, но schedule asset и
message asset имеют независимые references.

## Conflict matrix

| Событие | Поведение |
|---|---|
| Message редактируется, его document открыт | tab остаётся на старой revision; появляется update banner |
| Scheduled occurrence создан при открытом chat | сообщение вставляется по server event; schedule badge обновляется |
| Schedule удаляется во время claim | транзакция фиксирует один исход: cancelled-before-claim либо sent occurrence |
| Quick View открыт, source message удалён | article tab остаётся; переход к сообщению disabled |
| Document source удалён | protected tab закрывается; обычная downloaded copy следует cache/privacy policy |
| Message edit conflict | server version показывается; пользователь rebases draft либо создаёт копию |
| Document asset заменён | пользователь выбирает открыть новую revision в текущей или новой tab |
| Ссылка сообщения изменена | старый preview/eligibility cache отвязывается; новый URL анализируется заново |

## Overlay order

Логический порядок задаётся `NexusOverlayLayer`, а не временем вставки:

1. screen/chat content;
2. existing bottom navigation;
3. composer;
4. message edit overlay;
5. scheduled message sheet;
6. attachment hub;
7. browser workspace;
8. browser tab switcher;
9. Quick View menu;
10. document password sheet;
11. alerts/system critical.

Fullscreen workspace получает `opaqueForAccessibility: true`, поэтому фоновые
controls исключаются из VoiceOver, но их layout и state не уничтожаются.

## Draft ownership

Каждый draft key включает `accountId` и feature scope:

```text
composer/{accountId}/{chatId}
reply/{accountId}/{chatId}
edit/{accountId}/{chatId}/{messageId}
schedule/{accountId}/{chatId-or-reminders}
media-editor/{accountId}/{draftId}
```

Workspace presentation не очищает drafts. Account switch закрывает private
workspace, освобождает decrypted previews и переключает repository namespace.

## Resource budget

Стандартный профиль: один active `WKWebView`, один соседний prewarmed web view,
один active document renderer и до 20 уменьшенных snapshots. В Low Power Mode
prewarming отключён. Memory warning сначала освобождает inactive renderers,
потом snapshots, но не удаляет persistent tab state и verified files.

## Security boundaries

- Browser cookies, private browser store, document cache, decrypted E2EE
  previews, Quick View cache и scheduled attachment storage — разные зоны.
- Private HTML/cookies/auth headers никогда не передаются extraction backend.
- Quick View исполняет ноль scripts и рендерит только sanitized native blocks.
- E2EE plaintext preview не попадает в обычный browser/document cache.
- Scheduled media нельзя создавать из временного local URL без durable upload.
- Protected/revoked document revision закрывается независимо от наличия snapshot.
- Sensitive URL query удаляется из analytics/logging.

## Backend event envelope

```json
{
  "event_id": "01J...",
  "type": "message_asset_replaced",
  "account_id": "user-id",
  "aggregate_id": "message-id",
  "aggregate_version": 7,
  "occurred_at": "2026-07-14T09:00:00Z",
  "payload": {}
}
```

Поддерживаемые типы: `scheduled_message_created`,
`scheduled_message_updated`, `scheduled_message_paused`,
`scheduled_message_deleted`, `scheduled_occurrence_sent`,
`scheduled_occurrence_failed`, `message_edited`, `message_asset_replaced`,
`message_deleted`, `document_asset_revoked`, `browser_bookmark_updated`.

Processor хранит ограниченное множество обработанных `event_id` и отклоняет
aggregate version меньше либо равную уже применённой. Fetch-after-gap используется
при пропущенной версии.

## Exactly-once scheduling

Database constraint: `UNIQUE(schedule_id, occurrence_sequence)` и уникальный
`idempotency_key = scheduleId + ':' + sequence`. Worker атомарно переводит
occurrence из `pending` в `processing` через compare-and-set. Message outbox row и
изменение occurrence создаются в одной транзакции. Повторная доставка queue job
читает уже сохранённый результат и не создаёт второе сообщение.

Client confirmation означает только успешное создание server schedule, а не
гарантию локального background execution.
