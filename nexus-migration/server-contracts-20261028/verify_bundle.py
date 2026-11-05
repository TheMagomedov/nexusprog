#!/usr/bin/env python3
"""Offline integrity/coverage check; does not execute source archive material."""
from __future__ import annotations

import hashlib
import json
import argparse
from pathlib import Path, PurePosixPath
import stat
import zipfile


METHODS = frozenset({"get", "put", "post", "delete", "patch", "head", "options", "trace"})
EXPECTED_ARCHIVE_SHA256 = "6b22b0ae04453fdba784335f1cf9f881e551e4ef89a3de2ed4280c4cfd50266e"
EXPECTED_OPENAPI_SHA256 = "70af203815e7e1f1bb54a6d45fa34bc3b318ea2569d6f1863b1b3ff4794f0a31"
EXPECTED_BASELINE_SHA256 = "3e5459fcb9bfb6142a18ec3de99f9479e9da0755341b813f2345e5b7d304fa66"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_json(path: Path) -> object:
    def unique_keys(pairs: list[tuple[str, object]]) -> dict[str, object]:
        result: dict[str, object] = {}
        for key, value in pairs:
            require(key not in result, f"Duplicate JSON key: {key}")
            result[key] = value
        return result

    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)


def validate_refs(value: object, document: dict) -> int:
    count = 0
    if isinstance(value, dict):
        if "$ref" in value:
            ref = value["$ref"]
            require(isinstance(ref, str) and ref.startswith("#/"), "Nonlocal schema reference")
            target = document
            for part in ref[2:].split("/"):
                key = part.replace("~1", "/").replace("~0", "~")
                require(isinstance(target, dict) and key in target, f"Unresolved schema ref: {ref}")
                target = target[key]
            count += 1
        count += sum(validate_refs(child, document) for child in value.values())
    elif isinstance(value, list):
        count += sum(validate_refs(child, document) for child in value)
    return count


def index_operations(api: dict) -> list[dict]:
    result = []
    for path, item in sorted(api["paths"].items()):
        for method, operation in sorted(item.items()):
            if method not in METHODS:
                continue
            parameters = item.get("parameters", []) + operation.get("parameters", [])
            result.append({
                "method": method.upper(), "path": path,
                "operation_id": operation.get("operationId"),
                "tags": operation.get("tags", []),
                "parameters": [
                    {"in": p.get("in"), "name": p.get("name"),
                     "required": p.get("required", False), "schema": p.get("schema", {})}
                    for p in parameters
                ],
                "request_content_types": sorted(operation.get("requestBody", {}).get("content", {})),
                "responses": {
                    status: {
                        "content_types": sorted(response.get("content", {})),
                        "schemas": {kind: content.get("schema", {})
                                    for kind, content in response.get("content", {}).items()},
                    }
                    for status, response in sorted(operation.get("responses", {}).items())
                },
                "security": operation.get("security", api.get("security", [])),
                "runtime_verified": False,
            })
    return result


