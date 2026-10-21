# Перенос домена Feed: текущий срез P3

Дата: 2026-10-20. Это **новое независимое ядро, не подключённое к build 259**.
Статусы работающего приложения в `catalogue/experience.json` не изменяются.
Наличие Rust-модели не означает готовность соответствующего экрана или полный
паритет всех 54 FEED-сценариев.

## Происхождение и границы

`nexus-core/src/feed.rs`, `src/feed/model.rs`, `src/feed/state.rs` и
`tests/feed_contracts.rs`, `tests/feed_editor_poll_contracts.rs` написаны заново по поведенческим требованиям каталога:
владелец данных, стабильные ID, реакции, черновики, цитаты, удаление, курсоры и
сохранность снимка. Старые Swift-редьюсеры, сериализаторы и Postbox-код не
копировались и не переводились построчно. Участники видели исходный проект;
сертифицированный clean-room или юридическая независимость всего продукта
этим документом не заявляются.

Домен использует `serde`/`serde_json` (точные версии фиксирует Cargo.lock), не
вызывает сеть, файловую систему, часы, UIKit или криптографию. ID и временные
метки передаёт вызывающая сторона. `MediaRef` содержит account scope, ID, kind
и непрозрачные дополнительные данные; не открывает, не копирует и не удаляет
оригинальные media paths. Реальный файловый импорт пока отсутствует.

## Действующий контракт

- `FeedState::new(account, actor)` создаёт пустую модель одного владельца.
- `from_snapshot_json(expected_account, expected_actor, bytes)` проверяет версию,
  account/actor, связи и уникальность ID. Повторяющиеся JSON object keys
  отклоняются на любой глубине; конфликт не превращается в тихую замену записи.
- `snapshot_json()` выдаёт независимый schema v1, ограниченный 64 MiB, без
  обрезания содержимого. Он **не декодирует старый Swift Codable формат**.
- Изменение применяется к клону и становится видимым только после проверки
  инвариантов; ошибка, включая переполнение счётчика, оставляет исходную модель.
  Доменный `revision` и SQLite CAS revision — разные величины.
- `FeedRepository` (отдельный модуль интеграции) должен сначала сохранить клон
  через storage CAS и только затем публиковать его. Домен сам по себе не даёт
  долговечности после завершения процесса.
- Неизвестные поля envelope и записей сохраняются через flattened extension
  maps; большие JSON-числа сохраняются с `arbitrary_precision`. Это защита данных,
  **не реализация** moderation или поведения любого неизвестного поля.
  Edit и autosave той же identity сохраняют отсутствующие opaque metadata;
  явно переданные значения заменяют прежние. Удаление известного вложения
  остаётся явным изменением списка refs, а не удалением оригинального файла.
  Коллизии extension с каноническим именем поля запрещены.
- `ingest_post` — вход доверенного мигратора/event adapter, а не пользовательская
  операция редактирования. Одинаковый повтор допустим, замена существующего ID
  запрещена. Пользовательские edit/delete отдельно проверяют автора.
- У комментария собственный content revision. Реакция/закладка не инвалидирует
  снимок пересылки, изменение текста/контекста или удаление — инвалидирует.
- Comment draft slot сохраняет revision даже после отправки/очистки. Отправка
  использует именно принятую версию сохранённого черновика и очищает её в той же
  мутации. Позднее autosave с прежней revision отклоняется и после восстановления.
- Publication draft slot имеет отдельный revision и стабильный будущий PostId.
  `save_post_draft` сохраняет незавершённый опрос; `publish_draft` проверяет готовый
  контент, создаёт пост и очищает только принятую версию в одной мутации. Ошибка
  валидации оставляет ввод. Старые synthetic v1 snapshots без новых полей получают
  пустой slot и `poll: None`.
