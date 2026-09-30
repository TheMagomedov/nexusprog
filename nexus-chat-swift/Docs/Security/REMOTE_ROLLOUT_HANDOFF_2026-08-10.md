# Nexus iOS — remote rollout / kill switch handoff

Дата: 2026-08-10

Canonical status: **CLIENT PHASE A IMPLEMENTED / RELEASE-INACTIVE;
PRODUCTION UNAVAILABLE; CB-003 OPEN**.

Реализованные parser, trust-state и storage primitives находятся в отдельном
`NexusRollout` target, который не является library product и не входит в
dependency graph приложения.

Этот документ задаёт проверяемый контракт для будущей реализации. Он не
подтверждает наличие production backend, endpoint, signing key или работающего
remote kill switch. В текущем клиенте `remoteKillSwitch` должен оставаться
`unavailable` до выполнения всех stop criteria ниже.

## 1. Подтверждённое состояние клиента

- `Sources/NexusAppFeature/NexusAppCoordinator.swift` содержит локальный
  `NexusBuildRolloutManifest`; `bundledProduction` — статически собранная
  конфигурация, а `NexusRemoteKillSwitchState` не получает remote authority.
- `NexusApp/NexusApp.swift` запускает coordinator с `bundledProduction`.
- `Sources/NexusRollout` содержит strict parser, Ed25519 verification primitive,
  route lattice, context/time/replay acceptance state, opaque account cache и
  monotonic Keychain record. Единственный public verifier использует пустой
  compile-time key registry; test/provider/store injection остаётся
  module-internal.
- Подпись создаёт только signature-verified token. Effective routes принимают
  отдельный unforgeable module-internal accepted token, который появляется лишь после exact
  environment/platform/bundle/build/account, trusted-time, replay и durable
  commit checks. Accepted token, state machine, outcomes и resolver недоступны
  приложению: иначе сохранённый token стал бы authority после expiry/revocation.
  Trust/context types имеют redacted debug/reflection boundary.
- `Package.swift` разрешает `NexusRollout` только собственному test target;
  `NexusAppFeature`, `NexusMessaging`, Xcode app target и Release artifact его
  не потребляют. Canonical verifier блокирует production key/test fixture,
  fetch/origin/command/logging path, runtime factory и positive readiness claim.
- Rollout захватывается несколькими долгоживущими consumers: call runtime,
  story store, realtime policy и admission checks. До активации remote manifest
  им нужен явно протестированный transition/reconciliation path; одной замены
  значения при старте недостаточно.
- Наличие legacy/Flutter fallback в production binary не подтверждено. Remote
  policy не вправе маршрутизировать в отсутствующую реализацию.

### 1.1. Локальное evidence Phase A

На 2026-08-10 локально зафиксированы следующие точные результаты:

- `swift test --disable-sandbox --filter RemoteRollout` — **42 tests / 5 suites /
  0 failures**;
- `bash scripts/tests/rollout_release_gate_tests.sh` — **2 positive / 41
  negative PASS**;
- `swift build --disable-sandbox -c release --target NexusRollout` — **PASS**
  для host macOS Release target;
- `swift build --disable-sandbox --scratch-path
  /private/tmp/nexus-rollout-ios-sim-build --triple
  arm64-apple-ios18.0-simulator --sdk
  /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator26.5.sdk
  -c release --target NexusRollout` — **PASS**, explicit arm64 iOS Simulator
  SwiftPM Release cross-compile;
- `swift build --disable-sandbox --scratch-path
  /private/tmp/nexus-rollout-ios-device-build --triple arm64-apple-ios18.0
  --sdk
  /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.5.sdk
  -c release --target NexusRollout` — **PASS**, explicit arm64 iPhoneOS SDK
  SwiftPM Release cross-compile.

Source-boundary и boundary-verifier checks также прошли. Canonical Release
generic iOS Simulator app build и `verify_rollout_release_artifact` прошли;
artifact scan не обнаружил `NexusRollout`, rollout schema/signature-domain/
authority-domain, Keychain service или test `kid`/seed markers в Release app
artifact. iPhoneOS SDK cross-compile доказывает только компилируемость target:
это не signed build, не запуск на физическом устройстве и не evidence runtime
Data Protection/Keychain behavior.

Unit/contract tests и проверка реально собранного artifact являются решающим
локальным evidence для заявленной Phase A boundary. Grep/source sentinels и
mutation gate — defense-in-depth: они полезны против случайного wiring/leak,
но сами по себе не заменяют tests, artifact inspection или device/staging
qualification.

