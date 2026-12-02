#!/usr/bin/env python3
"""Exercise the actual comment composer against the production-shape local HTTP fixture on an isolated iOS Simulator bundle."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import threading
from uuid import UUID, uuid4

HERE = Path(__file__).resolve().parent
MIGRATION = HERE.parent
sys.path.insert(0, str(MIGRATION / "feed-pages-loopback"))
import build_sim
from build_sim import ROOT, digest, logged
from run_ui import ordinary_identity, sim

def module(name, file):
    spec = importlib.util.spec_from_file_location(name, file)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value

server_api = module("publication_socket", MIGRATION / "feed-interaction-loopback/run.py")
BUNDLE = "com.nexus.qa.commentpublication"
HOST = "FeedPublicationQA"
SCHEME = "FeedPublicationUITests"

def build(out):
    build_sim.BUNDLE, build_sim.HOST, build_sim.SCHEME = BUNDLE, HOST, SCHEME
    app, rust = build_sim.build_host(out, None)
    build_sim.HERE = HERE
    build_sim.make_test_project(out)
    return app, rust

def save(path, data):
    with path.open("x") as stream:
        json.dump(data, stream, indent=2, sort_keys=True, ensure_ascii=False)
        stream.write("\n")


def xcode(mode, device, build_dir, *extra):
    return ["xcodebuild", mode, "-project", build_dir / (SCHEME + ".xcodeproj"), "-scheme", SCHEME,
            "-destination", "id=" + device, "-derivedDataPath", build_dir / "TestBuild",
            "-parallel-testing-enabled", "NO", "-jobs", "2", *extra, "CODE_SIGNING_ALLOWED=NO"]


def disk(database):
    with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True) as db:
        integrity, = db.execute("PRAGMA integrity_check").fetchone()
        drafts = db.execute("SELECT account_id, post_id, draft_id, revision, payload FROM server_comment_drafts").fetchall()
        queue = db.execute("SELECT account_id, post_id, target_id, operation_id, intent, state FROM feed_command_outbox").fetchall()
    return {"integrity": integrity, "drafts": [dict(owner=a, post=p, id=d, revision=r, content=json.loads(v) if v else None)
                                              for a,p,d,r,v in drafts], "outbox": [dict(owner=a,post=p,target=t,operation=o,
                                              intent=json.loads(i),state=json.loads(s)) for a,p,t,o,i,s in queue]}


def exercise(device, build_dir, output, scenario):
    require = server_api.require
    output.mkdir(parents=True, exist_ok=False)
    before = ordinary_identity(device)
    app = build_dir / (HOST + ".app")
    subprocess.run(["codesign", "--strict", "--verify", app], check=True)
    require(subprocess.check_output(["/usr/libexec/PlistBuddy","-c","Print CFBundleIdentifier",app/"Info.plist"],
                                     text=True).strip() == BUNDLE, "wrong host bundle")
    sim("install", device, str(app))
    installed = Path(sim("get_app_container", device, BUNDLE, "app"))
    container = Path(sim("get_app_container", device, BUNDLE, "data"))
    require(device in str(container) and digest(installed/HOST) == digest(app/HOST), "incorrect QA package or device")
    config = container / "Library/Caches/qa-current.json"
    config.parent.mkdir(parents=True, exist_ok=True)
    run = str(uuid4())
    db = container / "Library/Application Support" / run / "account.sqlite"
    server_api.PUBLICATION_TEXT = "Reply from Feed😀"
    case = "testVisibleReplyAndIndependentDraftAcrossRelaunch" if scenario == "known" else "testLostReceiptShowsAcceptedWithoutIDAfterRelaunch"
    with server_api.Fixture(output, "publish-"+scenario) as server:
        server.phase = "interrupt-publication" if scenario == "lost" else "publish-known"
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        kill_done = threading.Event()
        kill_errors = []
        def interrupt():
            try:
                if not server.applied.wait(140):
                    raise RuntimeError("no applied command before the deadline")
                save(output/"pending-before-process-stop.json", disk(db))
                sim("terminate",device,BUNDLE)
                server.phase="reopen"
                server.killed.set()
                if not server.disconnected.wait(10):
                    raise RuntimeError("socket remained open")
            except Exception as error:
                kill_errors.append(str(error))
            finally:
                kill_done.set()
        killer = threading.Thread(target=interrupt,daemon=True) if scenario == "lost" else None
        try:
            with config.open("x") as stream:
                json.dump({"port":server.server_port, "token":server.tokens["A"], "run":run},stream)
            if killer: killer.start()
            logged(xcode("test-without-building",device,build_dir,"-resultBundlePath",output/"Result.xcresult",
                         "-only-testing:"+SCHEME+"/"+SCHEME+"/"+case),output/"xcodebuild.log",timeout=240)
            if killer:
                require(kill_done.wait(10) and not kill_errors, "failed to interrupt the original command")
        finally:
            subprocess.run(["xcrun","simctl","terminate",device,BUNDLE],capture_output=True)
            config.unlink(missing_ok=True)
            server.shutdown()
            thread.join()
            save(output/"http-trace.json",server.trace)
            save(output/"server.json",{"bind":server.server_address[0],"errors":server.errors,"receiptCount":len(server.receipts),
                                       "serverAllocatedID":server.created["comment_id"] if server.created else None})
            if db.exists():save(output/"database.json",disk(db))
            after=ordinary_identity(device)
            save(output/"identity.json",{"device":device,"bundle":BUNDLE,"run":run,"ordinaryBefore":before,"ordinaryAfter":after,
                                     "strictSignature":True,"installedSHA256":digest(installed/HOST),"configRemoved":not config.exists(),
                                     "simulatorRustSHA256":digest(build_dir/"rust/aarch64-apple-ios-sim/release/libnexus_core_ffi.a"),
                                     "productionHostSourceSHA256":digest(MIGRATION/"feed-pages-loopback/Host.swift"),
                                     "uiTestSourceSHA256":digest(HERE/"UITests.swift"),
                                     "sourceHEAD":subprocess.check_output(["git","rev-parse","HEAD"],cwd=ROOT,text=True).strip(),
                                     "productionMatchesHEAD":subprocess.run(["git","diff","--quiet","HEAD","--","nexus-chat-swift/Sources",
                                                                      "nexus-core","nexus-core-ffi","nexus-migration/swift-bridge"],cwd=ROOT).returncode==0})
            require(before==after and not config.exists(),"ordinary installation or credential cleanup changed")
            if (output/"Result.xcresult").exists():
                subprocess.run(["xcrun","xcresulttool","export","attachments","--path",output/"Result.xcresult",
                                "--output-path",output/"attachments"],check=True,stdout=subprocess.DEVNULL)
        summary = json.loads(subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary",
                                                      "--path", output / "Result.xcresult"]))
        require(summary["passedTests"] == 1 and summary["failedTests"] == summary["skippedTests"] == 0,
                "the selected XCTest did not pass exactly once")
        require(summary["devicesAndConfigurations"][0]["device"]["deviceId"] == device, "wrong XCTest device")
        save(output / "xctest-summary.json", summary)
        state=disk(db)
        require(not server.errors and state["integrity"]=="ok" and len(state["drafts"])==1,"server/SQLite failure")
        rows=server.trace
        commands=[r for r in rows if r["path"]==server_api.COMMAND]
        exact=[r for r in rows if r["path"]==server_api.COMMENTS_URL+"/"+server_api.CREATED]
        status=[r for r in rows if r["path"]==server_api.STATUS]
        require(len(commands)==1 and commands[0]["target"]==server_api.CREATED and commands[0]["account"]=="A","wrong command")
        require(all(r["account"]==("public" if r["path"]==server_api.CAP else "A") for r in rows),"credential crossed scope")
        draft=state["drafts"][0]
        require(draft["owner"]==server_api.A and draft["post"]==server_api.POST and str(UUID(draft["id"]))==draft["id"],"wrong composer owner")
        if scenario=="known":
            require(len(exact)==1 and not status and not state["outbox"] and draft["content"]["body"]=="Second local draft",
                    "canonical read or subsequent draft missing")
        else:
            require(not exact and len(status)==1 and status[0]["operation"]==commands[0]["operation"] and
                    commands[0].get("reply")=="disconnected" and len(state["outbox"])==1 and
                    draft["content"]["body"]==server_api.PUBLICATION_TEXT,"ambiguous receipt guessed or sent twice")
            item=state["outbox"][0]
            require(item["target"]==draft["id"] and item["intent"]["change"]["draft_revision"]==draft["revision"]
                    and item["state"]["state"]["phase"]=="accepted_unlocated","wrong retained durable receipt")
        save(output/"verified.json",{"result":"PASS","scenario":scenario,"requests":len(rows),"publicationPOSTs":len(commands),
                                      "canonicalReadbacks":len(exact),"ledgerLookups":len(status),
                                      "sourceReply":server_api.COMMENT,"serverAllocated":server_api.CREATED,
                                      "traceSHA256":digest(output/"http-trace.json"),"databaseSHA256":digest(output/"database.json"),
                                      "identitySHA256":digest(output/"identity.json")})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    compile_command = commands.add_parser("build", help="Compile and sign the isolated app with the current Rust sources")
    compile_command.add_argument("output", type=Path)
    test = commands.add_parser("test", help="Exercise one scenario using an existing signed build")
    test.add_argument("--device", required=True, type=UUID)
    test.add_argument("--build", required=True, type=Path)
    test.add_argument("--output", required=True, type=Path)
    test.add_argument("--scenario", required=True, choices=["known", "lost"])
    test.add_argument("--prepare-tests", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    if args.command == "build":
        out = args.output.resolve()
        out.mkdir(parents=True, exist_ok=True)
        build(out)
        return
    build_dir = args.build.resolve()
    device = str(args.device).upper()
    if args.prepare_tests:
        build_sim.BUNDLE, build_sim.HOST, build_sim.SCHEME, build_sim.HERE = BUNDLE, HOST, SCHEME, HERE
        build_sim.make_test_project(build_dir)
        logged(xcode("build-for-testing", device, build_dir), build_dir / "ui-build.log")
    exercise(device, build_dir, args.output.resolve(), args.scenario)


if __name__ == "__main__":
    main()
