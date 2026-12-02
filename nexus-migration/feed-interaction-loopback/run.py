#!/usr/bin/env python3
"""Exercise the ordinary Feed interaction client over loopback HTTP and a persistent SQLite file.

Run with a matching macOS SwiftPM debug build of NexusServerFeed and the Feed command Rust library.
The fixture kills only its own client subprocess, after applying a command and before replying.
"""
import argparse
import hashlib
from contextlib import closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import parse_qs, urlsplit
from uuid import UUID

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "feed-loopback"))
from build_probe import compile_probe
from run import A, CAP, COMMENT, EXACT, NOW, PAGE, POST, PREF, SESSION, discussion, post, require

COMMAND = "/api/feed/commands"
STATUS = "/api/operations/status"
POST_URL = EXACT + POST
COMMENTS_URL = POST_URL + "/comments"
COMMENT_URL = COMMENTS_URL + "/" + COMMENT
CREATED = "30000000-0000-4000-8000-000000000033"
PUBLICATION_TEXT = "Черновик 👩🏽‍🚀 без дубля"


class Fixture(ThreadingHTTPServer):
    def __init__(self, path, scenario):
        self.path, self.scenario = path, scenario
        self.phase = ""
        self.tokens = {owner: secrets.token_urlsafe(32) for owner in ("A", "B")}
        self.viewers = {owner: {"heart": False, "saved": False, "fire": False, "revision": 12} for owner in self.tokens}
        self.receipts, self.trace, self.errors = {}, [], []
        self.created = None
        self.applied, self.killed, self.disconnected = threading.Event(), threading.Event(), threading.Event()
        self.lock = threading.Lock()
        super().__init__(("127.0.0.1", 0), Handler)

    def serve_api(self, row, query, body):
        method, path, owner = row["method"], row["path"], row["account"]
        if path == CAP:
            require(method == "GET" and owner == "public" and not query, "unexpected public request")
            return 200, {"feed": {"enabled": True, "command_path": "/feed/commands"}}
        require(owner in self.viewers, "unexpected bearer")
        viewer = self.viewers[owner]
        if path == PREF:
            require(method == "GET" and not query, "preferences request")
            return 200, {"revision": str(viewer["revision"]), "bookmarks": [POST] if viewer["saved"] else []}
        if path == STATUS:
            require(method == "GET" and set(query) == {"operation_id"} and len(query["operation_id"]) == 1, "lookup envelope")
            op, = query["operation_id"]
            require((owner, op) in self.receipts, "operation lookup crossed scope")
            row["operation"] = op
            if self.scenario == "unknown":
                count = sum(r["path"] == STATUS for r in self.trace)
                if count == 2:
                    return 404, {}
                state = "unknown"
            else:
                state = "accepted"
            row["lookup"] = state
            return 200, {"schema_version": 2, "operation_id": op, "status": state,
                         "terminal_receipt_found": state == "accepted", "refetch_required": True,
                         "reason": "retained_receipt" if state == "accepted" else "receipt_unavailable",
                         "authoritative_nonacceptance": False, "references": {}}
        if path == COMMAND and isinstance(body, dict) and body.get("command") == "comment.publish":
            require(method == "POST" and owner == "A" and not query and self.created is None,
                    "publication repeated or wrong account")
            require(set(body) == {"operation_id", "command", "post_id", "body", "reply_to_comment_id", "quote_comment_id"}
                    and body["post_id"] == POST and body["reply_to_comment_id"] == COMMENT and body["quote_comment_id"] is None
                    and body["body"] == {"text": PUBLICATION_TEXT, "encoding_version": 1, "entities": []}, "publication payload")
            op = body["operation_id"]
            require(op.startswith("feed:") and str(UUID(op[5:])) == op[5:], "wrong operation id")
            viewer["revision"] += 1
            revision = str(viewer["revision"])
            initial = discussion("publication", False)["items"][0]
            self.created = dict(initial, comment_id=CREATED, revision=revision, body=body["body"], author={"actor_id": A, "display_name": "A"},
                                reply_to_comment_id=COMMENT, quote=None, selected_reaction=None, reactions={})
            row.update(operation=op, command="comment.publish", target=CREATED)
            receipt = {"operation_id": op, "status": "accepted",
                       "result": {"record_type": "comment", "id": CREATED, "post_id": POST, "revision": revision, "refetch_required": True}}
            self.receipts[owner, op] = receipt
            if self.phase == "interrupt-publication":
                self.applied.set()
                row["heldAfterApply"] = True
            return 200, receipt
        if path == COMMENTS_URL + "/" + CREATED:
            require(method == "GET" and owner == "A" and not query and self.created is not None, "foreign or missing exact comment")
            return 200, self.created
        if path == COMMAND:
            require(method == "POST" and owner == "A" and not query, "unexpected write route or owner")
            kind = body.get("command")
            keys = {"command", "post_id", "operation_id"}
            require(kind in ["post.reaction.set", "comment.reaction.set", "bookmark.set"], "unexpected command")
            keys |= {"enabled"} if kind == "bookmark.set" else {"reaction"}
            if kind == "comment.reaction.set":
                keys.add("comment_id")
            require(set(body) == keys and body["post_id"] == POST, "incorrect command target or extra fields")
            op = body["operation_id"]
            require(isinstance(op, str) and op.startswith("feed:") and str(UUID(op[5:])) == op[5:]
                    and (owner, op) not in self.receipts, "invalid or repeated operation")
            is_comment = kind == "comment.reaction.set"
            if kind == "bookmark.set":
                require(type(body["enabled"]) is bool, "bookmark target state")
                viewer["saved"] = body["enabled"]
            elif is_comment:
                require(body["comment_id"] == COMMENT and body["reaction"] == "fire", "comment target state")
                viewer["fire"] = True
            else:
                require(body["reaction"] in (None, "heart"), "heart target state")
                viewer["heart"] = body["reaction"] == "heart"
            viewer["revision"] += 1
            target = COMMENT if is_comment else POST
            row.update(operation=op, command=kind, target=target,
                       value=body.get("enabled") if kind == "bookmark.set" else body["reaction"])
            receipt = {"operation_id": op, "status": "accepted",
                       "result": {"record_type": "comment" if is_comment else "post", "id": target, "post_id": POST,
                                  "revision": str(viewer["revision"])}}
            self.receipts[(owner, op)] = receipt
            if self.phase.startswith("interrupt-") or self.phase == "switch":
                self.applied.set()
                (self.path / "applied").touch()
                row["heldAfterApply"] = True
            return 200, receipt

        require(not query or path == COMMENTS_URL, "unexpected query")
        revision = str(viewer["revision"])
        if path in (PAGE, POST_URL):
            item = post(POST, "wire", title=owner)
            item.update(revision=revision, kind="text", media=[], created_at=NOW)
            total = 2 if self.created is not None else 1
            item["counters"] = {"revision": revision, "comments": str(total), "reactions": {"heart": str(3 + viewer["heart"])}}
            item["viewer"] = {"saved": viewer["saved"], "reaction": "heart" if viewer["heart"] else None,
                              "allowed_actions": ["post.reaction.set", "bookmark.set", "comment.publish"]}
            if path == PAGE:
                require(method == "POST" and body["query"]["mode"] == "forYou" and "cursor" not in body,
                        "unexpected browsing query")
                return 200, {"items": [item], "next_cursor": None, "feed_session_id": SESSION, "query_fingerprint": "query",
                             "snapshot_watermark": NOW, "window_limit_reached": False}
            require(method == "GET", "exact post method")
            return 200, item
        if path in (COMMENTS_URL, COMMENT_URL):
            require(method == "GET", "exact discussion method")
            data = discussion("wire", False)
            item = data["items"][0]
            item.update(revision=revision, selected_reaction="fire" if viewer["fire"] else None,
                        reactions={"fire": str(2 + viewer["fire"])}, allowed_actions=["comment.reaction.set"],
                        reply_to_comment_id=None, quote=None)
            if path == COMMENT_URL:
                return 200, item
            require(query == {"limit": ["20"]}, "unexpected discussion page")
            items = [item] if self.created is None else [item, self.created]
            data.update(items=items, post_revision=revision, total=str(len(items)), next_cursor=None)
            return 200, data
        raise ValueError("unexpected route")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def process(self):
        backend = self.server
        url = urlsplit(self.path)
        bearer = self.headers.get("Authorization")
        owner = next((name for name, value in backend.tokens.items() if bearer == "Bearer " + value),
                     "public" if bearer is None else "invalid")
        row = {"phase": backend.phase, "method": self.command, "path": url.path, "account": owner}
        try:
            length = int(self.headers.get("Content-Length", "0"))
            require(0 <= length <= 16384, "body length")
            body = json.loads(self.rfile.read(length)) if length else None
            query = parse_qs(url.query, strict_parsing=True)
            with backend.lock:
                backend.trace.append(row)
                status, result = backend.serve_api(row, query, body)
            if row.get("heldAfterApply"):
                if row["phase"].startswith("interrupt-"):
                    require(backend.killed.wait(20), "client did not terminate")
                    row["reply"] = "disconnected"
                    try:
                        self.connection.shutdown(socket.SHUT_RDWR)
                    finally:
                        backend.disconnected.set()
                    return
                end = time.monotonic() + 20
                while not (backend.path / "release-reply").exists() and time.monotonic() < end:
                    time.sleep(.01)
                require((backend.path / "release-reply").exists(), "credential did not change")
                row["reply"] = "releasedAfterSwitch"
            row["status"] = status
            payload = json.dumps(result, ensure_ascii=False).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "private, no-store")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError, OSError) as exc:
            if row.get("reply") != "disconnected":
                backend.errors.append(str(exc))
        except Exception as exc:
            backend.errors.append(str(exc))
            self.send_error(500, "local fixture error")

    do_GET = do_POST = do_DELETE = do_PATCH = do_PUT = do_HEAD = do_OPTIONS = process