## 2. Trust boundary: policy, а не remote command path

Remote authority может только сузить заранее скомпилированный allowlist:

- допустимы только известные feature IDs и enum route
  `disabled | shadow | canary | native`;
- неизвестные, повторяющиеся или отсутствующие обязательные поля отклоняют весь
  manifest;
- запрещены произвольные URL, selectors, scripts, регулярные выражения,
  сообщения пользователю, ключи, entitlement, retry/timing параметры и любые
  исполняемые payload;
- remote policy не может обойти build eligibility, schema/security gate,
  entitlement или включить отсутствующий handler;
- push/WebSocket может быть только сигналом invalidation; authority получается
  отдельным authenticated HTTPS fetch с exact origin и без redirects;
- парсинг строгий, с ограничением envelope до 32 KiB и без permissive
  forward-compatibility.

Эффективный route вычисляется как наиболее ограничивающий результат:

`local eligibility ∩ compiled maximum ∩ accepted global ∩ accepted account ∩ dependencies`.

Отсутствующий feature считается `disabled`. Глобальный `canary` запрещён:
canary требует подписанного account-bound решения.

## 3. Версионированный подписанный envelope

Transport JSON должен иметь ровно следующие поля:

```json
{
  "schema": "nexus.rollout.envelope.v1",
  "kid": "<PRODUCTION_KID_TBD>",
  "payload": "<base64url exact payload bytes>",
  "signature": "<base64url Ed25519 signature>"
}
```

Подпись Ed25519 проверяется до декодирования policy над байтами
`NEXUS-ROLLOUT-MANIFEST-V1\0 || payload`. Public key должен быть pinned в
приложении через `Curve25519.Signing.PublicKey`; реальный production `kid` и
32-byte public key отсутствуют и здесь намеренно не определены. Test keys не
могут попадать в production configuration.

Payload — strict UTF-8 JSON. Подписываются и проверяются его точные decoded
bytes, поэтому порядок ключей или повторная сериализация не участвуют в
проверке. Payload v1 содержит только:

- `schema`, `version` (decimal `UInt64` string), `manifest_id` (UUID);
- `environment`, `platform`, `bundle_id`, `min_build`, `max_build`;
- `scope`: `global` либо `account` с точным opaque account binding;
- `issued_at`, `expires_at` в UTC;
- `policy`: `normal` либо `disable_all`;
- уникальный список `features` из `{ "id": <allowlisted enum>, "route": <enum> }`.

Environment, platform, bundle/build range и account binding должны совпадать до
применения. Authoritative global/account fetch routes, auth, cache validators и
error schema — **TBD backend**; этот документ не придумывает production URLs.

## 4. Replay, expiry, offline и cache

- Применяется только строго большая `version`. Та же version с тем же digest —
  idempotent; та же version с другим digest — ABA/replay rejection; меньшая —
  replay rejection. Rotation ключа не сбрасывает watermark.
- Положительное разрешение действует только при приемлемом времени и до
  `expires_at`. Clock rollback или недостоверные часы запрещают новое включение.
- Более ограничивающее решение (`disable_all`/feature disable) хранится sticky и
  не снимается из-за expiry, offline, crash или отката часов. Снять его может
  только корректно подписанная manifest с большей version.
- При отсутствии валидной last-known-good manifest используется отдельный
  product-approved bundled **safe fallback**. До его утверждения remote rollout
  не активируется; текущий bundled behavior не переименовывается задним числом
  в доказанный safe fallback.
- LKG записывается атомарно с
  `completeUntilFirstUserAuthentication`, исключается из backup и проверяется
  заново при чтении. Monotonic watermark, digest и sticky
  restrictions хранятся в non-synchronizable Keychain с
  `AfterFirstUnlockThisDeviceOnly`. Phase A проверяет fail-closed ordering для
  покрытых crash windows, но это не единая cross-process cache↔Keychain
  transaction.
- И file cache, и Keychain используют один opaque namespace token, связанный с
  точными `environment + platform + bundleID + scope`; одного scope или account
  binding недостаточно для разделения authority domains.
- Account cache строго разделён по opaque account binding; Phase A имеет
  discard primitive, но production logout/account-deletion policy ещё не
  утверждена. Простое удаление и envelope, и watermark может открыть replay
  старой версии, если binding когда-либо используется повторно. Переключение
  A→B не имеет права использовать решение A.

Emergency rollback — это подписанный manifest с **большей** version и более
ограничивающей policy, а не серверный downgrade. Re-enable также требует большей
version, валидного времени и всех локальных gates.

