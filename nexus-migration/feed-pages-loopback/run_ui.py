#!/usr/bin/env python3
"""Actual iPhone Simulator taps, production Swift/Rust modules and a fresh authenticated loopback fixture.

python3 run_ui.py --device <booted-UUID> --output <new-evidence-dir> [--rust-library <matching-arm64-simulator.a>]
The only installed host and runner use the com.nexus.qa.feedpages.p27 namespace.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import sqlite3
import subprocess
import threading
from uuid import UUID, uuid4

from build_sim import BUNDLE, HOST, ROOT, SCHEME, build_host, digest, logged, make_test_project
from fixture import A, Fixture, require


def save(path, data):
    path.write_text(json.dumps(data, sort_keys=True, indent=2, ensure_ascii=False) + "\n")


def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True).strip()


def ordinary_identity(device):
    p = subprocess.run(["xcrun", "simctl", "get_app_container", device, "com.nexuscorp.chat", "app"], text=True, capture_output=True)
    if p.returncode:
        require("No such file" in p.stderr or "No such process" in p.stderr or "not found" in p.stderr, p.stderr)
        return None
    ordinary = Path(p.stdout.strip())
    info = plistlib.loads((ordinary / "Info.plist").read_bytes())
    return {"app": str(ordinary), "data": sim("get_app_container", device, "com.nexuscorp.chat", "data"),
            "executableSHA256": digest(ordinary / info["CFBundleExecutable"])}


def xcode(mode, device, build, *extra):
    return ["xcodebuild", mode, "-project", build / (SCHEME + ".xcodeproj"), "-scheme", SCHEME, "-destination", "id=" + device,
            "-derivedDataPath", build / "TestBuild", "-parallel-testing-enabled", "NO", "-jobs", "2", *extra, "CODE_SIGNING_ALLOWED=NO"]


def exercise(device, build, output, rust):
    before = ordinary_identity(device)
    devices = json.loads(sim("list", "devices", "--json"))["devices"]
    runtime, simulator = next((runtime, item) for runtime, items in devices.items() for item in items if item["udid"] == device)
    require(simulator["state"] == "Booted", "selected simulator must be booted")
    app = build / (HOST + ".app")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == BUNDLE and info["CFBundleExecutable"] == HOST, "unexpected QA host")
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    sim("install", device, str(app))
    installed = Path(sim("get_app_container", device, BUNDLE, "app"))
    container = Path(sim("get_app_container", device, BUNDLE, "data"))
    require(device in str(container) and digest(installed / HOST) == digest(app / HOST), "wrong installed host")
    config = container / "Library/Caches/qa-current.json"
    config.parent.mkdir(parents=True, exist_ok=True)
    run = str(uuid4())
    with Fixture() as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with config.open("x") as stream:
                json.dump({"port": server.server_port, "token": server.tokens["A"], "run": run}, stream)
            try:
                logged(xcode("test-without-building", device, build, "-resultBundlePath", output / "Result.xcresult"),
                       output / "xcodebuild.log", timeout=250)
            finally:
                config.unlink(missing_ok=True)
        finally:
            subprocess.run(["xcrun", "simctl", "terminate", device, BUNDLE], capture_output=True)
            server.shutdown()
            thread.join()
            save(output / "http-trace.json", server.trace)
            save(output / "server.json", {"errors": server.errors, "bookmarks": server.saved, "revision": server.revision,
                                          "sessions": len(server.sessions), "bind": server.server_address[0]})
            require(not config.exists(), "ephemeral credential still present")
            after = ordinary_identity(device)
            save(output / "identity.json", {"device": device, "bundle": BUNDLE, "account": A, "qaRun": run,
                 "source": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                 "appSHA256": digest(app / HOST), "rustSHA256": digest(rust), "configRemoved": True, "strictCodesignVerified": True,
                 "runtime": runtime, "simulator": simulator["name"],
                 "productMatchesHEAD": subprocess.run(["git", "diff", "--quiet", "HEAD", "--", "nexus-chat-swift/Sources",
                                                        "nexus-migration/swift-bridge", "nexus-core", "nexus-core-ffi"], cwd=ROOT).returncode == 0,
                 "ordinaryBefore": before, "ordinaryAfter": after})
            require(before == after, "ordinary app container or executable changed")
            result = output / "Result.xcresult"
            if result.exists():
                subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                                "--output-path", output / "attachments"], check=True, stdout=subprocess.DEVNULL)
    db_file = container / "Library/Application Support" / run / "account.sqlite"
    with sqlite3.connect(db_file.as_uri() + "?mode=ro", uri=True) as db:
        integrity, = db.execute("pragma integrity_check").fetchone()
        pending, = db.execute("select count(*) from feed_command_outbox").fetchone()
    require(integrity == "ok" and pending == 0, "unfinished command or invalid QA database")
    save(output / "database.json", {"integrity": integrity, "pendingCommands": pending})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True, type=UUID)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--rust-library", type=Path)
    args = parser.parse_args()
    device = str(args.device).upper()
    os.umask(0o077)
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    build = output / "build"
    build.mkdir()
    _, rust = build_host(build, args.rust_library.resolve() if args.rust_library else None)
    make_test_project(build)
    logged(xcode("build-for-testing", device, build), output / "ui-build.log")
    exercise(device, build, output, rust)
    from verify import verify
    verify(output)


if __name__ == "__main__":
    main()
