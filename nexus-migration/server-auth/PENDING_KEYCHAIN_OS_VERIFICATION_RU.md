# Pending auth: проверка настоящего Keychain в отдельном Simulator

Дата: **9 ноября 2026**. Результат: **PASS в описанных ниже пределах**.
Проверены неизменённые `NexusPendingKeychainBacking`, `NexusPendingAuthVault`
и файловое исключение через Security.framework отдельного iOS Simulator.
Это проверка системного хранилища, а не работающий вход в Nexus, account adoption
или приёмка физических устройств. Действующий исполнитель приложения не менялся.

## Изоляция и точный артефакт

Создан один новый iPhone 17 Pro Simulator с iOS 26.5:
`15A96701-C290-475D-8B32-624B8B963269`, имя
`Nexus Pending Auth Keychain QA 20261109`. Исходные приложения и другие QA devices
не изменялись. Перед установкой проверено отсутствие пользовательских приложений.

| Поле | Проверенное значение |
| --- | --- |
| Bundle | `com.nexuscorp.qa.pendingauth.20261106` |
| Единственная fixture access group | `5X26MR9G79.com.nexuscorp.qa.pendingauth.20261106` |
| Неизменённый production service | `chat.nexus.rust-pending-auth.v1` |
| Content SHA-256 установленного и исходного bundle | `3359600d4821f232380e711b295030c57468c2ed17f3346576ef255b4db41074` |
| Executable SHA-256 | `a0c9f2d11e8ecc8874bea5fb30db8e11f149d656d58926fb0af292bffbda2492` |
| `NexusAuthVault.swift` SHA-256 | `bb0f6f049a16603c1e267c0639f0adc6e63eec8957bc09d724b09dccdfe48ee9` |
| `NexusPendingAuthVault.swift` SHA-256 | `e87564c7885b41e216c0f72216f49abe5673911be2f11e292dd6f92f9855c656` |
| Fixture Swift SHA-256 | `009aa3c6530528a8beb9206ed50851013968dd841eeb881dcce76e971c67d060` |
| Build/inspection runner SHA-256 | `2077027c4a7bfa0f8d644c94abe5bc62f7ba07e28f36038fd2a0ca01a7808d3a` |
| Execution runner SHA-256 | `caa41f9c1da7b31b8f0bfdd9cc52d2a6e0ff9454cabda83c182d27c50d5f8834` |

Bundle содержит пять обычных файлов без symlink. Content SHA вычислен от
отсортированного JSON соответствий относительных путей и SHA каждого файла;
это не хэш только executable. Проверки `codesign --verify --strict --deep`
выполнены до и после fingerprint и для установленного приложения. Сборка —
Swift 6 strict concurrency, warnings-as-errors, arm64 Simulator, target iOS 17.

Три flow ID сгенерированы CSPRNG внутри fixture; каждый сначала проверен точным
lookup на Missing. Все запросы используют конкретные class/service/group/account
и nonsynchronizable scope. Никакого перечисления Keychain, чтения старых
credentials, переноса пользовательских данных, сети или удаления записей нет.
Синтетические payloads не выводятся в отчёт. Три fixture records сохранены
в выделенной группе для последующего разбора. После обеих фаз приложение
остановлено; отсутствие его launchctl service подтверждено отдельно.

## Что прошло через ОС

| Фаза | Проверки | Операции production backing |
| --- | --- | --- |
| install | Новый dedicated device; точная подпись, группа и полное содержимое установленного bundle совпадают | Keychain не вызывается |
| prepare | Три новых Missing; запись/readback; повтор той же записи без store; изменённый payload при прежней revision отвергнут без store; exact metadata; большой cancellation envelope; journal перед первым candidate commit | 15 чтений, 4 записи |
| resume | Новый процесс и executor; прежний small record byte-exact; большой envelope и candidate восстановлены; candidate точно записан с сохранением cancellation intent | 5 чтений, 1 запись |

Помимо 20 чтений backing, выполнен один **metadata-only** `SecItemCopyMatching`
ровно для первого нового ключа. Он подтвердил фактические account/service/group,
`AfterFirstUnlockThisDeviceOnly` и `synchronizable = false`; data value этим
запросом не запрашивается. Это не проверка доступности при блокировке устройства.

Большой whole envelope содержит **два payload по 128 KiB** одновременно: текущую
запись и settling candidate с cancellation intent. ОС приняла его, затем новый
процесс получил те же bytes и метаданные. Размер не уменьшался ради успешного
теста. Проверка относится к этому максимальному payload-сценарию собственного
codec, а не ко всем теоретически возможным сочетаниям метаданных.

`prepare` и `resume` имели разные PID: 77374 и 77428. Между ними первый процесс
был штатно завершён. Fixture сохраняет cancellation journal и не фабрикует
терминальный Rust ACK, успешную отмену или вход.

