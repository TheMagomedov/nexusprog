# Исполнение Rust auth: границы и порядок платформенного подключения

Состояние на 5 ноября 2026 года. Реализация: `nexus-core/src/server/auth.rs`;
53 сценарных теста прошли, Clippy `--all-targets --offline -- -D warnings` прошёл.
Это собственный модуль без сети, Keychain, скрытого времени или генератора nonce.
Наличие API и этих тестов не означает, что native-приложение уже использует его
для реального входа. FFI, платформенное исполнение и live-приёмка — отдельные проверки.

## Общий контекст

Для каждого нового `AuthFlow`/`DurableAuthSession` платформа выделяет уникальный
16-байтовый nonce, generation и монотонное время в миллисекундах. Nonce нельзя
повторять при пересоздании экземпляра, даже для того же аккаунта. Все HTTP/vault
callbacks возвращают неизменный `RequestTicket`. Он включает owner digest,
generation, sequence и вид операции; session owner также связан с account UUID.

Проверки на стороне Rust дополняют, а не заменяют platform fence. HTTP executor
не должен создавать URL из серверного текста, следовать redirect с bearer,
логировать тела/секреты или переключать account context по произвольному ответу.
Аккаунт, серверная среда и vault revision задаются контекстом, а не недоверенным
JSON, переданным в `restore`. Нужны фиксированные base URL/Contract ID и allowlist
маршрутов из возвращённых Rust-намерений.

## Вход и регистрация

1. `AuthFlow::new(generation, nonce)`; `send_code_at(email, mode, monotonic_ms)`.
2. `verify_code(code, device_name, device_type, monotonic_ms)`: OTP остаётся строкой.
3. При новой регистрации `complete_profile_at(username, display_name, avatar_url,
   device_name, device_type, monotonic_ms)`. Temporary credential в body; дополнительный
   bearer для этого маршрута контрактом не объявлен.
4. Возвращать `receive_with_metadata(ticket, metadata, body, monotonic_ms)`.
   Только успешный `GET /users/me` с проверенным UUID выдаёт login candidate.
5. Узнать сохранённую revision **именно этого аккаунта/среды**. Вызвать
   `prepare_credentials_write(expected_revision)`. Первый вызов замораживает
   `VaultWrite`; повтор с другой revision запрещён. `0` означает отсутствующий
   ранее credential record, не право перезаписывать существующий аккаунт.
6. Keychain executor атомарно сравнивает account + namespace + expected revision
   и записывает `write.record.encode_for_vault()`. После durable commit вернуть
   `credentials_vault_readback_committed(write.ticket, write.record.revision(),
   actual_readback_bytes)`. Rust проверяет существующий prepared write и точную
   durable identity/content; при несовпадении candidate не потребляется.
   До этого Rust не публикует `Authenticated`. Ошибка записи сохраняет тот же
   candidate; нельзя заново отправлять OTP/profile ради повторной записи.

`credentials_committed`, receipt-only `credentials_vault_committed`/
`vault_committed` и `AuthSession` остаются низкоуровневыми in-memory методами
для внутренней модели и тестов. Production FFI использует versioned prepared
write и `DurableAuthSession`, а не обход этих durable переходов.

Success schemas auth в принятом OpenAPI остаются `{}`. Decoder намеренно принимает
явные ветви `is_new`/temporary token/полная token pair, а не угадывает по наличию
произвольных полей. До live включения нужны серверные fixtures всех ветвей.

## Rate limit и время

`ResponseMetadata::from_retry_after(status, raw_values, received_unix_ms)` принимает
не более одного заголовка до 128 ASCII-байт. Поддержаны delta-seconds и строгий
IMF-fixdate с проверкой даты/дня недели; абсолютной дате нужен supplied Unix clock.
Дубликаты, control characters, overflow и неподдерживаемые формы дают `Unusable`.
Значения заголовков не сохраняются и не выводятся в Debug.

HTTP 429 возвращает `AuthError::RateLimited { retry_at_ms }`. Deadline считается
по supplied монотонному времени; откат времени отвергается. При отсутствии
Retry-After действует собственная пауза 1 секунда, предотвращающая tight loop;
это не утверждение о серверной идемпотентности. `None` означает, что разрешённый
момент повтора неизвестен, и автоматический повтор запрещён. Convenience методы
без нового времени не позволяют обойти уже установленный cooldown.

429 на `/users/me` сохраняет токены и разрешает только отложенный read retry.
Если новый успешный OTP/profile выдаёт токены, пока предыдущий read cooldown ещё
активен, accepted pair остаётся в `LoadingCurrentUser`; после deadline вызывается
`retry_current_user_at`. Эти токены не теряются из-за отсроченного чтения.

OTP/profile/refresh не имеют доказанного durable replay receipt. Неоднозначный
ответ не разрешает повторить потенциально потреблённый credential. В частности,
429 refresh **не** считается доказательством отсутствия ротации.

## Durable refresh и восстановление

`DurableAuthSession::restore(expected_account, expected_revision, generation,
nonce, vault_bytes, monotonic_ms)` проверяет собственную versioned схему, fixed
server/Contract ID, UUID, точную revision и совместимость state/token fields.
Схема также требует `write_ticket` и `write_id`: digest связывает nonce-derived
owner, generation, sequence, вид операции, account, server/Contract ID, revision,
state и содержание пары. Restore проверяет внутреннюю согласованность identity.
Секреты хранятся только в device-only vault; `Debug` их скрывает. Restore
`RotationPending` или `Revoked` никогда не выдаёт access token и не повторяет
старый refresh. Restore не удаляет историю, drafts, медиа или outbox.

