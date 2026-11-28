# Nexus backend: публичная проверка 27 ноября 2026

UTC: **14:13:46–14:13:52**; Москва: **17:13:46–17:13:52**.

Один проход из четырёх документированных unauthenticated GET:
`/api/health/live`, `/api/health/ready`, `/api/public/native-integration`,
`/api/public/capabilities` на `https://api.nexus-corp.ru`.
Пути и отсутствие обязательной авторизации проверены по принятому OpenAPI.

## Наблюдение

- Системный DNS и curl разрешили хост в **176.115.139.80**; IPv6 не получен.
- TCP к 443 установился во всех четырёх запросах за **3–7 мс**.
- Отправлен TLS ClientHello, но TLS handshake не завершился за 5 секунд.
- Все попытки: **curl 28 / SSL connection timeout / HTTP 0**. Ответных
  HTTP-заголовков и JSON body нет.
- Проверка сертификата включена (`/etc/ssl/cert.pem`), `-k` не использовался.
  `ssl_verify_result=1` при незавершённом handshake **не считается доказательством
  неверного сертификата**: сертификат и успешный TLS обмен не квалифицированы.
- Redirects, retries, credentials и запись на сервер не использовались.
  Авторизация, WebSocket, сообщения, звонки, APNs и токены не затрагивались.

Это подтверждает достижимость TCP-порта из текущей сети, но не HTTP readiness,
версию deployment или работоспособность приложения. Это также **не доказательство
глобального outage**. Исход 5/6/9 ноября повторяется с этой машины; новых retries
по тем же адресам не делалось.

## Что требуется от сервера

Сначала проверить публичный TLS ingress/SNI **api.nexus-corp.ru**: должен
завершаться handshake и возвращаться JSON по указанным адресам. Затем нужны
фактические backend commit/OCI digest, OpenAPI/contract ID/hash и migration head,
успешные PostgreSQL/Redis/schema readiness и negotiated capability values.
Клиент не менял DNS, TLS, reverse proxy, feature flags или миграции.

Все **SC-01–SC-20** остаются открытыми: данный проход не подтверждает их исправление.
Ближайшие зависимости — SC-02 deployment identity и SC-03 capabilities. После
восстановления HTTPS нужны отдельно typed auth responses, durable message/replay
и ACK contract, upload recovery, Feed forwarding/realtime, push privacy и
физическая APNs/CallKit/TURN приёмка. Успешный health сам по себе эти условия
не закрывает. Контрактные расхождения перечислены в
[реестре открытых условий](OPEN_CONTRACT_ISSUES_RU.md).

## Evidence и ограничения

`result.json` содержит URL paths, exit/status, UTC и сетевые timings;
`*.curl.json`, `*.stderr`, `*.headers` сохраняют исходный curl output.
`dns.txt`, `curl-version.txt`, `intent.json` фиксируют окружение и границы.
Raw evidence сохранён в `.local/backend-readiness-20261127/`. SHA256 `result.json`: `0c0cf9a14cc546d88116e4a6d34a407efa388d25e9723ecc65c99bc535dc09db`. Публичный отчёт перенесён из проверенных результатов без изменения серверной конфигурации.

## Повтор 28 ноября

28 ноября в 09:00 МСК запрос к `/api/health/live` из этой сети установил TCP
соединение с `176.115.139.80` за 242 мс. Клиент ожидал завершения TLS семь
секунд и получил `curl 28` до получения HTTP-ответа. Остальные пути на том же
хосте в этот проход не вызывались. Для следующей проверки нужны рабочий TLS
для имени `api.nexus-corp.ru` и ответ health с действующего deployment.
