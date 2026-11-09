# Хранилище незавершённого входа — платформенный исполнитель

Это собственный платформенный исполнитель в `nexus-migration/server-auth`.
Он не подключён к приложению, текущему auth driver или Keychain entitlement.
Основные synthetic проверки не вызывают Keychain/HTTP и не открывают app-group
или пользовательские хранилища. Отдельная OS-проверка 9 ноября использовала
настоящий Simulator Keychain в новой выделенной группе; см.
[PENDING_KEYCHAIN_OS_VERIFICATION_RU.md](PENDING_KEYCHAIN_OS_VERIFICATION_RU.md). Проверенный private prototype перенесён без изменения Swift executor
и synthetic tests; активация интерфейса и account adoption остаются отдельно.

## Согласованный контракт с own Rust authority

Scope состоит из фиксированных server `https://api.nexus-corp.ru/api`, contract
`nexus-native-backend-delta/1`, namespace `chat.nexus.pending-auth.v1` и исходного
случайного persistent flow ID из 16 байт. Flow ID не превращается в account UUID.
Новый descriptor берётся только из Rust PersistPending effect:

- expectedRevision и следующая revision: UInt64 без преобразования через Double;
- writeID: 64 lowercase hex, вычисленный Rust для exact record;
- writer: owner из 32 байт, generation и writeSequence UInt64;
- terminalCancelled: только Rust-derived `PendingResume::Cancelled`;
- непрозрачные Rust bytes: от 1 байта до 128 KiB.

Swift не декодирует email, OTP, token pair, auth state или HTTP body. Metadata
платформенного envelope не является доказательством авторизации или отмены.
Rust должен принять actual readback через
`pending_readback_committed(writer, write_id, actual_bytes)`. Только одноразовый
core effect после этого ACK разрешает следующий HTTP/UI transition. Повтор
platform receipt сам по себе не должен повторить запрос.

## CAS и неизвестный исход записи

Используются существующие `NexusVaultBacking` и `NexusVaultExclusion` interfaces.
Вся read/compare/store/readback последовательность выполняется синхронно под
одним общим exclusion без await. Все cooperating writers должны использовать
одинаковый lock. Повтор разрешён для exact descriptor/payload, а не просто
совпавшей revision. Другой writer при той же generation, меньшая generation,
нерастущий writeSequence и неправильная expectedRevision отклоняются.
Смена owner требует более новой generation. Терминальный flow не открывается
новым successor; его tombstone не удаляется.

Платформенный canonical envelope включает scope, metadata, checksum непрозрачных
bytes, current record и optional cancellation journal/settling candidate.
Canonical re-encode отвергает duplicate/unknown fields и альтернативные числовые
представления. Corrupt, unavailable и missing не смешиваются. Повреждённое
содержимое не заменяется новым initial write как пустая запись.

Ограничение всего envelope — 384 KiB: два максимальных payload с base64 expansion
и ограниченной metadata проверяются до вызова backing.store. Проверяется также
каждый payload ≤128 KiB. Проверены UInt64 значения выше 2^53 и около UInt64.max.

Validation/read/lock/conflict до store возвращают definite pre-write error.
После вызова store любая ошибка или недостоверный readback означают
writeOutcomeUnknown, кроме точного чтения ожидаемого whole envelope. Искусственный
backing-отказ «до store» также трактуется как unknown: общий interface не доказывает,
что ОС не приняла запись. Ошибка никогда не разрешает replay OTP/profile/refresh.

Executor хранит для каждого flow unknown latch с exact operation, previous и next
opaque envelope. Пока latch установлен, обычный load, новый write, новая cancel
operation и другой intent не проходят. Допустимы:

1. `reconcile(scope)`: только чтение exact next; older/foreign/corrupt/unavailable
   bytes не снимают latch;
2. повтор exact operation: если next уже прочитан, новый store не нужен; если
   по-прежнему exact previous, возможен повтор той же записи; любой другой record
   оставляет unknown и не перезаписывается.

Latch защищает живой executor. После crash доверять памяти старого executor
нельзя: новый executor получает фактическую secure запись, а Rust классифицирует
её marker/recovery state. Сам platform load не выпускает HTTP. Полностью доказать
порядок завершения securityd IPC после смерти writer этот прототип не может.

## Отмена и settlement

`beginCancellation(scope, intentID, settlingWrite?)` сохраняет intent и exact
optional уже выданную Rust запись в одном envelope. Нельзя создавать пустой
journal без current record или восстанавливаемого candidate. Изменение intent
или candidate при повторе запрещено. Journal до initial CAS сохраняет полный
candidate, чтобы после потери памяти flow не потерять принятые credentials.

`load` с journal всегда возвращает `cancellationRecovery`, даже если current
record внешне обычный. Это не обычный session restore. До settlement запись
Rust-owned tombstone блокируется. Допускается только exact settling write, а
его receipt сохраняет cancellationIntent. Driver обязан направить его в
cancelled branch Rust, которая выдаёт tombstone вместо удержанного HTTP/UI.

