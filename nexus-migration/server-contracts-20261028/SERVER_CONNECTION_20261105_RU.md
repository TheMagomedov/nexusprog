# Подключение сервера: уточнение и проверка 5 ноября 2026 года

Пользователь повторно передал `Nexus_iOS_backend_contracts_2026-10-28(1).zip`
и прямо включил подключение всего приложения к серверу в действующую цель.
Это охватывает регистрацию, авторизацию, профиль и сессии, чаты, группы,
каналы, сообщения, вложения, ленту и комментарии, истории, настройки,
уведомления и звонки. Полный каталог остаётся прежним: **239 функций и
340 HTTP-операций**. Наличие маршрута не доказывает работу функции в приложении.

## Повторный архив

Оба пользовательских ZIP имеют размер 250 442 байта и SHA-256
`6b22b0ae04453fdba784335f1cf9f881e551e4ef89a3de2ed4280c4cfd50266e`.
Проверены все 28 записей, размеры и SHA-256 исходных файлов; сохранённые
19 файлов, 282 пути, 340 операций, 239 feature ID и 671 локальная ссылка
OpenAPI прошли существующий валидатор. Исходные документы не изменены.

Это повторная передача снимка от 23 октября, а не новый API или доказательство
его развёртывания. Машинная запись: [reintake-20261105.json](reintake-20261105.json).

## Публичная проверка сети

5 ноября в 17:26 по Москве выполнены ограниченные HTTPS GET без авторизации:

| Адрес | Результат |
| --- | --- |
| `https://api.nexus-corp.ru/api/health` | Тайм-аут TLS handshake; HTTP-ответ не получен |
| `https://api.nexus-corp.ru/api/health/live` | Тайм-аут TLS handshake; HTTP-ответ не получен |
| `https://api.nexus-corp.ru/api/health/ready` | Тайм-аут TLS handshake; HTTP-ответ не получен |
| `https://api.nexus-corp.ru/api/public/native-integration` | Тайм-аут TLS handshake; HTTP-ответ не получен |

Независимый повтор discovery через `curl` также завершился с кодом 28
`SSL connection timeout`. TCP-соединение с портом 443 установилось примерно
за 3 мс, но TLS handshake не завершился за 10 секунд. Проверка сертификата
не отключалась, перенаправления не выполнялись. Это наблюдение с рабочей
машины, а не доказательство глобальной недоступности сервера или неверного
сертификата. HTTP health, schema readiness, Contract ID и включённые
capability сейчас не подтверждены.

Повтор 5 ноября в **21:29 по Москве** для `/health/ready` и
`/public/native-integration` дал тот же исход: TCP установлен, TLS не завершился
за 8 секунд, curl exit 28, HTTP status 0. Выполнены только два ограниченных
публичных GET с обычной проверкой TLS, без авторизации и перехода по redirect.
Это подтверждает повторяемость наблюдения с этой машины, а не глобальный outage.

Повтор 6 ноября в **07:58 по Москве** (04:58:26 UTC) для этих же двух маршрутов
снова не получил HTTP-ответа: TCP около 0,247 секунды, TLS handshake не завершился
до пятисекундного connect timeout, curl exit 28 / HTTP 0. Проверка TLS включена;
отсутствие завершённого handshake не трактуется как доказательство неверного
сертификата. Ответы сервера и deployment по-прежнему не квалифицированы.

Для серверной команды следующий эксплуатационный шаг — проверить HTTPS/TLS
на публичном ingress для SNI `api.nexus-corp.ru`, затем получить JSON-ответы
readiness и discovery. Клиент не меняет DNS, сертификаты, reverse proxy,
серверные feature flags или миграции. Разработка собственного транспорта,
DTO, локального состояния и контрактных тестов продолжается независимо.

Приватные результаты запросов лежат в игнорируемом каталоге
`nexus-migration/.local/server-intake-20261105/`; токены, OTP, пользовательские
данные и сообщения не отправлялись. POST/PUT/PATCH/DELETE не выполнялись.

## Следующий реализуемый клиентский срез

Реализована первая часть R1/R2 в `nexus-core/src/server/`: чистые Rust state
machines `AuthFlow` и `DurableAuthSession`, ограниченный decoder и типизированные
HTTP-намерения. **53 сценарных теста прошли**, как и Clippy `--all-targets -- -D
warnings`. Проверены новые/существующие аккаунты, сохранение нулей OTP,
обязательная проверка `users/me`, один refresh после 401, потерянные ответы,
конфликт username/уже завершённой регистрации, nullable avatar, ожидание
Keychain commit, попытки подменить callback между двумя аккаунтами или двумя
login flow с одинаковыми generation/sequence, слишком большие/неоднозначные
ответы и отсутствие секретов в Debug.

Каждый новый экземпляр flow/session получает уникальный nonce от платформы;
ticket дополнительно связывает session с account ID. Ядро само не открывает
сеть и не генерирует nonce из скрытого окружения. Старые callbacks не
публикуют новую сессию. Добавлены bounded Retry-After (число секунд/HTTP-date),
monotonic cooldown, восстановление vault по явно переданным account/revision,
замороженный login CAS, повтор того же vault write после ошибки и durable
rotation marker **до** выдачи refresh HTTP. При 429/unknown refresh старый токен
не удаляется и не переигрывается: marker остаётся, требуется свежий вход.
Контракт не обещает, что 429 означает непринятую ротацию.

