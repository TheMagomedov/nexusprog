#!/usr/bin/env python3
"""Exercise the ordinary attachment repository across two processes and real loopback sockets.

On macOS, build the package's usual local Rust XCFramework, run
swift build --package-path nexus-chat-swift --target NexusMessaging, then run this script.
Use --build-dir to reuse matching debug artifacts from another SwiftPM scratch path.
"""
import argparse
import hashlib
import json
import os
import secrets
import socket
import subprocess
import tempfile
import threading
import uuid
from email import policy
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
CHAT = "20000000-0000-4000-8000-000000000002"
SENDER = "30000000-0000-4000-8000-000000000003"
SERVER_ID = "40000000-0000-4000-8000-000000000004"
CAPTION = "Проверка вложения · café"
MEDIA_URL = "https://127.0.0.1/fixture/one.jpg"
FILE_BYTES = bytes.fromhex("ffd8ff") + bytes(range(256)) * 8 + bytes.fromhex("ffd9")
LOOKUP = "/api/messages/by-client-temp-id"
UPLOAD = "/api/files/upload"
MESSAGE = "/api/messages/"
WINDOW = "/api/messages/window/" + SERVER_ID


def require(condition, label):
    if not condition:
        raise ValueError(label)


class Backend(HTTPServer):
    def __init__(self, scenario):
        super().__init__(("127.0.0.1", 0), Handler)
        self.scenario = scenario
        self.token = secrets.token_urlsafe(32)
        self.client_id = None
        self.committed = False
        self.calls = []
        self.errors = []


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, value):
        body = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "private, no-store")
        self.end_headers()
        self.wfile.write(body)

    def lose_reply(self):
        # The request is already consumed and committed. Return no HTTP status or body.
        self.close_connection = True
        self.connection.shutdown(socket.SHUT_RDWR)

    def handle_request(self):
        state = self.server
        parts = urlsplit(self.path)
        state.calls.append(f"{self.command} {parts.path}")
        require(self.headers.get("Authorization") == "Bearer " + state.token, "account credential")
        if self.command == "GET" and parts.path == LOOKUP:
            query = parse_qs(parts.query, strict_parsing=True)
            client = query["client_temp_id"][0]
            uuid.UUID(client)
            require(query == {"chat_id": [CHAT], "client_temp_id": [client]}, "lookup query scope")
            require(state.client_id in (None, client), "changed client ID")
            state.client_id = client
            if state.committed:
                self.reply(200, dict(self.identity(), committed=True, deleted=False, status="committed"))
            else:
                self.reply(404, {})
        elif self.command == "GET" and parts.path == WINDOW:
            require(state.committed, "window before commit")
            require(parse_qs(parts.query) == {"before_limit": ["0"], "after_limit": ["0"]}, "window query")
            media = {"id": "photo-server", "type": "image", "url": MEDIA_URL, "name": "proof.jpg",
                     "mime_type": "image/jpeg", "width": 320, "height": 200, "size": len(FILE_BYTES)}
            canonical = dict(self.identity(), status="sent", text=CAPTION, attachments=[media])
            self.reply(200, {"chat_id": CHAT, "target_message_id": SERVER_ID, "messages": [canonical],
                             "has_older": False, "has_newer": False})
        elif self.command == "POST" and parts.path == UPLOAD:
            require(state.client_id is not None, "upload without initial lookup")
            require(self.headers.get("Idempotency-Key") == "attachment-upload-" + state.client_id, "upload key")
            header = "Content-Type: " + self.headers["Content-Type"] + "\r\n\r\n"
            mime = BytesParser(policy=policy.default).parsebytes(header.encode("ascii") + self.read_body())
            parts = list(mime.iter_parts())
            require(len(parts) == 1, "multipart count")
            file = parts[0]
            require(file.get_param("name", header="content-disposition") == "file", "multipart field")
            require(file.get_filename() == "proof.jpg" and file.get_content_type() == "image/jpeg", "file metadata")
            require(file.get_payload(decode=True) == FILE_BYTES, "uploaded file bytes")
            if state.scenario == "upload_unknown":
                self.lose_reply()
            else:
                self.reply(200, {"url": MEDIA_URL})
        elif self.command == "POST" and parts.path == MESSAGE:
            require(self.headers.get("Idempotency-Key") == state.client_id, "message key")
            body = json.loads(self.read_body())
            require(body["client_temp_id"] == state.client_id and body["chat_id"] == CHAT, "message scope")
            require(body["text"] == CAPTION and len(body["attachments"]) == 1, "message caption")
            media = body["attachments"][0]
            expected = {"type": "image", "url": MEDIA_URL, "caption": CAPTION, "size": len(FILE_BYTES),
                        "width": 320, "height": 200, "name": "proof.jpg"}
            require(all(media.get(key) == value for key, value in expected.items()), "message attachment")
            state.committed = True
            self.lose_reply()
        else:
            raise ValueError("unexpected method or route")

    def read_body(self):
        length = int(self.headers["Content-Length"])
        require(0 < length < 65536, "fixture request length")
        data = self.rfile.read(length)
        require(len(data) == length, "incomplete fixture request")
        return data

    def identity(self):
        return {"chat_id": CHAT, "sender_id": SENDER, "id": SERVER_ID,
                "client_temp_id": self.server.client_id, "created_at": "2026-08-12T12:00:00Z"}

    def process(self):
        try:
            self.handle_request()
        except (ValueError, KeyError, TypeError) as error:
            # Print no request headers, payloads, or bearer values.
            self.server.errors.append(str(error) if type(error) is ValueError else type(error).__name__)
            self.reply(400, {})

    do_GET = process
    do_POST = process


