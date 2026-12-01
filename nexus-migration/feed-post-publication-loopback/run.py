#!/usr/bin/env python3
"""Exercise personal post publication via the macOS SwiftUI store, URLSession, SQLite and Rust.

Run with --build-dir pointing to a matching SwiftPM debug directory containing the host
libnexus_core_ffi.a. The only server is a fresh authenticated loopback fixture. The caller
can retain the redacted JSON receipt emitted on stdout.
"""
import argparse
from contextlib import closing
import hashlib
from http.server import ThreadingHTTPServer
import importlib.util
import json
import os
from pathlib import Path
import secrets
import signal
import sqlite3
import subprocess
import sys
import tempfile
import threading
from uuid import UUID, uuid4

HERE = Path(__file__).resolve().parent
MIGRATION = HERE.parent
sys.path.insert(0, str(MIGRATION / "feed-loopback"))
from build_probe import compile_probe
from run import A, B, CAP, EXACT, NOW, PAGE, PREF, SESSION, post, require

# Reuse the earlier authenticated HTTP handler's framing and post-apply socket barrier.
source = MIGRATION / "feed-interaction-loopback/run.py"
spec = importlib.util.spec_from_file_location("feed_interaction_fixture", source)
interactions = importlib.util.module_from_spec(spec)
spec.loader.exec_module(interactions)
COMMAND, STATUS = interactions.COMMAND, interactions.STATUS


def fields(nonce, question=False):
    return {"kind": "question" if question else "text", "category": "questions" if question else "design",
            "title": f"Один вопрос {nonce}?" if question else f"  e\u0301 {nonce}  ",
            "body": {"encoding_version": 1, "entities": [], "text": "" if question else f"Мой текст 👩🏽‍🚀\n{nonce}  "},
            "tags": ["слово", "e\u0301"]}


class Fixture(ThreadingHTTPServer):
    def __init__(self, path, scenario, *, vectors=None):
        self.path, self.scenario = path, scenario
        self.phase = ""
        self.nonce = secrets.token_hex(8)
        self.vectors = vectors if vectors is not None else {
            "text": fields(self.nonce), "question": fields(self.nonce, True)
        }
        for kind, vector in self.vectors.items():
            require(kind in ("text", "question") and set(vector) == {"kind", "category", "title", "body", "tags"}
                    and vector["kind"] == kind, "fixture publish vector")
        self.tokens = {owner: secrets.token_urlsafe(32) for owner in ("A", "B")}
        self.trace, self.errors, self.rows, self.receipts = [], [], {}, {}
        self.twin = str(uuid4())
        self.applied, self.killed, self.disconnected = threading.Event(), threading.Event(), threading.Event()
        self.lock = threading.Lock()
        super().__init__(("127.0.0.1", 0), interactions.Handler)

    def serve_api(self, row, query, body):
        method, path, owner = row["method"], row["path"], row["account"]
        if path == CAP:
            require((method, owner, body, query) == ("GET", "public", None, {}), "public capability request")
            if self.scenario == "offline":
                return 503, {"detail": "fixture_unavailable"}
            return 200, {"feed": {"enabled": True, "command_path": "/feed/commands"}}
        require(self.scenario != "offline", "local draft access attempted a protected network request")
        expected_owner = "B" if self.phase == "other-owner" else "A"
        require(owner == expected_owner, "missing or wrong active account credential")
        if path == STATUS:
            require(self.phase == "resume-lost" and method == "GET" and body is None and
                    set(query) == {"operation_id"} and len(query["operation_id"]) == 1, "unexpected account ledger lookup")
            op, = query["operation_id"]
            require((owner, op) in self.receipts, "unowned operation lookup")
            row.update(operation=op, lookup="accepted", hasLocator=False)
            return 200, {"schema_version": 2, "operation_id": op, "status": "accepted", "terminal_receipt_found": True,
                         "refetch_required": True, "reason": "retained_receipt", "authoritative_nonacceptance": False,
                         "references": {}}
        require(not query, "unexpected query")
        if path == PREF:
            require(method == "GET" and body is None, "preferences endpoint")
            return 200, {"revision": "1", "bookmarks": []}
        if path == PAGE:
            require(method == "POST" and body == {"query": {"mode": "forYou", "search": "", "saved_only": False,
                    "curator_picks_only": False}, "limit": 20}, f"unexpected browse body {body!r}")
            visible = list(self.rows.values()) if owner == "A" else []
            if self.scenario == "lost" and visible:
                visible = [dict(visible[0], post_id=self.twin), *visible]
            row["visibleIDs"] = [p["post_id"] for p in visible]
            return 200, {"items": visible, "next_cursor": None, "feed_session_id": SESSION,
                         "query_fingerprint": "personal-" + self.nonce, "snapshot_watermark": NOW, "window_limit_reached": False}
        if path == COMMAND:
            require(method == "POST" and owner == "A" and self.phase in ("known-text", "known-question", "interrupt-post"),
                    "unexpected mutation")
            require(isinstance(body, dict) and isinstance(body.get("operation_id"), str), "missing operation ID")
            op = body["operation_id"]
            require(op.startswith("feed:") and str(UUID(op[5:])) == op[5:] and
                    (owner, op) not in self.receipts and self.phase not in self.rows, "duplicate or invalid publication")
            expected = self.vectors["question" if self.phase == "known-question" else "text"]
            require(body == {"command": "post.publish", "operation_id": op, **expected}, "wrong or overprivileged wire fields")
            allocated = str(uuid4())
            item = post(allocated, self.nonce)
            item.update(expected, author={"kind": "user", "actor_id": A, "display_name": "Автор"}, community_id=None,
                        media=[], poll=None, revision="7", counters={"revision": "7", "comments": "0", "reactions": {"heart": "7"}})
            self.rows[self.phase] = item
            receipt = {"operation_id": op, "status": "accepted", "result": {"record_type": "post", "id": allocated,
                       "post_id": allocated, "revision": "7", "refetch_required": True}}
            self.receipts[(owner, op)] = receipt
            row.update(operation=op, allocatedID=allocated, wire=body)
            if self.phase == "interrupt-post":
                row["heldAfterApply"] = True
                self.applied.set()
            return 200, receipt
        if path.startswith(EXACT):
            require(method == "GET" and body is None and self.phase in ("known-text", "known-question"), "guessed post locator")
            item = self.rows.get(self.phase)
            require(item is not None and path == EXACT + item["post_id"], "exact GET did not follow its own server receipt")
            row["canonicalID"] = item["post_id"]
            return 200, item
        raise ValueError(f"unapproved endpoint {method} {path}")


