#!/usr/bin/env python3
"""Validate the feature catalogue and render its reviewable Russian map.

--check runs without an initialized native checkout. --verify-evidence also
checks source paths/line numbers locally; neither option qualifies runtime UI.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path, PurePosixPath
import re
import sys
from urllib.parse import quote

STATUSES = {
    "local_implemented": "Локально реализовано",
    "source_present_unverified": "Исходники есть; сценарий не подтверждён",
    "backend_pending": "Нужен серверный контракт/транспорт",
    "disabled_by_design": "Намеренно отключено",
    "historical_only": "Только историческая реализация",
}
PREFIXES = [
    "NAV", "FEED", "CHAT", "COMPOSER", "MEDIA", "GROUP", "CHANNEL", "CALL",
    "STORY", "AUTH", "SETTINGS", "QR", "DATA", "SYNC", "SECURITY", "PLATFORM",
    "CORE",
]
FIELDS = {"id", "area", "name", "status", "evidence", "acceptance", "target"}


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def evidence_parts(value: str) -> tuple[str, int | None]:
    match = re.fullmatch(r"(.+):([1-9][0-9]*)", value)
    path, line = (match[1], int(match[2])) if match else (value, None)
    parts = PurePosixPath(path)
    require(
        not parts.is_absolute() and ".." not in parts.parts
        and not any(character in path for character in "\r\n\\\0")
        and path == parts.as_posix() and path not in ("", "."),
        f"Unsafe evidence path: {value!r}",
    )
    return path, line


def load_features(directory: Path, root: Path, verify_evidence: bool) -> list[dict]:
    features, seen = [], set()
    files = sorted(directory.glob("*.json"))
    require(bool(files), "No catalogue files")
    for file in files:
        document = json.loads(file.read_text(encoding="utf-8"))
        require(isinstance(document, dict) and set(document) == {"features"},
                f"{file.name}: expected a features object")
        require(isinstance(document["features"], list) and bool(document["features"]),
                f"{file.name}: empty/non-list features")
        for feature in document["features"]:
            require(isinstance(feature, dict) and set(feature) == FIELDS,
                    f"{file.name}: unexpected feature fields")
            identifier = feature["id"]
            require(isinstance(identifier, str) and
                    re.fullmatch(r"[A-Z]+-[0-9]{3}", identifier) is not None,
                    f"{file.name}: invalid feature ID")
            require(identifier not in seen, f"Duplicate feature ID: {identifier}")
            seen.add(identifier)
            for key in ("area", "name", "status", "target"):
                require(isinstance(feature[key], str) and bool(feature[key].strip()),
                        f"{identifier}: missing {key}")
            require(feature["status"] in STATUSES, f"{identifier}: unknown status")
            for key in ("evidence", "acceptance"):
                require(isinstance(feature[key], list) and bool(feature[key]) and
                        all(isinstance(item, str) and bool(item.strip()) for item in feature[key]),
                        f"{identifier}: missing/non-string {key}")
                require(len(feature[key]) == len(set(feature[key])),
                        f"{identifier}: duplicate {key} entry")
            for evidence in feature["evidence"]:
                path, line = evidence_parts(evidence)
                if verify_evidence:
                    source = root / path
                    require(source.is_file(), f"{identifier}: missing evidence {path}")
                    require(source.resolve().is_relative_to(root.resolve()),
                            f"{identifier}: evidence escapes repository {path}")
                    if line is not None:
                        count = len(source.read_bytes().splitlines())
                        require(line <= count, f"{identifier}: line {line} exceeds {path} ({count})")
            features.append(feature)
    return sorted(features, key=lambda item: (
        PREFIXES.index(item["id"].split("-")[0])
        if item["id"].split("-")[0] in PREFIXES else len(PREFIXES),
        item["id"],
    ))


def inline(value: str) -> str:
    return value.replace("\n", " ").replace("|", r"\|")


def source_link(value: str) -> str:
    path, line = evidence_parts(value)
    label = path.replace("[", r"\[").replace("]", r"\]")
    # Markdown source links remain useful both in a local checkout and on GitHub.
    url = "../" + quote(path, safe="/._-")
    if line is not None:
        label += f":{line}"
        url += f"#L{line}"
    return f"[{label}]({url})"


def render(features: list[dict]) -> str:
    counts = Counter(feature["status"] for feature in features)
    areas: dict[str, list[dict]] = {}
    for feature in features:
        areas.setdefault(feature["area"], []).append(feature)
    output = [
        "# Карта функций Nexus",
        "",
        "Эталон: **1.1.0 (259)**, сохранённый commit "
        "`d99a1e7282567de49d2fc83d2119232684ead876`. "
        "Карта составлена 20 октября 2026 года по текущим исходникам и release-документам.",
        "",
        f"В каталоге **{len(features)} сценариев** в **{len(areas)} областях**. "
        "Это реестр для сохранения поведения, а не отчёт о завершённом переносе. "
        "Новый полный проход всех экранов ещё предстоит. "
        "Критерии ниже — будущая приёмка новой реализации; наличие исходника "
        "не означает, что сценарий проверен на устройстве или доступен без сервера.",
        "",
        "[План перехода](PLAN.md) · [Визуальный контракт](VISUAL_CONTRACT.md) · "
        "[Границы независимости](INDEPENDENCE.md) · [Первый Rust-модуль](../nexus-core/README.md)",
        "",
        "## Состояние исходного приложения",
        "",
        "| Статус | Количество |",
        "| --- | ---: |",
    ]
    output.extend(f"| `{status}` — {label} | {counts[status]} |"
                  for status, label in STATUSES.items())
    output.extend([
        "",
        "`local_implemented` означает найденную локальную реализацию в активном пути, "
        "а не новый успешный UI-прогон. `source_present_unverified` требует проверки "
        "доступности и поведения. `backend_pending` сохраняет требование к продукту, "
        "но не обещает его работу в offline preview. `disabled_by_design` фиксирует "
        "намеренное текущее ограничение. `historical_only` не включается в паритет "
        "активного приложения без отдельного решения.",
        "",
        "## Области",
        "",
        "| Область | Сценариев |",
        "| --- | ---: |",
    ])
    output.extend(f"| [{inline(area)}](#area-{index}) | {len(items)} |"
                  for index, (area, items) in enumerate(areas.items(), start=1))
    output.extend([
        "",
        "Каждый ID остаётся постоянным. Новые находки добавляются в каталог до "
        "замены соответствующего экрана/модуля. Полный перенос ID требует проверки "
        "данных, перезапуска, отмены/ошибки, изоляции аккаунтов, внешнего вида и "
        "происхождения реализации по общему Definition of Done в плане.",
    ])
    for index, (area, items) in enumerate(areas.items(), start=1):
        output.extend(["", f'<a id="area-{index}"></a>', "", f"## {inline(area)}"])
        for feature in items:
            output.extend([
                "",
                f"### {feature['id']} — {inline(feature['name'])}",
                "",
                f"**Сейчас:** `{feature['status']}` — {STATUSES[feature['status']]}.",
                "",
                f"**Новая реализация:** {inline(feature['target'])}",
                "",
                "**Приёмка:**",
                "",
            ])
            output.extend(f"- {inline(item)}" for item in feature["acceptance"])
            output.extend([
                "",
                "**Источники:** " + "; ".join(source_link(item) for item in feature["evidence"]) + ".",
            ])
    output.extend([
        "",
        "---",
        "",
        "Сгенерировано из `catalogue/*.json` командой "
        "`python3 nexus-migration/render_catalogue.py`. "
        "Проверка актуальности: `--check`; дополнительная проверка локальных "
        "исходников/номеров строк: `--verify-evidence`. "
        "Эти проверки не исполняют приложение.",
        "",
    ])
    return "\n".join(output)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--verify-evidence", action="store_true")
    args = parser.parse_args()
    directory = Path(__file__).resolve().parent
    features = load_features(directory / "catalogue", directory.parent, args.verify_evidence)
    content = render(features)
    destination = directory / "FEATURE_MAP.md"
    if args.check:
        require(destination.is_file() and destination.read_text(encoding="utf-8") == content,
                "FEATURE_MAP.md is stale; run render_catalogue.py")
    else:
        destination.write_text(content, encoding="utf-8")
    print(json.dumps({
        "result": "PASS", "features": len(features),
        "statuses": dict(Counter(feature["status"] for feature in features)),
        "evidenceFilesChecked": args.verify_evidence, "runtimeVerified": False,
    }, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(f"Catalogue FAILED: {error}", file=sys.stderr)
        raise SystemExit(1)
