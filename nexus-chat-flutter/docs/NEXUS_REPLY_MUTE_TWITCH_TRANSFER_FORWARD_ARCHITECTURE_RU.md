# Nexus: Replies, Mute, Twitch, Transfers и Quick Forward

## 1. Единый runtime

Приложение остаётся Flutter/iOS-приложением. Product-state и интерфейс
реализованы на Dart/Flutter, а возможности, которые обязан владеть iOS,
вынесены в узкие Swift-мосты. Нижняя навигация не перестраивается и не меняет
размер: `NexusOverlayHost` только располагает независимые слои поверх неё.

Единственные владельцы ресурсов:

- `NexusInteractionCoordinator` — взаимоисключающие жесты и modal flows;
- `MediaSessionCoordinator` — единственный владелец audio-session policy;
- `NexusResourceCoordinator` — лимиты WebView/player/transfer/animation;
- `UnifiedMessageTransferCoordinator` — message transfer lifecycle;
- `ChatNotificationPolicyCoordinator` — chat notification policy и Undo;
- `TwitchStreamCoordinator` — одна официальная Twitch-сессия;
- `QuickForwardCoordinator` — один `ForwardDraft` быстрой панели;
- `MessageReplyGestureCoordinator` — swipe reply state machine.

`NexusResourceCoordinator` не создаёт сетевые или media tasks. Он выдаёт
permit владельцу существующего task, поэтому в системе не появляются второй
`WKWebView`, `AVAudioSession`, `URLSessionTask` или `ForwardDraft`.

## 2. Gesture graph

Chat list использует системный back gesture, затем row swipe, vertical scroll и
long-press. Message list использует text selection, media paging/zoom,
waveform/video scrubbing, Swipe Reply, vertical scroll и только затем tap
Quick Forward.

Swipe Reply работает в логическом `trailing -> leading` направлении. До
directional lock bubble не сдвигается. Вертикальная компонента побеждает при
`abs(dy) > abs(dx) * 1.15`; reply начинается при обратном отношении и верном
направлении. Порог — 55 pt или velocity 650 pt/s, визуальный максимум — 68 pt
с rubber-band. Reference создаёт coordinator, а не View.

## 3. Replies и Threads

`ReplyMetadata.replyToMessageId` указывает на непосредственный source, а
`threadRootMessageId` — на корень цепочки. Поэтому ответ C на B показывает B,
но остаётся в thread A. `MessageThreadSummary` версионирован и обновляется
событиями `thread_reply_*`/`thread_summary_updated`.

Thread screen использует тот же bubble renderer и composer. Deleted root
показывается нейтральным placeholder; edited source сохраняет snapshot, а
exact quote сопоставляется по revision/hash/context. Jump загружает контекст,
ждёт стабилизации layout и только затем запускает bubble/range highlight.

## 4. Notification hierarchy

Порядок решения на backend и в клиентской диагностике:

1. iOS Focus/Do Not Disturb;
2. blocked sender и membership;
3. account policy;
4. chat policy;
5. thread policy;
6. message reason.

Единый `NotificationReasonResolver` выбирает ровно одну причину:
`directMention > replyMention > followedThread > normalMessage`. Muted chat
подавляет ordinary message, но reply/direct mention/followed thread зависят от
своих флагов. Mute не меняет unread и не снимает pinned.

Policy обновляется оптимистично, но server response с `version`, `mutedUntil`
и `server_now` является источником истины. Undo отправляет точный предыдущий
policy с expected version. Out-of-order WebSocket event игнорируется.

## 5. Twitch lifecycle и безопасность

`TwitchURLParser` принимает только `https` и официальные Twitch hosts, после
безопасного redirect resolution. Metadata получает backend через официальный
Helix API; client secret отсутствует в приложении.

Native player — один сохраняемый `WKWebView` с официальным Twitch Embed. Nexus
не извлекает HLS, не создаёт `AVPlayer`, не скрывает Twitch UI и не блокирует
рекламу. Playback начинается только после user gesture. Fullscreen и in-app
mini-player меняют geometry одного WebView.

System PiP-кнопка доступна только после подтверждения capability самим
WebKit/embed. Иначе показывается честно названный in-app mini-player, который
работает только внутри Nexus. Запись voice/video вытесняет Twitch через
`MediaSessionCoordinator`; автоматического resume после записи нет.

