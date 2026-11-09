# R2: переключение действующего auth runtime на собственный Rust

Дата аудита исходников: **2026-11-05**. Рабочее дерево `codex/independent-rust-core`,
опубликованный инженерный checkpoint `dfe5176`; документ включает следующие
проверенные изолированные изменения этого дерева.
Ссылки с `#L` фиксируют ориентиры на дату чтения, а не обещают неизменные номера
после следующих правок. Этот документ — worklist будущих кодовых срезов.
Ни срок, ни процент готовности не оцениваются.

Цель: заменить authority авторизации и persistence, сохранив существующие экраны,
пользовательские данные, аккаунты и сценарии восстановления. Просто подменить
`LiveAuthRemoteAPI` недостаточно: старый repository сам сохраняет токены,
создаёт provisional IDs и управляет profile recovery. Две реализации не должны
одновременно вращать одну refresh credential или независимо публиковать сессию.

## Что работает сейчас и чего это не доказывает

- В собственном Rust auth/profile срезе прошли **68 сценарных тестов**. Они подтверждают
  собственную state machine, bounded decode, account/ticket/revision fences,
  write-ahead refresh, readback receipts и local revoke; это не полная native
  runtime-приёмка.
- Swift actor/HTTP/vault проверены отдельными harness. Synthetic vault проверки
  и host OS flock проверки различаются; actual device Keychain ещё не доказан.
- Для actor/vault выполнен iOS 17 device/simulator typecheck. Это не native link,
  не entitlement qualification и не переход существующих экранов на новый путь.
- Действующий composition root всё ещё создаёт
  [KeychainCredentialVault → LiveAPIClient → AuthRepository](../../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L246).
- После входа live runtime создаёт
  [FeedUnavailableRepository](../../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L322)
  и сохраняет transport/app-lock gate. Успешный новый auth не означает готовность
  сообщений, ленты или звонков.

## 1. Protocol injection без перестройки экранов

