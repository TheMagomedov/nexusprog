# DurableAuthFlow: собственная authority и отдельный ABI

Дата: **2026-11-06**, проверка восстановления дополнена **2026-11-09**. Срез реализован после checkpoint P15 `27e46ff`.
Он добавляет собственную Rust authority и отдельные вызовы ABI. Native composition
root и экраны на неё ещё не переключены. Серверные операции и Keychain в этих
проверках не исполняются. Account adoption остаётся отдельным обязательным gate.

## Источники и сохранение прежнего пути

- [DurableAuthFlow](../../nexus-core/src/server/durable_flow.rs) владеет одним
  AuthFlow; наружу нельзя получить его handle или вызвать credentials_committed.
- [Pending codec](../../nexus-core/src/server/pending_flow/mod.rs) **перемещён**
  из test-only каталога, без второй реализации. Его 14 тестов находятся рядом.
- [AuthFlow hooks](../../nexus-core/src/server/auth.rs) дают crate-private typed
  snapshot/restore/owner/pending. Серверный decoder и прежние transitions сохранены.
- [Отдельный FFI adapter](../../nexus-core-ffi/src/server_durable_auth.rs) использует
  существующий caller-buffer C ABI и отдельную registry map. Старые auth flow и
  session commands сохраняют свою семантику. Cross-kind handles не совместимы.
- [31 wrapper tests](../../nexus-core/src/server/durable_flow/tests.rs) и
  [FFI tests](../../nexus-core-ffi/src/tests.rs) проверяют реальные transitions.

Новых dependencies, C exports, сетевого I/O и операций со старым credential
service нет. Общий лимит handles учитывает новый map. Ошибки возвращают static
codes; email, OTP, credentials и profile не попадают в Debug/error diagnostics.

## Exact persistence gate

Любой новый HTTP request удерживается внутри wrapper. Наружу сначала выходит
PersistPending с Rust-authored opaque bytes. После exact owned readback он
выпускает Request **ровно один раз**. ACK проверяет writer, write_id и сами bytes
через PendingWrite::verify_committed. Совпавших revision/state недостаточно.
Повтор ACK даёт AlreadyConsumed/StaleReceipt, второй HTTP не возникает.

Checkpoint нужен также после принятого ответа: challenge перед UI, temporary
credential перед формой профиля, token pair перед GET, error/cooldown перед
failure UI, подтверждённая identity перед AdoptionRequired. Если новый token
response принят, но GET закрыт прежним read cooldown, токены всё равно сохраняются.

DefinitelyNotWritten означает отказ до OS write конкретной попытки;
OutcomeUnknown означает неопределённый исход. Оба сохраняют exact held write.
Поздний definite отказ retry не понижает уже возникший Unknown. Повтор разрешён
только для той же CAS/readback операции, не для OTP/profile/refresh HTTP.

Если сервер принял mutation, а ОС ещё не сохранила новый credential response,
crash может потерять этот ещё не записанный ответ. Marker запрещает replay;
codec не восстанавливает отсутствующие bytes и не обещает такую persistence.

## Restore, retry, ownership и clock

Persistent flow_id — отдельные 16 случайных байт, не provisional account UUID.
Каждый новый executor получает свежий instance nonce, более новую generation и
trusted same-boot clock. Само persisted boot_id не является доказательством.
Unproven deadlines дают Hold/RecoveryOnly; expired temp остаётся в secure record.
Loader должен различать Missing, Unavailable и Corrupt до создания нового flow.

Проверка 9 ноября обнаружила и исправила потерю известного enrollment deadline
при fresh-owner claim. Теперь полный deadline сохраняется при повторном restart,
а `complete_profile` после срока отклоняется до ticket/marker/HTTP. Пять новых
регрессий покрывают этот случай, отправку до срока, другой boot/регресс часов и
прежний `expiry=None`. Текущий сетевой decoder по-прежнему не выдумывает срок,
отсутствующий в контракте. Всего 113 server tests; fresh host Swift→C→Rust probes
прошли с archive SHA `9394c46a22164c9f2934242d15f6aa50b4c3f4ce1133ad8bb34501c6eb239000`.
Это проверка нового собственного ядра, не переключение native UI.

Safe Code/Profile/AcceptedTokens после restore требуют fresh-owner claim CAS.
До его readback нет HTTP/UI-success. AcceptedTokens затем требуют явного GET.
Старые request tickets и receipts не подходят новому owner. Повтор owner nonce
при restore отвергается даже с большей generation.

