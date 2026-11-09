# Время жизни владельца SQLite: исправление 9 ноября 2026

Исправлен подтверждённый источник `Busy` при немедленном повторном открытии
собственного хранилища после уничтожения предыдущего владельца. Данные, схемы,
порядок отправки и API не меняются. Повторные попытки открытия, ожидания и
сериализация тестов для скрытия ошибки не добавлены.

## Исходная ошибка и воспроизведение

Общий прогон `cargo test --all-targets` остановился в
`cancellation_is_durable_reserves_id_and_never_cancels_inflight`:
`Fixture::open` вернул `Busy`. Строка 35 исходного integration test — общий helper,
поэтому этот лог сам по себе не различает первое открытие и открытие после Drop.
Лог сохранён без замены:
`.local/storage-lock-review-20261109/original-all-target-failure.log`, SHA-256
`583cf443342c756bd90460d7421407a6f014eeb097dddc82c9a54f204e4c005c`.

Дополнительная private-копия того же параллельного suite, отличавшаяся только
выводом точного места вызова helper, воспроизвела `Busy` на 11-м запуске.
Это был `exclusive_second_open_does_not_recover_live_worker`, непосредственно
при повторном открытии после `drop(store)`. У каждой fixture отдельный каталог
с PID и atomic counter; коллизия имён не объясняет это воспроизведение.

Отдельный детерминированный private probe использовал реальный `SqliteStore` и
синтетическую базу. После enqueue/cancel он оставлял у unrelated fork child
унаследованный FD, уничтожал родительский store и пробовал открыть базу снова.
До исправления результат — `Busy`; после выхода ребёнка открытие проходило,
состояние `Cancelled` сохранялось. Причина: прежний File Drop закрывал только
один FD, а унаследованная ссылка продолжала удерживать flock.

Исходные probes и логи сохранены в `.local/storage-lock-review-20261109`;
`review-proof.json` связывает их с исходными hashes. Это локальные диагностические
артефакты, а не часть приложения или CI input. В tracked тестах тот же механизм
проверяется безопасным `File::try_clone`, без fork, unsafe и зависимости от тайминга.

## Изменение

Приватный `OwnershipLock` создаётся сразу внутри успешного acquire. Он хранит
File и PID процесса-владельца. Обычный Drop в этом процессе явно выполняет
`fs2::FileExt::unlock`, затем File закрывается. Неудачный acquire не создаёт
владеющий guard и не может снять блокировку другого живого владельца.

Guard применяется к семи собственным хранилищам:

| Тип | Исходник |
|---|---|
| SqliteStore | `nexus-core/src/storage.rs` |
| DraftRepository | `nexus-core/src/storage/messaging_drafts.rs` |
| MessagingRepository | `nexus-core/src/storage/messaging.rs` |
| NativeJournalRepository | `nexus-core/src/storage/native_journal.rs` |
| NativeHistoryRepository | `nexus-core/src/storage/native_history.rs` |
| NativeOutboxRepository | `nexus-core/src/storage/native_outbox.rs` |
| LiveCommandRepository | `nexus-core/src/storage/live_commands.rs` |

Во всех семи структурах сначала объявлены SQLite connection и DB File, затем
ownership guard: нормальный Drop закрывает connection/DB до unlock. В constructor
connection создаётся после guard и при ошибке уничтожается раньше него.
Identity/preflight checks после acquire уже защищены guard; прежние error mappings,
проверки inode, источника и аккаунта сохранены. Новых public API, dependencies
или unsafe-кода нет.

`SqliteStore` не Clone и не выдаёт наружу свой lock/FD. Дубликат дескриптора сам
по себе не даёт authority использовать repository после уничтожения владельца.
В унаследованном процессе guard не выполняет explicit unlock, чтобы его Drop
не снял lock живого родителя. Это **не** делает Rust/SQLite handles безопасными
для использования после raw fork: ребёнок должен exec либо открыть свою сессию.

Crash не вызывает обычный Drop. При crash ОС освобождает lock после закрытия
всех ссылок на открытый файл, включая унаследованные FD. Исправление не обещает
немедленное освобождение при выжившем ребёнке с таким FD. При ошибке самого
unlock поведение остаётся консервативным: File закрывается, а сохранившийся
дубликат может продолжать удерживать блокировку.

## Проверки

В `storage::ownership_tests` добавлены два детерминированных теста:

- Drop store при живом duplicate FD разрешает немедленный reopen и сохраняет
  payload/Cancelled. Два неудачных acquire не снимают lock живого владельца;
  закрытие старого duplicate не снимает lock нового владельца.
- Ошибка SQLite validation после acquire/duplicate/connection open уничтожает
  guard при unwind, и следующий store открывается при всё ещё живом duplicate.

Результаты на этом исходном состоянии:

- 48 storage unit tests PASS, включая два новых regression cases.
- Семь storage integration suites: 107 PASS; один существующий ignored worker
  вызывается родительскими cross-process сценариями.
- Clippy `--all-targets -- -D warnings`, cargo fmt check и diff check PASS.
- Повтор того же private параллельного диагностического suite после исправления:
  30 из 30 запусков PASS, без повторов внутри открытия и без снижения параллелизма.
- Private actual-fork probe: после parent Drop база открывается до выхода ребёнка,
  Cancelled сохраняется. Отдельный probe подтвердил: Drop унаследованного store
  в ребёнке оставляет живого родителя эксклюзивным. Это узкие проверки lifetime,
  не квалификация произвольной работы с SQLite после fork.

Воспроизводимые tracked проверки:

```sh
cargo test --offline --manifest-path nexus-core/Cargo.toml --lib storage::
cargo test --offline --manifest-path nexus-core/Cargo.toml --test storage_contract --test storage_document --test storage_feed_repository_contract --test storage_messaging --test storage_messaging_drafts --test storage_native_history --test storage_native_journal
cargo clippy --offline --manifest-path nexus-core/Cargo.toml --all-targets -- -D warnings
cargo fmt --manifest-path nexus-core/Cargo.toml -- --check
```

Hashes всех семи изменённых исходников и счётчики проверок сохранены в
`.local/storage-lock-review-20261109/fix-verification.json`; отдельные fork outputs
и 30 полных diagnostic logs не перезаписывают исходные FAIL evidence.

Первый пакет P16 Simulator был собран **до** этого исправления и коррекции срока
enrollment. Затем 9 ноября выполнена свежая сборка по inventory всех 47 Rust
исходников; strict codesign и установка прошли. Calls, сохранение языка редактора
и gallery preview/cancel прошли вместе с проверкой исходных данных, затем
повторены в одной XCTest-сессии. Точные границы, перенос app container установщиком
и сохранённый сбой SpringBoard описаны в [PHASE16_VERIFICATION.md](PHASE16_VERIFICATION.md).
Это дополняет host/storage проверки, но не доказывает native активацию auth,
все способы отправки или готовность полного приложения к релизу.