def journal(root, owner):
    # Inspect the durable SQLite bytes only after that client has exited.
    matches = list(root.rglob(f"ServerFeedPostJournals-v1/{owner}/posts.sqlite"))
    require(len(matches) == 1, "expected exactly one SQLite journal for " + owner)
    with closing(sqlite3.connect(matches[0].resolve().as_uri() + "?mode=ro", uri=True)) as db:
        records = db.execute("SELECT account,namespace,schema_version,payload FROM snapshots").fetchall()
    require(len(records) == 1 and records[0][:3] == ("server-feed-post-editor", "nexus.feed.server.posts", 1),
            "unexpected SQLite snapshot type")
    record = json.loads(records[0][3])
    require(record["account"] == owner, "SQLite snapshot belongs to another account")
    return record


def launch(binary, directory, server, phase):
    server.phase = phase
    env = dict(os.environ, NEXUS_FEED_LOOPBACK_A=server.tokens["A"], NEXUS_FEED_LOOPBACK_B=server.tokens["B"],
               NEXUS_POST_VECTOR=server.nonce)
    with subprocess.Popen([binary, str(server.server_port), phase, directory], env=env, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE) as client:
        try:
            if phase == "interrupt-post":
                require(server.applied.wait(25) and client.poll() is None, "client did not reach applied-but-unanswered POST")
                client.kill()
            stdout, stderr = client.communicate(timeout=40)
        finally:
            if client.poll() is None:
                client.kill()
                client.wait()
            if phase == "interrupt-post":
                server.killed.set()
        if phase == "interrupt-post":
            require(client.returncode == -signal.SIGKILL and server.disconnected.wait(10), "missing SIGKILL or socket separation")
            return {"phase": phase, "pid": client.pid, "signal": "SIGKILL"}
        if client.returncode:
            diagnostic = (stdout + " " + stderr)[-1300:]
            for token in server.tokens.values():
                diagnostic = diagnostic.replace(token, "[redacted]")
            raise ValueError(f"{phase}: {diagnostic}; fixture={server.errors!r}, trace={server.trace!r}")
        result = json.loads(stdout)
        require(result["phase"] == phase and result["pid"] == client.pid, "probe identity mismatch")
        return result