- Опрос имеет стабильные ID вопроса/вариантов и один выбранный вариант владельца
  account. Повтор выбора не прибавляет голос; смена/снятие корректирует агрегаты
  с проверкой переполнения. Закрытие разрешено автору по content revision;
  закрытый опрос не принимает выбор/снятие и не открывается этим API.
  Редактирование подписи сохраняет актуальные голоса; через общий edit нельзя
  заменить определение уже опубликованного опроса. Forward содержит только
  определение, без счётчиков и локального выбора; закрытие инвалидирует снимок.
- Все draft save принимают полный набор известных полей; вызывающий редактор
  обязан сохранять вложения/опрос при переключении формата до явного удаления.
  Непрозрачные поля не заменяют этот UI-контракт. Внутренние source extensions
  не предназначены для прямой отправки в сеть: transport обязан явно выбирать
  публичные поля и не сериализовать неизвестные metadata вслепую.
- Удаление сохраняет устойчивую tombstone-запись. Непрозрачные extension metadata
  не стираются без знания их схемы; secure erase и сборка неиспользуемых файлов
  не заявляются. Цитаты остаются снимками ранее опубликованного текста.

## Соответствие каталогу

«Домен» в таблице означает модель/API, покрытые synthetic tests. Во всех строках
собственный UI, сравнение с эталоном и переключение shipping client ещё впереди.

| FEED ID | Что уже есть в новом ядре | Что остаётся |
| --- | --- | --- |
| 001–002 | Два режима, follows, category filter, локальный приоритет интересов | Сравнение ранжирования и внешний вид переключателя/интересов |
| 003–004 | Search по title/text/author/tags, явный author/tag/category | Locale-sensitive эквивалентность, подсказки и UI поиска |
| 005 | — | Ограниченная история недавних запросов и её очистка |
| 006 | Сортировка time + ID, revision/query/account-scoped cursor | Индексированный запрос без клонирования полного snapshot, UI загрузки |
| 007 | Независимые mode anchors, сброс невидимого якоря | Реальная scroll restore/reselect координация платформы |
| 008–009 | — | Баннеры новых постов, карточки и раскрытие |
| 010–011 | Пять реакций, один выбор/снятие, агрегаты, bookmarks | Legacy isLiked mapping, UI/анимации/VoiceOver |
| 012 | Collection create/rename/delete/membership и bookmark-инвариант | Обложки, UI и обработка ошибок файлового слоя |
| 013 | Follows автора/сообщества и author-query | Профиль, community projection и полный список публикаций |
| 014 | Hide/block и исключение из выдачи | «Неинтересно», пользовательский reset UI |
| 015–017 | Post content, title/text/tags/category/media refs, собственная публикация | Все форматы/графемные лимиты, редактор, formatting и предпросмотр |
| 018 | Publication draft slot, revision guard, atomic publish/clear и restart snapshot | Платформенный autosave, переключение формата без потери ввода и durable adapter qualification |
| 019 | Own edit/delete, content revision, tombstone | Подтверждение удаления и UX редактирования/порядка вложений |
| 020–022 | Сохраняемые упорядоченные media refs с owner check | Photos/files import, codecs, viewer и audio/video playback |
| 023 | Single-choice poll, stable option IDs, switch/clear/idempotency, author close | Графемные лимиты, UI и server vote reconciliation; multi-choice не заявляется |
| 024–025 | Комментарии имеют стабильные ID и сохраняют исходный порядок | Свернутый parent preview, календарная группировка и timestamp layout |
| 026 | Comment submit + clear draft одной мутацией | Графемные лимиты продукта и UI ввода |
| 027 | Same-post reply quote, не меняющаяся после edit/delete источника | Swipe reply, source navigation и highlight |
| 028–030 | Reactions, own text edit, deleted tombstone и даты | UI menus/animation/confirmations и явная политика retention |
| 031 | — | Принятый ответ, роль/владелец вопроса |
| 032 | Per-post draft slots, owner/media check, max 20 активных | Платформенный autosave и полная композиция photo/sticker/voice |
| 033–034 | Slot CAS, reading IDs и snapshots без незавершённого draft | Save-before-leave barrier, banner и keyboard/scroll lifecycle |
| 035–037 | Непрозрачные media descriptors сохраняются | Photo count/type validation, stickers catalogue, recording/playback |
| 038 | Проверки автора и доступности источника | Нативные меню, clipboard, жесты и доступные альтернативы |
| 039 | Source-bound forward snapshot, original refs, quote и poll definition, stale/delete/account checks | Полный формат всех типов поста, timestamp/sticker metadata и platform bridge |
| 040–043 | — | Recipient/review/native insertion/source routing/string compatibility |
| 044–047 | Дополнительные импортные metadata могут храниться без потери | Reports, moderation, appeals, curation и scoped role enforcement |
| 048 | Scope/schema/ref validation, clone-atomic model; отдельный SQLite repository boundary | Read-only legacy exporter/importer, migration receipts/rollback, device crash qualification |
| 049 | Account-scoped references и отказ чужих refs | Owned-file registry, quota/codec/hash validation, orphan GC |
| 050 | Revision tokens для content/drafts; clone даёт rollback | Полный session/task lifetime и async cancellation в адаптере |
| 051 | Типизированные domain errors | Локализованные сообщения и UI retry/empty/loading |
| 052–053 | — | Собственный native theme/wallpaper, layout, accessibility, Dynamic Type/Reduce Motion |
| 054 | — | Nexus server adapter, синхронизация и публичные source links |

