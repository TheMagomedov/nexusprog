# Порядок подключения собственного Rust-ядра

План сохраняет существующий дизайн и пользовательские сценарии. Новый экран или
новая схема навигации для подключения сервера не требуются. Текущая проверка P13
проводится отдельно, на копии локальных данных и без серверного трафика.

Уточнение от **5 ноября 2026 года**: пользователь прямо включил подключение
всех разделов к своему серверу в текущую задачу. Поэтому R1 и R2 выполняются
параллельно с локальной миграцией, затем реальные маршруты R3–R12 подключаются
по готовности соответствующего домена и контракта. Дизайн и сохранённые данные
остаются обязательными условиями каждого переключения. Повторный архив `(1)`
идентичен исходному; результат проверки и доступности:
[SERVER_CONNECTION_20261105_RU.md](SERVER_CONNECTION_20261105_RU.md).

## Архитектурная граница

Rust владеет account namespace, доменными командами, request intent, immutable
payload hash, sequence/revision, retry/reconciliation, локальными транзакциями,
историей, drafts/outbox, Feed и call state. Платформенный исполнитель принимает
типизированный запрос, выполняет URLSession/WebSocket/Keychain/media/system API
и возвращает ограниченный результат с request/account/session generation.
Просроченный callback не может изменить другой аккаунт или новую попытку.

Сетевые адаптеры можно оставить в собственном Swift-коде как системный транспорт.
Это не означает хранить бизнес-правила очереди или синхронизации в Swift.
До добавления сетевого исполнения в сам crate отдельно пересмотреть разрешённые
эффекты/зависимости boundary. Не ослаблять локальные guards ради запуска сети.

Использовать разные состояния для: подготовлена локально, принята Rust,
спроецирована в UI, принята сервером, доставлена получателю, прочитана.
Серверные UUID связываются с локальными ID отдельной таблицей; не заменять ID
существующих сообщений и не переинтерпретировать native peer IDs как UUID.
Demo и real namespaces физически/логически разделены; автоматического upload
исторических демоданных нет. Для будущего разрешённого импорта нужен отдельный
идемпотентный протокол, которого этот архив не содержит.

## Шаги и критерии завершения