def exercise(binary, temporary, scenario):
    directory = temporary / scenario
    directory.mkdir()
    with Fixture(directory, scenario) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        outputs, checkpoints = [], []

        def run(phase):
            output = launch(binary, directory, server, phase)
            outputs.append(output)
            return output

        def checkpoint(label):
            snap = journal(directory, A)
            states = {op: json.loads(row["state"])["state"]["phase"] for op, row in snap["rows"].items()}
            checkpoints.append({"phase": label, "draft": snap["draft"]["id"], "revision": snap["draft"]["revision"],
                                "operationStates": states})
            return snap

        try:
            if scenario == "known":
                for phase in ("known-text", "known-question"):
                    result = run(phase)
                    snap = checkpoint(phase)
                    trace = [r for r in server.trace if r["phase"] == phase]
                    relevant = [r for r in trace if r["path"] == COMMAND or r["path"].startswith(EXACT) or r["path"] == STATUS]
                    require([r["path"] for r in relevant] == [COMMAND, EXACT + result["serverID"]] and
                            relevant[0]["allocatedID"] == result["serverID"] != result["openedDraft"], "receipt not followed by exact GET")
                    require(not snap["rows"] and snap["draft"]["payload"] is None and snap["draft"]["id"] == result["freshDraft"],
                            "confirmed publication did not rotate matching draft")
                require(outputs[0]["freshDraft"] == outputs[1]["openedDraft"], "settled editor was not reopened after restart")
            elif scenario == "offline":
                saved = run("offline-save")
                snap = checkpoint("offline-save")
                value = json.loads(snap["draft"]["payload"])
                require(not snap["rows"] and value["title"] == "T" * 141 and value["body"] == "👩🏽‍🚀" * 8001 + server.nonce
                        and len(value["body"].encode()) == saved["savedBodyBytes"], "over-limit offline content lost")
                reopened = run("offline-reopen")
                require(reopened["openedDraft"] == saved["openedDraft"] and reopened["refusedStaleOwner"]
                        and checkpoint("offline-reopen") == snap, "offline restart or stale owner modified draft")
                require(all(r["method"] == "GET" and r["path"] == CAP and r["status"] == 503 for r in server.trace),
                        "offline editing authorized an outbound write")
            else:
                run("interrupt-post")
                before = checkpoint("killed")
                writes = [r for r in server.trace if r["path"] == COMMAND]
                require(len(writes) == 1 and writes[0].get("reply") == "disconnected", "original POST got a reply")
                op = writes[0]["operation"]
                require(set(before["rows"]) == {op}, "SQLite and applied operation differ")
                saved = before["rows"][op]
                original = before["draft"]
                change = saved["intent"]["change"]
                require(saved["intent"]["account"] == A and saved["intent"]["operation"] == op and
                        change["draft_id"] == original["id"] and change["draft_revision"] == original["revision"] and
                        json.loads(saved["state"])["state"]["phase"] == "unknown", "wrong pre-response claim")
                run("other-owner")
                require(checkpoint("after-other-account") == before, "B changed A's SQLite snapshot")
                other = journal(directory, B)
                require(not other["rows"] and json.loads(other["draft"]["payload"])["body"] == "Другой аккаунт " + server.nonce,
                        "B's independent draft did not persist")
                resumed = run("resume-lost")
                after = checkpoint("accepted-unlocated")
                require(after["draft"] == original and set(after["rows"]) == {op} and after["rows"][op]["intent"] == saved["intent"] and
                        json.loads(after["rows"][op]["state"])["state"]["phase"] == "accepted_unlocated",
                        "unlocated lookup identified a post or rewrote its original input")
                require(resumed["openedDraft"] == original["id"] and resumed["refusedSecondSubmission"] and
                        set(resumed["visibleMatchingIDs"]) == {server.twin, writes[0]["allocatedID"]}, "ambiguous public bodies not exercised")
                fork = run("fork")
                forked = checkpoint("fork")
                require(forked["rows"] == after["rows"] and forked["draft"]["id"] == fork["forkID"] != original["id"] and
                        forked["draft"]["revision"] != original["revision"] and
                        json.loads(forked["draft"]["payload"])["body"] == "Следующий черновик " + server.nonce,
                        "fork did not isolate the new content from the pending submission")
                require(run("reopen-fork")["openedDraft"] == fork["forkID"] and checkpoint("reopen-fork") == forked,
                        "fork or pending operation failed to persist")
                require(journal(directory, B) == other, "A affected B's saved draft")
                relevant = [r for r in server.trace if r["path"] in (COMMAND, STATUS) or r["path"].startswith(EXACT)]
                require([r["path"] for r in relevant] == [COMMAND, STATUS] and relevant[1]["operation"] == op and
                        all(r["account"] == "A" for r in relevant), "duplicate POST, guessed GET or cross-account lookup")
        finally:
            server.killed.set()
            server.shutdown()
            thread.join()
        require(not server.errors, f"fixture rejected a request: {server.errors}")
        require(len({o["pid"] for o in outputs}) == len(outputs), "restart did not use distinct processes")
        counts = {"http": len(server.trace), "commandPOST": sum(r["path"] == COMMAND for r in server.trace),
                  "exactPostGET": sum(r["path"].startswith(EXACT) for r in server.trace),
                  "operationLookupGET": sum(r["path"] == STATUS for r in server.trace)}
        return {"scenario": scenario, "counts": counts, "processes": outputs, "sqlite": checkpoints, "httpTrace": server.trace}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir", type=Path, default=HERE.parents[1] / "nexus-chat-swift/.build/debug")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-post-publish-") as name:
        temporary = Path(name)
        binary = temporary / "probe"
        digest = compile_probe(args.build_dir.resolve(), binary, HERE / "Probe.swift")
        cases = [exercise(binary, temporary, scenario) for scenario in ("known", "lost", "offline")]
        inputs = [HERE / "Probe.swift", HERE / "run.py", source, MIGRATION / "feed-loopback/run.py",
                  MIGRATION / "feed-loopback/build_probe.py"]
        hashes = {str(f.relative_to(MIGRATION)): hashlib.sha256(f.read_bytes()).hexdigest() for f in inputs}
        print(json.dumps({"result": "PASS", "hostRustSHA256": digest, "sourceSHA256": hashes, "cases": cases},
                         ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