Если предыдущий store имеет unknown outcome, сначала разрешается exact platform
write/readback без core ACK. Затем driver сохраняет cancellation intent. Только
после durable intent допустим Rust settlement ACK. Нельзя вставлять между ними
обычный Rust ACK или показывать завершённую отмену. При невозможности разрешить
unknown операция остаётся незавершённой; ложного terminal success нет.

Для совершенно пустого flow предусмотрен отдельный `beginEmptyCancellation`.
Он принимает только Rust-generated initial Cancelled descriptor с expectedRevision
0/revision 1 и intentID. Только действительно missing envelope допускает atomic
запись current=tombstone+journal; unavailable/corrupt и любой чужой существующий
record отклоняются. Fake safe state не создаётся. Отдельный operation kind не
позволяет разрешить unknown другим методом с тем же intent. Exact повтор текущей
либо уже завершённой отмены идемпотентен. После crash load всё равно сообщает
cancellationRecovery до core ACK/restore и finish; запись одного receipt не
означает разрешения показать terminal UI.

После readback tombstone Rust выдаёт terminal Cancelled. Лишь затем вызывается
`finishCancellation` с exact intentID/writeID. Journal удаляется из envelope,
но tombstone и completed intent ID остаются. Неподходящий повтор finish не
принимается, даже после завершения. Отмена не удаляет account credentials,
локальную историю, черновики или медиа и не означает серверный logout.

## Изолированный backing и lock

`NexusPendingKeychainBacking` имеет новый фиксированный service
`chat.nexus.rust-pending-auth.v1`, explicit access group, synchronizable=false,
AfterFirstUnlockThisDeviceOnly; macOS использует Data Protection Keychain.
Конструктор инертен. Synthetic suites не используют его методы; отдельный
Simulator fixture проверил их с тремя новыми синтетическими flow ID.
Ключ имеет prefix `pending-auth-v1:` и digest namespace/server/contract/flow ID;
это также невалидный ключ для существующего account-only backing. Нет purge,
migration, wildcard service query, SecItemDelete или обращения к старым сервисам.

Переиспользуется существующий `NexusVaultFileExclusion` без изменения его кода.
Проверки создают свежий temp directory, проверяют общий lock между двумя executor,
а отдельный существующий VaultLockChecks повторно доказывает busy/release/смерть
holder между процессами и отказ unsafe файлов. Это host OS proof для temp fixture,
не iOS Keychain/app-group приёмка. Иные процессы без общего advisory lock не
являются поддерживаемыми writers.

## Воспроизводимые проверки

```sh
python3 nexus-migration/server-auth/run.py --pending-vault-checks --ios-typecheck
python3 nexus-migration/server-auth/run.py --vault-locks
```

На 2026-11-06: девять synthetic suites PASS; reused host process-lock checks PASS;
Swift 6 strict concurrency + warnings-as-errors для host, iOS17 device и simulator
PASS. Проводились только
fake backing операции, чистые Swift compile/typecheck и lock в новом tempdir.

Покрыты scope isolation, readback/retry, stale writer и wide integers, definite
pre-write failures, неизвестный store/readback и закрытый latch, concurrent CAS,
cancel до initial CAS, atomic empty-flow cancellation, потеря reply journal/finish, восстановление candidate,
блокировка чужих/ранних writes, terminal flow, corruption/cross-scope/duplicate
metadata, whole-envelope limits и redacted descriptions.

Отдельный `--durable-probe --library /absolute/path/libnexus_core_ffi.a` уже
проверяет actual Swift→C→Rust с этим executor и fake backing. На 2026-11-06 он
прошёл с host archive SHA-256
`18bc45b4e01c4737dd8554a9c70d86c43612fed2317963a64b524bb6b145b4c1`.
В нём bytes и descriptor создаёт настоящий Rust, Swift сохраняет opaque запись
и возвращает actual fake-backing readback, который проверяет Rust authority.
Проверены leading-zero OTP, duplicate/wrong ACK, принятие identity только после
checkpoint, accepted-token restart с новым owner, старый callback до clock,
marker recovery без replay, конкурирующие CAS, неизвестный store/readback,
settlement отмены, initial tombstone и закрытый account-adoption gate.
HTTP callback проверен через URLProtocol, перехватывающий все запросы; внешнего
HTTP нет. Новый `NexusPendingAuthWire` проверяет flow/generation/kind context;
окончательная привязка к конкретному instance owner остаётся в exact Rust ACK.

Это не Rust→FFI→Swift→Keychain integration. В девяти standalone Swift suites
opaque bytes синтетические; combined probe использует Rust bytes, но всё ещё
fake backing. Принятый сервером
ответ, который ОС не успела сохранить до crash, восстановить из ничего нельзя.
Write-ahead marker запрещает replay, а восстановление требует новой аутентификации;
успех или полная сохранность такого ещё не записанного ответа не заявляются.

Перед activation нужны iOS secure store/entitlements и crash tests,
доказательство one-shot ACK у application driver, безопасный
account adoption journal, cleanup flow inventory и end-to-end cancel/restart.
Текущая native реализация и UI не изменены; новый executor не активирован в приложении.
