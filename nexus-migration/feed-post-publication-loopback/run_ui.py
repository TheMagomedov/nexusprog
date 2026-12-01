#!/usr/bin/env python3
"""Exercise the server post editor on a booted iOS Simulator using a signed QA app and loopback HTTP.

Build once with 'build --output DIR'. Then use 'test --device UUID --build DIR --output NEW_DIR'.
The four cases leave XCResults, redacted HTTP traces and receipts for the Rust drafts and operations.
"""
import argparse
from contextlib import contextmanager, ExitStack
import errno
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import secrets
import socket
import subprocess
import sys
import threading
from uuid import UUID, uuid4

HERE = Path(__file__).resolve().parent
PAGES = HERE.parent / "feed-pages-loopback"
sys.path.insert(0, str(PAGES))
import build_sim
from build_sim import ROOT, digest, logged
from run_ui import ordinary_identity, sim

spec = importlib.util.spec_from_file_location("personal_post_socket", HERE / "run.py")
api = importlib.util.module_from_spec(spec)
spec.loader.exec_module(api)
require = api.require
HOST = "FeedPostComposerQA"
BUNDLE = "com.nexus.qa.personalpost"
SCHEME = "FeedPostComposerUITests"
CASES = {"text": "testText", "question": "testQuestion", "lost": "testLost",
         "offline": "testOfflineEditorPersistsAcrossColdRelaunch"}


def save(path, value):
    with path.open("x") as stream:
        json.dump(value, stream, sort_keys=True, indent=2, ensure_ascii=False)
        stream.write("\n")


def source_trees():
    names = ("nexus-core", "nexus-core-ffi", "nexus-chat-swift/Sources", "nexus-migration/swift-bridge")
    subprocess.run(["git", "diff", "--quiet", "HEAD", "--", *names], cwd=ROOT, check=True)
    require(not subprocess.check_output(["git", "ls-files", "--others", "--exclude-standard", "--", *names],
                                        cwd=ROOT), "untracked production inputs")
    return {name: subprocess.check_output(["git", "rev-parse", "HEAD:" + name], cwd=ROOT, text=True).strip()
            for name in names}


def verify_app(app):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == BUNDLE and info["CFBundleExecutable"] == HOST
            and info["CFBundleSupportedPlatforms"] == ["iPhoneSimulator"], "expected the dedicated Simulator QA bundle")
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    return digest(app / HOST)


def build(out):
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    trees = source_trees()
    # The shared builder accepts its host settings as module attributes.
    build_sim.BUNDLE, build_sim.HOST, build_sim.SCHEME, build_sim.HERE = BUNDLE, HOST, SCHEME, HERE
    app, rust = build_sim.build_host(out, None)
    require(trees == source_trees(), "product inputs changed during compilation")
    save(out / "build.json", {"sourceCommit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                             "sourceTrees": trees, "rustLibrary": str(rust.relative_to(out)), "rustSHA256": digest(rust),
                             "appSHA256": verify_app(app), "bundle": BUNDLE, "hostSHA256": digest(HERE / "Host.swift"),
                             "testsSHA256": digest(HERE / "UITests.swift"), "builderSHA256": digest(PAGES / "build_sim.py")})


def xcode(mode, device, project, *extra):
    return ["xcodebuild", mode, "-project", project / (SCHEME + ".xcodeproj"), "-scheme", SCHEME,
            "-destination", "id=" + device, "-derivedDataPath", project / "TestBuild",
            "-parallel-testing-enabled", "NO", "-jobs", "2", *extra, "CODE_SIGNING_ALLOWED=NO"]


@contextmanager
def credentials(path, port, token, run_id):
    # Exclusive creation leaves a pre-existing run's credential intact.
    with path.open("x") as stream:
        try:
            json.dump({"port": port, "token": token, "run": run_id}, stream)
            stream.flush()
            yield
        finally:
            path.unlink()


@contextmanager
def offline_endpoint():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as closed:
        closed.bind(("127.0.0.1", 0))
        endpoint = closed.getsockname()

        def verify():
            with socket.socket() as test:
                test.settimeout(1)
                require(test.connect_ex(endpoint) in (errno.ECONNREFUSED, errno.EAGAIN, errno.ETIMEDOUT),
                        "the reserved offline endpoint accepted a connection")
                try:
                    test.getpeername()
                except OSError as error:
                    require(error.errno == errno.ENOTCONN, "unexpected offline socket state")
                else:
                    raise ValueError("the offline socket has a connected peer")
        verify()
        try:
            yield endpoint[1], secrets.token_urlsafe(34)
        finally:
            verify()


