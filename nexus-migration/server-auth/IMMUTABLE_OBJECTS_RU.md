# Неизменяемые объекты авторизации: Swift platform adapter

`NexusImmutableAuthObjects.swift` реализует add/read для собственного Rust SQLite auth-head executor. Кандидат v3 SHA256 `d23407b86a554bd4ceefb043983833b44e6918a7363201ceda417e790717a1d1` прошёл host synthetic checks, strict iOS typecheck и ограниченную проверку реального Keychain в отдельном Simulator. Это не аппаратная или полная Rust-driver квалификация. Он не подключён к native app, FFI registry, активному входу, account switch или HTTP routing. Конструктор системного backing инертен; реальные OS-вызовы происходят только при add/read.

## Exact object и runtime metadata

Service строго `chat.nexus.auth-objects.v1`. Rust передаёт готовый `authobj-v1:<64 lowercase hex>` selector, SHA256 и длину. Swift не повторяет key derivation и не оборачивает payload в JSON: raw bytes 1…524288. Доверенный driver передаёт exact access group; валидная строка сама по себе не доказывает entitlement.

Add использует `AfterFirstUnlockThisDeviceOnly` и nonsynchronizable=false. Read запрашивает exact generic-password service/group/account/nonsync, matchLimitOne, одновременно attributes + data. Проверяются реальные service, account, group, accessibility `cku`, nonsync, bounds и bytes/hash/length. Accessibility намеренно не является lookup filter: item с неправильной защитой должен отклоняться, а не изображать Missing. На macOS используется Data Protection Keychain. Нет update/upsert/delete/enumeration/wildcard или fallback на прежние services.

Реальный Security ответ для nonsync был integral CFNumber (`NSNumber.objCType == q`, значение 0), а не CFBoolean. Поэтому decoder принимает CFBoolean либо lossless **целый** CFNumber 0/1. Значение 1 означает sync=true и отвергается exact nonsync проверкой. Floating-point 0.0/1.0, NaN/inf, строки, отсутствующие атрибуты и иные числа не преобразуются в безопасное значение по умолчанию.

После add success, duplicate или потерянного/error reply всегда нужен actual readback. Duplicate с другими bytes или неверными metadata не даёт успешного результата и не чинится перезаписью. Missing/unreadable/invalid metadata после начатого add дают `writeOutcomeUnknown`; самостоятельное чтение invalid metadata бросает objectMismatch либо malformedReadback. Нет внутренних retry loops. Отсутствующий объект, на который ссылается current head, должен блокировать recovery, а не превращаться в пустой аккаунт.

Readback не является SQLite HeadCommitReceipt, успешным login или разрешением HTTP/UI. Только Rust transaction authority проверяет operation/current guards и публикует head. Late immutable add может оставить orphan; он не возвращает отменённый head. GC и crypto-erasure этим этапом не реализованы. Будущий driver выполняет синхронные OS-методы off-main и вне SQLite transaction; Data-copy не гарантирует memory zeroization. Диагностические description/debugDescription скрывают payload, selector и hash.

## Воспроизводимые проверки без Keychain

```sh
python3 nexus-migration/server-auth/run.py --immutable-object-checks --ios-typecheck
```

Swift 6, complete concurrency, warnings-as-errors; host macOS 14+. Проверочный executable создаёт только injected FakeSecurity. iOS 17 device/simulator шаги — typecheck без install/launch. Normal `nexus-migration/swift-bridge/run.py` (включая `--apple-targets`) обязательно вызывает `--immutable-object-checks` после pending-vault checks. Существующий отдельный `--import-native` маршрут не изменён. Новый workflow не требуется.

**15 групп PASS:** Rust golden vector/exact query; invalid inputs до I/O; duplicate conflict; lost reply/retry boundaries; malformed/locked/corrupt read; delayed object-only completion; 1 byte/512 KiB; concurrent identical/conflicting adds; redaction/group isolation; 7 реальных metadata mismatch-вариантов, включая ck с теми же bytes; 12 missing/null и 8 wrong-type metadata-вариантов; actual decoder container/status; valid CFBoolean с benign OS attrs; actual integral q0 и запрещённые floating/non-flag значения; SDK distinction cku/ck. Отдельно 6 runner-routing групп и 9 pending-vault regression групп проверяют сохранение прежнего пути.

`fixtures/immutable-object-vector-v1.json` — исходный Rust-generated synthetic vector, SHA256 `9ae40b1853d038b1703a8c302b2baccc77a02d87351ed9bce227c7876f586a2f`. Runner сверяет его до и после компиляции. Значения совпадают с golden test Rust executor; единственный vector не заменяет его собственные scope/guard tests.

