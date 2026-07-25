# Nexus: одноразовые notes, точные read receipts и native PiP

Статус документа: клиентская реализация и обязательный серверный контракт. В
этом репозитории находится Flutter/iOS-клиент; серверные транзакции ниже должны
быть реализованы backend-сервисом до включения feature flags в production.

## 1. Инварианты

- Один `RecordingDraft` и один segmented recorder обслуживают обычные и
  одноразовые voice/video-note. Переключатель меняет только
  `playbackPolicy`.
- One-time media никогда не попадает в общий media cache, global voice player,
  `MPNowPlayingInfoCenter`, PiP, поиск, транскрипцию или экспорт.
- Право первого просмотра выдаёт сервер атомарным lease. Локальный
  `isPlayed` не является границей безопасности.
- После первого декодированного audio sample или показанного video frame
  локальная сессия необратимо считается начатой, даже если сеть исчезла.
- Обычное видео использует ровно один нативный `AVPlayer` для inline,
  fullscreen и PiP. Flutter surface только переподключает существующий
  `AVPlayerLayer`.
- Read receipt создаётся только по реально видимому сообщению при active scene,
  после dwell; загрузка модели, prefetch и notification preview не считаются
  чтением.
- Любой realtime reducer принимает событие только один раз и только если его
  `version` новее локальной версии.

## 2. Capability matrix

| Контент | Play | Replay | Seek | Speed | Global voice | PiP | Forward/Save | Exact group reads |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| обычный voice | да | да | да | да | да | нет | по chat policy | да |
| одноразовый voice до claim | да | нет | нет | нет | нет | нет | нет | нет |
| одноразовый voice после claim | нет | нет | нет | нет | нет | нет | нет | нет |
| обычный video | да | да | да | да | нет | по asset policy | по chat policy | да |
| обычный reusable video-note | да | да | по product policy | по product policy | нет | по отдельному flag | по chat policy | да |
| одноразовый video-note | да | нет | нет | нет | нет | нет | нет | нет |
| protected/ephemeral media | только security viewer | нет | нет | нет | нет | нет | нет | нет |

`MessageCapabilityResolver` вычисляет итог как пересечение message policy,
chat policy, membership/access rights, asset rights и текущего server state.
UI не должен повторно интерпретировать эти правила.

## 3. Recording flow

```text
tap mic/camera -> выбрать kind
long press (>= 180 ms) -> дождаться подтверждённого AV start -> feedback
drag left >= 100 pt -> warning haptic -> cancel
drag up >= 78 pt -> lock + medium haptic
locked -> показать Pause/Resume, Send и кнопку "1"
toggle "1" -> изменить draft.playbackPolicy, не трогая segments/timer
pause -> закрыть segment -> preview
resume -> открыть новый segment с тем же playbackPolicy
send -> finalize -> encrypt/upload -> server commit -> стереть plaintext draft
```

До server commit автор может preview draft. После commit ключ не выдаётся
автору, а outgoing bubble не содержит Play. Ошибка upload оставляет защищённый
draft для явного retry/cancel.

## 4. One-time open protocol

```text
recipient UI             backend transaction              asset store
    | POST open-lease -------->|                               |
    |                          | verify recipient/snapshot     |
    |                          | available -> lease_claimed    |
    |<-- lease + wrapped key --|                               |
    | GET encrypted bytes ------------------------------------>|
    | decrypt in protected temp store                          |
    | render first sample/frame                                |
    | local irreversible bit = true                            |
    | POST playback-started -->| lease_claimed -> playback_started
    | ...play without seek/pause/replay...                     |
    | POST consume(reason) --->| playback_started -> consumed  |
    |                          | revoke leases/access          |
    |                          | enqueue deletion + websocket  |
    | clear key/buffers/files  |                               |
```

`open-lease` использует блокировку строки/compare-and-swap. Повторная выдача
запрещена. Lease может быть освобождён один раз только до
`playback-started` и только после короткого server timeout. После
`playback-started` переход необратим. Offline после старта помещает `consume`
с тем же idempotency key в надёжный outbox и локально блокирует повтор.

## 5. Серверная модель one-time

Минимальные таблицы (названия условные):