MutationPending восстанавливается только как RecoveryOnly, без claim и смены
request owner. Unknown callback сохраняет marker с secure previous payload и
обновлёнными gates. Новый код не отправляется автоматически. Retention/catalog
и explicit recovery replacement — будущая операция; создать новый flow ради
обхода cooldown не является разрешённым driver поведением.

GET `/users/me` может быть явно повторён: transport_unknown сохраняет accepted
tokens и gates, checkpoint ACK выдаёт ReadRetryAvailable. Новый GET получает
новый ticket. Мутации из потерянного ответа автоматически не повторяются.

Автоматический bounded refresh после 401 также уважает retained refresh gate.
Marker сохраняется, а при закрытом gate ACK выдаёт AwaitingRequestCooldown.
После истечения deadline resume_deferred_request consumes held request один раз.
Unknown hold не истекает от большого now. Crash в deferred состоянии оставляет
marker RecoveryOnly, даже если HTTP ещё не успел уйти.

## Отмена и adoption

request_cancel блокирует новые эффекты, но сам in-memory вызов не является
подтверждением durable OS intent. Platform сначала сохраняет cancellation journal.
Если старый write ещё может завершиться, возвращается SettlementRequired с его
exact candidate. Old readback выпускает **только tombstone successor**, не HTTP/UI.
Terminal Cancelled возникает только после exact tombstone readback. Late network
callbacks отклоняются до изменения clock/state. Local cancel не означает remote
logout и не удаляет account credentials, историю, черновики либо вложения.

При unknown old OS write driver сначала разрешает exact platform write/readback
**без Rust ACK**, затем сохраняет cancellation intent. После этого вызывает
request_cancel и передаёт old ACK в cancellation branch. После tombstone readback
Rust возвращает Cancelled; только затем можно завершить platform journal.

Empty flow имеет отдельный согласованный путь: Rust initial Cancelled descriptor
expected0/revision1 → platform beginEmptyCancellation атомарно сохраняет intent
и tombstone только при Missing → exact Rust ACK → Cancelled → finish journal.
Нельзя считать Corrupt/Unavailable пустым хранилищем или очищать journal из-за nil.

После `/users/me` identity checkpoint возвращает AdoptionRequired с настоящим
account_id и exact credentials ticket. Это **не Authenticated**. Profile getter
доступен только для этого exact candidate; account-vault commit обхода нет.
Нужны будущие adoption journal, credential write/readback, terminal pending state,
account catalog и active-pointer settlement. До них новый runtime не активируется.

## ABI contract

Каждый запрос использует существующий envelope:
`{"version":1,"command":{...}}`. Successful dispatch возвращает
`{"version":1,"ok":true,"result":...}`; parsing/handle errors — прежний `ok:false`.

Новые operations:

| op | Дополнительные поля |
|---|---|
| server_auth_durable_open | flow_id[16], nonce[16], generation, boot_id[16], now_ms |
| server_auth_durable_restore | те же поля + expected_revision, vault_bytes[UInt8] |
| server_auth_durable_call | session, action |
| server_auth_durable_close | session |

Open/restore result: session, state, effect, failure. Call result: state, effect,
failure. Неуспешный open/restore не создаёт handle. Close только отсоединяет
память; это не cancel, credential deletion или account logout.

State содержит только stage, revision, recovery_reason и pending_write_failure.
Статусы: idle, awaiting_code, awaiting_profile, loading_current_user,
needs_new_code, awaiting_pending_write, request_in_flight, deferred_request,
recovery_only, adoption_required, cancellation_settlement, cancelled.
Внутренние active auth stage codes сохранены; wrapper не имеет authenticated
completion API. Не делать UI authenticated только по условию `failure == null`.

PersistPending/SettlementRequired имеют форму `{kind,write}`. Write содержит
server, contract, namespace, flow_id, expected_revision, revision,
writer{owner[32],generation,write_sequence}, write_id, terminal_cancelled,
bytes[UInt8]≤128KiB. terminal_cancelled вычисляется только из Rust record state.
Swift не должен задавать его по намерению пользователя или разбирать auth content.

Actions:

- read, pending_write, retry_pending_write;
- pending_write_failed{writer,write_id,outcome}, где outcome —
  definitely_not_written либо outcome_unknown;
