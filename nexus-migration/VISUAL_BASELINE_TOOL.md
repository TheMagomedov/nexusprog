# Сборщик снимков XCTest

`collect_visual_baseline.py` читает завершённый `.xcresult` и создаёт отдельный
каталог image attachments, SHA256, размеров и результатов тестов. Он не запускает
приложение/тесты, не управляет Simulator и не сравнивает пиксели.

Требования: Python 3.10+ и выбранный Xcode с `xcresulttool` schemas `0.1.0`.
Команды проверены по локальным `xcresulttool help export attachments`,
`help get test-results` и `--schema`; используется документированный интерфейс
`export attachments`, `get test-results summary/tests/test-details`.

После завершения нового synthetic QA run:

```sh
python3 nexus-migration/collect_visual_baseline.py \
  nexus-migration/.local/baseline-20261020/Visual.xcresult \
  nexus-migration/.local/baseline-20261020/visual-export \
  --expected-device-id 9DE10D6F-AD57-4BCF-9807-849F2D634D8D
```

Output directory должен быть новым; скрипт не сливает и не заменяет предыдущий
экспорт. `build-info.json` создаётся отдельно владельцем прогона, не выводится
из предположений о бинарнике. Без `--expected-device-id` сборщик не проверяет,
что указан именно выделенный QA simulator.

Использовать только результаты с вымышленными данными QA. Скрипт не распознаёт
и не ретуширует персональные данные внутри изображения. Проверка device ID
не доказывает synthetic происхождение содержимого; этот режим обеспечивает
владелец прогона. Рабочие пользовательские `.xcresult` не передавать.

Выход:

- `manifest.json`: test name/identifier/title, относительный путь, SHA256,
  ширина/высота, размер, устройство/configuration/repetition, связь с failure.
- `screenshots/`: только обнаруженные PNG/JPEG image attachments.
- `metadata/summary.json`: объявленный XCTest итог и исходные счётчики.
- `metadata/tests.json`: иерархия тестов/повторов с результатами и устройствами.
- `metadata/tests/<id-hash>.json`: результаты и run hierarchy для тестов
  с экспортированными attachments.

Экспортируются все доступные attachments, не только failure attachments:
иначе успешные baseline-снимки потерялись бы. `xcresulttool` пишет временный
каталог, из него копируются только PNG/JPEG и нормализованные metadata.
Видео, логи, AX dumps, выражения assertions, source excerpts и произвольный
текст ошибок не публикуются. Остальные вложения перечисляются как excluded.
Временные исходные exports удаляются по окончании или ошибке.

PNG размеры берутся из IHDR, JPEG — из frame header. Это не полное декодирование
и не проверка качества изображения. Любое PNG/JPEG attachment может быть
снимком или прикреплённым изображением; manifest честно обозначает его как
`xctest_image_attachment`. Отбор эталонных кадров в
`visual-baseline/2026-10-20` выполняется отдельно после просмотра.

`testStatus` относится к **aggregate test case**, не к конкретному кадру или
повтору. Повторы и их результаты сохраняются в metadata; успешный повтор не
переписывает failure-флаг снимка. `Passed`, `Failed`, `Skipped`,
`Expected Failure` и `unknown` сохраняются; отсутствие статуса не считается
успехом. Даже полный PASS означает только выполненные runtime assertions.
`pixelParityVerified` всегда `false`: геометрия, цвет, анимация и визуальный
паритет проверяются отдельным процессом из `VISUAL_CONTRACT.md`.

Успешный exit code означает успешный сбор inventory, а не успешный UI run.
Итог run и отдельные статусы нужно читать из manifest. Нулевое число снимков
сохраняет warning и не выдаётся за готовый визуальный baseline.