Порядок одной ротации:

1. `begin_refresh(monotonic_ms)` выдаёт `Persist(VaultWrite)` с `RotationPending`,
   expected revision R и новой R+1. HTTP пока недоступен executor.
2. Только `vault_readback_committed(ticket, actual_readback_bytes)` возвращает
   `Request(/refresh-token)`. Проверяется actual vault readback, а не только
   receipt, заявленный платформой.
   Ошибка до этого receipt означает, что Rust ещё не выдавал HTTP; повторяется
   тот же vault write. Повторный begin возвращает `InFlight`, не вторую ротацию.
3. Успешный ответ через `receive_refresh` выдаёт `Ready` write с новой парой,
   expected R+1 → R+2. До его ACK новая пара не публикуется.
4. После точного ACK возвращается `Ready`; повторная загрузка уже записанного
   record восстанавливает новую пару, даже если предыдущий ACK потерялся.
5. Unknown/5xx/невалидный ответ/429 оставляют durable pending marker. При 429
   старые секреты не стираются; доступ блокируется и требуется свежий вход.
   Автоматический replay старой rotation credential запрещён.
6. Подтверждённый 401/403 формирует `Revoked` write без токенов; другие хранилища
   аккаунта не затрагиваются.

`pending_vault_write`/`vault_write_failed(ticket)` возвращают точный сохранённый
write для повторного исполнения. Если OS уже записала record, а ACK потерялся,
executor вызывает `VaultWrite::verify_committed(readback_bytes)` и принимает
только exact durable `write_ticket`/`write_id` вместе с account/revision/content.
У двух экземпляров одного аккаунта в одной revision могут совпадать старые
токены и state; этого недостаточно для receipt. Их mandatory write identities
различаются, поэтому CAS другого экземпляра нельзя ACK как свой и выпустить
второй refresh. Нельзя вслепую перезаписывать record или выдавать ложный receipt. Compare-and-swap в этой
документации — обязательство платформенного executor; оно пока не доказано
одними Rust-тестами и не возникает автоматически из вызова Keychain API.

## Detach и локальная ревокация

`invalidate(new_generation)` отсоединяет экземпляр при смене аккаунта. Он
намеренно сохраняет vault, чтобы другой аккаунт можно было открыть позднее.
Это **не logout**.

`begin_local_revoke(monotonic_ms)` немедленно закрывает in-memory доступ. Если
vault write уже в полёте, возвращается его `InFlight`; необходимо принять его
точный ACK/retry. Такой ACK создаёт следующий `Revoked` write вместо `Request`
или `Ready`. Если в полёте HTTP, создаётся Revoked write текущей revision, а
запоздалые HTTP ответы не меняют vault, clock или cooldown. После terminal
Revoked ACK приходит `ReauthenticationRequired`: локальная ревокация завершена.
Повтор вызова/ошибка записи сохраняют один write и не возрождают токены.

До terminal ACK операция ещё не завершена. Для переживания crash именно
пользовательского намерения выхода **до** tombstone commit платформе нужен
собственный durable sign-out journal и сериализация всех vault CAS этого
аккаунта; при restore journal должен завершить ревокацию до показа аккаунта.
Без этого crash между старым Ready CAS и новым Revoked CAS может восстановить
старый Ready record; нельзя объявлять завершённый выход раньше времени.
Переполнение revision возвращает ошибку незавершённой операции, а не фиктивный
успех. Удаление аккаунта и удаление пользовательских данных — другие операции.

Локальная ревокация не отправляет `POST /users/logout` и не обещает серверный
отзыв сессии. Надо отдельно реализовать этот маршрут, clear device bindings,
push/VoIP cleanup и серверные ответы, сохраняя account fencing.

## Остающиеся обязательные проверки перед live включением

Изолированный FFI roundtrip уже прошёл через настоящий Swift → C → Rust;
дополнительно пройдены fault-ABI проверки освобождения ответов и блокировки
изменений после неизвестного результата. Собственный vault прошёл семь
синтетических наборов и реальные host-проверки межпроцессной файловой блокировки.
Мост и vault проверены компилятором Swift 6 для iOS 17 device и Simulator.
Это не проверка Keychain на устройстве и не подключение текущего приложения.
Подробности: [платформенный срез](../server-auth/README.md).

- Повторная проверка ABI/lifecycle в составе подключённого native-приложения;
  ни один diagnostic serializer не раскрывает секреты.
- Keychain CAS/receipt, retry после уже выполненной записи, account-switch и
  sign-out journal с crash до/после каждого OS commit.
- URLSession allowlist/TLS/redirect policy, cancellation и unknown outcome;
  monotonic/system clock metadata и уникальные nonces от платформы.
- Реальный domain readiness/discovery и auth response fixtures; production
  лимиты, mail delivery, новый/существующий аккаунт, revoke/refresh/lost reply.
- Durable remote logout/session revocation и безопасный cleanup device tokens.
- Реальные native экраны используют эти API без изменения внешнего вида;
  ни демоистория, ни QA drafts/outbox не выгружаются автоматически.
