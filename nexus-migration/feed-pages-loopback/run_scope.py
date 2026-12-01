#!/usr/bin/env python3
"""Check an actual network failure/retry and delayed secondary page across account replacement on macOS."""
import argparse
import os
from pathlib import Path
import secrets
import subprocess
import threading
import time
from uuid import uuid4

from fixture import CAP, IDS, NOW, PAGE, PREF, QUERIES, Fixture, require
from build_probe import compile_probe
from run_ui import save


class SwitchFixture(Fixture):
    def __init__(self, directory):
        super().__init__()
        self.directory = directory
        self.tokens["B"] = secrets.token_urlsafe(32)
        self.failed_cursor = None

    def serve_api(self, row, body):
        if row["path"] == PAGE:
            require(row["method"] == "POST" and body["query"] == QUERIES["tag"] and body["limit"] == 1, "wrong scoped query")
        if row["account"] == "B":
            if row["path"] == PREF:
                require(row["method"] == "GET" and body is None, "B preferences")
                return 200, {"revision": "1"}
            require(row["path"] == PAGE and set(body) == {"query", "limit"}, "B reused A's cursor")
            item = self.item(IDS[-1])
            item.update(title="B private", viewer={"saved": False})
            return 200, {"items": [item], "next_cursor": None, "feed_session_id": str(uuid4()), "query_fingerprint": "tagB",
                         "snapshot_watermark": NOW, "window_limit_reached": False}
        if row["path"] == PAGE and "cursor" in body:
            require(row["account"] == "A", "A continuation authenticated incorrectly")
            if self.failed_cursor is None:
                self.failed_cursor = body["cursor"]
                require(self.failed_cursor in self.cursors, "previously issued continuation required")
                row.update(cursor=self.failed_cursor)
                return 503, {}
            require(body["cursor"] == self.failed_cursor, "retry changed cursor")
            row["held"] = True
        return super().serve_api(row, body)

    def before_reply(self, row):
        if row.get("held"):
            (self.directory / "held").touch(exist_ok=False)
            deadline = time.monotonic() + 10
            while not (self.directory / "published").exists() and time.monotonic() < deadline:
                time.sleep(.01)
            row["releasedAfterB"] = (self.directory / "published").exists()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift-build", required=True, type=Path, help="matching SwiftPM host debug directory")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    binary = out / "probe"
    rust_sha = compile_probe(args.swift_build.resolve(), binary, Path(__file__).with_name("Scope.swift"))
    with SwitchFixture(out) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            result = subprocess.run([binary, str(server.server_port), out], timeout=25, text=True, capture_output=True,
                                    env=dict(os.environ, FEED_PAGES_A=server.tokens["A"], FEED_PAGES_B=server.tokens["B"]))
        finally:
            server.shutdown()
            thread.join()
        (out / "probe.log").write_text(result.stdout + result.stderr)
        save(out / "http-trace.json", server.trace)
        require(not server.errors and result.returncode == 0, "scope probe or HTTP fixture failed")
        expected = [("public", CAP, 200), ("A", PREF, 200), ("A", PAGE, 200), ("A", PAGE, 503), ("A", PAGE, 200),
                    ("public", CAP, 200), ("B", PREF, 200), ("B", PAGE, 200)]
        require([(row["account"], row["path"], row["status"]) for row in server.trace] == expected, "unsolicited requests")
        held = server.trace[4]
        require(held["releasedAfterB"] and held["cursor"] == server.trace[3]["cursor"], "account release or retry")
        save(out / "receipt.json", {"httpRequests": 8, "releasedAfterB": True, "latePrivateRowVisible": False, "commands": 0,
                                    "bind": server.server_address[0], "rustSHA256": rust_sha, "projection": result.stdout.strip()})
        print(result.stdout.strip())


if __name__ == "__main__":
    main()
