#!/usr/bin/env python3
"""Run real URLSession/NexusFeedStore reads against a disposable loopback HTTP fixture.

Use a matching macOS SwiftPM debug directory containing NexusAppFeature and the
host libnexus_core_ffi.a with the feed and discussion codecs. No build or external
server is started. Only the small client probe is compiled and linked.
"""
import argparse
import base64
import hashlib
import json
import os
import platform
import secrets
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
A, B = (f"10000000-0000-4000-8000-{i:012}" for i in (1, 2))
POST, SECOND, OTHER = (f"20000000-0000-4000-8000-{i:012}" for i in (1, 2, 3))
COMMENT, TOMBSTONE = (f"30000000-0000-4000-8000-{i:012}" for i in (1, 2))
DOC = "40000000-0000-4000-8000-000000000001"
SESSION = "50000000-0000-4000-8000-000000000001"
COLLECTION = "60000000-0000-4000-8000-000000000001"
NOW = "2026-12-01T10:00:00Z"
CAP = "/api/public/native-integration"
PREF = "/api/feed/preferences"
PAGE = "/api/feed/page"
EXACT = "/api/feed/posts/"
MEDIA = f"/api/feed/media/{DOC}/content"
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l9sAAAAASUVORK5CYII=")


def require(condition, label):
    if not condition:
        raise ValueError(label)


def post(key, nonce, title=None):
    primary = key == POST
    media = {"document_id": DOC, "revision": "3", "kind": "photo", "mime_type": "image/png",
             "byte_size": str(len(PNG)), "download_path": MEDIA, "height": 1, "width": 1}
    return {"record_type": "post", "post_id": key, "revision": "12", "kind": "photoCarousel" if primary else "text",
            "author": {"actor_id": A if key != OTHER else B, "display_name": "Автор-" + nonce}, "community_id": None,
            "category": "design", "title": title or (("B-" if key == OTHER else "A-") + nonce),
            "body": {"text": "🪶 " + nonce, "entities": [{"type": "bold", "offset": 0, "length": 1}]}, "tags": [nonce],
            "media": [media] if primary else [], "poll": None, "created_at": NOW, "edited_at": None, "deleted_at": None,
            "moderation_state": "visible", "accepted_answer_id": None, "is_curator_pick": False,
            "counters": {"revision": "12", "comments": "7" if primary else "0", "reactions": {"heart": "3"}},
            "viewer": {"saved": primary}, "visibility": "authenticated_nexus"}


def discussion(nonce, continuation):
    item = {"comment_id": COMMENT, "post_id": POST, "revision": "1", "author": {"actor_id": A, "display_name": "Автор-" + nonce},
            "body": {"text": "комментарий-" + nonce}, "media": [], "voice": None, "sticker": None,
            "reply_to_comment_id": TOMBSTONE, "quote": {"comment_id": TOMBSTONE, "revision": "1", "author_label": "withdrawn",
            "text": "withdrawn", "unavailable": True}, "created_at": NOW, "edited_at": None, "deleted_at": None,
            "moderation_state": "visible", "reactions": {"heart": "2"}, "selected_reaction": "heart", "allowed_actions": []}
    deleted = dict(item, comment_id=TOMBSTONE, deleted_at=NOW)
    items = [item, deleted]
    if continuation:
        items = [dict(item, comment_id=f"30000000-0000-4000-8000-{i:012}", body={"text": f"продолжение-{nonce}-{i}"},
                      reply_to_comment_id=None, quote=None) for i in range(3, 9)]
    return {"items": items, "post_revision": "12", "total": "7", "next_cursor": None if continuation else "more-" + nonce,
            "feed_session_id": "50000000-0000-4000-8000-000000000002", "query_fingerprint": "discussion-" + nonce, "window_limit_reached": False}


