"""Loopback-only Feed windows. Cursors are single-use and bound to bearer, query and session."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import secrets
import sys
import threading
import time
from urllib.parse import urlsplit
from uuid import UUID, uuid4

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "feed-loopback"))
from run import A, CAP, COLLECTION, EXACT, NOW, PAGE, PREF, post, require

IDS = [f"20000000-0000-4000-8000-{i:012}" for i in range(1, 7)]
COMMAND = "/api/feed/commands"
BASE = {"mode": "forYou", "search": "", "curator_picks_only": False, "saved_only": False}
QUERIES = {"timeline": BASE, "author": dict(BASE, author_id=A), "tag": dict(BASE, tag="orbit"),
           "saved": dict(BASE, saved_only=True), "folder": dict(BASE, saved_only=True, collection_id=COLLECTION)}


class Fixture(ThreadingHTTPServer):
    def __init__(self):
        self.tokens = {"A": secrets.token_urlsafe(32)}
        self.trace, self.errors, self.sessions, self.cursors = [], [], {}, {}
        self.saved = list(IDS)
        self.revision = 12
        self.lock = threading.Lock()
        super().__init__(("127.0.0.1", 0), Handler)

    def before_reply(self, row):
        pass

    def item(self, key):
        number = IDS.index(key) + 1
        value = post(key, "orbit", title=f"Orbit entry {number}")
        value.update(author={"actor_id": A, "display_name": "Orbit writer"}, kind="text", media=[], revision=str(self.revision),
                     body={"text": f"Server row {number}"}, viewer={"saved": key in self.saved, "allowed_actions": ["bookmark.set"]},
                     counters={"revision": str(self.revision), "comments": "0", "reactions": {"heart": str(number)}})
        return value

    def serve_api(self, row, body):
        method, path, owner = row["method"], row["path"], row["account"]
        if path == CAP:
            require(method == "GET" and owner == "public" and body is None, "invalid public capability request")
            return 200, {"feed": {"enabled": True, "command_path": "/feed/commands"}}
        require(owner == "A", "wrong authenticated owner")
        if path == PREF:
            require(method == "GET" and body is None, "invalid preferences request")
            return 200, {"revision": str(self.revision), "bookmarks": self.saved, "collections": [
                {"collection_id": COLLECTION, "name": "Orbit folder", "revision": "1", "post_ids": IDS[3:], "deleted_at": None}]}
        if path == EXACT + IDS[1]:
            require(method == "GET" and body is None, "unexpected exact post request")
            return 200, self.item(IDS[1])
        if path == COMMAND:
            require(method == "POST" and set(body) == {"operation_id", "command", "post_id", "enabled"}, "command shape")
            require(body["command"] == "bookmark.set" and body["post_id"] == IDS[1] and body["enabled"] is False,
                    "only the requested unbookmark is allowed")
            op = body["operation_id"]
            require(op.startswith("feed:") and str(UUID(op[5:])) == op[5:] and IDS[1] in self.saved, "duplicate operation")
            self.saved.remove(IDS[1])
            self.revision += 1
            row.update(operation=op, target=IDS[1], enabled=False)
            return 200, {"operation_id": op, "status": "accepted",
                         "result": {"record_type": "post", "id": IDS[1], "post_id": IDS[1], "revision": str(self.revision)}}

        require(path == PAGE and method == "POST", "unexpected route")
        require(isinstance(body, dict) and set(body) in ({"query", "limit"}, {"query", "limit", "cursor"})
                and type(body["limit"]) is int and body["limit"] == 1, "wrong page envelope")
        scope = next((name for name, query in QUERIES.items() if query == body["query"]), None)
        require(scope is not None, "wrong query")
        if "cursor" in body:
            session, offset, expected_scope, expected_owner = self.cursors.pop(body["cursor"])
            require((scope, owner) == (expected_scope, expected_owner), "cross-window cursor")
        else:
            session, offset = str(uuid4()), 0
            rows = {"timeline": IDS[:1], "author": IDS[:3], "tag": [IDS[0], IDS[2]], "saved": self.saved.copy(), "folder": IDS[3:]}[scope]
            self.sessions[session] = (scope, rows)
        rows = self.sessions[session][1]
        row.update(scope=scope, session=session, page=offset + 1, query=body["query"], cursor=body.get("cursor"))
        if offset == 2 and scope in ("author", "folder"):
            return (410 if scope == "author" else 403), {}
        key = rows[offset]
        cursor = None
        if offset + 1 < len(rows):
            cursor = secrets.token_urlsafe(24)
            self.cursors[cursor] = (session, offset+1, scope, owner)
        row.update(item=key, next=cursor)
        return 200, {"items": [self.item(key)], "next_cursor": cursor, "feed_session_id": session,
                     "query_fingerprint": "fingerprint-" + scope, "snapshot_watermark": NOW, "window_limit_reached": False}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def process(self):
        backend = self.server
        url = urlsplit(self.path)
        bearer = self.headers.get("Authorization")
        row = dict(time=time.time(), method=self.command, path=url.path,
                   account=next((key for key, token in backend.tokens.items() if bearer == "Bearer " + token),
                                "public" if bearer is None else "invalid"))
        with backend.lock:
            backend.trace.append(row)
            try:
                require(self.client_address[0] == "127.0.0.1" and self.headers.get("Host") == f"127.0.0.1:{backend.server_port}",
                        "non-loopback origin")
                require(not url.scheme and not url.netloc and not url.query and not url.fragment and self.headers.get("Cookie") is None,
                        "unexpected URL or cookie")
                require(self.headers.get("X-Nexus-Contract-ID") == "nexus-native-backend-delta/1", "missing Nexus contract")
                length = int(self.headers.get("Content-Length", "0"))
                require(0 <= length <= 8192 and (not length or self.headers.get_content_type() == "application/json"), "body size/type")
                status, result = backend.serve_api(row, json.loads(self.rfile.read(length)) if length else None)
            except (ValueError, KeyError, TypeError, IndexError) as error:
                backend.errors.append(str(error))
                status, result = 400, {}
            row["status"] = status
        backend.before_reply(row)
        data = json.dumps(result).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "private, no-store")
        try:
            self.end_headers()
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            if not row.get("held"):
                raise
            row["clientDisconnected"] = True

    do_GET = do_POST = do_DELETE = do_PUT = do_PATCH = do_HEAD = do_OPTIONS = process
