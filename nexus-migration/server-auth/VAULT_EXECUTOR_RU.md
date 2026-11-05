# Изолированный credential vault: исполнение и оставшаяся приёмка

Реализация — `NexusAuthVault.swift`, synthetic checks — `VaultChecks.swift`,
отдельная host OS проверка lock — `VaultLockChecks.swift`.
Swift 6 strict concurrency / warnings-as-errors compile и семь групп сценариев
прошли. Тесты используют исключительно собственные in-memory backing и mutex.
**Реальные Keychain, native-приложение, пользовательские данные и сеть
не вызывались.** Отдельный host-тест действительно вызвал production Darwin
file lock в свежем временном каталоге: независимые процессы проверили busy,
release, освобождение после завершения holder и отказ symlink/hardlink/directory/
FIFO/небезопасных прав. Это не доказательство iOS Keychain/app-group интеграции.

## Что сохраняется и где

`NexusVaultWrite` создаётся только из собственного Rust `persist_vault` effect:
account UUID, expected revision, новая revision, state, write ID и opaque bytes.
Swift не разбирает access/refresh token и не пересобирает Rust record. Байты
должны возвращаться в Rust как `committed_bytes` после фактического readback.

Платформа оборачивает opaque record в собственный bounded versioned envelope:
server/account, revision/state/write ID, checksum payload и sign-out intent.
Если есть pending Rust write, journal также сохраняет его exact opaque candidate:
после crash это позволяет завершить initial CAS даже при потере login flow в памяти.
Keychain record содержит envelope целиком, поэтому запись credential и journal
не разделяется между двумя неатомарными item-операциями. Envelope ограничен
256 KiB, Rust payload — 128 KiB. Схема, account/server, checksum и canonical
encoding проверяются до CAS. Повреждение, неизвестные/дублирующиеся поля,
неподходящий account и Keychain-ошибка не превращаются в «записи нет».