## 5. Runtime transitions

Новый restrictive manifest сначала закрывает admission новых операций, затем
typed compile-time handlers приводят активные подсистемы к безопасной границе.
Нет универсального callback/selector dispatch. Минимально нужны отдельные
правила для calls, realtime, stories, messaging и authentication; незавершённая
операция не должна переходить между account scopes. Positive enable применяется
только после полной подготовки конкретного consumer и никогда не подменяет
локальную security validation.

## 6. Разделение работ

| Область | Статус | Что допустимо сделать |
| --- | --- | --- |
| Strict models/parser, Ed25519 verifier, route lattice, time/replay state machine | CLIENT PHASE A IMPLEMENTED / RELEASE-INACTIVE | Accepted/state/resolver остаются internal; test private key не является release input |
| Protected atomic cache, Keychain watermark, account isolation | CLIENT PHASE A IMPLEMENTED / RELEASE-INACTIVE | Сохранять module-internal construction; physical locked-state/file-protection evidence остаётся обязательным |
| Central runtime lease/generation owner, transition planner и refactor immutable consumers | CLIENT-ONLY / NOT IMPLEMENTED | Добавить expiry/revocation-aware admission facade и typed reconciliation APIs без generic callback dispatch |
| Production activation, exact safe fallback | PROPOSED / BLOCKED | Требует product/security решения и всех stop criteria |
| Fetch routes/auth/ETag/error/TTL/skew contract | SERVER / UNVERIFIED | Нужны authoritative contract и sanitized signed fixtures |
| Production key, HSM custody, rotation/revocation | SECURITY+SERVER / UNVERIFIED | Нужны реальный pinned public key/`kid`, owner и runbook; private key клиенту не передаётся |
| Cohort/account assignment, monotonic issuer, dashboards/on-call drill | SERVER+OPS / UNVERIFIED | Нужны staging evidence и emergency exercise |

Логи/метрики могут содержать только environment, schema/version, `kid`,
результат проверки, rejection reason enum, age и hashed manifest ID. Нельзя
логировать payload/signature, account ID, auth headers, endpoint query,
feature/cohort membership или Keychain material.

### 6.1. Activation blockers, не закрытые Phase A

До любого production wiring нужны все следующие решения и проверки:

- один generation/lease-aware admission owner должен быть единственным
  владельцем accepted authority; каждый admission и security-relevant commit
  проверяет, что token всё ещё current для generation, lease, account и
  restrictive state, а consumer не может сохранить timeless token;
- production caller не может выбирать clock sample/trust, environment, bundle,
  build, account context, time policy, dependency policy или compiled maximum.
  Их формирует composition/runtime owner из текущей сессии и compile-time
  configuration; test injection остаётся недоступной app graph;
- file envelope и Keychain watermark/sticky state требуют одного transaction
  owner и доказанной cross-process serialization/recovery. Нынешние actor и
  process-local lock/CAS не являются общей транзакцией cache↔Keychain;
- logout/deletion/reinstall policy должна определить durable replay watermark
  или tombstone для ранее использованного binding, crash recovery и момент
  допустимого удаления. Альтернатива возможна только при доказанно
  high-entropy, never-reused account binding;
- path-based ownership/symlink checks оставляют TOCTOU boundary. До activation
  нужен descriptor-relative `openat`/`fstatat`/`renameat`/`unlinkat` family
  design с `O_NOFOLLOW`, directory-FD ownership и hostile cross-process swap
  tests;
- monotonic issuer contract должен определить exhaustion при `UInt64.max`,
  version epoch/migration без replay reset и поведение на install-over/key
  rotation. Emergency restrictive manifest обязан иметь допустимый higher
  version и non-regressing `issued_at`; нельзя обходить time/replay checks под
  видом инцидента;
- после long-offline/reboot/discontinuous-clock состояния нужен отдельный
  authenticated trusted-time re-anchor protocol. Remote manifest не может сам
  выдать себе time trust или восстановить positive authority; sticky
  restrictions при этом сохраняются;
- account binding должен быть opaque, high-entropy и never reused. Если source
  identifier имеет низкую энтропию, filesystem/Keychain namespace нужно
  получать через device-secret HMAC, а не через публично перебираемый bare
  digest;
- остаются обязательными production public key/`kid`, HSM custody и rotation,
  authenticated exact-origin fetch, approved bundled safe fallback, typed
  consumer transitions, physical-device locked/background evidence, staging /
  TestFlight matrix и measured emergency disable/re-enable drill.