Явная локальная ревокация ждёт завершения текущего CAS, затем сохраняет Revoked
record; до его commit нельзя объявлять выход завершённым. Она не равна серверному
`POST /users/logout`. FFI adapter и собственный Swift-мост прошли изолированный
прогон с настоящей Rust-библиотекой; новый Rust путь ещё не подтверждён в
работающем native-клиенте. Нужны platform wiring,
реальный Keychain CAS и sign-out journal, фактические success/error fixtures,
URLSession executor и реальные проверки входа. Подробные API/границы:
[AUTH_EXECUTOR_RU.md](AUTH_EXECUTOR_RU.md).

Остальные шаги этого среза:

1. Подключить собственный Rust-модуль протокола к платформенному исполнению.
   Ядро формирует типизированные намерения HTTP-запросов и проверяет ответы;
   URLSession исполняет запросы; Keychain
   хранит секреты. Ядро не получает скрытого сетевого эффекта и не зависит
   от прежнего ядра приложения.
2. Подключить публичный discovery/readiness к typed capability state с
   отдельными состояниями unavailable, unsupported и enabled. Тайм-аут не
   означает disabled и не очищает локальную сессию, drafts или outbox.
3. Подключить реализованные Rust auth lifecycle и single-flight refresh, сохранив
   существующий вид экранов. Каждый callback привязать к account namespace,
   session generation и request ID; запоздавший ответ не переключает аккаунт.
4. После успешного входа проверить `users/me.id`, затем подключать историю,
   очередь и вложения через стабильные серверные UUID и таблицы соответствия.
   Локальные native IDs не переименовывать в серверные UUID; демоисторию и
   накопленные QA-команды не выгружать в удалённый аккаунт автоматически.
5. Далее выполнять R3–R14 из [плана](INTEGRATION_PLAN_RU.md), включая весь
   каталог. Physical push/calls, межклиентские гонки и серверный deploy
   подтверждаются отдельными реальными проверками.

## Точные начальные маршруты и payload

REST base уже совпадает с `AppEnvironment.production`:
`https://api.nexus-corp.ru/api`. Внутренний путь добавляется без второго `/api`.
Использовать заголовки `X-Nexus-Client-Platform: ios`, `X-Nexus-App-Build`,
`X-Nexus-App-Version`, `X-Nexus-Contract-ID: nexus-native-backend-delta/1`.
Защищённые маршруты используют access bearer в заголовке, не в URL.

| Маршрут | Точный контракт запроса и ограничение |
| --- | --- |
| `POST /send-code` | `email: string`, `is_login: bool` (default false). Success DTO в OpenAPI свободный; не выводить TTL или cooldown из отсутствующего поля без согласованной совместимости |
| `POST /verify-code` | `email: string`, `code: string`; необязательные nullable `device_name` (1–100), `device_type` (max 20). Код сохраняет ведущие нули |
| `POST /set-profile` | Обязательные `temp_token`, `username` (4–20 ASCII letters/digits/underscore), `display_name` (1–100); nullable `avatar_url` (max 2048), `device_name`, `device_type` |
| `POST /refresh-token` | JSON `refresh_token`; один активный refresh на session generation. Не логировать body или результат |
| `GET /users/me` | Access bearer; typed `UserResponse`; сверить `id` с ожидаемым аккаунтом до открытия его хранилища |
| `POST /users/logout` | Access bearer; локальная смена аккаунта не должна отправлять его pending-команды с токеном следующего аккаунта |
| `GET /chats/` | Access bearer; optional `include_hidden: bool`; success DTO свободный в OpenAPI и требует fixture/проверки фактической формы |
| `POST /chats/` | `type: string`; `participant_ids: UUID[]`, nullable title/description, `is_public`, `requires_approval` |
| `GET /messages/` | `chat_id: UUID`, `limit` 1–200 (default 100), optional `before: UUID` |
| `POST /messages/` | `chat_id: UUID`, стабильный `client_temp_id` (max 120); `text` max 16 384, attachments max 20, reply UUID, voice/view_once/TTL/sticker/GIF поля по `MessageSend` |
| `GET /messages/by-client-temp-id` | `chat_id: UUID` + неизменный `client_temp_id`; receipt не содержит sequence/revision/as_of_cursor; 404 не доказывает, что отправка не была принята |

В существующем собственном Swift auth adapter уже есть совместимое чтение
`is_new`, `temp_token`, `access_token`, `refresh_token`, `user_id`. Но OpenAPI
для auth success оставляет `{}`; эти fallback-правила нельзя автоматически
объявить новым строгим Rust-контрактом. Нужны версионированные fixtures всех
ветвей: существующий пользователь, новый профиль, refresh, revoke, ошибки и
потерянные ответы. `X-Nexus-Error-Format: 2` нормализует только validation 422;
он не нормализует все остальные HTTP-ошибки.

Сохраняются открытыми все [SC-01–SC-20](OPEN_CONTRACT_ISSUES_RU.md).
Повторный одинаковый архив не устраняет расхождение `event_ack`/`client_ack`,
не расширяет snapshot coverage и не доказывает production push/call readiness.
Эти ограничения требуют конкретных реализаций и проверок, но не сокращают
полный объём задачи и не отменяют разработку остальных разделов.


Повторная проверка **9 ноября 2026, 14:16 UTC**: GET `health/ready` и
`public/native-integration` снова завершились curl 28, HTTP 0, после примерно
5 секунд; TCP установился примерно за 0,263 секунды, TLS не завершился.
Проверка TLS не отключалась, credentials/POST не использовались. Версия deployment
по-прежнему не подтверждена с этой машины; это не доказательство глобального
отказа сервера. Private evidence: `readiness-recheck-20261109T141652Z`.
