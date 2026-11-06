# R2: контракт собственного typed профиля `/users/me`

Дата согласования: **2026-11-05**. После checkpoint `dfe5176` реализован собственный
typed profile срез в [server::profile](../../nexus-core/src/server/profile.rs),
с getter в AuthFlow и отдельными [profile tests](../../nexus-core/src/server/profile_tests.rs).
Native presentation/cache пока не подключены; успешный вход сам по себе не
доказывает готовность интеграции. Проверки ядра перечислены ниже отдельно.

## Источники и границы

Источник серверного wire-контракта — сохранённый
[UserResponse в принятом OpenAPI](../server-contracts-20261028/source/contracts/openapi.json#L12845).
Это конкретная схема с обязательными `id` и `display_name`, а не открытая
схема ответа auth endpoints. Серверные исходники в принятом архиве не меняются.

Для сохранения текущего presentation поведения сверяем
[старый Swift UserDTO](../../nexus-chat-swift/Sources/NexusAuth/AuthRemoteAPI.swift#L339)
и [UserProfile](../../nexus-chat-swift/Sources/NexusDomain/UserProfile.swift#L3).
Их fallback-значения не становятся серверными гарантиями. Общий план подключения
описан в [RUNTIME_INTEGRATION_RU.md](RUNTIME_INTEGRATION_RU.md#L52).

Срез добавляет typed decode и привязанный к владельцу результат в собственный
Rust. Он не меняет auth transition semantics, формат credential vault,
`SessionCandidate`, существующие экраны, учётные записи или пользовательские
данные. Sanitized FFI getter и отдельный Swift decoder подключены и проверены;
действующий platform driver/cache/UI подключаются следующим изменением.

## Поля и отсутствие значения

Для optional полей используется `ProfileField<T>` с тремя состояниями:
`Missing`, `Null`, `Value(T)`. Отсутствующий ключ и JSON `null` различаются.
Состояния сохраняются до явного решения cache/presentation adapter.

| Поле | Обязательность и null | Typed значение / правило |
| --- | --- | --- |
| `id` | Обязательное, не null | `AccountId`; UUID по текущей own auth policy; должен совпасть с принятой identity |
| `display_name` | Обязательное, не null | Строка без придуманного fallback; response schema не задаёт минимальную длину |
| `email` | Optional, nullable | `ProfileField<String>` |
| `username` | Optional, nullable | `ProfileField<String>` |
| `avatar_url` | Optional, nullable | Строка до 2048 Unicode scalar values; schema не объявляет URI format |
| `bio` | Optional, nullable | `ProfileField<String>` |
| `created_at` | Optional, nullable | Lossless строковое значение RFC3339 с проверкой календаря и временных компонентов |
| `is_online` | Optional, nullable | `ProfileField<bool>`; отсутствие не означает false |
| `status` | Optional, не nullable | `Missing` или `Value(String)`; явный null — ошибка профиля |

Schema defaults у `is_online` и `status` **не подставляются** за отсутствующий
ответ сервера. Ограничения PATCH `UserUpdate` на username, display name, bio и
status не переносятся на GET `UserResponse`: это разные контракты. Строки не
обрезаются, не нормализуются и не подменяются данными другого поля.

Следующие поля используются прежним `UserProfile`, но не объявлены в принятом
`UserResponse`. Они сохраняются в отдельном `CompatibilityProfile`:

| Поле совместимости | Typed значение | Ограничение заявления |
| --- | --- | --- |
| `local_name` | `ProfileField<String>` | Не объявляется гарантированной возможностью backend |
| `last_seen` | `ProfileField<String>` | Сохраняется исходная строка; серверный date-time format не выдумывается |
| `is_blocked` | `ProfileField<bool>` | Missing не превращается в false |
| `blocked_me` | `ProfileField<bool>` | Missing не превращается в false |

Nullable политика этих compatibility полей следует существующему optional
Swift DTO и явно отделена от принятого серверного контракта. Их перенос
сохраняет известные данные клиента, но не подтверждает серверную реализацию.

## Строки URL и времени

`avatar_url` сохраняется как bounded строка, поскольку OpenAPI задаёт string,
а не `format: uri`. Decode профиля не делает запросов, не разрешает relative URL
и не объявляет строку безопасным адресом загрузки. HTTPS, host, user-info,
redirect и signed URL policy остаются обязанностью отдельного media executor.
Невозможность представить URL в текущем UI не должна незаметно очищать cache.

`created_at` получает собственный bounded RFC3339 parser без новых зависимостей.
Он сохраняет исходные bytes строки: timezone offset, `-00:00`, регистр `T`/`Z`
и fractional seconds не заменяются нормализованным временем. Проверяются
полный календарный день, високосный год, разделители, явная timezone и числовые
диапазоны. Дробная часть требует хотя бы одну цифру и ограничена общим лимитом
ответа. Локальное время без timezone и невозможные даты не принимаются.

Это проверка строкового представления, а не вычисление Unix timestamp.
Допустимая RFC3339 leap-second форма `:60` должна оставаться явно различимой,
без округления или переноса в следующую минуту; наличие реального исторического
leap-second события не утверждается без соответствующей таблицы. Положение
`:60` проверяется на конец месяца в UTC с учётом указанного offset, согласно
[RFC3339 §5.7](https://www.rfc-editor.org/rfc/rfc3339#section-5.7). `-00:00`
не переобозначается как доказанный UTC offset. Ограничения конкретного Swift
date formatter не должны приводить к потере исходной принятой строки.

Для `last_seen` эта RFC3339 гарантия не заявляется: поле compatibility и его
wire format в принятой схеме отсутствует. Будущий presentation adapter должен
различать исходную строку и возможность показать её как дату.

## Public API собственного ядра

Модуль `server::profile` содержит:

```rust
ProfileField<T> { Missing, Null, Value(T) }

ProfileSnapshot::decode(
    bytes: &[u8],
    expected_account: &AccountId,
) -> Result<ProfileSnapshot, ProfileIssue>

ProfileCapture {
    Available(Box<ProfileSnapshot>),
    Unavailable(ProfileIssue),
}

BoundProfileCapture {
    current_user_ticket: RequestTicket,
    credentials_ticket: RequestTicket,
    account_id: AccountId,
    result: ProfileCapture,
}

AuthFlow::profile_capture(
    credentials_ticket: RequestTicket,
) -> Result<&BoundProfileCapture, AuthError>
```

Это схема интерфейса, не компилируемый блок объявления Rust типов. Snapshot и
CompatibilityProfile имеют public поля; BoundProfileCapture имеет только
read accessors `current_user_ticket()`, `credentials_ticket()`, `account_id()`
и `result()`. Его constructor не доступен внешнему caller. Issue field/reason
предоставляют статические `.code()` без серверных значений. Box у Available
ограничивает размер enum без изменения данных или семантики результата.

`ProfileIssue` содержит только typed field/reason, без исходных значений
сервера. `Debug` для snapshot, capture, compatibility и `ProfileField<T>` не
показывает PII, даже при `T = String`. Unknown поля игнорируются для forward
compatibility; сырой JSON, произвольные вложенные объекты и неизвестные поля
не копируются в FFI/cache: в них могут находиться секреты или лишние PII.

## Привязка к auth flow и публикация

В текущем
[CurrentUser transition](../../nexus-core/src/server/auth.rs#L882)
сначала принимается exact response ticket, проверяется UUID и ожидаемый account.
Новый capture создаётся только на этом существующем подтверждённом переходе,
а не по произвольному JSON, предоставленному UI. Он содержит исходный
`CurrentUser` ticket и соответствующий ticket `PersistLogin`.

Getter работает только в `Persist` либо `Authenticated`, требует exact candidate
ticket вместе с owner/generation/sequence/kind и соответствующий account.
Он не создаёт profile/candidate/write при чтении и не принимает другой ticket
того же account. До credential commit capture пригоден только для staging;
он не является разрешением показать authenticated session.

[Credential readback commit](../../nexus-core/src/server/auth.rs#L637)
остаётся существующей границей публикации auth. После него matching capture
сохраняется для того же account. `invalidate` и новый flow очищают capture;
stale response не может записать либо очистить профиль нового владельца.
Сам capture не попадает в credential vault, и
[SessionCandidate](../../nexus-core/src/server/auth.rs#L188) остаётся без новых полей.

Минимальные UUID-only auth fixtures остаются допустимыми для существующей
identity/credential проверки, однако получают
`ProfileCapture::Unavailable(MissingDisplayName)`. Они **не** считаются валидным
полным `UserResponse` или готовым `UserProfile`. Отсутствие display name нельзя
скрыть username/email/пустой строкой. Повреждение profile-only полей не удаляет
уже принятые credentials или прежний cache. Невалидный/mismatched id остаётся
ошибкой существующей auth identity boundary.

## Decode, merge и полнота

- Ответ ограничен 128 KiB. Известные поля с duplicate key, неправильным типом,
  нарушенной nullable policy или invalid declared date создают typed ошибку
  профиля; значения ошибки не логируются. Unknown поля не сохраняются.
- Успешный typed snapshot означает соответствие известной схеме и сохранение
  field presence. Он не означает, что сервер прислал все optional поля либо
  что старый nonoptional `UserProfile` уже можно заполнить без решения adapter.
- Будущий merge допускается только в cache того же account и текущего owner.
  `Missing` сохраняет прежнее поле, `Null` явно очищает, `Value` обновляет.
  Unavailable capture ничего не перетирает. Fresh cache не получает
  выдуманные email/username/flags из defaults.
- Успешная auth identity, валидный contract snapshot и готовность presentation
  модели — разные проверки. Driver должен явно обработать их различия,
  сохранив текущие экраны и recovery routes.

## Обязательная приёмка среза

1. Все declared и compatibility поля round-trip; Missing, Null и Value
   различаются; schema defaults не появляются; пустая допустимая строка
   отличается от Missing.
2. Required id/display name, UUID/account mismatch, null в nonnullable полях,
   duplicate known keys, неверные типы и 128 KiB boundary проверяются отдельно.
3. Avatar boundary 2048/2049 Unicode scalars, многобайтовый текст и строка,
   которая не является URL, следуют точной schema policy без network access.
4. RFC3339 tests: timezone offsets, `Z`, `-00:00`, fractional precision,
   високосные годы/невозможные дни, range/separator errors, отсутствие timezone
   и явная политика leap-second формы. Принятая строка сохраняется byte-exact.
5. Unknown token/PII-подобные поля не попадают в snapshot/FFI/cache; Debug
   redacted и не содержит значений известных пользовательских полей.
6. Exact current-user/candidate owner binding, неправильный account/ticket,
   late response после invalidate, новый flow и повтор getter после commit.
   Identity-only fixture даёт unavailable profile, а не invented UI model.
7. Существующий auth suite сохраняется без ослабления. Новые profile tests
   подтверждают именно передачу данных; они не заменяют FFI, driver, native
   runtime и визуальную приёмку.

## Проверки выполненного ядра

На 2026-11-05 выполнены:

- `cargo test --offline --manifest-path nexus-core/Cargo.toml --lib server::`:
  **68 passed** — 53 прежних auth теста и 15 новых profile сценариев.
- `cargo clippy --offline --manifest-path nexus-core/Cargo.toml --all-targets -- -D warnings`:
  **PASS**.
- `git diff --check` для изменённых файлов среза: **PASS**.
- Полный `nexus-core --all-targets`: **322 passed**, один прежний ignored test;
  `nexus-core-ffi --all-targets`: **21 passed**.

Эти результаты относятся к Rust domain. Независимый read-only review Rust
profile среза завершён без блокирующих замечаний. Проверки native runtime
не выводятся автоматически из этого PASS.

## Изолированный Swift bridge и actual ABI

[NexusAuthProfile.swift](NexusAuthProfile.swift) принимает только собственный
`profile_capture` envelope, проверяет expected account, exact PersistLogin ticket,
CurrentUser ticket с тем же owner/generation/sequence и разрешённое состояние
flow. В состоянии awaiting-vault-commit это только staging. У результата есть
отдельные Missing/Null/Value для каждого known поля и typed Unavailable issue.
Ни raw unknown поля, ни секреты в профиль не переносятся.

Максимум envelope — 256 KiB; duplicate keys, unknown own-wire fields,
неправильные типы, несовместимые availability/profile/issue и неверный owner
отвергаются. UInt64 читаются напрямую, без NSNumber/Double. Rust отвечает за
серверную schema/date валидацию; Swift сохраняет дату и URL строками, не
запускает второй parser, не загружает изображение и не сохраняет cache.
Public Decodable snapshot сам по себе не является доказательством auth;
потребитель должен использовать полный BoundProfile и актуальный контекст.

На 2026-11-05 прошли Swift 6 strict-concurrency typecheck с warnings-as-errors
и actual Swift→C→Rust probe из [ServerAuthProbe.swift](ServerAuthProbe.swift)
по host archive SHA-256
`4c32ab84e093497bd3a1f0027393e04c2cbaa65856859fedae398e23b4a6714c`.

Независимый read-only review Swift bridge не выявил блокирующих дефектов.
Все пять foundation sources (owner context, bridge, HTTP, profile, vault)
прошли strict Swift 6 complete-concurrency typecheck с warnings-as-errors для
iOS 17 arm64 device и simulator. Это typecheck, не device Keychain, live HTTP
или UI qualification. Перед применением уже выданного snapshot driver обязан
повторно проверить текущего owner; logout другого handle не может сам изменить
существующее immutable значение.
Проверены все known/compat поля, missing/null/empty, account/ticket fences,
невалидный профиль без потери credentials, неправильный vault readback и
сохранение capture после credential commit. Прежние auth/rotation/recovery
проверки этого probe также прошли. Native UI/cache не подключены.

После isolated Rust/FFI/Swift среза остаются отдельные задачи: cache
staging/merge, own repository driver, pending flow recovery и безопасное
переключение composition root. Этот документ не объявляет их выполненными.
