#!/usr/bin/env python3
"""Read-only QA: compare saved native draft rows with a stopped Rust journal.

Use a coherent native export and a caught-up, stopped QA mirror. This is byte
preservation evidence, not independent decoding, UI restoration or writer cutover.
An NXJ1 file alone cannot establish which runtime currently serves reads or
acknowledges writes; that requires the separate application qualification.
Only current raw rows are compared. Initial versions and replay-receipt checksums
remain qualified by Rust's own open/status checks and corruption tests; this tool
does not duplicate or certify that algorithm. No payloads or account identifiers
are emitted in the report. Source files, their identities and checksums are
rechecked after the comparison, and SQLite sidecars prevent a stopped-state claim.
P6 owner fields use native-account:/peer: prefixes; only their exact canonical
signed-64-bit identifiers map to the unprefixed NXJ owner fields.
"""
from __future__ import annotations
import argparse
import base64
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def unique_object(pairs):
    value = {}
    for key, item in pairs:
        require(key not in value, "Duplicate JSON field")
        value[key] = item
    return value


def decode(value):
    return json.loads(value, object_pairs_hook=unique_object)


def identity(path):
    resolved = path.resolve(strict=True)
    stat = path.stat()
    return str(resolved), stat.st_dev, stat.st_ino


def stopped(database):
    for suffix in ("-journal", "-wal", "-shm"):
        sidecar = database.with_name(database.name + suffix)
        require(not sidecar.exists() and not sidecar.is_symlink(),
                "Mirror has SQLite sidecars; use a cleanly stopped snapshot")


def mirror_owner(context):
    """Map the declared P6 owner namespaces without coercion or prefix guessing."""
    require(isinstance(context, dict), "Missing export owner")
    result = []
    for key, prefix in (("accountID", "native-account:"), ("actorID", "peer:")):
        value = context.get(key)
        require(isinstance(value, str) and value.startswith(prefix), "Invalid export owner prefix")
        raw = value[len(prefix):]
        digits = raw[1:] if raw.startswith("-") else raw
        require(0 < len(raw) <= 20 and bool(digits) and all("0" <= digit <= "9" for digit in digits),
                "Invalid export owner integer")
        number = int(raw)
        require(-(2**63) <= number < 2**63 and str(number) == raw, "Noncanonical export owner integer")
        result.append(raw)
    return tuple(result)


def package(path):
    require(path.is_dir() and not path.is_symlink(), "Expected a real export directory")
    manifest_path = path / "export.json"
    require(manifest_path.is_file() and not manifest_path.is_symlink(), "Unsafe export manifest")
    manifest = decode(manifest_path.read_text())
    require(manifest.get("format") == "nexus.messaging.export" and manifest.get("version") == 1,
            "Unsupported export")
    require(not manifest.get("issues"), "Native export has unresolved issues")
    mirror_owner(manifest.get("context"))
    files = {}
    for item in manifest["files"]:
        relative = Path(item["path"])
        require(not relative.is_absolute() and ".." not in relative.parts and str(relative) not in files,
                "Invalid or duplicate export path")
        file = path / relative
        require(file.is_file() and not file.is_symlink() and file.resolve().is_relative_to(path.resolve()), "Unsafe export file")
        require(file.stat().st_size == item["bytes"] and digest(file) == item["sha256"], "Export checksum mismatch")
        files[str(relative)] = item
    return manifest, files


def native_scope(row):
    table = row["table"]
    key = base64.b64decode(row["keyBase64"], validate=True)
    if table == "drafts":
        require(len(key) == 8, "Invalid chat draft key")
        peer = int.from_bytes(key, "big", signed=True)
        require(row.get("integerKey") == str(peer), "Integer identity differs from exact key")
        return "chat", str(peer), None
    if table == "threadDrafts":
        require(len(key) == 16, "Invalid thread draft key")
        return "thread", str(int.from_bytes(key[:8], "big", signed=True)), str(int.from_bytes(key[8:], "big", signed=True))
    if table == "composerPreferences":
        require(len(key) == 12, "Invalid persistent draft key")
        return "persistent", str(int.from_bytes(key[4:], "big", signed=True)), None
    return None