```sql
one_time_notes(
  message_id PK, chat_id, sender_id, recipient_id,
  kind, duration_ms, asset_id,
  state, version, created_at, playback_started_at, consumed_at
)

one_time_note_leases(
  lease_id PK, message_id UNIQUE, recipient_device_id,
  state, issued_at, expires_at, playback_started_at,
  version
)

idempotency_results(
  principal_id, operation, idempotency_key,
  response_code, response_digest, expires_at,
  UNIQUE(principal_id, operation, idempotency_key)
)

one_time_note_deletion_outbox(
  event_id PK, message_id UNIQUE, event_version,
  state, attempt_count, next_attempt_at
)
```

Допустимые атомарные переходы:

```text
uploading -> available -> leaseClaimed -> playbackStarted
playbackStarted -> consumed -> deleting -> deleted
available/leaseClaimed(before start) -> revoked/deleted
любое terminal state + повтор той же команды -> прежний успешный результат
```

Переход, событие outbox и increment `version` записываются в одной DB
транзакции. Физическое удаление encrypted asset асинхронно; логический доступ
отзывается в транзакции consume.

## 6. One-time API

- `POST /one-time-recorded-notes/uploads`
- `POST /one-time-recorded-notes/uploads/{uploadId}/complete`
- `POST /one-time-recorded-notes/{messageId}/open-lease`
- `POST /one-time-recorded-notes/{messageId}/playback-started`
- `POST /one-time-recorded-notes/{messageId}/consume`
- `POST /one-time-recorded-notes/{messageId}/delete-before-opening`

Все mutating endpoints требуют `Idempotency-Key`, авторизацию устройства и
проверку chat membership. `open-lease` возвращает только HTTPS URL encrypted
bytes и recipient-wrapped content key. Signed URL, raw key и device id не
попадают в logs/analytics.

События: `one_time_note_available`, `one_time_note_claimed`,
`one_time_note_playback_started`, `one_time_note_consumed`,
`one_time_note_deleted`. Каждое содержит `message_id`, `chat_id`, `version`,
`event_id`; content/key/URL отсутствуют.

## 7. Crypto и файлы

- Unique 256-bit content key на asset, authenticated encryption AES-GCM.
- Content key оборачивается только для recipient session/device policy.
- Device/account P-256 key создаётся только явным вызовом
  `bootstrapLeaseKeyRegistration()`. Private key остаётся в Secure Enclave
  (если доступен) либо в `WhenUnlockedThisDeviceOnly` Keychain; наружу выходит
  только `registration_id`, X9.63 public key и версии алгоритмов. Сам runtime
  bootstrap не вызывает и feature flag не включает. Backend обязан отдельно
  зарегистрировать этот public key для аутентифицированной пары account/device.
  `accountScope` здесь — стабильный канонический backend account id (не display
  name и не случайный local namespace), одинаково сериализованный обеими
  сторонами.
- `OneTimeNoteLease.wrappedContentKey` — opaque binary envelope, а не raw key и
  не legacy `AES.GCM.combined`. Формат v1: ASCII `NXKW`, `version:u8=1`,
  `ephemeral_public_key_length:u16be=65`, `nonce_length:u8=12`,
  `ciphertext_length:u16be=32`, `tag_length:u8=16`, затем соответствующие
  bytes. Ephemeral key — P-256 X9.63 uncompressed representation.
- Backend и iOS строят одинаковый binding:
  `"Nexus.OneTime.LeaseKey.Binding.v1" || lp(accountScope) || lp(messageId) || lp(leaseId) || leaseVersion:u64be`,
  где `lp` — UTF-8 с `u32be` длиной. HKDF-SHA256 использует salt
  `Nexus.OneTime.LeaseKey.Salt.v1` и sharedInfo
  `"Nexus.OneTime.LeaseKey.HKDF.v1" || binding`; AES-256-GCM AAD равен
  `"Nexus.OneTime.LeaseKey.AAD.v1" || binding`. Подмена account/message/lease/
  version поэтому приводит к authentication failure. Backend формирует этот
  envelope атомарно при выдаче lease; старый upload wrap не принимается как
  lease envelope.
- Текущий `createUpload.recipient_public_key` трактуется как public ingest key
  изолированного backend KMS/HSM, несмотря на историческое имя поля. KMS
  разворачивает upload-wrap и формирует device registration-bound lease
  envelope внутри доверенной границы; application backend raw content key не
  получает. Для полностью E2EE-варианта без server KMS нужен отдельный
  multi-device pre-wrap protocol (набор device keys и заранее выделенных lease
  contexts); это не подменяется клиентским fallback и является отдельной
  backend-спецификацией.
