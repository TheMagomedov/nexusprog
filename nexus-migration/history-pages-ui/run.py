#!/usr/bin/env python3
"""Scroll a synthetic offline conversation through its actual iOS controls.

Usage: python3 run.py --device BOOTED_SIMULATOR_UUID --output NEW_DIRECTORY
Add --rust-library to reuse the current source's arm64 iOS Simulator archive.
"""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import sys
from uuid import UUID

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "feed-pages-loopback"))
import build_sim
from build_sim import digest, logged
from run_ui import ordinary_identity, sim

BUNDLE = "com.nexus.qa.historypages"
HOST = "HistoryPagesQA"
SCHEME = "HistoryPagesUITests"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", type=UUID, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rust-library", type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    device = str(args.device).upper()
    devices = json.loads(sim("list", "devices", "available", "--json"))["devices"]
    require(any(d["udid"] == device and d["state"] == "Booted" for runtime in devices.values() for d in runtime),
            "Use a booted QA Simulator")
    ordinary = ordinary_identity(device)
    build_sim.HERE, build_sim.BUNDLE, build_sim.HOST, build_sim.SCHEME = HERE, BUNDLE, HOST, SCHEME
    app, rust = build_sim.build_host(output, args.rust_library)
    project = build_sim.make_test_project(output)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == BUNDLE and info["CFBundleExecutable"] == HOST
            and info["CFBundleSupportedPlatforms"] == ["iPhoneSimulator"], "Unexpected app identity")
    sim("install", device, str(app))
    support = Path(sim("get_app_container", device, BUNDLE, "data")) / "Library/Application Support"
    before = set(support.glob("*/history.sqlite"))
    logged(["xcodebuild", "test", "-project", project, "-scheme", SCHEME, "-destination", "id=" + device,
            "-derivedDataPath", output / "TestBuild", "-parallel-testing-enabled", "NO", "-jobs", "2",
            "-resultBundlePath", output / "Result.xcresult", "CODE_SIGNING_ALLOWED=NO"], output / "xcodebuild.log", timeout=410)
    created = set(support.glob("*/history.sqlite")) - before
    require(len(created) == 1, "Expected one new QA database")
    directory = created.pop().parent
    counts = [61, 122, 183, 244, 249]
    for count in counts:
        receipt = json.loads((directory / f"page-{count}.json").read_bytes())
        expected = [f"{i:03d}" for i in range(249-count, 249)]
        require(receipt["scopeMatches"] and receipt["count"] == count and sorted(receipt["ids"]) == expected
                and receipt["hasMore"] == (count < 249), f"Invalid history page at {count}")
    require(ordinary_identity(device) == ordinary, "Ordinary installation changed")
    result = {"source": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=build_sim.ROOT, text=True).strip(),
              "device": device, "qaBundle": BUNDLE, "pageCounts": counts, "uniqueMessages": 249,
              "appSHA256": digest(app / HOST), "rustSHA256": digest(rust), "hasEarlierAtEnd": False,
              "freshProcessAfterSeed": True, "ordinaryInstallationUnchanged": True}
    (output / "verified.json").write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