Production backing использует только новый фиксированный service
`chat.nexus.rust-auth.vault.v1`, generic password, явно переданный access group,
`kSecAttrSynchronizable = false` и
`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. На macOS указан Data
Protection Keychain. API не ищет, не мигрирует и не удаляет предыдущие credentials.
В account Keychain item находится digest server+UUID, а не email или токен.

## Сериализация CAS

`NexusAuthVault` выполняет load/compare/write/readback внутри одного exclusion.
`NexusVaultFileExclusion` открывает фиксированный `nexus-rust-auth-v1.lock` в
переданном общем контейнере и берёт nonblocking exclusive Darwin `flock`.
Открытие неблокирующее, чтобы проверка FIFO не зависала до fstat.
Файл должен быть regular, принадлежать текущему UID, иметь один hardlink и
права только владельца; symlink не открывается. Lock file нельзя удалять или
заменять. Ожидание занятости возвращает `lockBusy`; вызовы надо исполнять вне
главного потока, без await внутри критической секции.

Все разрешённые app/extensions обязаны использовать один Keychain service,
access group и тот же app-group container/lock path. `flock` advisory:
сторонний writer, который его не берёт, не защищён. `SecItemUpdate` сам по себе
не является compare-and-swap. Если общей конфигурации/entitlements нет,
многопроцессную запись включать нельзя; extension остаётся без writer-права.

Успех CAS подтверждается actual readback. Если write мог пройти, но reply
потерялся, executor проверяет точное равенство всего собственного envelope.
Повтор допускается для того же write ID **и** payload. Чужой writer того же
аккаунта в той же revision получает conflict. Rust дополнительно проверяет
mandatory `write_ticket`/`write_id` и content binding через production readback
ACK; Swift-совпадение metadata не заменяет эту проверку.

Host-проверка двух независимых fixture-процессов доказала basic Darwin lock
поведение и освобождение после смерти владельца в пределах этого сценария.
До live нужны процессы с реальными iOS app-group entitlements и Keychain group,
kill-before/after SecItem IPC/commit/readback, inaccessible
Keychain, app suspension и рестарт устройства. В частности, надо проверить
границу смерти процесса с ещё выполняющейся операцией securityd; файловый
advisory lock сам по себе не доказывает порядок завершения внешнего IPC.

## Driver: нормальный commit

1. Получить Rust `persist_vault` и создать `NexusVaultWrite` из его полей.
2. Вызвать `vault.commit(write)` на выделенном executor.
3. Проверить `receipt.signOutIntent`. Если intent есть, сначала перевести
   Rust session в `begin_local_revoke`; нельзя применять обычную аутентификацию
   или выдавать refresh HTTP из старого callback.
4. Вернуть `receipt.record.bytes` в Rust
   `credentials_vault_readback_committed` / `vault_readback_committed`
   через обязательное FFI поле `committed_bytes`.
5. Только Rust effect после этого ACK разрешает следующий HTTP или публикацию
   authenticated state. Возвращённый receipt не является сам по себе auth state.

При `writeOutcomeUnknown` сохраняется pending Rust write. Выполняется повтор
того же write/readback; нельзя заново вызывать OTP, profile или refresh.
`load` восстанавливает record вместе с явно заданным ожидаемым account/revision;
Rust подтверждает свой namespace, schema, identity и state до показа аккаунта.

## Driver: explicit local sign-out

1. Определить immutable account scope и текущий pending Rust vault write,
   если он уже был выдан. Сформировать unique intent UUID.
2. Вызвать `beginSignOut(scope, intentID, settlingWrite)`. Только его durable
   readback означает, что намерение выхода сохранено. Отсутствие и credential,
   и owned settling write отвергается до записи: создавать journal без пути
   завершения нельзя. Ошибка/unknown требует
   reconciliation того же intent; нельзя сообщать завершённый выход.
3. Intent допускает завершение только одного заранее известного write ID;
   произвольные Ready/RotationPending writes блокируются. Если CAS успел
   завершиться раньше journal, exact record также принимается для settlement.
4. Вызвать Rust `begin_local_revoke`; pending CAS завершить тем же write и
   actual readback. Rust выдаст Revoked successor вместо HTTP/Ready.
5. Commit Revoked record, передать его readback в Rust; после terminal ACK
   вызвать `finishSignOut(scope, intentID, revokedWriteID)`.

Journal сохраняется при каждом intermediate CAS. При crash `load` возвращает
`signOutRecovery`, даже если opaque record пока Ready: этот record нельзя
использовать для обычного восстановления или публикации access token. Driver
получает также optional `recoveryWrite` из journal. Если его CAS ещё не
выполнен, driver сначала завершает именно эту запись, сохраняя journal. Если
credential уже равен этому write, повторная запись не нужна. Если record уже
Revoked, driver завершает journal по его identity. Другие revision/content
расхождения требуют reconciliation, а не слепого replay. Затем driver
восстанавливает Rust исключительно для завершения revocation и делает это до
открытия UI/сети аккаунта. Revoked record не удаляется, revision не обнуляется.
При pending login без сохранённого record journal возможен только с exact
settling write; просто отсутствующий аккаунт не создаёт невосстановимый journal.

Это локальная ревокация. Серверный `POST /users/logout`, push/device cleanup и
удаление аккаунта требуют отдельных действий. Закрытие обычного handle/detach
не должно неожиданно инициировать sign-out или удалять локальные сообщения.

## Проверенные synthetic сценарии

- Exact opaque readback; идемпотентный retry; другой account; другой write ID
  или payload в той же revision не может получить чужой receipt.
- Отказ до записи, потерянный ответ после записи, временно недоступный readback,
  retry после создания нового executor; storage lock error не считается empty.
- Два concurrent executor с общим exclusion: ровно один CAS-победитель.
- Durable journal до pending CAS, разрешённый settlement, рестарт до/после
  settlement, блокировка других credentials, завершение только после tombstone.
- Ready CAS уже завершился до journal; journal reply потерян; exact retry
  сохраняет sign-out recovery и не публикует обычный Ready load.
- Отмена login до initial CAS: journal без текущего credential сохраняет
  pending candidate; новый executor восстанавливает точную запись и завершает
  revoked successor. Empty+nil pending и чужой scope отвергаются до записи.
- Empty/oversized/corrupt envelope, повреждение account/server/checksum,
  duplicate fields: fail closed, без overwrite как отсутствующей записи.

Семь групп проверяют платформенный алгоритм с fake backing. Отдельный OS lock
probe использует только собственные subprocesses и fresh temporary directory,
каждое ожидание ограничено 5 секундами; orphan child имеет 15-секундный watchdog.
Полноценный Rust→FFI→
actor→vault→readback сценарий и реальная защищённая OS persistence — отдельные
ступени. Нативные UI/entitlements и прежнее хранилище этим срезом не менялись.

## Проверенные SDK объявления

Использованы локальные primary SDK headers установленного Xcode:
`Security.framework/Headers/SecItem.h` (device-only accessibility, access group,
synchronizable и SecItem APIs) и `usr/include/sys/fcntl.h` (`flock`, `LOCK_EX`,
`LOCK_NB`). Для проверки исходников не создавались реальные Keychain items.
