# Исправление зависимости E2EE — 9 ноября 2026

В CI checkpoint `8d79b940c6be2ef6276c63832b19ce679ff06ce3` пять проверок
завершились успешно, а `Rust tests and security` остановилась на
`RUSTSEC-2026-0451`. Это настоящая ошибка dependency audit; исключение для
advisory не добавлялось. Сам checkpoint и его неуспешный job сохранены.

Исправление опубликовано как **`d7be17edb57cf452fb6d9afca6004954b017c8b7`**.
Все семь remote checks прошли, включая новый Linux replay старых сессий,
Rust/security, Swift/Release и Apple core/Feed parity. Первый Apple parity job
не получил hosted runner из-за capacity constraints и не выполнил ни одного
шага; его cancelled outcome сохранён. Повтор завершился успешно:
[Apple parity](https://github.com/TheMagomedov/nexusprog/actions/runs/42648921794/job/129294437476),
[Rust/security](https://github.com/TheMagomedov/nexusprog/actions/runs/42648921785/job/129269652327).

## Исправление и границы

Канонический `nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2` обновлён с
`vodozemac = 0.10.0` до `0.11.2`. В старых версиях часть промежуточного ключевого
материала не очищалась перед освобождением памяти. Исправление описано в
[RustSec advisory](https://github.com/RustSec/advisory-db/blob/main/crates/vodozemac/RUSTSEC-2026-0451.md)
и [выпуске upstream 0.11.2](https://github.com/matrix-org/vodozemac/releases/tag/0.11.2).

Обновление затрагивает lock graph: 83 → 105 пакетов, включая новые поколения
RustCrypto. Поэтому проверены фактические старые pickles и смешанные пары
клиентов, а не только успешная компиляция. Минимум Rust у новой зависимости —
1.89; используемый проектом toolchain остаётся 1.97.0.

Wrapper `src/lib.rs`, C header, публичный ABI, используемый Olm V1, политика
доступности, пользовательский интерфейс и native integration patch не менялись.
Новый протокол и серверные функции этим изменением не включаются.
`clientBuildReady=false`, `marketingClaimAuthorized=false` и остальные
существующие release gates сохраняются.

Пересобран поставляемый `NexusE2EECore.xcframework`: device arm64 и simulator
arm64/x86_64. Одного обновления Cargo.lock недостаточно, поэтому точные шесть
изменённых source/artifact файлов закреплены в
[security-20261109-approval.json](security-20261109-approval.json).
Родитель — `8d79b94`, tree `8d7414523258e45b51506199c9d7b27317bdc22f`.
Approval SHA256:
`dd1b64d019b6c25519c9019758c318787e03555291aa25fb7253da042044bbf2`.

Прежние approvals не переписаны. Не добавлено разрешение менять весь E2EE
каталог. Guard отдельно проверяет HEAD, index и рабочую копию, их точные
содержимое/режимы и неизменность соседних protected paths. В каждом снимке все
шесть файлов должны относиться к одной версии: смешивать новый lockfile со
старыми библиотеками нельзя. Этот случай обнаружен независимым review и
закрыт до публикации исправления.

## Проверенная совместимость

Все ключи, аккаунты и сообщения в этих тестах синтетические. Продуктовые
данные, Keychain и сервер тесты не читают и не меняют.

| Проверка | Результат |
| --- | --- |
| Старый ABI создаёт неизменяемый набор примеров | PASS, 267 вызовов |
| Только новый ABI читает старые примеры | PASS, 52 вызова |
| Старый и новый ABI обмениваются сообщениями в обе стороны | PASS, 566 вызовов |
| Host Rust unit tests | PASS, 10 тестов |
| Apple device/simulator targets и три C ABI link probes | PASS |
| Canonical Rust release checks, включая dependency audit | PASS |
| Исторические boundary / новые security boundary / source extraction tests | PASS, 98 / 18 / 25 |
| Swift package tests | PASS, 101 XCTest + 1473 Swift Testing |
| Release iOS Simulator app build и release artifact gates | PASS, Xcode 26.5 (17F42) |

Проверены identity и signed keys, использованные и новые one-time keys,
pre-key и normal messages, chain index 0 и переход 127→128, перестановка
128/127/130/129, сохранённые skipped keys, повторные ratchets и session IDs.
Replay, неправильные storage keys, MAC, metadata, commitment и AAD отклоняются.
Некорректные Ed25519 keys длиной 31/33 байта возвращают типизированную ошибку.
Старый local-cache ciphertext читается с прежним содержимым.

Пример повторяемого теста и его пределы:
[e2ee-security/README.md](e2ee-security/README.md). Fixture SHA256:
`6f7e0aaa50794e1f608cee9d4601fe13f741940ac95993ad3f5c6d8344e8255f`.
Постоянный тест использует только исправленную библиотеку. Он не скачивает
и не собирает уязвимую версию; генератор и старые бинарники остались в private
evidence. Подмена fixture и отключение Python assertions отвергаются.

Для ограниченного набора примеров старое ядро смогло прочитать новые pickles.
Это наблюдение, а не поддерживаемый rollback и не основание вернуть уязвимую
зависимость. Реальное очищение памяти эти функциональные тесты не измеряют.

## Артефакты и сохранённые результаты

После пересборки:

- device static library SHA256:
  `ad870581ff46cffc0dba7a5d6e46fe059223ca5ccd2f1772d612f73935ab8576`;
- simulator universal library SHA256:
  `f58a143a91002b15b33314259e86260924ea6b53e1ac76f289874969b972f4fb`;
- XCFramework Info.plist SHA256:
  `3604141eaceb193f33cb016f590a12bdeaa8ae965d2b88b336e146706850daf3`.

Локальные полные logs, исходные артефакты, source review и mixed-version probes
сохранены в `.local/e2ee-security-20261109/`. Этот каталог не публикуется.
Первый Clippy запуск с чистым `-D warnings` выявил прежний style lint на
заимствовании zeroizing-буфера. Проверка повторена с уже существующей политикой
канонического release script; новой льготы не добавлялось, ключевой материал
не стал копироваться по значению ради устранения style warning.

## Что исправление не завершает

Текущий native клиент использует собственный `libnexus_core_ffi.a` и не линкует
данный E2EE artifact. Потребитель XCFramework — отдельный SwiftPM `NexusE2EE`.
Поэтому исправление не меняет квалифицированную P16 native сборку и не означает
готовность E2EE в мессенджере. Ещё нужны device/runtime lifecycle, Android
interoperability, серверная доставка, secure storage и полная E2EE квалификация.

Исторические backend handoff snapshots с прежними исходниками не переписаны;
они не являются источником release-артефакта. Для сборки используется только
канонический путь выше. Полная независимость клиента, live auth, backend,
уведомления, звонки и публичный релиз остаются отдельными этапами общей цели.