- Native unwrap не создаёт agreement key автоматически, устанавливает raw
  32-byte content key только в отдельный Keychain service и возвращает Dart
  opaque `keyId`. Logout удаляет agreement key и все account-tagged installed
  keys; cold-start cleanup удаляет временные content keys, но сохраняет
  зарегистрированный agreement key.
- Encrypted bytes и plaintext имеют разные random names и разные directories.
- Ciphertext загружается потоково прямо в native protected store: Dart не
  собирает asset целиком в памяти и не пишет его в обычный download/cache path.
  Native sink ограничивает размер каждого chunk и полный размер, а
  commit/rollback возвращают только opaque resource token.
- Plaintext создаётся только в active viewer с iOS File Protection Complete,
  excluded-from-backup; общий cache о нём не знает.
- До запроса lease клиент включает общий reference-counted screen-capture
  monitor. Уже активная запись/трансляция экрана блокирует открытие. Screenshot,
  начало записи или mirroring во время viewer немедленно скрывают clear surface,
  освобождают renderer/key/resource и завершают сессию с
  `securityPolicy`. Состояния scene `inactive`, `paused`, `hidden` и `detached`
  также терминальны; возвращение в foreground не восстанавливает просмотр.
- Сначала ставится локальный irreversible flag, затем очищаются decoded
  buffers/player item, key buffer затирается, plaintext удаляется, и только
  затем viewer закрывается.
- Cleanup выполняется при consume, close, background/interruption, player
  failure after start, crash recovery, logout/account switch и cold start.
- Sender до первого crypto-вызова записывает account-scoped recovery marker
  только с `draft_id`, `chat_id`, phase и timestamp. В нём нет path, URL,
  key id, wrapped key или media metadata. Marker удаляется лишь после успешных
  key revoke + ciphertext delete + plaintext draft delete.
- Успешный server commit при неполном локальном cleanup не переводит UI в
  `sent`: idempotent complete/cleanup можно повторить, а после crash marker
  удалит draft и deterministic export. Cold start нативно удаляет все файлы
  отдельного ephemeral store и все временные content keys его Keychain service
  до приёма новых media operations.
- Нежурналированное окно между AVFoundation export и первым sender upsert
  закрывается сканером: удаляются только view-once drafts в
  `finalizing/uploading` и только recorder outputs с Nexus-owned filename
  prefix. Paused/recording author drafts не затрагиваются.
- Waveform — только квантованные амплитуды; для sender video bubble остаётся
  generic/blurred cover без детального thumbnail.

## 8. Точные групповые read receipts

### Семантика клиента

Кандидат read advancement допустим, когда одновременно:

- route чата видим, app lifecycle `resumed`;
- нет fullscreen/one-time overlay, скрывающего сообщение;
- нижняя граница message пересекла safe viewport boundary;
- message находилось видимым не менее 350 ms либо пользователь явно
  прокрутил дальше;
- `serverSequence` больше последнего подтверждённого cursor.

Outbox коалесцирует события до максимального `read_up_to_sequence` на
`(chat_id, thread_id)`. Все экземпляры экранов одного аккаунта используют
общую транзакционную lane по `(storage scope, accountId)`: сериализуются только
`load/modify/save`, сетевой request выполняется вне lock, а ACK удаляет лишь
точный `idempotencyKey`. Поэтому новый max cursor не теряется и не ждёт
зависшую сеть. Ошибки thread advancement остаются в tracker, сохраняют max
sequence и повторяются с bounded exponential backoff. Серверное время —
единственный `readAt`.

### Snapshot policy

При отправке сервер фиксирует eligible recipient snapshot: автор и
non-reading service accounts исключаются; вышедший после отправки остаётся до
retention; новый участник не добавляется к старому сообщению. Bot/anonymous
admin/temporary member обрабатываются явным membership type. Main chat и
каждый thread/topic имеют отдельный monotonic sequence/cursor.

### Хранение

