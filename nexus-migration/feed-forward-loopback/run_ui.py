#!/usr/bin/env python3
"""Build a dedicated signed iOS QA host and exercise the ordinary Feed forward sheet on a booted Simulator."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import threading
from uuid import uuid4

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("feed_forward_fixture", HERE / "run.py")
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)
sys.path.insert(0, str(HERE.parent / "feed-pages-loopback"))
import build_sim
from run_ui import ordinary_identity, sim


def exercise(device, output, build, rust, scenario):
    output.mkdir()
    bundle, host, scheme = build_sim.BUNDLE, build_sim.HOST, build_sim.SCHEME
    app = build / (host + ".app")
    before = ordinary_identity(device)
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    sim("install", device, str(app))
    installed = Path(sim("get_app_container", device, bundle, "app"))
    container = Path(sim("get_app_container", device, bundle, "data"))
    fixture.require(device in str(container) and build_sim.digest(installed / host) == build_sim.digest(app / host), "installed QA app mismatch")
    config = container / "Library/Caches/qa-current.json"
    config.parent.mkdir(parents=True, exist_ok=True)
    with fixture.Fixture(output, scenario, commentary=None) as server:
        server.phase = scenario
        thread = threading.Thread(target=server.serve_forever)
        thread.start()
        try:
            with config.open("x") as stream:
                json.dump({"port": server.server_port, "token": server.tokens["A"], "run": str(uuid4())}, stream)
            case = {"known-post": "testPost", "known-comment": "testComment",
                    "park-ready": "testAwaitingSendHistoryAfterRestart"}[scenario]
            build_sim.logged(xcode("test-without-building", device, build) + ["-resultBundlePath", output / "Result.xcresult",
                             "-only-testing:" + scheme + "/" + scheme + "/" + case], output / "xcodebuild.log", timeout=175)
        finally:
            subprocess.run(["xcrun", "simctl", "terminate", device, bundle], capture_output=True)
            config.unlink(missing_ok=True)
            server.shutdown()
            thread.join()
            (output / "http.json").write_text(json.dumps(server.trace, indent=2))
            if (output / "Result.xcresult").exists():
                subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", output / "Result.xcresult",
                                "--output-path", output / "attachments"], capture_output=True, check=True)
        summary = json.loads(subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                                       "--path", output / "Result.xcresult"]))
        fixture.require(summary["passedTests"] == 1 and summary["failedTests"] == summary["skippedTests"] == 0
                        and summary["devicesAndConfigurations"][0]["device"]["deviceId"] == device, "UI test failed or skipped")
        writes = [r for r in server.trace if r["path"] == fixture.FORWARD]
        reads = [r for r in server.trace if r["path"].startswith(fixture.WINDOW)]
        fixture.require(len(writes) == 1 and writes[0]["target"] == fixture.CHAT and not server.errors and not config.exists(), "unexpected send")
        if scenario == "park-ready":
            fixture.require(writes[0]["status"] == 429 and not reads and not server.messages, "cancelled delivery sent")
        else:
            fixture.require(len(reads) == 1 and reads[0]["target"] == fixture.CHAT and writes[0]["message"] == reads[0]["message"],
                            "HTTP receipts did not match")
        after = ordinary_identity(device)
        fixture.require(before == after, "ordinary app changed")
        receipt = {"result": "PASS", "scenario": scenario, "device": device, "ordinaryBefore": before, "ordinaryAfter": after,
                   "qaBundle": bundle, "executableSHA256": build_sim.digest(app / host), "rustSHA256": build_sim.digest(rust),
                   "requests": len(server.trace), "forwardPOST": 1, "verifiedMessage": reads[0]["message"] if reads else None,
                   "traceSHA256": build_sim.digest(output / "http.json"), "fixtureRemoved": True}
        (output / "receipt.json").write_text(json.dumps(receipt, indent=2))
        return receipt


def xcode(mode, device, build):
    return ["xcodebuild", mode, "-project", build / (build_sim.SCHEME + ".xcodeproj"), "-scheme", build_sim.SCHEME,
            "-destination", "id=" + device, "-derivedDataPath", build / "TestBuild", "-parallel-testing-enabled", "NO",
            "-jobs", "2", "CODE_SIGNING_ALLOWED=NO"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rust-library", type=Path, required=True)
    parser.add_argument("--use-build", type=Path, help="Reuse a previously built matching QA app and XCTest runner")
    parser.add_argument("--scenario", choices=["known-post", "known-comment", "park-ready"], action="append")
    args = parser.parse_args()
    os.umask(0o077)
    output = args.output.resolve()
    output.mkdir(parents=True)
    build_sim.BUNDLE = "com.nexus.qa.feed-forward"
    build_sim.HOST = "FeedForwardQA"
    build_sim.SCHEME = "FeedForwardUITests"
    build = args.use_build.resolve() if args.use_build else output / "build"
    rust = args.rust_library.resolve()
    if not args.use_build:
        build.mkdir()
        build_sim.build_host(build, rust)
        build_sim.make_test_project(build)
        (build / "UITests" / (build_sim.SCHEME + ".swift")).write_bytes((HERE / "UITests.swift").read_bytes())
        build_sim.logged(xcode("build-for-testing", args.device, build), build / "uitest-build.log")
    results = [exercise(args.device, output / scenario, build, rust, scenario) for scenario in
               args.scenario or ["known-post", "known-comment", "park-ready"]]
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