def disk_rows(directory):
    url = (directory / "account.sqlite").resolve().as_uri() + "?mode=ro"
    with closing(sqlite3.connect(url, uri=True)) as db:
        return db.execute("SELECT account_id, post_id, kind, target_id, operation_id FROM feed_command_outbox ORDER BY account_id, operation_id").fetchall()


def exercise(binary, temporary, scenario):
    directory = temporary / scenario
    directory.mkdir()
    with Fixture(directory, scenario) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        outputs = []
        def launch(phase, interrupt=False):
            server.phase = phase
            env = dict(os.environ, NEXUS_FEED_LOOPBACK_A=server.tokens["A"], NEXUS_FEED_LOOPBACK_B=server.tokens["B"])
            with subprocess.Popen([binary, str(server.server_port), phase, directory], env=env,
                                  text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as client:
                try:
                    if interrupt:
                        require(server.applied.wait(20) and client.poll() is None, "command never reached the durable backend")
                        client.kill()
                    stdout, stderr = client.communicate(timeout=35)
                finally:
                    if client.poll() is None:
                        client.kill()
                        client.wait()
                    if interrupt:
                        server.killed.set()
                if interrupt:
                    require(client.returncode == -signal.SIGKILL and server.disconnected.wait(10),
                            "client process or its original socket survived the interruption")
                    outputs.append({"mode": phase, "pid": client.pid, "terminatedAfterApply": True})
                else:
                    if client.returncode != 0:
                        diagnostic = stdout.strip() + " " + stderr[-300:]
                        for token in server.tokens.values():
                            diagnostic = diagnostic.replace(token, "[redacted]")
                        raise ValueError(f"{phase} client failed: {diagnostic}, trace={server.trace}")
                    outputs.append(json.loads(stdout))

        try:
            if scenario in ("publish-known", "publish-lost"):
                lost = scenario == "publish-lost"
                if lost:
                    launch("interrupt-publication", interrupt=True)
                    rows = disk_rows(directory)
                    require(len(rows) == 1 and rows[0][:3] == (A, POST, "publish_comment"), "wrong pending publication")
                    launch("resume-publication")
                    require(disk_rows(directory) == rows, "unlocated receipt retired its draft")
                    require(any(r["path"] == STATUS and r.get("lookup") == "accepted" for r in server.trace),
                            "no receipt lookup after restart")
                    require(not any(r["path"] == COMMENTS_URL + "/" + CREATED for r in server.trace),
                            "restart guessed which comment an unlocated receipt created")
                else:
                    launch("publish-known")
                    require(not disk_rows(directory), "canonical publication left a pending row")
                    require(any(r["path"] == COMMENTS_URL + "/" + CREATED for r in server.trace), "missing exact readback")
                writes = [r for r in server.trace if r["path"] == COMMAND]
                require(len(writes) == 1 and writes[0]["command"] == "comment.publish", "duplicate or wrong publication")
            elif scenario in ("accepted", "unknown"):
                is_comment = scenario == "accepted"
                launch("interrupt-comment" if is_comment else "interrupt-bookmark", interrupt=True)
                rows = disk_rows(directory)
                require(len(rows) == 1, "crash did not leave exactly one durable row")
                owner, target, kind, child, operation = rows[0]
                require((owner, target, kind, child) == (A, POST, "comment_reaction" if is_comment else "bookmark",
                                                         COMMENT if is_comment else ""), "durable identity differs")
                commands = [r for r in server.trace if r["path"] == COMMAND]
                require(len(commands) == 1 and commands[0]["operation"] == operation, "socket-to-SQLite operation mismatch")
                launch("resume-" + scenario)
                require(outputs[0]["pid"] != outputs[1]["pid"], "recovery requires a new process")
                require((outputs[1].get("recoveredOperation") or outputs[1].get("retainedOperation")) == operation,
                        "new process did not observe the original operation")
                require(disk_rows(directory) == ([] if is_comment else rows), "recovery left the wrong SQLite slot")
                follows = [r for r in server.trace if r["phase"].startswith("resume-")]
                require(all(r["method"] == "GET" or (r["method"], r["path"]) == ("POST", PAGE) for r in follows),
                        "recovery attempted another write")
                lookups = [r for r in follows if r["path"] == STATUS]
                require(lookups and all(r["account"] == "A" and r["operation"] == operation for r in lookups), "wrong recovery owner")
                if is_comment:
                    i = follows.index(lookups[0])
                    require(len(lookups) == 1 and follows[i+1]["path"] == COMMENT_URL and follows[i+1]["account"] == "A",
                            "recovery did not verify the exact comment after its receipt")
                else:
                    require([r["status"] for r in lookups] == [200, 404, 200]
                            and not any(r["path"] in (POST_URL, COMMENT_URL) for r in follows), "ambiguous evidence treated as terminal")
            else:
                launch(scenario)
                commands = [r for r in server.trace if r["path"] == COMMAND]
                if scenario == "actions":
                    require([(r["command"], r["value"]) for r in commands] ==
                            [("post.reaction.set","heart"), ("post.reaction.set",None), ("bookmark.set", True), ("comment.reaction.set","fire")],
                            "unexpected commands or repeats")
                    for command in commands:
                        index = server.trace.index(command)
                        expected = COMMENT_URL if command["target"] == COMMENT else POST_URL
                        require(all(server.trace[n]["path"] == expected and server.trace[n]["method"] == "GET"
                                    and server.trace[n]["account"] == command["account"] for n in (index-1, index+1)),
                                "command did not preflight and confirm the same exact target")
                    require(not disk_rows(directory), "settled actions left an outbox row")
                else:
                    require(len(commands) == 1 and commands[0]["reply"] == "releasedAfterSwitch", "stale socket reply missing")
                    require(len(disk_rows(directory)) == 1 and disk_rows(directory)[0][0] == A, "late receipt settled the wrong owner")
                    require(not any(r["account"] == "B" and r["path"] in (STATUS, COMMAND) for r in server.trace), "cross-account effects")
        finally:
            server.killed.set()
            server.shutdown()
            thread.join()
        require(not server.errors, f"fixture rejected requests: {server.errors}")
        return {"scenario": scenario, "processes": outputs, "httpTrace": server.trace}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir", type=Path, default=HERE.parents[1] / "nexus-chat-swift/.build/debug")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-feed-interactions-") as name:
        directory = Path(name)
        binary = directory / "probe"
        digest = compile_probe(args.build_dir.resolve(), binary, HERE / "Probe.swift")
        cases = [exercise(binary, directory, scenario)
                 for scenario in ("actions", "accepted", "unknown", "switch", "publish-known", "publish-lost")]
        inputs = [HERE / "Probe.swift", HERE / "run.py", HERE.parent / "feed-loopback/build_probe.py", HERE.parent / "feed-loopback/run.py"]
        sources = {str(path.relative_to(HERE.parent)): hashlib.sha256(path.read_bytes()).hexdigest() for path in inputs}
        print(json.dumps({"result": "PASS", "hostRustSHA256": digest, "probeSourceSHA256": sources,
                          "cases": cases}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