```sql
message_recipient_snapshots(message_id, user_id, membership_state,
  PRIMARY KEY(message_id, user_id))

group_read_cursors(chat_id, thread_id, user_id, sequence, updated_at,
  PRIMARY KEY(chat_id, thread_id, user_id))

group_read_advancements(chat_id, thread_id, user_id,
  from_sequence_exclusive, to_sequence_inclusive, read_at,
  UNIQUE(chat_id, thread_id, user_id, to_sequence_inclusive))

message_read_summaries(message_id PK, eligible_count, read_count,
  latest_read_at, fully_read_at, version)
```

Точное первое время для message sequence `s` — время первого advancement
range, содержащего `s`. Для горячих сообщений можно материализовать
`(message_id,user_id,first_read_at)` только в группах в пределах configurable
limit и retention.

### API и realtime

- `POST /chats/{chatId}/read-cursor` — thread, up-to sequence,
  client-observed-at; idempotency header.
- `GET /chats/{chatId}/messages/{messageId}/read-summary`
- `GET /chats/{chatId}/messages/{messageId}/readers?cursor=&sort=`
- `GET /chats/{chatId}/messages/{messageId}/unread-members?cursor=`

`message_read_summary_updated` несёт только aggregate и version. Полный список
никогда не prefetch-ится и запрашивается только при открытом sheet, с
pagination. `memberLimit` (default 100) приходит capability; при превышении
клиент не вызывает readers/unread endpoints и показывает aggregate/tooltip.

Privacy default: `authorsOnly`; `allMembers` и `adminsOnly` задаются group
policy. Удалённый message закрывает sheet в state `sourceDeleted`. Edit не
сбрасывает firstReadAt.

### Privacy matrix

| Group policy | Автор своего сообщения | Обычный участник | Admin | Anonymous admin | Bot/service |
|---|---:|---:|---:|---:|---:|
| `disabled` | скрыто | скрыто | скрыто | скрыто | скрыто |
| `authorsOnly` | exact/aggregate по capability | скрыто | только для своих | только для своих | скрыто |
| `allMembers` | exact/aggregate | exact/aggregate | exact/aggregate | exact/aggregate | скрыто |
| `adminsOnly` | только если admin | скрыто | exact/aggregate | exact/aggregate | скрыто |

Во всех строках дополнительно требуется backend permission
`can_view_read_receipts`; system/deleted messages исключены. При превышении
`memberLimit` решение понижается до aggregate и participant endpoints вообще
не вызываются. Unread-section включается отдельной product/privacy capability
и никогда не раскрывает last seen, online, устройство или push status.

## 9. Native PiP

`NexusVideoPlaybackCoordinator` владеет одной логической session, нативный
plugin — одним `AVPlayer`, `AVPlayerItem`, stable `AVPlayerLayer` и strong
`AVPictureInPictureController`. Inline/fullscreen Flutter views присоединяют
тот же layer; переходы не создают новый network/decode pipeline.

Fullscreen controls меняют скорость `0.5x/1x/1.5x/2x` у этого же player.
Legible media-selection tracks читаются из `AVPlayerItem` и выбираются через
`AVMediaSelectionGroup`; captions поэтому остаются частью native pipeline и
продолжаются в PiP, а не рисуются исчезающим Flutter overlay.

Перед показом PiP проверяются system support/possible, ready item, normal-media
policy, access/DRM/output rights, отсутствие recording и one-time activity.
Fullscreen закрывается только после `pictureInPictureControllerDidStart...`.
При ошибке viewer и playback остаются на месте.

При уходе в background native watchdog считает успехом только
`AVPictureInPictureController.isPictureInPictureActive == true`. Состояние
`.starting` не доказывает наличие системного окна: через hard timeout player
ставится на паузу, attempt помечается rejected, а поздний `didStart` немедленно
останавливает PiP и не возобновляет скрытый звук. После явного системного Close
auto-PiP временно подавляется account-scoped cooldown, не меняя настройку
пользователя.

Для chat/channel source cached policy недостаточна. Перед manual PiP,
разрешением auto-PiP и restore выполняется authenticated fetch существующего
`/chats/{chatId}/messages/{messageId}/context`. Validator проверяет exact target
и обычный unprotected/non-view-once video attachment. Authoritative
not-found/forbidden отзывает session; transport failure не убивает обычный
foreground viewer, но PiP/restore остаются fail-closed.