- pending_readback_committed{writer,write_id,committed_bytes};
- send_code{email,mode,now_ms}; verify_code{code,device_name?,device_type?,now_ms};
- complete_profile{username,display_name,avatar_url?,device_name?,device_type?,now_ms};
- receive{ticket,status,body,retry_after,received_unix_ms?,now_ms};
- transport_unknown{ticket,now_ms}; retry_current_user{now_ms};
- resume_deferred_request{now_ms}; request_cancel{now_ms};
- profile_capture{credentials_ticket}.

Mode, request ticket, HTTP request effect и sanitized profile capture используют
прежние own serializers. OTP остаётся строкой, leading zeros не теряются.
Все action shapes строгие: missing обязательные поля, unknown fields и numeric
OTP отвергаются без consumption pending write. `committed_bytes` обязательны.

Effect Failure после checkpoint имеет `{kind:"failure",failure:{...}}` при
result.failure=null: сама durable операция завершилась, но подтверждённый auth
переход содержит failure. result.failure описывает отказ текущего вызова.
Driver обязан различать эти случаи. AdoptionRequired содержит только
credentials_ticket/account_id; secret-bearing effects предназначены исключительно
для HTTP/secure-vault executor и никогда для Observable UI state или логов.

## Проверки и оставшиеся gates

Production source после promotion: **113 server tests PASS**, весь core
`--all-targets` regression PASS (включая storage/history/queue), core all-target
Clippy и оба cargo fmt --check PASS. FFI: **28 tests PASS**, all-target Clippy PASS. Старые 21 FFI scenarios
сохранились, добавлены 7 новых. Private wrapper ранее независимо проверен на тех
же transitions без блокирующих замечаний. Empty action serde schema дополнительно
исправлена: лишние поля теперь отвергаются также в read/pending_write/retry.

```sh
cargo test --offline --manifest-path nexus-core/Cargo.toml --lib server::
cargo clippy --offline --manifest-path nexus-core/Cargo.toml --all-targets -- -D warnings
cargo test --offline --manifest-path nexus-core-ffi/Cargo.toml --lib
cargo clippy --offline --manifest-path nexus-core-ffi/Cargo.toml --all-targets -- -D warnings
```

Подтверждены one-shot ACK, cross-handle/owner isolation, safe restore claim,
marker-only recovery, opaque bytes/account absence, strict malformed inputs,
unknown-write retention, cancellation settlement, cooldown persistence и запрет
credential commit через новый handle. Общие registry limits учитывают этот handle.

**Actual Swift→C→Rust→fake-vault probe PASS** с заново собранным host archive
`nexus-core-ffi/target/apple-feed/aarch64-apple-darwin/libnexus_core_ffi.a`, SHA256
`18bc45b4e01c4737dd8554a9c70d86c43612fed2317963a64b524bb6b145b4c1`.
Архив получен штатным `prepare_rust_feed.py --platform host` после source boundary
P16. Проверка [PendingAuthProbe](PendingAuthProbe.swift) исполняет настоящий C ABI
и Rust transitions, а хранилище и HTTP response предоставляет synthetic fixture.
Все URL перехвачены URLProtocol; реальных HTTP/Keychain операций нет.

```sh
python3 nexus-migration/server-auth/run.py --durable-probe \
  --library nexus-core-ffi/target/apple-feed/aarch64-apple-darwin/libnexus_core_ffi.a
```

Подтверждены typed descriptor с UInt64 выше 2^53, leading-zero OTP, обязательный
write-ahead/readback, отсутствие повторного HTTP после duplicate ACK, восстановление
accepted tokens под новым owner через claim CAS, запрет replay marker, два
конкурирующих writer, unknown write/readback, cancellation settlement и атомарная
отмена пустого flow. Проверены strict wire rejects, доступ к profile только после
identity checkpoint и сохранённый AdoptionRequired gate. Отдельный сценарий проводит
network-unknown через настоящий HTTP executor, Swift callback и Rust и подтверждает
RecoveryOnly без повторного OTP. Независимое чтение Swift decoder/actor/probe не
обнаружило блокирующих замечаний. Это проверка совместного ABI с fake backing, а
не доказательство device Keychain или активного пользовательского входа.

Следующие обязательные gates: подключение pending executor и shared locks к driver,
actual device Keychain/entitlements и crash recovery, durable cancel intent restore,
account adoption/catalog, legacy import, trusted clock/nonce factory, driver
single-owner enforcement, profile cache/UI mapping и текущий AuthStore route parity.
Эти изменения не являются полной серверной интеграцией или release readiness.