| Шаг | Работа Rust / платформы | Контракт | Проверка перед переходом |
| --- | --- | --- | --- |
| R0. Локальный checkpoint | Завершить P13: typed producer, исходные media leases, draft generation и native receipt; сохранить полный baseline | Текущая P13 boundary | Реальные send/draft/attachment/restart/cancel; no duplicate; исходные data hashes; визуальное сравнение |
| R1. DTO и transport adapter | Exact UUID/decimal/cursor типы, bounded parsing, request headers, error mapping, endpoint registry; fixture-driven decode | `openapi.json`, `x-nexus-contract`, `/public/native-integration` | Контрактный validator; все используемые success/error/tombstone fixtures; prefix `/api` ровно один раз; не допускаются token URLs |
| R2. Auth/session | Rust auth lifecycle, refresh single flight, durable account binding; Keychain device-only; platform network executor | `/send-code`, `/verify-code`, `/set-profile`, `/refresh-token`, `/users/me`, `/users/logout`, session routes | OTP с ведущими нулями, cooldown, lost verify/set-profile, refresh race, revoked session, account switch; local drafts/outbox сохраняются |
| R3. Account realtime | Durable event inbox/quarantine, contiguous cursor ACK, replay/reset/reconciliation, session generation fence | `/ws`, `/ws/operation-status`, `/operations/status`; решить SC-01 | Duplicate/out-of-order/gap/unknown event, crash before/after local commit, reset during paging, disconnect/refresh/revoke; ACK только durable prefix |
| R4. История и список чатов | Own peer/chat mapping, versioned snapshots, сохранённые local projections и отдельные excluded-field fetches | Chat/message reads, `/sync/snapshots`, edit-history | Старые drafts/outbox не очищаются; source edit/delete/TTL между страницами; 2 001 items не трактуются как конец; expired cursor; exact decimal parse |
| R5. Реальная отправка | NXC/NXO intent → стабильный `client_temp_id`; network attempt, receipt reconciliation, cancellation; source lease до определённого исхода | `POST /messages/`, `/messages/by-client-temp-id`, mutation routes, `Idempotency-Key` | Timeout до/после commit, двойной тап, restart, same/different payload same ID, deleted receipt, unknown; нет нового ID при неясном исходе |
| R6. Вложения | Rust durable transfer lifecycle и ownership; own Photos/AVFoundation/picker/cache executor; resume/checksum/claim | `/files/resumable`, lookup, offset PATCH, complete, refresh, `/media/documents/{id}` | Потерянный create/complete, chunk replay, неверный offset/hash, смена аккаунта, удалённый source, AV unavailable, quota, interrupted background transfer; вложения не исчезают |
| R7. Лента | Server DTO ↔ own Feed domain, account preferences, optimistic pending commands/rebase, comments/quotes/polls/reactions/collections/roles | `/feed/page`, `/feed/commands`, exact post/comment reads, `/feed/preferences`, report routes | Emoji offsets, pending/rejected receipt при HTTP 200, stale revision, deleted comment anchor, fixed paging window, role change, restart; approved UI/scroll/animations сохранены |
| R8. Feed media/forward | Registry prepare, authenticated media read; отдельный durable outcome каждого получателя, canonical attribution | `/feed/media/prepare`, `/feed/media/{id}/content`, `/feed/forward` | Source edit/delete между select/send, no-author/secret/topic unsupported без потери черновика, partial batch retry, copy после удаления источника, receiver ACL, post/comment exact anchor |
| R9. Группы/каналы/темы | Own membership/permissions/entity lifecycle; entity/profile/revision snapshots; sender-author choice | Community/chat/member/invite/topic/admin routes из полного индекса | Ban/revoke/role race, slow mode, owner/admin/member permission matrix, pending join, topics, discussions, forward/pin/edit/delete; no payment bypass of ACL |
| R10. Истории/профиль/настройки | Own story and settings commands, explicit audience, CAS conflict сохранённого локального изменения, local/device preference split | `/stories/`, audience v2; `/users/me/privacy-v2`, notification-settings-v2, QR/entitlements/profile | selected не расширяется до contacts; blocked/exclude precedence; stale settings receipt не откатывает current; theme/language/icons 1:1; QR к своему реальному аккаунту |
| R11. Push | Own durable token binding и notification routing, generation/revoke; системная регистрация; hint→canonical fetch | `/users/me/push-token`, `/users/me/voip-token` | FCM/APNs sandbox/prod topics, rotation, logout/relogin, foreground/background/terminated; tap не помечает прочитанным; privacy payload и physical evidence |
| R12. Звонки | Rust state/revision/operation lifecycle; own CallKit/PushKit/AVAudioSession/RTC bridge; terminal precedence | `/calls/start`, operation lookup, setup/ringing/answer/ice/hangup, `/calls/signal`, group room routes | Lost start response, caller cancel vs answer, two-device answer, expired capability, token rotation/revoke, TURN-only audio/video, ICE restart, Bluetooth/interruption/background |
| R13. Остальной каталог | По каждому из 239 ID проверить independent source, UI, local state, server adapter, failure/restart, platform evidence | Полные feature-inventory и operation-index | Ни один unknown/not_evaluated не становится PASS по наличию endpoint. Bots/mini apps/E2EE/денежные функции закрываются отдельными спецификациями и приёмкой |
| R14. Независимость и очистка | Own codecs/UI/renderer/navigation/assets/build; резервная точка; удалить заменённые зависимости только после build без них | Полная карта переноса, provenance и dependency audit | Полная функциональная/визуальная приёмка, upgrade/rollback/data preservation, iPhone/TestFlight, независимая сборка без старого ядра, чистый repo и push |

