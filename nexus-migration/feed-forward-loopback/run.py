#!/usr/bin/env python3
"""Verify the ordinary Feed recipient picker, explicit send and recovery on 127.0.0.1."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
from uuid import UUID, uuid4

HERE = Path(__file__).resolve().parent
MIGRATION = HERE.parent
sys.path.insert(0, str(MIGRATION / "feed-loopback"))
from build_probe import compile_probe
from run import A, B, COMMENT, PAGE, POST, require

base = MIGRATION / "feed-interaction-loopback/run.py"
spec = importlib.util.spec_from_file_location("feed_interaction_fixture", base)
interactions = importlib.util.module_from_spec(spec)
spec.loader.exec_module(interactions)
CHAT = "60000000-0000-4000-8000-000000000001"
GROUP = "60000000-0000-4000-8000-000000000002"
CHATS, FORWARD, WINDOW = "/api/chats/", "/api/feed/forward", "/api/messages/window/"
CAPTION = "  Separate e\u0301 🌙  "


class Fixture(interactions.Fixture):
    def __init__(self, path, scenario, *, commentary=CAPTION):
        super().__init__(path, scenario)
        self.commentary = commentary
        self.messages = {}

    def serve_api(self, row, query, body):
        method, path, phase = row["method"], row["path"], row["phase"]
        if phase.startswith("offline-"):
            require(path == interactions.CAP and method == "GET" and row["account"] == "public", "offline cancellation sent network activity")
            return 503, {}
        if path in (FORWARD, CHATS, interactions.STATUS) or path.startswith(WINDOW):
            require(row["account"] == "A", "forward request used a foreign credential")
        if path == CHATS:
            require(method == "GET" and not query, "unexpected recipient list")
            targets = [{"id": CHAT, "name": "Direct", "type": "personal"},
                       {"id": GROUP, "title": "Team", "type": "group", "my_role": "member"}]
            for i, overrides in enumerate([{"type": "closed_chat"}, {"type": "group"}, {"type": "channel", "role": "subscriber"},
                                          {"is_e2ee": True}, {"is_hidden": True}, {"title": ""}], 3):
                targets.append(dict({"id": f"60000000-0000-4000-8000-{i:012}", "title": "Ineligible", "type": "personal"}, **overrides))
            if phase == "destination-revoked" and sum(r["phase"] == phase and r["path"] == CHATS for r in self.trace) > 1:
                targets[0]["type"] = "closed"
            return 200, targets
        if path == interactions.COMMENT_URL and phase == "stale-comment":
            if sum(r["phase"] == phase and r["path"] == path for r in self.trace) > 1:
                return 403, {}
        if phase.startswith("resume-") and path == PAGE:
            status, data = super().serve_api(row, query, body)
            data["items"] = []
            return status, data
        if phase.startswith("resume-") and path.startswith(interactions.POST_URL):
            raise AssertionError("recovery requires no source access")
        if path == FORWARD:
            require(method == "POST" and not query and isinstance(body, dict), "unexpected forward method")
            require(set(body) == {"operation_id", "client_message_id", "target_chat_id", "source", "include_author", "commentary"},
                    "the payload contains a client snapshot or misses an identity")
            target, op, client = body["target_chat_id"], body["operation_id"], body["client_message_id"]
            source = {"kind": "feed_post", "post_id": POST, "expected_revision": "12"}
            if phase == "known-comment":
                source.update(kind="feed_comment", comment_id=COMMENT)
            require(target in (CHAT, GROUP) and op.startswith("feed:") and str(UUID(op[5:])) == op[5:]
                    and str(UUID(client)) == client and op not in self.receipts and client not in {m["client"] for m in self.messages.values()},
                    "repeated or invalid command identity")
            require(body["source"] == source and body["include_author"] is True and body["commentary"] == self.commentary,
                    "source identity, revision or commentary differs from review")
            row.update(operation=op, target=target, source=source["kind"], client=client)
            if phase == "rejected":
                return 200, {"operation_id": op, "status": "rejected", "error": {"code": "access_denied"}}
            if phase == "park-ready" or (phase == "partial-cancel" and target == GROUP):
                return 429, {}
            message = str(uuid4())
            self.messages[message] = {"client": client, "chat": target, "operation": op}
            self.receipts[op] = message
            row["message"] = message
            if phase in ("interrupt-post", "switch"):
                (self.path / "applied").touch()
                row["heldAfterApply"] = True
                self.applied.set()
            return 200, {"operation_id": op, "status": "accepted", "result": {"record_type": "message", "id": message,
                         "chat_id": target, "post_id": POST, "revision": "1", "refetch_required": True}}
        if path == interactions.STATUS:
            require(method == "GET" and set(query) == {"operation_id"} and len(query["operation_id"]) == 1, "lookup envelope")
            op, = query["operation_id"]
            message = self.receipts[op]
            references = {"chat_id": self.messages[message]["chat"], "message_id": message} if phase == "resume-found" else {}
            row["operation"] = op
            return 200, {"schema_version": 2, "operation_id": op, "status": "accepted", "terminal_receipt_found": True,
                         "refetch_required": True, "reason": "retained_receipt", "references": references}
        if path.startswith(WINDOW):
            require(method == "GET" and query == {"before_limit": ["0"], "after_limit": ["0"]}, "nonexact destination window")
            message = path[len(WINDOW):]
            record = self.messages[message]
            require(phase != "resume-missing", "guessed a destination message")
            chat = record["chat"]
            row.update(message=message, target=chat)
            sender = B if phase == "wrong-window" and sum(r["path"] == path for r in self.trace) == 1 else A
            row["sender"] = sender
            return 200, {"chat_id": chat, "target_message_id": message,
                         "messages": [{"id": message, "chat_id": chat, "sender_id": sender, "client_temp_id": record["client"],
                                       "status": "sent", "is_forwarded": True, "is_e2ee": False, "is_deleted": False}],
                         "has_older": False, "older_cursor": None, "has_newer": False, "newer_cursor": None}
        return super().serve_api(row, query, body)


def exercise(binary, directory, scenario):
    directory.mkdir()
    with Fixture(directory, scenario) as server:
        thread = threading.Thread(target=server.serve_forever)
        thread.start()
        outputs = []

        def run(phase):
            server.phase = phase
            environment = dict(os.environ, NEXUS_FEED_LOOPBACK_A=server.tokens["A"], NEXUS_FEED_LOOPBACK_B=server.tokens["B"])
            with subprocess.Popen([binary, str(server.server_port), phase, directory], env=environment, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True) as child:
                try:
                    if phase == "interrupt-post":
                        require(server.applied.wait(15), "the first forward did not reach the server")
                        child.kill()
                        child.wait(timeout=5)
                        server.killed.set()
                        require(server.disconnected.wait(5), "the held reply did not close")
                        outputs.append({"phase": phase, "pid": child.pid, "killedAfterCommit": True})
                    else:
                        output = child.communicate(timeout=30)[0]
                        require(child.returncode == 0, f"{phase} failed: {output}; requests={server.trace}; errors={server.errors}")
                        outputs.append(json.loads(output.strip().splitlines()[-1]))
                finally:
                    if child.poll() is None:
                        child.kill()
                        child.wait()

        try:
            if scenario == "lost":
                for phase in ("interrupt-post", "offline-unknown", "other-owner", "resume-missing", "resume-found"):
                    run(phase)
            elif scenario == "offline":
                run("park-ready")
                run("offline-cancel")
            elif scenario == "switch":
                run("switch")
                run("other-owner")
                run("resume-found")
            else:
                run(scenario)
        finally:
            server.killed.set()
            server.shutdown()
            thread.join()
        require(not server.errors, str(server.errors))
        writes = [r for r in server.trace if r["path"] == FORWARD]
        expected = 0 if scenario in ("stale-comment", "destination-revoked") else 2 if scenario in ("partial-cancel", "known-post") else 1
        require(len(writes) == expected and not any(r["path"] == interactions.COMMAND for r in server.trace), "duplicate POST or fallback")
        require(len({row["operation"] for row in writes}) == len(writes) == len({row["client"] for row in writes}), "reused identities")
        windows = [r["message"] for r in server.trace if r["path"].startswith(WINDOW)]
        require(set(windows) == set(server.messages), "messages were not exact-read")
        if scenario == "lost":
            require(writes[0]["reply"] == "disconnected" and {r["operation"] for r in server.trace if r["path"] == interactions.STATUS}
                    == {writes[0]["operation"]} and outputs[-1]["message"] == writes[0]["message"], "ambiguous recovery")
        if scenario == "wrong-window":
            require([r["sender"] for r in server.trace if r["path"].startswith(WINDOW)] == [B, A], "missing wrong-sender test")
        if scenario == "switch":
            require(writes[0]["reply"] == "releasedAfterSwitch" and outputs[-1]["message"] == writes[0]["message"],
                    "late callback crossed credential generations")
        return {"scenario": scenario, "http": len(server.trace), "forwardPOST": len(writes), "processes": outputs, "trace": server.trace}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir", type=Path, default=MIGRATION.parent / "nexus-chat-swift/.build/debug")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-forward-") as name:
        temp = Path(name)
        binary = temp / "probe"
        digest = compile_probe(args.build_dir.resolve(), binary, HERE / "Probe.swift")
        cases = [exercise(binary, temp / scenario, scenario) for scenario in
                 ("known-post", "known-comment", "destination-revoked", "stale-comment", "partial-cancel", "lost", "offline", "switch", "wrong-window", "rejected")]
        inputs = [Path(__file__), HERE / "Probe.swift", base, MIGRATION / "feed-loopback/run.py", MIGRATION / "feed-loopback/build_probe.py"]
        hashes = {str(f.relative_to(MIGRATION)): hashlib.sha256(f.read_bytes()).hexdigest() for f in inputs}
        print(json.dumps({"result": "PASS", "hostRustSHA256": digest, "sourceSHA256": hashes, "cases": cases}, indent=2))


if __name__ == "__main__":
    main()