Источник: [AuthStore concrete dependency](../../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift#L58),
[AuthRepository public API](../../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift#L47),
[AuthRoute](../../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift#L12),
[NexusAuthView](../../nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift).

В P15 реализован минимальный контракт: `AuthRepositoryProtocol: Sendable` с async bootstrap,
sendCode, verifyCode, completeProfile, cancelPendingChallenge,
cancelPendingProfileSetup и logout. Существующий repository и новый Rust driver
реализуют один интерфейс; `AuthStore` получает `any AuthRepositoryProtocol`.
View layout, controls, шрифты, размеры, отступы и навигационные оболочки не меняются.
Существующий actor уже соответствует протоколу, а `AuthStore` принимает
`any AuthRepositoryProtocol`. Все 82 auth tests, включая два теста с отдельным
actor driver, прошли. Exact source boundary и native manifest 96→97 проверены;
результаты native сборки/UI фиксируются отдельно в [P15](../P15_BOUNDARY.md).
Production composition root по-прежнему передаёт существующий repository;
новый Rust driver этим изменением не включается.

Driver владеет flow/session handles, уникальными nonce, generation, monotonic
clock, исполнением HTTP/vault effects и восстановлением. Он не получает право
переинтерпретировать успешный Rust effect через старую auth логику.

Критерий завершения: одни и те же store/view сценарии проходят с обеими
реализациями; новый путь пока включается только явно в изолированной конфигурации.
Нужны regression cases существующих email/code/profile/recovery/logout routes,
повторных нажатий, отмены и перехода назад.

## 2. Полный профиль после `/users/me`

Источник: [Rust identity и profile capture](../../nexus-core/src/server/auth.rs#L882),
[UserProfile](../../nexus-chat-swift/Sources/NexusDomain/UserProfile.swift#L3),
[старый UserDTO mapping](../../nexus-chat-swift/Sources/NexusAuth/AuthRemoteAPI.swift#L336),
[публичный runtime snapshot](../../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L24).

Собственный bounded typed профиль, sanitized FFI getter и Swift bound decoder
реализованы и проверены изолированно; точный контракт и результаты находятся в
[PROFILE_CONTRACT_RU.md](PROFILE_CONTRACT_RU.md). Они сохраняют declared и
compatibility поля, различают Missing/Null/Value и связывают результат с exact
account/current-user/credential tickets. Остались cache merge, domain mapping
и применение результата в действующем runtime.
Обязательные для текущего runtime поля: id, email, username, displayName,
avatarURL. Полная совместимость `UserProfile` также требует localName,
isOnline, lastSeenAt, bio, status, isBlocked, blockedMe. Nullable значения,
отсутствующие поля, даты и URL должны иметь явную контрактную политику.
Нельзя подставлять email вместо имени или объявлять профиль полноценным по одному UUID.

Профиль связывается с exact account/session generation и проверенным
`users/me.id`; поздний профиль другого аккаунта не сохраняется. Auth становится
видимым после credential readback commit, а profile cache сохраняется с тем же
owner context. Через обычную UI-модель секреты не передаются.

Критерий завершения: каждый field round-trips через Rust→FFI→domain; nullable,
неподходящий UUID, повреждённый профиль и stale callbacks покрыты. Исходные 68
Rust auth/profile tests сохраняются в расширенном наборе из 113 server tests;
28 FFI tests и actual Swift→C→Rust probes проходят.
Strict Swift 6 typecheck foundation sources проходит для iOS device и
simulator. Это ещё не domain/cache/UI приёмка. Выданный immutable snapshot сам
не аннулируется после logout: driver обязан повторно проверить активного owner
перед cache/UI применением и закрыть прежний AuthFlow.

## 3. Pending flow и restart/recovery без повторного OTP

Источник: [PendingAuthChallenge / PendingProfileCredential](../../nexus-chat-swift/Sources/NexusDomain/AuthModels.swift#L25),
[bootstrap pending-state recovery](../../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift#L165),
[accepted-session persistence](../../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift#L352),
[sessionRecovery route](../../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift#L263).

Собственный versioned pending-flow codec перенесён из test-only fixture в
`nexus-core/src/server/pending_flow/` без дублирования реализации. Новый
`DurableAuthFlow` владеет AuthFlow, сохраняет переход до выдачи HTTP/UI эффекта
и допускает продолжение только после точного readback. Формат описан в
[PENDING_FLOW_CONTRACT_RU.md](PENDING_FLOW_CONTRACT_RU.md), authority и ABI — в
[DURABLE_FLOW_RU.md](DURABLE_FLOW_RU.md), платформенный CAS и журнал отмены — в
[PENDING_VAULT_EXECUTOR_RU.md](PENDING_VAULT_EXECUTOR_RU.md). Совместный
Swift→C→Rust probe с fake backing проходит. Отдельный настоящий Simulator Keychain
прошёл запись/readback, большой cancellation envelope и восстановление в новом
процессе: [OS verification](PENDING_KEYCHAIN_OS_VERIFICATION_RU.md).
Это ещё не совместный Rust→Keychain driver; текущий AuthStore не переключён. В ядре различаются:

- challenge email/mode/expiry без сохранения введённого OTP;
- выданного temporary enrollment credential в secret vault;
- принятой token pair, у которой ещё не завершён `/users/me`;
- неизвестного результата verify/profile, который разрешает только свежий OTP;
- отмены/выхода с exact pending vault write и sign-out journal.

Accepted tokens без `user_id` сохраняются в отдельном pending namespace с
постоянным flow ID; instance nonce и generation меняются при восстановлении.
Выдуманный серверный account UUID не создаётся. После подтверждённого `users/me`
ядро пока останавливается на AdoptionRequired. Перенос в account-bound vault
с журналом, readback и подключением каталога аккаунтов — следующий срез.
Падение между этапами не возвращает consumed OTP
в активную форму. Секретный pending profile не попадает в Observable/UI/UserDefaults.

Текущий `PendingAuthChallenge.expiresAt` обязателен, а Rust допускает неизвестный
TTL. Нужно согласовать optional/unknown expiry и восстановление monotonic
cooldown после restart; не копировать старый default TTL как серверную гарантию.

Критерий завершения: crash/restart до/после каждой подтверждённой записи;
новый/существующий аккаунт; `user_id` отсутствует; temp token истёк; profile
commit reply потерян; unknown refresh; user отменил login до initial CAS.
Новые own-vault journal сценарии покрывают платформенный settlement, но ещё не
восстановление целого Rust flow через действующий AuthStore.

## 4. Миграция credential namespace и account catalog

Источник: [старый service и ключи](../../nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialVault.swift#L27),
[CredentialVault contracts](../../nexus-chat-swift/Sources/NexusSecurity/CredentialVault.swift#L45),
[существующая migration procedure](../../nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialVault.swift#L394),
[новый isolated vault](NexusAuthVault.swift#L130),
[широкая старая identifier policy](../../nexus-chat-swift/Sources/NexusDomain/Identifiers.swift#L8).

Старое хранилище содержит account list, active pointer, отдельные access/refresh
items, pending challenge и temp profile. Новый service
`chat.nexus.rust-auth.vault.v1` содержит собственный opaque credential envelope
и журнал; он пока не является заменой всего `CredentialVault`.

Нужен явный migration/import API:

1. Прочитать исходный account-scoped snapshot без модификации источника.
2. Проверить UUID, owner/profile binding, token completeness и pending states.
   Старые `pending-auth-*`, произвольные строковые IDs и demo IDs не превращать
   автоматически в серверные UUID и не удалять как «лишнее».
3. Создать Rust-authored import record с собственным write identity; не
   фабриковать `SessionCandidate`/receipt вручную в Swift.
4. Commit/readback в новом namespace; записать durable import result и только
   затем переключить active owner/catalog. При ошибке не терять источник.
5. Не удалять старые credentials/profile cache до завершённой migration приёмки.
   Не выгружать demo/QA данные на сервер как побочный эффект.

Отдельно сохранить account order/addedAt, username/displayName/avatar/email,
active pointer и возможность offline cache. Новый профильный/account store
может быть собственным Rust-хранилищем; токены остаются в device-only vault.

Критерий завершения: повтор миграции идемпотентен; malformed/locked source не
считается empty; interrupted import продолжается; wrong account не заменяется;
никаких service-wide purge, неявного account rename или пропажи cache/drafts/outbox.

## 5. Единый credential provider и operational controls

Источник: [LiveAPIClient authority](../../nexus-chat-swift/Sources/NexusNetworking/LiveAPIClient.swift#L70),
[старый refresh](../../nexus-chat-swift/Sources/NexusNetworking/LiveAPIClient.swift#L334),
[старый HTTP426 latch](../../nexus-chat-swift/Sources/NexusNetworking/LiveAPIClient.swift#L276),
[AuthStore rate-limit mapping](../../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift#L586).

Все consumers должны получать credential через новый account-scoped provider;
параллельный старый refresh/token write необходимо отключить при переключении.
Driver использует ownerContext `.flow`/`.session`, а не выводит его из kind
`refresh`; bounded login refresh и обычная session rotation — разные callbacks.

В isolated HTTP срез добавлен `NexusAuthHTTPResult.control = .upgradeRequired`:
он создаётся только из реального HTTP426 после проверки точного URL ответа.
Исполнитель завершает запрос на этих headers и отменяет загрузку тела; превышение
размера или поздняя ошибка потока не стирают control. Флаг в JSON body, redirect
или ответ другого origin его не создают. Ticket/generation/ownerContext сохранены.

Runtime ещё должен подключить этот control к MandatoryUpdateRelay **до** возврата
к UI и допуска новых сетевых действий. Эта wiring-работа в текущий срез не входит.
Credentials сохраняются: 426 сам по себе не создаёт vault revocation. В Rust
передаётся консервативный `transport_unknown`, чтобы не переиспользовать OTP или
refresh с неизвестным результатом; его recovery state нельзя показывать вместо
обязательного update gate. Не маскировать обновление под неверный OTP/истёкшую сессию.

Отдельные проверки: `run.py --http-checks` проверяет header-only control, оба owner
context, wrong origin/body flags/redirect. Отдельная test-only последовательность
реальных delegate methods проверяет уже обработанные headers → oversized chunk →
stream error → cancellation на task, который никогда не запускается. Это не
предполагает, что Foundation доставляет headers перед мгновенной ошибкой URLProtocol.
`run.py --library ...` проверяет через настоящий Swift→C→Rust
отказ от OTP/refresh replay и отсутствие нового revocation write после426.
Эти проверки не выполняют live HTTP и не означают, что update relay подключён к UI.

Для 429 runtime должен проецировать Rust monotonic deadline/unknown hold и
актуальный recovery route. Старый store использует Date/default 60 секунд/
максимум 3600 и сохраняет форму code/profile. Простое преобразование в прежний
`NexusError.rateLimited` не согласует route и разрешённые действия. Source of
truth — Rust; UI timer лишь отображает состояние и не разрешает запрос раньше.

Auth error fixtures должны явно покрыть account-not-found, email conflict,
blocked, invalid OTP, username conflict и completed registration. Не переносить
автоматически старые fallback `is_new`, token aliases или дополнительный bearer
в set-profile: текущий строгий Rust контракт намеренно отличается.

## 6. Bootstrap, offline и app lock

Источник: [bootstrap/profile deadline/cache](../../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift#L103),
[старый post-verification retry](../../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift#L618),
[предыдущий app-lock composition](../../nexus-chat-swift/Sources/NexusAppFeature/NexusAppCoordinator.swift#L5759),
[действующий transport/app-lock gate](../../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L176).

Сохранить ограниченное ожидание профиля и offline cache только для подтверждённого
владельца. Vault/keychain unavailable, отсутствующий профиль и revoked credential
— разные состояния. RotationPending, Revoked и sign-out journal не разрешают
обычную offline-authenticated публикацию. Late network reply не меняет уже
выбранный аккаунт и не обходит app lock.

Старый repository имеет повтор `/users/me` после 401 и provisional-profile
fallback; новый Rust имеет один refresh и новую identity boundary. Нельзя
одновременно исполнять оба алгоритма. App-lock prefetch/policy подключается
через единую credential authority; наличие successful auth само по себе не
снимает действующий transport gate.

Критерий завершения: offline restart, locked Keychain, cached/no-cache profile,
expired/revoked/rotation-pending, stale bootstrap после account switch, app lock
на старте/возврате из background. Полная визуальная route сверка обязательна.

## 7. Generation, cancellation, logout и account data

Источник: [runtime logout barrier](../../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L186),
[route generation fencing](../../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L299),
[session invalidation](../../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift#L391),
[старый repository logout](../../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift#L526),
[новый journal contract](VAULT_EXECUTOR_RU.md).

Разделить cancel presentation, detach instance, local credential revoke,
remote `/users/logout` и account deletion. Отмена UI не должна терять уже
принятый Rust effect/vault candidate. После начала выполнения эффекты обязаны
settle/reconcile под прежним account context; только presentation callback
можно отвергнуть как stale. Disk/network callback другого owner не пересылается
в новый handle и не получает его credentials.

Сохранить runtime feed I/O barrier до смены владельца. Local sign-out сначала
сохраняет journal, затем завершает exact pending CAS и Revoked readback; после
terminal Rust ACK закрывается journal. При restart journal исполняется до UI/
сети аккаунта. Remote logout — отдельный подтверждаемый маршрут; он пока не
появляется автоматически из local revoke. Logout не равен удалению account
cache, drafts, history или outbox.

Критерий завершения: отмена на каждом HTTP/vault boundary; A→B switch с late A
responses; revoke во время refresh; потерянный CAS ACK; restart journal; logout
ошибка/отмена; confirmed deletion остаётся отдельной процедурой.

## 8. Locale и визуальная совместимость

Источник: [NexusLanguage](../../nexus-chat-swift/Sources/NexusLocalization/NexusLocalization.swift#L8),
[AuthUserMessage](../../nexus-chat-swift/Sources/NexusAuth/AuthUserMessage.swift#L6),
[runtime locale activation](../../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L214),
[auth hosting locale](../../telegram-ios/NexusBridge/Sources/NexusBridgeViews.swift#L59).

На этой native boundary фактически представлены RU/EN; наличие иных языков в
других частях приложения не доказывает готовность этих экранов на всех языках.
Новый driver возвращает semantic error/recovery codes, а не сырой server detail,
email, token или готовую англоязычную строку. Сохранить guest/account locale
переключение и не наследовать язык предыдущего аккаунта после detach/revoke.

Новые pending-recovery/unknown-rate-limit/update-required сообщения должны
попасть в existing localization catalog с RU/EN значениями и accessibility.
Разницу существующих fallback правил runtime/localization resolver надо
зафиксировать тестами до смены authority, чтобы не изменить язык случайно.
Никакой UI layout переработки ради замены ядра не требуется.

## Поэтапный допуск к переключению

| Срез | Разрешённое продвижение | Условие следующего шага |
| --- | --- | --- |
| A. Protocol seam | Новый driver за isolated injection, существующий production путь сохранён | Store/view contract tests и visual baseline без layout diff |
| B. Typed profile + recovery | Полный профиль и собственное pending-flow persistence | Field parity + restart/crash/unknown outcomes без OTP replay |
| C. Import/catalog/provider | Account-scoped migration и единая token authority | Идемпотентность/readback/rollback границы, старый источник сохранён |
| D. Controls + lifecycle | Update gate, cooldown projection, app lock, generation/logout journal | Сценарии offline/switch/revoke/426 и local/server logout раздельно |
| E. Native composition | BUILD/SwiftPM/modules manifest, отдельный runtime feature gate | Native link, entitlements/device Keychain и simulator UI qualification |
| F. Live activation | Только явные реальные тестовые аккаунты, без demo uploads | TLS/readiness/auth fixtures, login/refresh/logout на сервере, отсутствие потерь local data |

Связанные native build точки: [Bazel NexusAuth target](../../telegram-ios/NexusBridge/BUILD#L66),
[SwiftPM target](../../nexus-chat-swift/Package.swift#L74),
[sync modules](../../telegram-ios/NexusBridge/sync_modules.py),
[source manifest](../../telegram-ios/NexusBridge/source-manifest.json).

Снятие предыдущего auth пути и удаление legacy credential/code допускается
только после завершённого перехода и rollback/recovery приёмки. Этот worklist
не сокращает остальные R3–R14 server/migration задачи и не объявляет весь
мессенджер независимым или подключённым.