def compile_probe(build, binary):
    modules = ["NexusCore", "NexusDomain", "NexusSecurity", "NexusNetworking", "NexusPersistence",
               "NexusDesignSystem", "NexusMessaging"]
    objects = []
    for module in modules:
        found = sorted((build / (module + ".build")).glob("*.o"))
        require(found, "missing build objects for " + module)
        objects.extend(found)
    archive = build / "libnexus_core_ffi.a"
    require(archive.is_file(), "missing SwiftPM host Rust archive")
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-I", build / "Modules",
                    "-I", ROOT / "nexus-migration/swift-bridge/include", HERE / "AttachmentLoopbackProbe.swift",
                    *objects, archive, "-lsqlite3", "-o", binary], check=True)


def exercise(binary, directory, scenario):
    directory.mkdir()
    (directory / "source.jpg").write_bytes(FILE_BYTES)
    with Backend(scenario) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        pids = []
        traces = []
        try:
            for phase in ["enqueue", "recover"]:
                offset = len(server.calls)
                env = dict(os.environ, NEXUS_ATTACHMENT_LOOPBACK_TOKEN=server.token)
                with subprocess.Popen([binary, str(server.server_port), phase, scenario, directory], env=env,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as child:
                    pids.append(child.pid)
                    try:
                        output, _ = child.communicate(timeout=40)
                    except subprocess.TimeoutExpired:
                        child.kill()
                        child.communicate()
                        raise
                require(not server.errors, "backend rejected: " + repr(server.errors))
                require(child.returncode == 0, f"{phase} client failure {output.strip()}, calls {server.calls}")
                require(output.strip() == f"PASS {phase} {scenario} {server.client_id}", "client process identity")
                traces.append(server.calls[offset:])
                if phase == "enqueue":
                    # Simulate the picker releasing its original URL between launches.
                    (directory / "source.jpg").rename(directory / "expected-bytes")
        finally:
            server.shutdown()
            thread.join()
    first = ["GET " + LOOKUP, "POST " + UPLOAD]
    retry = []
    if scenario == "message_unknown":
        first.append("POST " + MESSAGE)
        retry = ["GET " + LOOKUP, "GET " + WINDOW]
    require(traces == [first, retry], f"unexpected traffic {traces}")
    require(pids[0] != pids[1], "phases ran in same process")
    return {"scenario": scenario, "processes": pids, "enqueue": traces[0], "recovery": traces[1],
            "upload_posts": server.calls.count("POST " + UPLOAD), "message_posts": server.calls.count("POST " + MESSAGE),
            "verified_bytes": len(FILE_BYTES), "attachment_sha256": hashlib.sha256(FILE_BYTES).hexdigest()}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    default_build = ROOT / "nexus-chat-swift/.build"
    parser.add_argument("--build-dir", type=Path, default=default_build / "debug")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-attachment-loopback-") as temp:
        root = Path(temp)
        binary = root / "probe"
        compile_probe(args.build_dir.resolve(), binary)
        scenarios = [exercise(binary, root / name, name) for name in ["message_unknown", "upload_unknown"]]
        print(json.dumps(scenarios, indent=2))


if __name__ == "__main__":
    main()