@contextmanager
def online_fixture(output, scenario, device, work):
    vectors = {kind: {"kind": kind, "category": "technology", "title": "How does it work?" if kind == "question" else "",
                      "body": {"encoding_version": 1, "entities": [], "text": "One server post" if kind == "text" else ""},
                      "tags": []} for kind in ("text", "question")}
    with api.Fixture(output, "lost" if scenario == "lost" else "known", vectors=vectors) as server:
        server.phase = "interrupt-post" if scenario == "lost" else "known-" + scenario
        thread = threading.Thread(target=server.serve_forever)
        thread.start()
        closing, errors = threading.Event(), []

        def interrupt_after_commit():
            try:
                require(server.applied.wait(180), "the fixture did not commit the post")
                if closing.is_set():
                    return
                sim("terminate", device, BUNDLE)
                save(output / "after-stop-journal.json", api.journal(work, api.A))
                server.phase = "resume-lost"
                server.killed.set()
                require(server.disconnected.wait(10), "the lost reply was delivered")
            except Exception as error:
                errors.append(str(error))
                server.killed.set()

        interrupt = threading.Thread(target=interrupt_after_commit) if scenario == "lost" else None
        if interrupt:
            interrupt.start()
        try:
            yield server
        finally:
            closing.set()
            server.applied.set()
            server.killed.set()
            if interrupt:
                interrupt.join()
            server.shutdown()
            thread.join()
            save(output / "http-trace.json", server.trace)
            save(output / "server.json", {"bind": server.server_address[0], "errors": server.errors + errors,
                                          "receipts": len(server.receipts)})
        require(not server.errors and not errors and len(server.receipts) == 1, "invalid publication or callback")


def verify_result(output, device):
    result = output / "Result.xcresult"
    summary = json.loads(subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                                   "--path", result]))
    save(output / "xctest-summary.json", summary)
    require(summary["passedTests"] == 1 and summary["failedTests"] == summary["skippedTests"] == 0
            and summary["devicesAndConfigurations"][0]["device"]["deviceId"] == device, "unexpected XCTest result")


def verify_scenario(output, scenario, work):
    journal = api.journal(work, api.A)
    save(output / "final-journal.json", journal)
    payload = json.loads(journal["draft"]["payload"])
    record = {"result": "PASS", "scenario": scenario, "journalSHA256": digest(output / "final-journal.json"),
              "identitySHA256": digest(output / "identity.json")}
    if scenario == "offline":
        require(not journal["rows"] and payload["body"] == "Draft saved entirely offline", "offline draft was lost")
        return dict(record, coldLaunches=2, publicationPOSTs=0, acceptedConnections=0)
    trace = json.loads((output / "http-trace.json").read_bytes())
    require(all(row["account"] == ("public" if row["path"] == api.CAP else "A") for row in trace),
            "request used the wrong account")
    command, = [row for row in trace if row["path"] == api.COMMAND]
    exact = [row for row in trace if row["path"].startswith(api.EXACT)]
    ledger = [row for row in trace if row["path"] == api.STATUS]
    operation, allocated = command["operation"], command["allocatedID"]
    visible = "\n".join(p.read_text() for p in (output / "attachments").glob("*.txt"))
    if scenario == "lost":
        original = json.loads((output / "after-stop-journal.json").read_bytes())
        require(not exact and len(ledger) == 1 and ledger[0]["operation"] == operation and
                command.get("reply") == "disconnected", "a lost acknowledgement triggered another publication")
        require(set(original["rows"]) == set(journal["rows"]) == {operation} and original["draft"] == journal["draft"]
                and json.loads(original["rows"][operation]["state"])["state"]["phase"] == "unknown"
                and json.loads(journal["rows"][operation]["state"])["state"]["phase"] == "accepted_unlocated",
                "lost operation or draft changed unexpectedly")
        require(payload["body"] == "One server post" and "feed-compose-publication-status" in visible,
                "original draft or status missing from editor")
    else:
        require(len(exact) == 1 and exact[0]["canonicalID"] == allocated and not ledger and not journal["rows"],
                "canonical post was not confirmed")
        require(payload["body"] == "A separate draft" and "feed-post-open-" + allocated in visible
                and "feed-compose-body" in visible, "allocated post or new draft missing after relaunch")
    return dict(record, publicationPOSTs=1, canonicalReadbacks=len(exact), ledgerLookups=len(ledger),
                allocated=allocated, traceSHA256=digest(output / "http-trace.json"))


def host_running(device):
    for line in sim("spawn", device, "launchctl", "list").splitlines():
        columns = line.split(maxsplit=2)
        if len(columns) == 3 and columns[0].isdigit() and columns[2].startswith("UIKitApplication:" + BUNDLE + "["):
            return True
    return False