Encrypted attachment не передаётся напрямую в `AVPlayer`: ciphertext URI
отклоняется до `createSession`. Пока отдельный rights-aware
`AVAssetResourceLoader`/готовый decrypted playback URL не реализован, такой
foreground playback завершается понятной fail-closed ошибкой, а PiP скрыт.

Restore callback:

1. native отправляет Flutter `restoreRequested` с сохранённым source context;
2. клиент заново подтверждает доступ к exact source;
3. navigation coordinator открывает chat/message или browser tab, загружает
   context и подтверждает фактический scroll/reveal;
4. готовая fullscreen surface присоединяет тот же session/layer;
5. Flutter вызывает `completeRestore(success)` ровно один раз;
6. native всегда вызывает системный completion, включая timeout/error path.

Access revoke/message deletion немедленно останавливает PiP/player и удаляет
session. System PiP управляет drag/resize/stash; Nexus не рисует окно поверх
других приложений. Background mode: Audio, AirPlay and Picture in Picture.

Browser Workspace передаёт в тот же pipeline только явно авторизованные direct
HTTP(S) MP4/M4V/MOV/HLS URL и подготовленные локальные media documents.
Process-local authorization не сохраняется вместе с tab snapshot, а
lifecycle-safe restorer удерживает workspace lease, повторно активирует
существующую вкладку и монтирует тот же `NexusVideoSessionStore`. Private,
protected, encrypted, view-once/ephemeral, восстановленная без повторной
авторизации вкладка, arbitrary embedded WKWebView/JavaScript и DRM content
остаются fail-closed: перехватывать такой playback без отдельного rights-aware
pipeline нельзя.

## 10. Media-session и overlays

Приоритет: interruption > recording > one-time playback > video call > PiP >
regular fullscreen/browser video > regular voice > decorative muted video.
Переход fullscreen↔PiP одной session является transfer ownership, а не
конфликтом. Recording прекращает PiP; one-time preempts PiP; PiP при активном
one-time запрещён; два audible sources никогда не получают permit.

Overlay z-order:

```text
chat background < messages < read highlight < Dust Snap < send transition
< composer < существующее bottom menu < fullscreen video < one-time viewer
< read receipt sheet < context menu < alerts
```

System PiP находится вне Flutter overlay tree. Геометрия и внешний вид
существующего bottom menu не меняются.

Account-scoped realtime processor живёт выше route чата. Он version-gate'ит
`media_access_revoked`, `message_deleted`, `one_time_note_consumed` и
`one_time_note_deleted`, закрывает активную off-route PiP session, сохраняет
terminal one-time tombstone и только затем позволяет локальным экранам
отреагировать визуально. Поэтому безопасность не зависит от того, открыт ли
исходный chat в момент server event.

## 11. Синхронное удаление и Dust Snap

`OneTimeNoteDeletionCoordinator` — единственный owner удаления consumed note.
Он сначала закрывает player и очищает clear resources, затем переводит message
в `pendingDeletion`, запускает compact Dust Snap, сохраняет placeholder до
70–85% эффекта, схлопывает его мягким Nexus Motion reflow и удаляет
model/cache metadata.
Повторный/out-of-order event обновляет version, но не запускает второй effect.

Reduce Motion заменяет particles на fade+scale. Low Power Mode снижает
качество/число частиц. При deleted event во время viewer используется тот же
idempotent deletion path.

Terminal id/version дополнительно сохраняется как account/chat-scoped
монотонный tombstone в primary и backup preferences. Pending debounce-add,
late history page, cache update и восстановление после restart фильтруются по
этому tombstone; более старое событие или ответ API не может «воскресить» уже
consumed/deleted bubble.

### 11.1. Визуальная и платформенная конформность

Ролики `5811.mp4`, `5822.mp4`, `289.mp4` и `237.mp4` используются только как
референсы поведения, темпа и визуальной иерархии. Логотипы, тексты, ассеты и
точная геометрия стороннего интерфейса не копируются.

- Locked recorder сохраняет единый draft: кнопка «1» появляется только после
  lock, имеет не менее 52×52 pt touch target, спокойный Nexus Glass фон и
  короткую selection-анимацию через `NexusMotionTokens`.
