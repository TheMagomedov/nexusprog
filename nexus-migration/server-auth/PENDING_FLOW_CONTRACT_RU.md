# Pending auth: изолированный secure codec перед подключением

Обновлено: **2026-11-06**. Проверенный codec перемещён из test-only staging в
[server/pending_flow](../../nexus-core/src/server/pending_flow/mod.rs) вместе с
[его adversarial tests](../../nexus-core/src/server/pending_flow/tests.rs).
Собственная [DurableAuthFlow authority](../../nexus-core/src/server/durable_flow.rs)
использует этот единственный codec; отдельная реализация не дублируется.
Стандартные `mod` подключают источники без external-source attributes/include.
Production library экспортирует собственные модули и отдельный durable FFI handle,
но native composition root/UI на этот путь ещё не переключены. Точный контракт
persistence/effects и текущие ограничения: [DURABLE_FLOW_RU.md](DURABLE_FLOW_RU.md).

## Что хранится

Запись имеет version 1, фиксированные namespace `chat.nexus.pending-auth.v1`,
REST origin и contract ID; отдельный случайный persistent `flow_id`, revision,
writer owner/generation/write_sequence и exact write identity. Flow ID не
является серверным account UUID. Пока `/users/me` не подтвердил account,
отсутствующий `user_id` остаётся отсутствующим. Нет `pending-auth-*` account IDs.

Все bytes предназначены только для нового device-only secure namespace.
Codec не создаёт Keychain service, не пишет файлы и не обращается к сети.
JSON bytes могут содержать credentials и email; их нельзя отправлять в UI,
логи, обычный account cache или UserDefaults. Memory zeroization не заявляется.

Typed content различает:

- FreshChallenge: email/mode до подтверждённого challenge.
- Challenge: email/mode и optional expiry evidence. Поля OTP нет.
- Enrollment: temporary credential, optional настоящий server UUID и expiry.
- AcceptedTokens: token pair, optional expected UUID, refresh_attempted.
- MutationPending: exact HTTP ticket и безопасное предыдущее содержимое.
  Разрешены только send-code/fresh-challenge, verify-code/challenge,
  set-profile/enrollment и refresh/accepted-tokens с уже отмеченной попыткой.
- NeedsFreshCode: не содержащий credential контекст восстановления.
- Cancelled: tombstone без email, токенов и ожидаемого account.

Сохраняются отдельные retry gates всех пяти auth endpoints. Нельзя потерять
current-user hold или send-code cooldown при восстановлении другого состояния.
Record не содержит готового HTTP body, введённого OTP, arbitrary JSON либо
presentation profile. Старые credentials пользователя codec не удаляет.

После независимого review устранён воспроизводимый stack overflow прежней
recursive формы. `MutationPending.previous` теперь имеет отдельный
`PendingSafeContent` только с четырьмя безопасными вариантами; wire использует
такой же нерекурсивный `SafeContentWire`. Вложенный marker невозможно построить
через этот public тип. Conversion и Drop не обходят цепочки Box. Попытка
преобразовать marker в safe input возвращает InvalidInput. Nested/deep wire
отвергается bounded decoder, не создавая рекурсивный public/wire payload.

## Проверки записи и счётчиков

`PendingWrite::initial` создаёт revision 1 с expected revision 0.
`PendingRecord::successor` увеличивает revision без переполнения. У того же
writer в той же generation растёт write_sequence. При смене owner обязательна
более новая generation. HTTP sequence и write_sequence — разные счётчики:
одному HTTP запросу соответствуют как минимум marker write и result write.

Write identity — SHA-256 с собственным domain prefix от canonical записи,
включая flow, writer, revision, state и content. Это идентичность конкретной
записи для CAS/readback, **не MAC, подпись или замена защите Keychain**.
Два процесса с тем же flow/revision, но разными owner, получают разные receipts.
`verify_committed` принимает только exact собственные сохранённые bytes.

Decode ограничен 128 KiB, принимает только известную version/schema и canonical
own encoding. Duplicate/unknown keys, другое namespace/server/contract/flow,
неподходящая revision, повреждённая identity или невозможная state/request
пара отвергаются. Missing, Unavailable и Corrupt store — отдельные результаты;
повреждённая либо заблокированная запись не превращается в пустое хранилище.
Debug content/record/write/load/clock/flow identity скрывает значения.

Cancelled record не может стать активным successor в том же flow. Это правило
codec; durable cancellation acceptance и settlement in-flight OS writes ещё
предстоит реализовать отдельно.

## Время и restore classification

Отсутствующий expiry означает, что сервер не сообщил срок, а не бессрочную
валидность. Финальную валидность credential определяет сервер. Известный
monotonic deadline содержит observed time и boot identity. Его можно оценивать
только с `TrustedBootClock`, полученным **из доверенного platform источника**.
Скопировать boot identity/now из самой записи недостаточно.

Другой boot, отсутствие witness либо время раньше observed приводят к Unproven.
Для известного challenge/temp expiry это классификация reauthenticate; для
retry deadline это hold. Wall-clock fallback и искусственный default TTL не
используются. Доказанно истёкший temp token остаётся в secure bytes, но не
считается пригодным для продолжения. Codec не стирает его автоматически.

