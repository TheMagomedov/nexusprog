# Nexus Figma Handoff Exporter

Этот набор выгружает Figma UI Kit в переносимый ZIP для Codex:

- полное дерево документа `file.json`;
- все страницы и узлы;
- компоненты, component sets и styles;
- variables, если тариф и права Figma разрешают;
- PNG/PDF всех экраноподобных фреймов;
- SVG/PNG компонентов;
- исходные image-fill assets;
- manifest с Figma node ID;
- готовый мастер-промт для Codex.

## Почему одного `.fig` или набора PNG недостаточно

`.fig` — проприетарный формат Figma. Figma не рекомендует сторонним инструментам
самостоятельно разбирать его. Codex может хранить `.fig` как резервную копию,
но для реализации ему полезнее JSON дерева, node IDs, screenshots, components,
styles и assets.

PNG показывает внешний вид, но не содержит:
- Auto Layout;
- constraints;
- component variants;
- hidden states;
- точных bounds;
- component relationships;
- style references.

Экспортёр собирает всё это вместе.

## Самый точный режим

1. Дублируй Community UI Kit в свои Drafts.
2. Подключи remote Figma MCP в Codex.
3. Дополнительно создай этот offline handoff.
4. Передай Codex и live Figma link, и ZIP.

Remote MCP остаётся лучшим способом дочитать конкретный node. ZIP нужен для:
- массового индексирования;
- локальной работы;
- visual regression;
- сохранения версии дизайна;
- предотвращения повторных MCP-запросов.

## Подготовка

### 1. Установи Python и requests

```bash
python3 -m pip install requests
```

### 2. Создай Personal Access Token в Figma

Токену нужен доступ на чтение содержимого файла. Не отправляй токен в чат и не
добавляй его в git.

В Terminal:

```bash
export FIGMA_ACCESS_TOKEN='ТВОЙ_ТОКЕН'
```

Токен останется только в текущем окне Terminal.

Экспортёр отправляет PAT/OAuth-заголовок только на точный origin
`https://api.figma.com:443/v1`. URL рендеров и image fills загружаются отдельной
сессией без токена, cookies и автоматических redirect-ов. Каждый redirect заново
проверяется, а размер, MIME type и сигнатура файла ограничены до записи готового
asset. По умолчанию один файл не может превышать 128 MiB.

### 3. Запусти экспорт

```bash
python3 figma_handoff_exporter.py   --file-url 'https://www.figma.com/design/E5yMyGPxRxBSmCxSZ672kU/Telegram-IOS-UI-Kit--Community-?node-id=2-4'   --output "$HOME/Desktop/NexusFigmaHandoff"   --scale 2   --export-components   --export-component-sets
```

Будут созданы:

```text
~/Desktop/NexusFigmaHandoff/
~/Desktop/NexusFigmaHandoff.zip
```

После завершения:

```bash
unset FIGMA_ACCESS_TOKEN
```

## Более полный, но тяжёлый экспорт

```bash
python3 figma_handoff_exporter.py   --file-url 'https://www.figma.com/design/E5yMyGPxRxBSmCxSZ672kU/Telegram-IOS-UI-Kit--Community-?node-id=2-4'   --output "$HOME/Desktop/NexusFigmaHandoff"   --scale 2   --screen-formats png,pdf   --component-formats svg,png   --export-components   --export-component-sets   --export-sections   --export-all-large-frames
```

`--export-all-large-frames` может создать очень большой пакет.

## Ограничения Figma

- Владелец файла может запретить копирование и экспорт.
- REST API имеет rate limits.
- Variables REST API может быть недоступен на текущем тарифе.
- При недоступных variables используй remote Figma MCP `get_variable_defs`.
- Community UI Kit может содержать сторонние изображения и шрифты — проверь
  лицензии перед коммерческим релизом.
- Не передавай пользователю файлы шрифтов. Используй системные или
  лицензированные шрифты, установленные в среде разработки.

## Что отправить Codex

1. Репозиторий Nexus.
2. Распакованную папку `NexusFigmaHandoff` в:
   `DesignReference/Figma/TelegramIOSUIKit/`
3. Figma URL.
4. Подключённый remote Figma MCP.
5. Содержимое `CODEX_MASTER_PROMPT.md`.

Лучше не давать Codex только ZIP: распакуй пакет внутрь репозитория, чтобы агент
мог искать по JSON и manifest обычными файловыми инструментами.