- Перед автоматическим one-time playback показывается короткое предупреждение;
  только затем монтируется clear renderer. Close, background и interruption
  отменяют этот gate и идут в единый consume/cleanup path.
- Voice waveform расходуется одной Canvas-path/mask, а video-note остаётся
  круглым с тонким progress ring. Финал использует compact Dust Snap; Reduce
  Motion заменяет частицы на fade/scale, Low Power Mode снижает качество эффекта.
- Read details сохраняет исходное сообщение как визуальный anchor, показывает
  count и disclosure в реальном context menu, загружает readers только после
  открытия sheet и не вызывает endpoint при полном размере группы выше лимита.
- Fullscreen video использует официальный start/stop image
  `AVPictureInPictureController`, а не нарисованный аналог. Один `AVPlayer` и
  стабильный `AVPlayerLayer` передаются между inline, fullscreen, PiP и restore.
- Компоновка проверяется для 320 pt, landscape, крупного Dynamic Type,
  VoiceOver, Reduce Motion, Reduce Transparency и повышенного контраста;
  интерактивные цели не меньше 44 pt, критичные recorder controls — 52 pt.

Платформенные решения сверены с официальными материалами Apple:

- [Adopting Picture in Picture in a custom player](https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-in-a-custom-player?changes=_8)
- [Adopting Picture in Picture in a standard player](https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-in-a-standard-player?changes=_2)
- [Restoring the user interface from PiP](https://developer.apple.com/documentation/avkit/avpictureinpicturecontrollerdelegate/pictureinpicturecontroller%28_%3Arestoreuserinterfaceforpictureinpicturestopwithcompletionhandler%3A%29)
- [Apple HIG: Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- [Apple HIG: Motion](https://developer.apple.com/design/human-interface-guidelines/motion?changes=_3)

## 12. Обязательные тестовые границы

- Unit: state transitions, capability matrix, eligibility, idempotency,
  version ordering, 99/100/101 member threshold, time formatter/time zone.
- Widget/UI: toggle после lock, Pause/Resume x10, sender без Play, no
  seek/speed/PiP/global controls, viewer close/background, read sheet preserves
  scroll, Dynamic Type/VoiceOver/Reduce Motion.
- Multi-device: единственный lease, playbackStarted blocks retry, offline
  consume outbox, duplicate consumed/deleted, sender devices receive deletion.
- Native iOS: local/HTTP/HLS player, fullscreen→PiP continuity, restore to
  chat/browser, auto-PiP, interruption, headphone route, AirPlay, revoke,
  protected/view-once denial.
- Security: no plaintext/shared cache/backup/NowPlaying/search; crash cleanup;
  logs redact keys/URLs/device identifiers; logout/account switch cleanup.
- Scale/performance: paginated readers, no list call above limit, one AVPlayer,
  one audio engine, one complex Metal effect, stable 60 fps and bounded memory.

## 13. Production activation checklist

Клиентские feature flags должны оставаться выключенными, пока не выполнены все
внешние условия:

1. Backend реализует атомарные lease/state transitions, idempotency ledger,
   deletion outbox, отзыв asset и fan-out websocket events на все устройства.
2. Появляется authenticated endpoint регистрации account/device public key.
   После login порядок bootstrap строго такой: создать/прочитать registration
   material, зарегистрировать его на backend, выполнить cold-start cleanup и
   flush pending consume, только затем установить live one-time host.
3. KMS/HSM формирует описанный `NXKW v1` envelope и никогда не возвращает raw
   content key application backend или sender после commit.
4. Backend read-receipt service фиксирует recipient snapshots, advancement
   ranges/server timestamps, capability/member limit и privacy permission.
5. APNs payload для one-time media формируется generic уже на сервере. Dart
   sanitizer остаётся defense-in-depth, потому что system notification может
   быть показано до запуска клиента.
6. Для `Report` нужен отдельный moderation endpoint и retention policy без
   передачи clear media; до этого действие не публикуется как работающее.
7. Финальная проверка выполняется на реальных устройствах: multi-device lease,
   background/call/AirPods/AirPlay, crash/reinstall/logout и Instruments
   (60 fps, bounded memory, отсутствие второго decoder/audio source).

В этом репозитории нет исполняемого backend-сервиса, поэтому SQL/API/state
machines выше являются обязательным контрактом, а не утверждением о уже
развёрнутой server-side реализации.
