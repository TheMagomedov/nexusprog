#!/usr/bin/env python3
"""Exercise actual enqueue/delete only inside an explicitly copied offline QA fixture."""
from __future__ import annotations

import argparse
import importlib.util
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
METHODS = {
    "baseline": "testBaselineChatLayout",
    "enqueue": "testEnqueueLocalMessageAndRestart",
    "verify": "testVerifyQueuedLocalMessage",
    "delete": "testDeleteOnlySyntheticLocalMessageAndRestart",
}

spec = importlib.util.spec_from_file_location(
    "draft_qa", ROOT / "nexus-migration/native-messaging-ui/run.py"
)
if spec is None or spec.loader is None:
    raise ValueError("Unable to load the established QA device validator")
qa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qa)


def validate_fixture(receipt_path: Path, expected: tuple[str, str] | None = None) -> tuple[str, str]:
    receipt = json.loads(receipt_path.read_text())
    if not isinstance(receipt, dict) or receipt.get("syntheticNativeHistoryAuthorized") is not True:
        raise ValueError("An explicit disposable local history fixture is required")
    device = qa.validate_device(receipt)
    if expected is not None and device != expected:
        raise ValueError("The approved QA fixture changed during qualification")
    return device


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipt", type=Path, required=True)
    parser.add_argument("--mode", choices=tuple(METHODS), required=True)
    parser.add_argument("--fail-history", choices=("before_apply", "after_apply", "after_chunk"))
    parser.add_argument("--probe-history", action="store_true")
    parser.add_argument("--hold-native-dispatch", action="store_true",
                        help="Keep synthetic messages pending in the DEBUG local-preview fixture")
    parser.add_argument("--hold-after-admission", action="store_true",
                        help="Persist a Rust admission but hold the copied fixture executor before handoff")
    parser.add_argument("--fail-outbox", choices=("before_commit", "after_commit"))
    args = parser.parse_args()
    if args.hold_after_admission and args.hold_native_dispatch:
        parser.error("Choose one dispatch hold point")
    if args.fail_outbox and not args.hold_native_dispatch:
        parser.error("--fail-outbox requires the isolated --hold-native-dispatch fixture")
    identifier, name = validate_fixture(args.receipt)

    work = ROOT / "nexus-migration/.local/native-history-ui" / str(uuid.uuid4())
    work.mkdir(parents=True, mode=0o700)
    project = work / "NexusTelegramTests.xcodeproj"
    shutil.copytree(ROOT / "telegram-integration/NexusTelegramTests.xcodeproj", project)
    source = work / "UITests/NexusTelegramSmokeTests.swift"
    source.parent.mkdir()
    shutil.copyfile(Path(__file__).with_name("NexusNativeHistoryTests.swift"), source)

    project_file = project / "project.pbxproj"
    model = plistlib.loads(project_file.read_bytes())
    for entry in model["objects"].values():
        settings = entry.get("buildSettings", {})
        if "PRODUCT_BUNDLE_IDENTIFIER" in settings:
            settings["PRODUCT_BUNDLE_IDENTIFIER"] = "com.nexuscorp.chat.migration.historyqa"
    project_file.write_bytes(plistlib.dumps(model, sort_keys=False))

    scheme = project / "xcshareddata/xcschemes/NexusTelegramSmokeTests.xcscheme"
    document = ET.parse(scheme)
    action = document.getroot().find("TestAction")
    if action is None:
        raise ValueError("Missing test action in the native harness template")
    action.set("shouldUseLaunchSchemeArgsEnv", "NO")
    variables = ET.SubElement(action, "EnvironmentVariables")
    for key, value in {
        "NEXUS_QA_DEVICE_ID": identifier,
        "NEXUS_QA_DEVICE_NAME": name,
        "NEXUS_QA_HISTORY_AUTHORIZED": "1",
        "NEXUS_QA_HISTORY_FAIL": args.fail_history or "",
        "NEXUS_QA_HISTORY_PROBE": "1" if args.probe_history else "",
        "NEXUS_QA_HOLD_NATIVE_DISPATCH": "1" if args.hold_native_dispatch else "",
        "NEXUS_QA_OUTBOX_FAIL": args.fail_outbox or "",
        "NEXUS_QA_HOLD_AFTER_ADMISSION": "1" if args.hold_after_admission else "",
    }.items():
        ET.SubElement(variables, "EnvironmentVariable", key=key, value=value, isEnabled="YES")
    document.write(scheme, encoding="utf-8", xml_declaration=True)

    result = work / "Result.xcresult"
    command = [
        "xcodebuild", "test", "-project", str(project), "-scheme", "NexusTelegramSmokeTests",
        "-destination", "id=" + identifier, "-derivedDataPath", str(work / "DerivedData"),
        "-resultBundlePath", str(result), "-parallel-testing-enabled", "NO",
        "-maximum-concurrent-test-simulator-destinations", "1",
        "-only-testing:NexusTelegramSmokeTests/NexusNativeHistoryTests/" + METHODS[args.mode],
        "CODE_SIGNING_ALLOWED=NO",
    ]
    validate_fixture(args.receipt, expected=(identifier, name))
    print("Running one isolated native history test; private artifacts:", work, flush=True)
    with (work / "xcodebuild.log").open("w") as log:
        status = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT).returncode
    if status:
        print("Native history qualification failed; inspect the private log", file=sys.stderr)
        return status

    report = json.loads(qa.output(
        "xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result), "--compact"
    ))
    if (report.get("passedTests") != 1 or report.get("failedTests") != 0
            or report.get("skippedTests") != 0 or report.get("expectedFailures") != 0
            or report.get("result") != "Passed"):
        raise ValueError("Exactly one passing, non-skipped test is required")
    configurations = report.get("devicesAndConfigurations", [])
    if len(configurations) != 1 or configurations[0]["device"]["deviceId"].upper() != identifier:
        raise ValueError("XCTest reported an unexpected device")
    validate_fixture(args.receipt, expected=(identifier, name))
    (work / "summary.json").write_text(json.dumps(report, indent=2))
    print("PASS: synthetic native history", args.mode, "through the actual offline preview UI")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError, ET.ParseError) as error:
        print("Qualification refused:", error, file=sys.stderr)
        raise SystemExit(1)