def verify(root: Path) -> dict[str, int]:
    manifest = read_json(root / "manifest.json")
    require(manifest["format_version"] == 1, "Unknown manifest format")
    require(manifest["source_archive_sha256"] == EXPECTED_ARCHIVE_SHA256, "Archive identity changed")
    entries = manifest["archive_files"]
    require(len(entries) == 28, "Archive inventory changed")
    seen: set[str] = set()
    retained: set[str] = set()
    for entry in entries:
        path = PurePosixPath(entry["archive_path"])
        require(not path.is_absolute() and ".." not in path.parts, "Unsafe archive path")
        require(str(path) not in seen, "Repeated archive path")
        seen.add(str(path))
        if entry["retained"]:
            local = "source/" + str(path)
            require(entry["local_path"] == local, "Local source path mismatch")
            file = root / local
            require(file.is_file() and not file.is_symlink(), "Missing or symlinked source")
            require(file.stat().st_size == entry["bytes"], f"Source size mismatch: {local}")
            require(sha256(file) == entry["sha256"], f"Source digest mismatch: {local}")
            retained.add(local)
    actual = {p.relative_to(root).as_posix() for p in (root / "source").rglob("*") if p.is_file()}
    require(actual == retained and len(retained) == 19, "Retained source inventory differs")

    contracts = root / "source/contracts"
    api = read_json(contracts / "openapi.json")
    compatibility = read_json(contracts / "compatibility.json")
    features = read_json(contracts / "feature-inventory.json")
    index = read_json(root / "operation-index.json")
    require(sha256(contracts / "openapi.json") == EXPECTED_OPENAPI_SHA256, "OpenAPI changed")
    require(compatibility["openapi_sha256"] == EXPECTED_OPENAPI_SHA256, "Compatibility OpenAPI mismatch")
    require(index["openapi_sha256"] == EXPECTED_OPENAPI_SHA256, "Index OpenAPI mismatch")
    require(features["baseline_sha256"] == EXPECTED_BASELINE_SHA256, "Feature baseline mismatch")
    require(sha256(root.parent / "NEXUS_BACKEND_HANDOFF_RU.md") == EXPECTED_BASELINE_SHA256,
            "Original backend handoff differs from feature inventory baseline")
    require(api["openapi"] == "3.1.0", "OpenAPI version changed")
    require(api["x-nexus-contract"]["id"] == "nexus-native-backend-delta/1", "Contract ID differs")
    operations = index_operations(api)
    require(len(api["paths"]) == index["path_count"] == 282, "Path coverage changed")
    require(len(operations) == index["operation_count"] == 340, "Operation coverage changed")
    require(operations == index["operations"], "Derived operation index drift")
    by_key = {(o["method"], o["path"]): o["operation_id"] for o in operations}
    require(len({o["operation_id"] for o in operations}) == 340, "Duplicate operation ID")
    history = compatibility["historical_operations"]
    additional = compatibility["additional_operations"]
    require(len(history) == 300 and len(additional) == 43, "Compatibility coverage changed")
    present = 0
    for row in history:
        key = (row["old_method"], row["old_path"])
        require((key in by_key) == row["current_present"], "Historical route presence mismatch")
        if row["current_present"]:
            present += 1
            require(by_key[key] == row["current_operation_id"] == row["old_operation_id"],
                    "Historical operation ID mismatch")
    require(present == 297, "Historical count changed")
    for row in additional:
        require(by_key.get((row["method"], row["path"])) == row["operation_id"],
                "Additional route mismatch")
    require(features["feature_count"] == len(features["features"]) == 239, "Feature count changed")
    require(len({row["feature_id"] for row in features["features"]}) == 239, "Duplicate feature ID")
    require(all(row["assessment_status"] == "not_evaluated" for row in features["features"]),
            "Source feature assessment unexpectedly promoted")
    refs = validate_refs(api, api)
    return {"retained_files": len(retained), "paths": 282, "operations": 340, "features": 239,
            "resolved_local_schema_refs": refs}


def verify_archive(root: Path, archive: Path) -> None:
    manifest = read_json(root / "manifest.json")
    require(sha256(archive) == EXPECTED_ARCHIVE_SHA256, "Original archive digest mismatch")
    require(archive.stat().st_size == manifest["source_archive_bytes"], "Archive size mismatch")
    expected = {entry["archive_path"]: entry for entry in manifest["archive_files"]}
    with zipfile.ZipFile(archive) as source:
        require(len(source.infolist()) == len(expected), "Archive entry count differs")
        seen: set[str] = set()
        for item in source.infolist():
            require(item.filename in expected and item.filename not in seen, "Unexpected archive entry")
            require(not stat.S_ISLNK(item.external_attr >> 16), "Archive symlink rejected")
            require(item.file_size <= 8 * 1024 * 1024, "Archive entry size bound exceeded")
            seen.add(item.filename)
            data = source.read(item)
            row = expected[item.filename]
            require(len(data) == row["bytes"] and hashlib.sha256(data).hexdigest() == row["sha256"],
                    "Archive entry digest/size mismatch")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Optionally verify the original ZIP without extracting it")
    arguments = parser.parse_args()
    bundle_root = Path(__file__).resolve().parent
    result = verify(bundle_root)
    if arguments.archive is not None:
        verify_archive(bundle_root, arguments.archive)
    print(json.dumps({"status": "PASS", "offline_only": True,
                      "original_archive_verified": arguments.archive is not None, **result},
                     ensure_ascii=False, sort_keys=True))