class Backend(ThreadingHTTPServer):
    def __init__(self, scenario, directory):
        super().__init__(("127.0.0.1", 0), Handler)
        self.scenario, self.directory = scenario, directory
        self.nonce = secrets.token_hex(8)
        self.tokens = {label: secrets.token_urlsafe(32) for label in ("A", "B")}
        self.trace, self.errors = [], []
        self.lock = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, value, media=False):
        payload = value if media else json.dumps(value, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "image/png" if media else "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "private, no-store")
        self.end_headers()
        self.wfile.write(payload)

    def process(self):
        s = self.server
        parsed = urlsplit(self.path)
        path = parsed.path
        bearer = self.headers.get("Authorization")
        owner = next((name for name, token in s.tokens.items() if bearer == "Bearer " + token), "public" if bearer is None else "invalid")
        row = {"method": self.command, "path": path, "account": owner}
        with s.lock:
            count = 1 + sum(r["method"] == self.command and r["path"] == path and r["account"] == owner for r in s.trace)
            s.trace.append(row)
        try:
            require(self.client_address[0] == "127.0.0.1" and self.headers.get("Host") == f"127.0.0.1:{s.server_port}", "loopback origin")
            require(self.headers.get("X-Nexus-Contract-ID") == "nexus-native-backend-delta/1", "actual Nexus HTTP contract header")
            require(self.headers.get("Cookie") is None and not parsed.scheme and not parsed.netloc and not parsed.fragment, "unexpected ambient authority")
            if path != EXACT + POST + "/comments":
                require(not parsed.query, "unexpected query")
            if path == CAP and self.command == "GET":
                require(owner == "public", "bearer on public capability")
                result = {"feed": {"enabled": s.scenario != "disabled", "version": 1, "required_schema": "0069_feed_public",
                                   "page_path": "/feed/page", "visibility": "authenticated_nexus", "rich_text_offsets": "unicode_code_points",
                                   "revision_encoding": "decimal_string", "requires_client_adapter": True, "permissions_versioned": False,
                                   "public_realtime_fanout": False, "page_consistency": "fixed_order_live_authorization_not_ws_snapshot"}}
                status = 200
            else:
                require(owner in s.tokens and s.scenario != "disabled", "feed without current fixture bearer and capability")
                status, result = self.content(path, parsed, count, owner, row)
            row["status"] = status
            self.reply(status, result, isinstance(result, bytes))
        except (ValueError, KeyError, TypeError) as exc:
            s.errors.append(str(exc) if type(exc) is ValueError else type(exc).__name__)
            row["status"] = 400
            self.reply(400, {})

    def content(self, path, parsed, count, owner, row):
        s = self.server
        if path == PREF and self.command == "GET":
            if s.scenario == "reads" and count == 2:
                return 403, {}
            return 200, {"revision": "3", "interests": ["design" if owner == "A" else "questions"],
                         "bookmarks": [POST] if owner == "A" else [], "collections": [{"collection_id": COLLECTION,
                         "name": "collection-" + s.nonce, "revision": "1", "post_ids": [POST], "deleted_at": None}] if owner == "A" else []}
        if path == PAGE and self.command == "POST":
            require(self.headers.get_content_type() == "application/json", "page request content type")
            n = int(self.headers.get("Content-Length", "0")); require(0 < n <= 2048, "page envelope size")
            request = json.loads(self.rfile.read(n))
            require(set(request) <= {"query", "limit", "cursor"} and request["limit"] == 1, "page limit and shape")
            require(request["query"] == {"search": "", "mode": "forYou", "saved_only": False, "curator_picks_only": False}, "ordinary initial query")
            cursor = request.get("cursor")
            require(cursor == ("next-" + s.nonce if count == 2 else None), "page cursor")
            row["cursor"] = "continuation" if cursor else "first"
            key = OTHER if owner == "B" else SECOND if cursor else POST
            return 200, {"items": [post(key, s.nonce)], "next_cursor": "next-" + s.nonce if owner == "A" and count == 1 else None,
                         "feed_session_id": SESSION, "query_fingerprint": "page-" + s.nonce,
                         "snapshot_watermark": NOW, "window_limit_reached": False}
        if path == EXACT + POST and self.command == "GET":
            if s.scenario == "switch":
                (s.directory / "old-request-arrived").touch(exist_ok=False)
                deadline = time.monotonic() + 8
                while not (s.directory / "new-account-published").is_file() and time.monotonic() < deadline:
                    time.sleep(.01)
                require((s.directory / "new-account-published").is_file(), "account switch never completed")
                row["releasedAfterNewAccountProjection"] = True
                return 200, post(POST, s.nonce, title="late-" + s.nonce)
            return (200, post(POST, s.nonce)) if count == 1 else (403, {})
        if path == EXACT + SECOND and self.command == "GET":
            return 404, {}
        if path == EXACT + POST + "/comments" and self.command == "GET":
            query = {"limit": ["20"]}
            if count == 2:
                query["cursor"] = ["more-" + s.nonce]
            require(parse_qs(parsed.query, strict_parsing=True) == query, "comments scope and continuation")
            row["cursor"] = "continuation" if count == 2 else "first"
            return 200, discussion(s.nonce, count == 2)
        if path == MEDIA and self.command == "GET":
            require(self.headers.get("Accept") == "image/png" and "no-store" in self.headers.get("Cache-Control", ""), "fresh media request")
            return (200, PNG) if count == 1 else (403, {})
        raise ValueError("unexpected route or write attempt")

    do_GET = do_POST = do_DELETE = do_PATCH = do_PUT = do_HEAD = do_OPTIONS = process


def compile_probe(build, binary):
    modules = ["NexusCore", "NexusDomain", "NexusSecurity", "NexusNetworking", "NexusPersistence", "NexusDesignSystem",
               "NexusLocalization", "NexusMessaging", "NexusFeed"]
    objects = []
    for module in modules:
        files = sorted((build / (module + ".build")).glob("*.o"))
        require(files, "missing debug target " + module)
        objects.extend(files)
    objects += [build / "NexusAppFeature.build" / (name + ".swift.o") for name in ("ServerFeedRepository", "ServerFeedComments", "ServerFeedMediaResources")]
    archive = build / "libnexus_core_ffi.a"
    require(archive.is_file() and all(path.is_file() for path in objects), "build the matching NexusAppFeature target and host Rust archive")
    target = f"{platform.machine()}-apple-macos{platform.mac_ver()[0]}"
    subprocess.run(["xcrun", "swiftc", "-target", target, "-parse-as-library", "-swift-version", "6", "-I", build / "Modules",
                    "-I", ROOT / "nexus-migration/swift-bridge/include", HERE / "FeedLoopbackProbe.swift", *objects,
                    archive, "-lsqlite3", "-o", binary], check=True)
    with archive.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def exercise(binary, directory, scenario):
    directory.mkdir()
    (directory / "expected.png").write_bytes(PNG)
    with Backend(scenario, directory) as backend:
        thread = threading.Thread(target=backend.serve_forever, daemon=True); thread.start()
        try:
            env = dict(os.environ, NEXUS_FEED_LOOPBACK_A=backend.tokens["A"], NEXUS_FEED_LOOPBACK_B=backend.tokens["B"])
            p = subprocess.run([binary, str(backend.server_port), scenario, backend.nonce, directory], env=env,
                               text=True, capture_output=True, timeout=35)
        finally:
            backend.shutdown(); thread.join()
        require(not backend.errors, f"backend rejected {backend.errors}, trace={backend.trace}")
        require(p.returncode == 0, f"probe {scenario}: {p.stdout.strip()!r}, trace={backend.trace}")
        result = json.loads(p.stdout)
        require(result["scenario"] == scenario and result["storage"] == "serverReadOnly", "wrong probe result")
        capability = ("GET", CAP, "public", 200)
        def read(path, status=200, account="A"):
            return ("POST" if path == PAGE else "GET", path, account, status)
        expected = [capability]
        if scenario == "reads":
            expected += [read(PREF), read(PAGE), read(PAGE), read(EXACT + POST), read(EXACT + POST + "/comments"),
                         read(EXACT + POST + "/comments"), read(MEDIA), read(MEDIA, 403), read(EXACT + POST, 403), read(EXACT + SECOND, 404), capability, read(PREF, 403)]
            require(result["title"] == "A-" + backend.nonce and result["mediaBytes"] == len(PNG), "fixture projection identity")
        if scenario == "switch":
            expected += [read(PREF), read(PAGE), read(EXACT + POST), capability, read(PREF, account="B"), read(PAGE, account="B")]
            require(result["newTitle"] == "B-" + backend.nonce and result["latePublished"] is False, "late reply isolation")
        observed = [(r["method"], r["path"], r["account"], r["status"]) for r in backend.trace]
        require(observed == expected, f"unexpected HTTP sequence {observed}")
        return {"projection": result, "httpTrace": backend.trace}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir", type=Path, default=ROOT / "nexus-chat-swift/.build/debug")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-feed-loopback-") as temp:
        root = Path(temp); binary = root / "feed-probe"
        archive = compile_probe(args.build_dir.resolve(), binary)
        cases = [exercise(binary, root / scenario, scenario) for scenario in ("reads", "switch", "disabled")]
        print(json.dumps({"result": "PASS", "hostRustSHA256": archive, "cases": cases}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