## Проверено в текущем срезе

`cargo test --manifest-path nexus-core/Cargo.toml --locked --offline --jobs 2 --test feed_contracts --test feed_editor_poll_contracts`
— **38 synthetic tests PASS** (24 базовых + 14 editor/poll). Сценарии: snapshot/precision/duplicate keys,
account/media/actor isolation, stable ID replay, reaction overflow/rollback,
collections, deterministic paging/cursor scope, follows/visibility/read positions,
draft races/restart/atomic submit, replies/tombstones/permissions и stale/deleted
forward source. Новый набор проверяет publication draft CAS/restart/atomic clear,
неполный опрос и исправление без потери ввода, сохранение opaque metadata при edit
и autosave, старый v1 snapshot, vote switch/idempotency/overflow, author-only close,
определение poll в forward и сохранение голоса при редактировании подписи.
Проверка выполняется в памяти; она не доказывает UI, сервер,
старую миграцию, файловый decoder или поведение физического устройства.

Все ID в тестах синтетические. Данные пользователя и оригинальные пути медиа
не читались и не менялись. Для root SQLite scope используется отдельный
`outbox::AccountId`; его текущая ASCII-грамматика уже доменного opaque UTF-8 ID.
Мигратор обязан выполнить явное сопоставление, а не молча урезать старый ID.

## Следующие условия допуска

Базовые reopen/CAS, публикационный draft/poll, ошибки storage и сохранение
unknown metadata уже проверены в 11 тестах `storage_feed_repository_contract`.
Они не заменяют импорт исходного формата или проверки на устройстве.

1. Расширить проверки durable repository до fault/device-сценариев: прерывание
   реального приложения, отказ файловой системы и операции с внешними медиа.
2. Утвердить Unicode grapheme length и правила каждого формата без снижения
   существующих продуктовых лимитов. Сейчас они не объявляются перенесёнными.
3. Общий предел domain/storage теперь 64 MiB; точная граница проверяется
   с reopen. До переключения подтвердить вместимость преобразованного
   manifest: новый формат может увеличиться. Превышение отвергается без обрезания.
4. Описать read-only экспорт текущего клиента, связи/ownership, контрольные суммы
   и откат. Не подключать настоящий пользовательский store до этой проверки.
5. Только затем подключать собственный platform adapter и сравнивать UI на QA.
