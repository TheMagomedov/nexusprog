#!/usr/bin/env python3
"""Inventory image attachments from a completed synthetic-QA XCTest result.

Uses xcresulttool's documented 0.1.0 export/test-results schemas. Does not run
tests, control a simulator, compare pixels, or copy videos / diagnostic logs.
"""

from __future__ import annotations

import argparse
from collections import Counter
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
from typing import Any

SCHEMA = "0.1.0"
RESULTS = {"Passed", "Failed", "Skipped", "Expected Failure", "unknown"}
NODE_FIELDS = (
    "nodeIdentifier", "nodeIdentifierURL", "nodeType", "name",
    "duration", "durationInSeconds", "result",
)
DETAIL_FIELDS = (
    "testIdentifier", "testIdentifierURL", "testName", "duration",
    "durationInSeconds", "startTime", "testResult",
    "hasPerformanceMetrics", "hasMediaAttachments", "functionName",
)


class CollectionError(Exception):
    """No completed inventory was published."""


def run_tool(arguments: list[str], timeout: int) -> str:
    try:
        completed = subprocess.run(
            ["xcrun", "xcresulttool", *arguments],
            check=True, capture_output=True, text=True, timeout=timeout,
        )
    except (OSError, subprocess.SubprocessError) as error:
        # Do not dump diagnostic output or arbitrary test content to the terminal.
        raise CollectionError(f"xcresulttool failed for {' '.join(arguments[:3])}: {type(error).__name__}") from error
    return completed.stdout


def tool_json(arguments: list[str], timeout: int) -> Any:
    try:
        return json.loads(run_tool(arguments, timeout))
    except json.JSONDecodeError as error:
        raise CollectionError("xcresulttool returned invalid JSON") from error