def exercise(device, project, output, scenario, container, ordinary, app_digest):
    output.mkdir(mode=0o700)
    run_id = str(uuid4())
    work = container / "Library/Application Support" / run_id
    config = container / "Library/Caches/qa-current.json"
    config.parent.mkdir(exist_ok=True, parents=True)
    require(not work.exists() and not config.exists(), "QA fixture is already in use")
    try:
        with ExitStack() as stack:
            if scenario == "offline":
                port, token = stack.enter_context(offline_endpoint())
            else:
                server = stack.enter_context(online_fixture(output, scenario, device, work))
                port, token = server.server_port, server.tokens["A"]
            stack.enter_context(credentials(config, port, token, run_id))
            test = "-only-testing:" + SCHEME + "/" + SCHEME + "/" + CASES[scenario]
            logged(xcode("test-without-building", device, project, "-resultBundlePath", output / "Result.xcresult", test),
                   output / "xcodebuild.log", timeout=250)
    finally:
        subprocess.run(["xcrun", "simctl", "terminate", device, BUNDLE], capture_output=True)
        require(not host_running(device), "QA app is still running")
        after = ordinary_identity(device)
        require(after == ordinary and not config.exists(), "ordinary installation changed or QA credential remains")
        require(Path(sim("get_app_container", device, BUNDLE, "data")) == container, "QA data container changed")
        save(output / "identity.json", {"device": device, "bundle": BUNDLE, "appSHA256": app_digest,
             "ordinaryBefore": ordinary, "ordinaryAfter": after, "run": run_id, "credentialRemoved": True})
        if (output / "Result.xcresult").exists():
            subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", output / "Result.xcresult",
                            "--output-path", output / "attachments"], check=True, stdout=subprocess.DEVNULL)
    verify_result(output, device)
    verified = verify_scenario(output, scenario, work)
    save(output / "verified.json", verified)
    return verified


def test(device, artifact, output):
    devices = json.loads(sim("list", "devices", "--json"))["devices"]
    runtime, selected = next((name, item) for name, items in devices.items() for item in items if item["udid"] == device)
    require(selected["state"] == "Booted", "select a booted QA Simulator")
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    built = json.loads((artifact / "build.json").read_bytes())
    app = artifact / (HOST + ".app")
    app_digest = verify_app(app)
    require(built["bundle"] == BUNDLE and app_digest == built["appSHA256"] and built["sourceTrees"] == source_trees(),
            "QA host does not match the recorded product sources")
    require(built["hostSHA256"] == digest(HERE / "Host.swift") and built["testsSHA256"] == digest(HERE / "UITests.swift")
            and built["builderSHA256"] == digest(PAGES / "build_sim.py"), "QA build inputs changed")
    rust = artifact / "rust/aarch64-apple-ios-sim/release/libnexus_core_ffi.a"
    require(digest(rust) == built["rustSHA256"], "simulator Rust archive changed")
    before = ordinary_identity(device)
    project = output / "ui"
    build_sim.BUNDLE, build_sim.HOST, build_sim.SCHEME, build_sim.HERE = BUNDLE, HOST, SCHEME, HERE
    build_sim.make_test_project(project)
    logged(xcode("build-for-testing", device, project), output / "ui-build.log")
    require(not host_running(device), "QA host is already in use")
    sim("install", device, str(app))
    installed = Path(sim("get_app_container", device, BUNDLE, "app"))
    container = Path(sim("get_app_container", device, BUNDLE, "data"))
    require(device in container.resolve().parts and verify_app(installed) == app_digest, "installed a different QA host")
    scenes = {name: exercise(device, project, output / name, name, container, before, app_digest) for name in CASES}
    require(verify_app(installed) == app_digest and before == ordinary_identity(device), "application identity drift")
    receipt = {"result": "PASS", "sourceCommit": built["sourceCommit"], "buildSHA256": digest(artifact / "build.json"),
               "appSHA256": app_digest, "simulatorRustSHA256": built["rustSHA256"], "bundle": BUNDLE,
               "device": device, "runtime": runtime, "ordinaryInstallationUnchanged": True,
               "allEphemeralCredentialsRemoved": True, "scenarios": scenes}
    save(output / "verified.json", receipt)
    print(json.dumps(receipt, sort_keys=True))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    build_cmd = commands.add_parser("build")
    build_cmd.add_argument("--output", type=Path, required=True)
    test_cmd = commands.add_parser("test")
    test_cmd.add_argument("--device", type=UUID, required=True)
    test_cmd.add_argument("--build", type=Path, required=True)
    test_cmd.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    os.umask(0o077)
    if args.action == "build":
        build(args.output.resolve())
    else:
        test(str(args.device).upper(), args.build.resolve(), args.output.resolve())


if __name__ == "__main__":
    main()