Production wrapper должен быть развёрнут на контролируемом HTTPS origin с CSP,
а build получает `TWITCH_EMBED_PARENT` и `TWITCH_EMBED_ORIGIN`.

## 6. Unified Message Transfer

Message delivery и byte transfer — независимые оси:

```
local optimistic bubble
  -> prepare/compress/encrypt/hash
  -> upload/download
  -> server processing
  -> submission accepted
  -> sent -> delivered -> read
```

Bubble вставляется до подготовки и сети. `MessageTransferDatabase` сохраняет
account/chat/client IDs, stage, bytes, checksum, encryption manifest и server
asset reference. Restore reattaches background task; completed asset повторно
не загружается, а незавершённый server submission повторяется с тем же
idempotency/client message ID.

Pause/cancel/retry защищены operation generation: поздний callback старого task
не может перезаписать новое состояние. Cancel до acceptance удаляет только
optimistic bubble; race с acceptance завершается idempotent server delete.

Swift bridge использует file-backed background `URLSession`. Он принимает
только server-issued HTTPS target, не загружает body в RAM, deduplicate-ит
`transfer_id`, не хранит signed URL в `taskDescription` и завершает upload
только при безопасном `X-Nexus-Asset-Reference`.

E2EE выполняется потоковыми authenticated chunks. Nonce уникален для каждого
chunk, offsets непрерывны, manifest аутентифицирует metadata; plaintext целого
файла никогда не собирается в памяти.

## 7. Network budget

При Twitch playback приоритеты остаются следующими:

- current message upload и user-immediate transfer — high;
- Twitch playback — зарезервированная полоса;
- foreground download — normal/high;
- thumbnail/background/scheduled — понижены;
- при buffering сначала сокращается background concurrency, upload не
  останавливается без необходимости.

Low Power/Thermal отключает декоративную glass-анимацию, уменьшает transfer
concurrency и flying cards, но сохраняет Twitch mini-player и пользовательские
immediate operations.

## 8. Quick Forward

Кнопка видна только у разрешённых channel posts. Tap открывает multi-select
сетку, long press передаёт тот же source/selection/comment в Flexible
Forwarding. Quick mode всегда сохраняет attribution. Cloud media пересылается
серверной asset reference без download/upload; E2EE destination переходит в
Unified Transfer для re-encryption.

Операция имеет стабильный `operationId`, один in-flight request и результат на
каждый destination. Missing destination result считается protocol failure, а
partial success сохраняет failed recipients для retry. Удаление source во
время открытой панели инвалидирует Send.

## 9. Overlay order

Снизу вверх: content, thread summary, transfer progress, reply swipe, send и
forward transitions, composer, неизменённый bottom menu, Twitch mini-player,
Chat Peek, Quick Forward, Flexible Forward, Thread screen, fullscreen viewers,
notification sheets, alerts и system-critical overlay. System PiP находится
вне `NexusOverlayHost`.

Hidden background layers исключаются из VoiceOver. Fullscreen viewer возвращает
focus к source; reply jump переводит focus на source bubble.

## 10. Server contracts

Необходимые production endpoints/events:

- versioned thread fetch/read/follow/mute и `thread_reply_*` events;
- `GET/PATCH/DELETE /accounts/{account}/chats/{chat}/notification-policy`;
- server-side APNs suppression и reason deduplication;
- Twitch metadata/status proxy с token refresh/rate-limit/stale cache;
- resumable upload create/status/append/finalize/cancel/cleanup;
- idempotent `/messages/quick-forward` с per-destination result;
- account-scoped, versioned, idempotent WebSocket envelopes.

До развёртывания новых notification endpoints работает legacy adapter. Twitch
player требует production wrapper configuration. Background transfer требует
server-issued upload session; клиент намеренно не подставляет произвольный URL.

## 11. Проверки

Unit/widget/security tests покрывают directional lock, gesture threshold,
thread ordering и lazy rendering, notification dedup/mute/expiry/Undo,
Twitch URL/origin/PiP capabilities, transfer restore/races/monotonic progress,
nonce reuse, Quick Forward idempotency/partial response и overlay ordering.
Performance cases используют 50 transfer records и 100+ thread replies; UI
progress throttled, списки lazy, geometry registry хранит только видимые nodes.
