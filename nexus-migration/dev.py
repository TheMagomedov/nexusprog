#!/usr/bin/env python3
"""Small explicit entry point for isolated Nexus migration development."""
from __future__ import annotations

import argparse
from collections import defaultdict
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
PYTHON = sys.executable
RUST = "1.97.0"
BUNDLE = "com.nexuscorp.chat.telegram-preview"
REVIEW_NAME = "Nexus Rust Review"


def run(*args: str, capture: bool = False) -> str:
    result = subprocess.run(args, cwd=ROOT, check=True, text=True,
                            stdout=subprocess.PIPE if capture else None)
    return result.stdout if capture else ""


def cargo(manifest: str, action: str, *args: str) -> None:
    run("cargo", f"+{RUST}", action, "--manifest-path", manifest, *args)


def check() -> None:
    run(PYTHON, "-m", "unittest", "discover", "-s", "nexus-migration", "-p", "test_*.py")
    run(PYTHON, "-m", "unittest", "discover", "-s", "nexus-migration/legacy-feed", "-p", "test_*.py")
    run(PYTHON, "-m", "unittest", "discover", "-s", "nexus-migration/native-producer-ui", "-p", "test_*.py")
    run(PYTHON, "-m", "unittest", "discover", "-s", "nexus-migration/server-contracts-20261028", "-p", "test_*.py")
    run(PYTHON, "nexus-migration/server-contracts-20261028/verify_bundle.py")
    run(PYTHON, "nexus-migration/check_boundary.py", "--pre-fetch")
    run(PYTHON, "nexus-migration/check_boundary.py")
    run(PYTHON, "nexus-migration/render_catalogue.py", "--check")
    for manifest in ["nexus-core/Cargo.toml", "nexus-core-ffi/Cargo.toml"]:
        cargo(manifest, "fmt", "--all", "--", "--check")
        cargo(manifest, "clippy", "--locked", "--offline", "--all-targets", "--", "-D", "warnings")
        cargo(manifest, "test", "--locked", "--offline", "--all-targets")
        cargo(manifest, "test", "--locked", "--offline", "--doc")


def status() -> None:
    print("Nexus: native UI reference + isolated Rust migration", flush=True)
    run("git", "status", "--short")
    run("git", "log", "-1", "--oneline")
    for path in ["nexus-core/Cargo.toml", "nexus-core-ffi/Cargo.toml",
                 "telegram-integration/.local/Nexus.app"]:
        print(f"{'present' if (ROOT / path).exists() else 'not built/present'}: {path}")
    print("Plan: nexus-migration/PLAN.md\nP12: Rust draft/history/queue reads and durable initial dispatch admission; "
          "native producers, codecs, media and sender continuations remain active. Server activation: disabled.")


def audit() -> None:
    """Tracked regular-file sizes only. No traversal of private ignored data."""
    groups: dict[str, list[int]] = defaultdict(lambda: [0, 0])
    paths = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).split(b"\0")
    for raw in paths:
        if not raw:
            continue
        relative = Path(raw.decode())
        path = ROOT / relative
        if path.is_symlink() or not path.is_file():
            continue
        group = relative.parts[0] if len(relative.parts) > 1 else "(root files)"
        groups[group][0] += 1
        groups[group][1] += path.stat().st_size
    print("Tracked regular files; submodule contents and ignored caches excluded.")
    for group, (count, size) in sorted(groups.items(), key=lambda x: -x[1][1]):
        print(f"{size / 1024 / 1024:9.2f} MiB  {count:5d} files  {group}")
    print("Read-only inventory. No source, reference evidence or local data removed.")


def simulator(device_id: str | None) -> None:
    app = ROOT / "telegram-integration/.local/Nexus.app"
    if not app.is_dir():
        raise ValueError("Build the native reference first: python3 telegram-integration/scripts/nexus_telegram.py build")
    inventory = json.loads(run("xcrun", "simctl", "list", "devices", "available", "-j", capture=True))
    devices = [d for values in inventory["devices"].values() for d in values]
    if device_id:
        device = next((d for d in devices if d["udid"] == device_id), None)
        if device is None or not device["name"].startswith("Nexus Rust "):
            raise ValueError("--device must identify a dedicated available 'Nexus Rust ' simulator; no personal device is modified")
    else:
        matches = [d for d in devices if d["name"] == REVIEW_NAME]
        if len(matches) > 1:
            raise ValueError("Multiple review devices exist; select one explicitly with --device UUID")
        if matches:
            device = matches[0]
        else:
            udid = run("xcrun", "simctl", "create", REVIEW_NAME,
                       "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
                       "com.apple.CoreSimulator.SimRuntime.iOS-26-5", capture=True).strip()
            device = {"udid": udid, "state": "Shutdown", "name": REVIEW_NAME}
    udid = device["udid"]
    if device["state"] != "Booted":
        run("xcrun", "simctl", "boot", udid)
    run("open", "-a", "Simulator", "--args", "-CurrentDeviceUDID", udid)
    run("xcrun", "simctl", "bootstatus", udid, "-b")
    installed = subprocess.run(["xcrun", "simctl", "get_app_container", udid, BUNDLE, "app"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if installed.returncode:
        run("xcrun", "simctl", "install", udid, str(app))
    run("xcrun", "simctl", "launch", udid, BUNDLE)
    print(f"Open: {device['name']} ({udid}); existing data preserved.\n"
          "Installed copies are retained; this command does not update or reset them.")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="command", required=True)
    for name, help_text in [("status", "Show current branch and local artifacts"),
                            ("check", "Offline boundary, Python and Rust checks"),
                            ("bridge", "Run isolated macOS Swift → Rust verification"),
                            ("audit", "Report tracked file sizes without deleting anything")]:
        subs.add_parser(name, help=help_text)
    sim = subs.add_parser("simulator", help="Open the native reference on a dedicated review device")
    sim.add_argument("--device", help="Existing dedicated Nexus Rust simulator UUID")
    args = parser.parse_args()
    try:
        if args.command == "simulator":
            simulator(args.device)
        elif args.command == "bridge":
            run(PYTHON, "nexus-migration/swift-bridge/run.py")
        else:
            {"status": status, "check": check, "audit": audit}[args.command]()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Nexus: {error}\n")


if __name__ == "__main__":
    main()
