#!/usr/bin/env python3
"""Run one narrowly scoped native draft qualification on an approved QA device."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
BUNDLE = "com.nexuscorp.chat.telegram-preview"
GROUP = "group." + BUNDLE


def output(*args: str) -> str:
    return subprocess.check_output(args, text=True).strip()


def validate_device(receipt: dict) -> tuple[str, str]:
    identifier = str(uuid.UUID(receipt["deviceID"])).upper()
    name = receipt["deviceName"]
    if receipt.get("syntheticNativeDraftAuthorized") is not True or not isinstance(name, str):
        raise ValueError("An explicit synthetic QA fixture receipt is required")
    if "Nexus" not in name or "QA" not in name or receipt.get("bundleID") != BUNDLE:
        raise ValueError("Only the named Nexus QA application is supported")
    devices = json.loads(output("xcrun", "simctl", "list", "devices", "--json"))
    matches = [d for group in devices["devices"].values() for d in group if d["udid"].upper() == identifier]
    if len(matches) != 1 or matches[0]["name"] != name or matches[0]["state"] != "Booted":
        raise ValueError("The exact approved QA device must already be booted")
    root = Path.home() / "Library/Developer/CoreSimulator/Devices" / identifier / "data/Containers"
    for kind in ("data", GROUP):
        container = Path(output("xcrun", "simctl", "get_app_container", identifier, BUNDLE, kind))
        if container.is_symlink() or not container.resolve().is_relative_to(root.resolve()):
            raise ValueError("Container registration does not belong to the approved device")
    return identifier, name


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipt", required=True, type=Path)
    parser.add_argument("--mode", required=True, choices=("seed", "verify", "replace", "clear", "restore"))
    parser.add_argument("--pause-journal", action="store_true", help="DEBUG QA only: retain native capture but pause Rust drain to exercise restart replay")
    parser.add_argument("--probe-authority", action="store_true", help="DEBUG QA only: verify real draft getters while the native projection is temporarily absent inside a serialized, nonpublishing transaction")
    parser.add_argument("--fail-authority", choices=("before_apply", "after_apply"), help="DEBUG QA only: fail one post-startup Rust commit and verify restart recovery")
    args = parser.parse_args()
    if args.pause_journal and (args.probe_authority or args.fail_authority):
        parser.error("The legacy mirror pause cannot be combined with authority qualification")
    if args.fail_authority and args.mode not in ("replace", "clear", "restore"):
        parser.error("Failure injection requires an authorized synthetic draft edit")
    identifier, name = validate_device(json.loads(args.receipt.read_text()))
    work = ROOT / "nexus-migration/.local/native-draft-ui" / str(uuid.uuid4())
    work.mkdir(mode=0o700, parents=True)
    project = work / "NexusTelegramTests.xcodeproj"
    shutil.copytree(ROOT / "telegram-integration/NexusTelegramTests.xcodeproj", project)
    source = work / "UITests/NexusTelegramSmokeTests.swift"
    source.parent.mkdir()
    shutil.copyfile(Path(__file__).with_name("NexusNativeDraftTests.swift"), source)
    project_file = project / "project.pbxproj"
    model = plistlib.loads(project_file.read_bytes())
    for entry in model["objects"].values():
        settings = entry.get("buildSettings", {})
        if "PRODUCT_BUNDLE_IDENTIFIER" in settings:
            settings["PRODUCT_BUNDLE_IDENTIFIER"] = "com.nexuscorp.chat.migration.draftqa"
    project_file.write_bytes(plistlib.dumps(model, sort_keys=False))
    scheme = project / "xcshareddata/xcschemes/NexusTelegramSmokeTests.xcscheme"
    document = ET.parse(scheme)
    action = document.getroot().find("TestAction")
    if action is None:
        raise ValueError("Missing test action in the native harness template")
    action.set("shouldUseLaunchSchemeArgsEnv", "NO")
    variables = ET.SubElement(action, "EnvironmentVariables")
    for key, value in {"NEXUS_QA_DEVICE_ID": identifier, "NEXUS_QA_DEVICE_NAME": name,
                       "NEXUS_QA_ALLOW_SEED": "0" if args.mode == "verify" else "1",
                       "NEXUS_QA_PAUSE_JOURNAL": "1" if args.pause_journal else "0",
                       "NEXUS_QA_PROBE_AUTHORITY": "1" if args.probe_authority else "0",
                       "NEXUS_QA_FAIL_AUTHORITY": args.fail_authority or ""}.items():
        ET.SubElement(variables, "EnvironmentVariable", key=key, value=value, isEnabled="YES")
    document.write(scheme, encoding="utf-8", xml_declaration=True)
    method = {"seed": "testSeedNativeUnsentDraft", "verify": "testVerifySeededNativeDraftAfterExport",
              "replace": "testReplaceSyntheticDraftAndRestart", "clear": "testClearSyntheticDraftAndRestart",
              "restore": "testRestoreSyntheticDraftAndRestart"}[args.mode]
    result = work / "Result.xcresult"
    command = ["xcodebuild", "test", "-project", str(project), "-scheme", "NexusTelegramSmokeTests",
               "-destination", "id=" + identifier, "-derivedDataPath", str(work / "DerivedData"),
               "-resultBundlePath", str(result), "-parallel-testing-enabled", "NO",
               "-maximum-concurrent-test-simulator-destinations", "1",
               "-only-testing:NexusTelegramSmokeTests/NexusNativeDraftTests/" + method,
               "CODE_SIGNING_ALLOWED=NO"]
    validate_device(json.loads(args.receipt.read_text()))
    print("Running one isolated native draft test; private artifacts:", work, flush=True)
    with (work / "xcodebuild.log").open("w") as log:
        status = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT).returncode
    if status:
        print("Native draft qualification failed; inspect the private log", file=sys.stderr)
        return status
    report = json.loads(output("xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result), "--compact"))
    if (report.get("passedTests") != 1 or report.get("failedTests") != 0 or report.get("skippedTests") != 0
            or report.get("expectedFailures") != 0 or report.get("result") != "Passed"):
        raise ValueError("Exactly one passing, non-skipped test is required")
    configs = report.get("devicesAndConfigurations", [])
    if len(configs) != 1 or configs[0]["device"]["deviceId"].upper() != identifier:
        raise ValueError("XCTest reported an unexpected device")
    validate_device(json.loads(args.receipt.read_text()))
    (work / "summary.json").write_text(json.dumps(report, indent=2))
    print("PASS: synthetic native draft", args.mode, "qualification; no Send or Return action")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print("Qualification refused:", error, file=sys.stderr)
        raise SystemExit(1)