Ни один из этих пунктов не подтверждает существование backend/server support,
production key, device-runtime file protection или operational kill switch;
они перечислены именно как activation blockers.

## 7. Acceptance и negative matrix

Текущие client unit/property tests подтверждают только локальные части матрицы:

- `ROLL-001`: compiled/local/global/account intersection, missing-feature closed,
  global-canary denial и exact account context;
- `ROLL-003/004`: LKG expiry, sticky restrictions, monotonic higher-version,
  idempotency, lower-version и equal-version/different-digest ABA;
- `ROLL-005`: opaque account namespaces, A/B isolation и account-state discard
  на уровне target; app logout/deletion integration ещё не подключена;
- `ROLL-006`: atomic file/cache failure, corrupt/missing cache и durable commit
  boundary; transport `304`/timeout отсутствует вместе с fetch layer;
- `ROLL-008`: strict signature/schema/encoding/context/time/cache corpus и
  release-boundary mutation corpus; redirect/origin и locked-device evidence
  остаются незакрытыми.

Это не переводит ни один acceptance ID в полный production PASS. `ROLL-002` и
`ROLL-007` требуют runtime consumers и staging drill, которых в Phase A нет.

- `ROLL-001`: валидные global+account manifests дают только locally permitted
  effective routes; missing feature остаётся disabled.
- `ROLL-002`: fresh/foreground emergency disable немедленно закрывает admission
  и безопасно reconciles активные typed consumers.
- `ROLL-003`: offline matrix доказывает valid LKG, expired positive fallback и
  сохранение sticky kill после expiry/relaunch.
- `ROLL-004`: только корректная higher-version manifest восстанавливает feature;
  lower/equal-different ABA и key-rotation replay отклоняются.
- `ROLL-005`: account A/B switch, logout и deletion не переносят account policy,
  cache или telemetry между scopes.
- `ROLL-006`: `304 Not Modified`, timeout, malformed response и atomic-write
  crash не продлевают expiry и не повреждают предыдущую LKG.
- `ROLL-007`: staging drill измеряет fetch → verify → admission close → typed
  reconciliation и последующий higher-version recovery.
- `ROLL-008`: negative corpus покрывает bad signature/key/length/base64,
  unknown/duplicate fields/features, wrong schema/environment/platform/bundle/
  build/account, invalid time range, redirect/origin mismatch, oversized payload,
  replay, clock rollback, corrupted cache и device-locked Keychain.

Каждый тест должен проверять и effective route, и отсутствие чувствительных
данных в logs/metrics. Signed-device evidence обязательно для file protection,
locked-state и background/foreground transitions.

Release-boundary negative corpus отдельно мутирует Package/Xcode dependency,
late test consumer, source remap, app import, test seed/`kid`, private key,
network/socket/origin/non-file URL, Bundle/env configuration,
selector/command/logging, authority namespace field omission,
caller-selected verifier/store/cache, trust-token factory/extension,
alternate production key/signature provider,
pre-acceptance/default routing, canary/shadow-hole removal, artifact marker и
positive marketing claim. Эти scans
являются defense-in-depth sentinel, а не заменой Swift tests, artifact review
или signed-device evidence.

## 8. Stop criteria

Не менять `remoteKillSwitch` с `unavailable`, не включать network fetch и не
закрывать `CB-003`, пока одновременно не выполнены:

1. утверждены exact global/account routes, auth, validators, TTL/skew и
   sanitized positive/negative fixtures;
2. предоставлены production public key/`kid`, HSM custody, rotation/revocation
   owner и incident runbook без передачи private key;
3. утверждены compiled maximum и bundled safe fallback для каждого feature;
4. все долгоживущие consumers имеют typed transition/reconciliation tests;
   единый generation/lease admission owner делает current-token check на
   admission/commit и не позволяет caller выбирать clock/context/policy или
   удерживать accepted authority после expiry, generation change, account
   switch или restrictive update;
5. `ROLL-001...ROLL-008` проходят в unit/integration, staging, TestFlight и
   необходимой signed-device matrix;
6. утверждены и протестированы cross-process cache↔Keychain transaction,
   logout replay watermark/tombstone, descriptor-relative filesystem access,
   `UInt64` epoch/exhaustion, emergency `issued_at`, long-offline re-anchor и
   high-entropy binding/HMAC semantics;
7. проверены redacted observability, alerting, on-call ownership и emergency
   disable/re-enable drill.

При невыполнении любого пункта клиент остаётся на текущей bundled policy; remote
positive enable не допускается. Это design handoff, не backend contract, не
security sign-off и не свидетельство production readiness.