## Simulator entitlements: предел доказательства

Обычный `codesign -d --entitlements` вернул `{}`. Xcode встроил Simulator XML/DER
в секции фактического executable `__TEXT,__entitlements` и `__TEXT,__ents_der`.
Inspector извлёк обе секции из подписанного binary и сверил XML с фактическим
packaged `*-Simulated.xcent`, DER — с packaged `.der`. В них ровно одна группа
и совпадающий application identifier; app-group и wildcard отсутствуют.
Runtime Info.plist содержит ту же группу. SHA секций:

- XML: `3c2e06a928d197fbfaed992603f0a3d0d9233b848824b3eaebf240ad0d0d03b4`.
- DER: `8b16b87e0c980a0b779107d006c5c7c7560a294bd82b47f61ff1b61155eab5bb`.

Успешные обращения Security.framework подтверждают доступ именно в этом
Simulator. Это не hardware provisioning, не доказательство device entitlement
enforcement и не доступность при locked/before-first-unlock. Apple отдельно
указывает hardware target для обычной проверки entitlements через codesign:
[errSecMissingEntitlement](https://developer.apple.com/documentation/security/errsecmissingentitlement).

## Сохранённые неуспешные попытки

Первый build 9 ноября, 14:13 UTC, не прошёл warnings-as-errors: fixture report
объявлялся `Codable` при постоянных свойствах, хотя требовал только `Encodable`.
Исправлен только fixture; исходник и failed log сохранены.

Второй build, 14:14 UTC, скомпилировался, но исходная проверка ожидала группу
в обычном codesign entitlement dictionary и остановилась. Этот FAIL сохранён.
Исправлен inspector с явным различием Simulator embedded sections и hardware
signature; последняя сборка 14:16 прошла отдельную проверку. Исходный ошибочный
способ проверки не считается PASS. Runtime stages прошли с первой попытки,
без тайм-аутов и повторной записи результата.

## Доказательства и воспроизведение

Private receipts находятся относительно корня репозитория в
`nexus-migration/.local/pending-auth-keychain-20261106/`; они не включены в Git,
не являются публичными fixtures и не нужны приложению для работы.

| Private evidence | SHA-256 |
| --- | --- |
| `OS_VERIFICATION_20261109.json` — итог, scope и хэши всех stage receipts | `e712ffa7571b3595edaf16948c5b6eea00913f289f7324b56606d40f3e52b3ad` |
| `artifacts/20261109T141613Z-a5ad6571-a68f-4bc1-a7b8-399f42eb7f3e/review.json` | `0e40a5fe7e5d08df2766b4f1b607d9f2578df56a9d78102f498627750cf0f907` |
| `creation-receipt.json` | `6f14468cf4982eefbe209a23346352a85207a3e512be2418e309ded06445d930` |
| `prepare/prepare.json` | `2993349b239cf430387043bbeb281fa59707e328c8df61606a60d9f911e64321` |
| `resume/resume.json` | `b791569dae807b9463834d29d1e67bc1db38e2883e1156241ba82a9deb559027` |

Последние два пути находятся внутри
`execution/51a14f66-f716-416b-a509-55ded2c359d7/`.

Порядок повторения на **новом** dedicated fixture после review:

1. Собрать private fixture с точными copies Foundation; проверить полный bundle,
   подпись, embedded XML/DER, фиксированный service и отдельную access group.
2. Создать одно новое QA устройство; сохранить creation receipt. Связать approval
   с его точным UUID/name, новым run UUID и SHA артефакта/review/обоих runner.
3. Выполнить `run_reviewed_fixture.py` последовательно с `--stage install`,
   `--stage prepare`, `--stage resume`, передавая точные `--approval`, `--review`
   и `--execute-reviewed-fixture`. Между этапами проверить предыдущий PASS.
4. Сохранить original JSON bytes, identities и отсутствие процесса после фаз.
   Не повторять неизвестный исход автоматически; сначала проверить живой процесс
   и исходный результат. Существующие stage directories runner не перезаписывает.

Private harness пока не является переносимым публичным CI target. Статическая
проверка Python и десять чистых проверок ограничений approval parser прошли;
их успех не заменяет описанный реальный OS run.

## Что остаётся

Не проверены здесь: фактический Rust→iOS driver и терминальные ACK, account
adoption/catalog, параллельные CAS writers, lost-reply injection, прерывание
незавершённого securityd IPC, extension/app-group coordination, physical-device
lock/reboot/restore, реальные токены или серверный вход. Обычный перезапуск после
завершённых операций не доказывает поведение при смерти процесса внутри IPC.
Эти условия остаются открытыми; общий релиз из этого PASS не следует.