def verify(export, database, baseline=None):
    require(database.is_file() and not database.is_symlink(), "Expected an existing mirror file")
    stopped(database)
    database_identity = identity(database)
    export_identity = identity(export)
    original_hash = digest(database)
    manifest_hash = digest(export / "export.json")
    manifest, files = package(export)
    file_identities = {name: identity(export / name) for name in files}
    raw = [f for f in files.values() if f["kind"] == "rawTables"]
    require(len(raw) == 1, "Expected one raw-table stream")
    expected = {}
    with (export / raw[0]["path"]).open() as stream:
        for line in stream:
            row = decode(line)
            scope = native_scope(row)
            if scope is not None:
                require(scope not in expected, "Duplicate native draft identity")
                expected[scope] = base64.b64decode(row["valueBase64"], validate=True)
    with closing(sqlite3.connect(database.resolve().as_uri() + "?mode=ro", uri=True)) as db, db:
        db.execute("PRAGMA query_only=ON")
        db.execute("BEGIN")
        require(db.execute("PRAGMA application_id").fetchone()[0] == 0x4E584A31, "Not an NXJ1 mirror")
        require(db.execute("PRAGMA user_version").fetchone()[0] == 1, "Unsupported mirror schema")
        require(db.execute("PRAGMA quick_check").fetchone() == ("ok",), "Mirror integrity failure")
        require(db.execute("PRAGMA foreign_key_check").fetchone() is None, "Mirror reference integrity failure")
        owner = db.execute("SELECT account,actor,source FROM owner WHERE singleton=1").fetchone()
        require(owner is not None and owner[:2] == mirror_owner(manifest["context"]), "Export/mirror owner mismatch")
        sequence = db.execute("SELECT sequence FROM clock WHERE singleton=1").fetchone()[0]
        require(db.execute("SELECT count(*) FROM receipts").fetchone()[0] == sequence, "Missing replay receipt")
        actual = {}
        seen = set()
        tombstones = 0
        for scope_json, payload in db.execute("SELECT scope,payload FROM records"):
            scope = decode(scope_json)
            require(isinstance(scope, dict) and set(scope) == {"kind", "chatID", "threadID"}, "Invalid Rust scope")
            require(scope["kind"] in {"chat", "thread", "persistent"}
                    and isinstance(scope["chatID"], str) and bool(scope["chatID"])
                    and ((scope["kind"] == "thread" and isinstance(scope["threadID"], str) and bool(scope["threadID"]))
                         or (scope["kind"] != "thread" and scope["threadID"] is None)), "Invalid Rust scope")
            record_identity = scope["kind"], scope["chatID"], scope["threadID"]
            require(record_identity not in seen, "Duplicate Rust identity")
            seen.add(record_identity)
            if payload is None:
                require(record_identity not in expected, "Mirror tombstone differs from native saved row")
                tombstones += 1
            else:
                actual[record_identity] = base64.b64decode(payload, validate=True)
        require(actual.keys() == expected.keys(), "Missing or extra mirrored native draft rows")
        require(actual == expected, "Raw draft bytes differ")
    no_send = False
    if baseline:
        baseline_identity = identity(baseline)
        baseline_hash = digest(baseline / "export.json")
        prior_manifest, prior = package(baseline)
        baseline_file_identities = {name: identity(baseline / name) for name in prior}
        require(prior_manifest["context"] == manifest["context"], "No-send baseline owner mismatch")
        for entries in (files, prior):
            for kind in ("messages", "pending", "resources"):
                require(sum(f["kind"] == kind for f in entries.values()) == 1,
                        "No-send evidence requires one messages, pending and resources stream")
        selected = lambda entries: sorted((f["kind"], f["path"], f["bytes"], f["sha256"]) for f in entries.values()
                                          if f["kind"] in {"messages", "pending", "resources", "media"})
        require(selected(files) == selected(prior), "Messages, pending or media changed from the no-send baseline")
        package(baseline)
        require(identity(baseline) == baseline_identity and digest(baseline / "export.json") == baseline_hash
                and all(identity(baseline / name) == old for name, old in baseline_file_identities.items()),
                "Baseline changed during verification")
        no_send = True
    package(export)
    stopped(database)
    require(identity(database) == database_identity and identity(export) == export_identity
            and all(identity(export / name) == prior for name, prior in file_identities.items())
            and digest(database) == original_hash and digest(export / "export.json") == manifest_hash,
            "Inputs changed during verification")
    return {"result": "PASS", "mirrorSequence": sequence, "matchedRawDraftRows": len(expected),
            "matchedRawBytes": sum(map(len, expected.values())), "tombstones": tombstones,
            "messagePendingAndMediaUnchanged": no_send, "databaseSHA256": original_hash,
            "manifestSHA256": manifest_hash, "runtimeAuthorityQualified": False, "independentDecodingQualified": False}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--export", type=Path, required=True)
    p.add_argument("--database", type=Path, required=True)
    p.add_argument("--baseline", type=Path)
    args = p.parse_args()
    print(json.dumps(verify(args.export, args.database, args.baseline), indent=2))


if __name__ == "__main__":
    main()