Restore MutationPending всегда даёт reauthenticate: ни старый OTP, ни temp
credential, ни rotating refresh не разрешается повторить автоматически.
Предыдущее содержимое marker сохраняется ради безопасного settlement, но
его наличие не делает mutation повторяемой. AcceptedTokens без marker дают
только классификацию identity-read; retry gates проверяются отдельно.

Классификация — описание сохранённого состояния, **не permission на HTTP**.
Constructors/successor ещё не являются state machine переходов: будущая own
authority обязана создавать их только после проверенного callback или
разрешённого явного действия. UI не должен выбирать произвольный PendingContent,
менять flow ID для обхода cooldown или сам подтверждать vault receipt.

## Authority и следующие integration gates

DurableAuthFlow реализует memory authority и exact readback gate; платформенные
проверки не равны activation действующего приложения. Остаются совместное
исполнение через ABI и следующие gates:

1. Новый pending-flow executor и namespace, serial/cross-process CAS, exact
   readback и различение definite pre-write failure / unknown write outcome.
   Никакого переноса или удаления legacy credentials на этом этапе.
2. Перед verify-code, set-profile и login refresh сохранить MutationPending и
   дождаться exact readback; только затем однократно исполнять HTTP. Неудачная
   запись до send означает, что HTTP не был отправлен. Marker после restart
   означает unknown result даже если процесс погиб до фактического send:
   доказательства неотправки после crash нет, повтор запрещён.
3. Подтверждённый challenge/temp/token response сначала сохранить в pending
   namespace. При ошибке записи удерживать принятый state в памяти, не выпускать
   следующий HTTP/UI-success и не повторять consumed auth mutation.
4. Restore создаёт свежий instance owner и увеличивает generation. Старые
   callbacks/OS receipts не относятся к новому owner; cooldown и gates не
   сбрасываются новым presentation экраном.
5. После `/users/me` нужен отдельный adoption journal: pending flow → exact
   account-vault write → account-vault readback → terminal pending record.
   Pending bytes нельзя удалять до подтверждения целевой записи. Account catalog
   и active pointer подключаются только после этой приёмки.
6. Cancel/sign-out требует durable intent до terminal UI completion и settlement
   уже запущенной записи. Сам Cancelled codec не закрывает гонку с OS write.

## Непреодолённый persistence gap

Если сервер уже принял mutation, ответ получен, но новая credential ещё не
сохранена в secure vault, аварийное завершение может потерять именно этот новый
ответ. Codec не способен восстановить bytes, которые ОС не закоммитила.
Сохранённый marker не позволит replay; требуется новая email-аутентификация
согласно принятому [auth recovery contract](../server-contracts-20261028/source/docs/IOS_AUTH_DELETION_RECOVERY_GAPS.md).
Это не обещание, что любой принятый HTTP ответ уже durable. Существующие account
data, drafts/history/outbox не должны удаляться вследствие такого recovery.

## Изолированные проверки

```sh
cargo test --offline --manifest-path nexus-core/Cargo.toml --lib server::pending_flow
cargo clippy --offline --manifest-path nexus-core/Cargo.toml --all-targets -- -D warnings
```

Сценарии покрывают secure roundtrip, отсутствие provisional IDs/OTP, markers,
expired temp retention, same-boot/unknown clock, все cooldown gates, независимые
writers, revision/owner fencing, Cancelled terminal state, Missing/Unavailable/
Corrupt, повреждённые/duplicate/unknown данные и redacted diagnostics.
Это проверка памяти/codec на synthetic credentials, не OS persistence proof
и не native runtime приёмка. Новая authority проверяется отдельно.

На 2026-11-06: **14 tests PASS**, staging-target Clippy с `-D warnings` — **PASS**.
Regression включает 100 000 отклонённых marker-to-safe conversions и hostile
wire с 4096 уровнями вложенности внутри лимита размера. Независимый read-only
review окончательного source SHA-256
`253e49a9534bba197939ae5a0e11a55391bfa7af5aa815e36fe6b32e1af91798`
завершён без блокирующих замечаний; reviewer отдельно повторил 14 tests и
staging Clippy — PASS. Это не доказательство durable commit или activation.

Исторически после source-boundary проверки test-only модуль был перенесён в стандартную
директорию `nexus-core/tests/pending_flow/`; убран только path attribute.
Итоговый source SHA-256:
`3a13d886ab891c5748619598ebb8318beaee190220bba6aad0692c038c1eefef`.
Tests SHA-256 остался
`28e00c67856985b6755ec22dfd6d49803acf4018c7c45864dcc320225db34742`;
standalone target SHA-256:
`b4320f91935dded5a6f72ef0c19a7185e31da90d3a7094fd9b395967e9b18392`.
На новом layout повторены 14 tests и focused Clippy — PASS.

После P15 checkpoint 27e46ff codec перемещён из указанного исторического
test-only layout в src/server/pending_flow. Старый standalone target удалён;
14 codec tests теперь входят в общий server suite, не дублируются. Добавлен
только crate-private typed content getter для owning authority.