## Сохранённая последовательность OS evidence

Все реальные действия выполнял root только в отдельном iOS 26.5 Simulator / iPhone 17 Pro, bundle `com.nexuscorp.qa.authobjects.os.20261109`, group `5X26MR9G79.com.nexuscorp.qa.authobjects.os.20261109`, synthetic 20-byte golden. Никаких пользовательских credentials/server/delete/update/enumeration.

1. **v1:** app prepare PASS (PID 69157) → внешний validator FAIL из-за ошибочного ожидания `ck` вместо `cku` → отдельная read-only correction PASS → app resume/reconciler PASS (PID 91448). Original FAIL сохранён, prepare не повторялся. Итого 4 add (1 created/3 duplicate), 11 backing reads +3 audits, 0 unexpected Security errors. Это Data-only adapter SHA `dbc3120ba6d4edcdee06eeeeb58edc63637214b3c7fdb2300449217e2cd73789`, не OS-доказательство поздних версий. Private receipt `.local/auth-immutable-keychain-os-20261109/FINAL_OS_VERIFICATION_RECEIPT.json` SHA `a848901a376430cec9a652fd0c6b48ffce744e5697e60367de492a7c97941723`.
2. **v2:** mandatory attrs + strict CFBoolean candidate SHA `dbad21f0be5d6748d2020ed3a1a067105cb092cd966596badc730fa141c8c2c3` получил настоящий FAIL на первом чтении (PID 31152, run `e7f0130a-dff5-45c1-b534-3bf0a27a0147`), до любого add. В original `FAIL.json` SHA `8fdcea414e177d4a9982aedc57744371a7c10d672c59ab88432529c4095b3791` сохранены reads1/errors1/add0; три v1 receipt-файла неизменны. Нельзя выдавать synthetic PASS за его OS-квалификацию.
3. **Read-only diagnostic:** PID 34643, run `2769c5a7-427f-4efe-aca8-f74b904456c6`, 2 reads/0 writes. OSStatus0, exact scopes, cku, bytes/hash/20; sync CFNumber type22 / q / exact0, v2 malformedReadback. Private `shape.json` SHA `145c2ad4e3ea6aae07297b43e196ad458d960570af1a5992e7c01aae6b4de10e`. Три v1 +два v2 файла сохранены. Это наблюдение формы OS-ответа, не успех v2.
4. **v3 bounded OS PASS:** root выполнил run `80cb9256-796a-440c-a16e-3a6e3258bce8`, PID 43771, после чего процесс остановлен. Тот же v3 adapter прочитал existing 20-byte golden с реальными `cku`, exact service/group/account, nonsync и bytes/hash. Один новый отдельный synthetic объект намеренно создан с `ck`: normal read отвергнут как objectMismatch, duplicate put — как writeOutcomeUnknown; два audit подтвердили прежние bytes/ck без repair. Adapter: add 1 (только duplicate), reads 5 (2 success, 1 Missing, 2 metadata rejection), unexpected errors 0; отдельно fixture setup add 1 и attribute audits 3. Семь исходных v1/v2/shape receipt-файлов до/после побайтно совпадают. Golden и отрицательный synthetic объект сохранены; удаления нет.

   Private `validate-v3.json` SHA `fc6522e08bec8d6ccb309d9babd43af87fd59376b8bf5f23b9cb86eb0530fd84`, `result.json` SHA `58df074c972e5f8ef66fd2b56d9bf8a4498355283b16736e2103c4f2668000ea`. Проверочный bundle content SHA `2a2298f7916cbd641f4ff1428b4037277e30b59205f37c1ac34af820bf30f0d9`. Итоговая ведомость `.local/auth-immutable-v3-os-20261109/FINAL_OS_VERIFICATION_RECEIPT.json` SHA `b1cd9497218cbb8623cd20b8f2928b98836292ee6377186aa2404f96a4f189f3` связывает source/bundle, terminal receipts, exact counts и сохранённые ошибки. Повторная проверка этого terminal receipt выполнялась только pure validator, без OS-вызовов.

Simulator embedded XML/DER entitlement scope и пустой signature-entitlement dictionary различаются; это не hardware provisioning proof. Предыдущие неудачи остаются доказательствами в цепочке, а не заменяются новым чистым PASS.

## До подключения приложения

Остаются Swift→C→Rust descriptor/readback custody, registry owner/account fencing, единый SQLite publication driver, production filesystem/sidecars/store identity/backup rollback, hardware Data Protection/lock/reboot/extension, interruption/late IPC и existing-account settlement. Этот standalone adapter не переносит существующие credentials, не активирует account/UI и не заменяет старое рабочее хранилище.