R1, R2 и offline fixtures делать параллельно с локальным переносом. R3–R12
подключаются по готовности server capability и соответствующего Rust домена.
Не требуется ждать физических звонков, чтобы писать и проверять локальные
DTO/state machine, но device gate нельзя подменить Simulator-проверкой.

## Обязательные правила данных

- Исходный editor snapshot и media lease сохраняются до durable command intake;
  draft B не очищается callback-ом отправки A, включая A→B→A и другой send-as.
- Каждая операция содержит owner account, session generation, scope, stable ID,
  versioned intent и неизменяемый hash. Ответ старой сессии не обновляет новую.
- Revisions/counters из decimal string читаются без `Double`; message edit
  revision, call revision, settings revision, Feed browsing marker и WS cursor
  имеют разные типы и области действия.
- Server acceptance не отменяет необходимости canonical entity refetch и
  проверки ACL. Исторический receipt не даёт право читать удалённый контент.
- Snapshot replacement касается только заявленных server-owned полей. Local
  drafts, scroll/caret, recents, outbox, media leases и неизвестные outcomes
  сохраняются; при невалидном snapshot не происходит wipe аккаунта.
- Retry не меняет текст, вложения, получателя или operation ID. Новый intent
  после конфликта создаётся явно; 429 соблюдает Retry-After, 401 использует
  ограниченный refresh, неизвестный 4xx не превращается в бесконечный retry.
- Любой local store corruption/missing authoritative database удерживает
  операции и данные для восстановления; не создаёт тихо пустую историю.

## Первый набор серверных fixture-пакетов

Каждый пакет должен иметь версию, endpoint, обезличенный request/response,
ожидаемое состояние клиента, идентичность server snapshot и сценарий отказа.

| Пакет | Минимум сценариев |
| --- | --- |
| AUTH | send-code cooldown; login/session; incomplete profile; lost verify/profile; refresh family rotation; revoke during pending request |
| SEND | accepted; timeout with known commit; unknown receipt; accepted then deleted; same ID/different body; revoked chat; no message duplication |
| SYNC | connected, durable event, duplicate, gap, unknown supported invalidation, unknown unsupported, reset_required, snapshot expiry/source invalidation |
| MEDIA | create lookup, chunk replay/conflict, complete lookup, hash mismatch, orphan/claim, auth refresh, revoked access, view-once terminal response |
| FEED | publish/edit/delete, heart target-state, comments/replies/quotes, vote/change vote, accepted/rejected receipt, 429, deleted anchors, media/forward partial batch |
| SETTINGS/STORY | revision conflict/no-op/replayed receipt with newer current, selected audience exclusion/block, unsupported capability without audience broadening |
| CALL/PUSH | start lookup, terminal setup, v2 capability rejected without fallback, answer race, delivery deadline, provider token rotation, sanitized wake hints |

## Матрица итоговой приёмки

На каждый feature ID добавить независимые поля: own Rust domain, own platform
code, local test IDs, backend operation IDs, contract fixture IDs, deployed
server identity, device evidence и data-preservation evidence. Поле готовности
функции истинно только после требуемого набора, а не после одного unit test.
Исходные 239 записей и их evidence не переписывать автоматически.

Проверки проекта: Rust unit/integration, Swift↔C↔Rust parity, fault injection,
копия Simulator baseline, visual diff approved screens, затем физический iPhone
и два клиента для серверных сценариев. iPad/layout/accessibility/large text,
keyboard/IME, theme, scroll anchors и анимации проверять в тех же сценариях,
где меняется state binding; сетевые ошибки не должны ломать принятую геометрию.

Каждый завершённый срез фиксируется после проверок. Удаление старого кода не
является способом пройти тест отсутствующей реализации. Перед независимой
сборкой и очисткой нужно закрыть все оставшиеся зависимости полного каталога.