def digest(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            hasher.update(block)
    return hasher.hexdigest()


def image_dimensions(path: Path) -> tuple[str, int, int] | None:
    """Read PNG/JPEG pixel dimensions, without decoding or claiming pixel parity."""
    with path.open("rb") as source:
        prefix = source.read(24)
        if prefix.startswith(b"\x89PNG\r\n\x1a\n"):
            if len(prefix) != 24 or prefix[8:16] != b"\0\0\0\rIHDR":
                raise CollectionError(f"Invalid PNG header: {path.name}")
            width, height = struct.unpack(">II", prefix[16:24])
            if width == 0 or height == 0:
                raise CollectionError(f"Invalid PNG dimensions: {path.name}")
            return "png", width, height
        if prefix.startswith(b"\xff\xd8"):
            source.seek(2)
            while True:
                marker = source.read(1)
                if not marker:
                    break
                if marker != b"\xff":
                    raise CollectionError(f"Invalid JPEG marker: {path.name}")
                while marker == b"\xff":
                    marker = source.read(1)
                if marker in (b"", b"\xd9", b"\xda"):
                    break
                if marker in (b"\x01", b"\xd8") or b"\xd0" <= marker <= b"\xd7":
                    continue
                raw_size = source.read(2)
                if len(raw_size) != 2:
                    break
                size = struct.unpack(">H", raw_size)[0]
                if size < 2:
                    break
                if marker[0] in {0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF}:
                    frame = source.read(5)
                    if len(frame) != 5 or size < 7:
                        break
                    height, width = struct.unpack(">HH", frame[1:5])
                    if width and height:
                        return "jpeg", width, height
                    break
                source.seek(size - 2, 1)
            raise CollectionError(f"JPEG has no valid frame dimensions: {path.name}")
    if path.suffix.lower() in {".png", ".jpg", ".jpeg"}:
        raise CollectionError(f"Image attachment has an unsupported header: {path.name}")
    return None


def result(value: Any) -> str:
    # New/absent statuses must never silently become Passed.
    return value if isinstance(value, str) and value in RESULTS else "unknown"


def normalize_node(node: dict[str, Any]) -> dict[str, Any]:
    clean = {key: node[key] for key in NODE_FIELDS if key in node}
    if "result" in clean:
        clean["result"] = result(clean["result"])
    children = node.get("children", [])
    if not isinstance(children, list):
        raise CollectionError("Invalid test-result children")
    # Keep status/run hierarchy, not assertion text, expressions, attachments,
    # source excerpts or accessibility-tree dumps.
    children = [
        normalize_node(child) for child in children
        if isinstance(child, dict) and child.get("nodeType") in {
            "Test Plan", "Unit test bundle", "UI test bundle", "Test Suite",
            "Test Case", "Device", "Test Plan Configuration", "Repetition",
            "Test Case Run",
        }
    ]
    if children:
        clean["children"] = children
    return clean


def test_cases(nodes: list[dict[str, Any]]) -> list[dict[str, Any]]:
    cases = []
    for node in nodes:
        if node.get("nodeType") == "Test Case":
            cases.append({
                "testName": node["name"],
                "testIdentifier": node.get("nodeIdentifier"),
                "testIdentifierURL": node.get("nodeIdentifierURL"),
                "status": result(node.get("result")),
                "statusScope": "aggregate_test_case",
            })
        cases.extend(test_cases(node.get("children", [])))
    return cases


def safe_attachment(root: Path, name: Any) -> Path:
    if not isinstance(name, str) or not name or Path(name).is_absolute():
        raise CollectionError("Invalid attachment filename")
    relative = Path(name)
    if ".." in relative.parts:
        raise CollectionError("Attachment path escapes export directory")
    path = root / relative
    if path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(root.resolve()):
        raise CollectionError("Attachment is missing or escapes export directory")
    return path


def write_json(path: Path, value: Any) -> None:
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def collect(xcresult: Path, output: Path, expected_device_id: str | None, timeout: int) -> dict[str, Any]:
    xcresult = xcresult.resolve()
    output = output.absolute()
    if not xcresult.is_dir() or not (xcresult / "Info.plist").is_file():
        raise CollectionError("Expected a finalized .xcresult directory with Info.plist")
    if output.exists():
        raise CollectionError("Output directory already exists; choose a new export directory")
    if output.resolve().is_relative_to(xcresult):
        raise CollectionError("Output must be outside the input result bundle")
    version = run_tool(["version"], timeout).strip()
    common = ["--schema-version", SCHEMA, "--path", str(xcresult), "--compact"]
    summary = tool_json(["get", "test-results", "summary", *common], timeout)
    tests = tool_json(["get", "test-results", "tests", *common], timeout)
    if not isinstance(summary, dict) or not isinstance(tests, dict) or not isinstance(tests.get("testNodes"), list):
        raise CollectionError("Unsupported test-results schema")
    devices = tests.get("devices", [])
    if not isinstance(devices, list):
        raise CollectionError("Unsupported devices schema")
    device_ids = {device.get("deviceId") for device in devices if isinstance(device, dict)}
    if expected_device_id and device_ids != {expected_device_id}:
        raise CollectionError("Result bundle devices do not exactly match the expected synthetic QA device")
    nodes = [normalize_node(node) for node in tests["testNodes"]]
    cases = test_cases(nodes)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".nexus-visual-export-", dir=output.parent) as temporary:
        workspace = Path(temporary)
        exported = workspace / "raw"
        published = workspace / "inventory"
        (published / "screenshots").mkdir(parents=True)
        (published / "metadata" / "tests").mkdir(parents=True)
        run_tool([
            "export", "attachments", "--schema-version", SCHEMA,
            "--path", str(xcresult), "--output-path", str(exported),
        ], timeout)
        try:
            attachments = json.loads((exported / "manifest.json").read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise CollectionError("Attachment export did not produce a readable manifest") from error
        if not isinstance(attachments, list):
            raise CollectionError("Unsupported attachment manifest schema")
        images, skipped, warnings = [], [], []
        for group in attachments:
            if not isinstance(group, dict) or not isinstance(group.get("attachments"), list):
                raise CollectionError("Unsupported test attachment group")
            identifier = group.get("testIdentifier")
            if not isinstance(identifier, str) or not identifier:
                raise CollectionError("Attachment group has no test identifier")
            selector = group.get("testIdentifierURL") or identifier
            details = tool_json([
                "get", "test-results", "test-details", *common, "--test-id", selector,
            ], timeout)
            if not isinstance(details, dict) or not isinstance(details.get("testName"), str):
                raise CollectionError("Unsupported test details schema")
            case_status = result(details.get("testResult"))
            metadata_name = hashlib.sha256(selector.encode("utf-8")).hexdigest()[:20] + ".json"
            metadata_path = "metadata/tests/" + metadata_name
            detail_metadata = {key: details[key] for key in DETAIL_FIELDS if key in details}
            detail_metadata["testResult"] = case_status
            detail_metadata["testRuns"] = [normalize_node(node) for node in details.get("testRuns", [])]
            detail_metadata["statusScope"] = "aggregate_test_case"
            write_json(published / metadata_path, detail_metadata)
            for attachment in group["attachments"]:
                if not isinstance(attachment, dict):
                    raise CollectionError("Invalid attachment record")
                source = safe_attachment(exported, attachment.get("exportedFileName"))
                dimensions = image_dimensions(source)
                if dimensions is None:
                    skipped.append({
                        "testIdentifier": identifier,
                        "exportedFileName": source.name,
                        "reason": "not_a_supported_png_or_jpeg_image",
                    })
                    continue
                attachment_device = attachment.get("deviceId")
                if expected_device_id and attachment_device != expected_device_id:
                    raise CollectionError("Image attachment is not from the expected synthetic QA device")
                title = attachment.get("suggestedHumanReadableName")
                if not isinstance(title, str):
                    raise CollectionError("Image attachment has no title")
                image_format, width, height = dimensions
                sha = digest(source)
                slug = re.sub(r"[^a-zA-Z0-9_-]+", "-", title).strip("-")[:70] or "screenshot"
                relative = f"screenshots/{len(images) + 1:04d}-{slug}-{sha[:12]}.{image_format}"
                shutil.copyfile(source, published / relative)
                item = {
                    "testName": details["testName"],
                    "testIdentifier": identifier,
                    "testIdentifierURL": group.get("testIdentifierURL"),
                    "title": title,
                    "path": relative,
                    "sha256": sha,
                    "dimensions": {"width": width, "height": height},
                    "byteCount": source.stat().st_size,
                    "format": image_format,
                    "artifactKind": "xctest_image_attachment",
                    "testStatus": case_status,
                    "statusScope": "aggregate_test_case",
                    "testMetadataPath": metadata_path,
                    "sourceExportedFileName": source.name,
                }
                for field in ("isAssociatedWithFailure", "timestamp", "configurationName", "deviceName", "deviceId", "repetitionNumber"):
                    if field in attachment:
                        item[field] = attachment[field]
                images.append(item)
        if not images:
            warnings.append("No supported PNG/JPEG image attachments were found.")
        if summary.get("finishTime") is None:
            warnings.append("The report has no finishTime; completion time is not established.")
        normalized_summary = {
            key: summary[key] for key in (
                "title", "startTime", "finishTime", "totalTestCount",
                "passedTests", "failedTests", "skippedTests", "expectedFailures",
            ) if key in summary
        }
        normalized_summary["result"] = result(summary.get("result"))
        write_json(published / "metadata" / "summary.json", normalized_summary)
        write_json(published / "metadata" / "tests.json", {
            "testNodes": nodes, "devices": devices,
            "testPlanConfigurations": tests.get("testPlanConfigurations", []),
        })
        manifest = {
            "schemaVersion": 1,
            "generatedAt": datetime.now(timezone.utc).isoformat(),
            "sourceResultBundle": xcresult.name,
            "sourceInfoPlistSHA256": digest(xcresult / "Info.plist"),
            "xcresulttoolVersion": version,
            "xcresulttoolSchemaVersion": SCHEMA,
            "expectedDeviceId": expected_device_id,
            "pixelParityVerified": False,
            "evidenceScope": "Available XCTest image attachments and reported test outcomes; no visual equivalence comparison was performed.",
            "dimensionsSource": "PNG IHDR / JPEG frame headers; not a full image decode or rendering check.",
            "summary": normalized_summary,
            "testStatusCounts": dict(Counter(case["status"] for case in cases)),
            "tests": cases,
            "imageCount": len(images),
            "screenshots": images,
            "excludedAttachments": skipped,
            "warnings": warnings,
        }
        write_json(published / "manifest.json", manifest)
        if output.exists():
            raise CollectionError("Output appeared during export; refusing to overwrite it")
        published.rename(output)
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("xcresult", type=Path, help="Completed synthetic-QA .xcresult bundle")
    parser.add_argument("output_dir", type=Path, help="New directory; existing content is never merged")
    parser.add_argument("--expected-device-id", help="Reject any other device, including mixed-device runs")
    parser.add_argument("--timeout", type=int, default=180, help="Seconds per xcresulttool command (default: 180)")
    arguments = parser.parse_args()
    if arguments.timeout <= 0:
        parser.error("--timeout must be positive")
    try:
        manifest = collect(arguments.xcresult, arguments.output_dir, arguments.expected_device_id, arguments.timeout)
    except (CollectionError, OSError) as error:
        parser.exit(1, f"Baseline collection failed: {error}\n")
    print(json.dumps({
        "manifest": str(arguments.output_dir / "manifest.json"),
        "images": manifest["imageCount"],
        "reportedResult": manifest["summary"]["result"],
        "pixelParityVerified": False,
    }, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
