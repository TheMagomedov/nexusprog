#!/usr/bin/env python3
"""Read-only NXH1 QA on explicit, cleanly stopped native and Rust SQLite files.

Compares the complete declared 47 KV tables plus logical ft41 rows, current
source/epoch/ACK, linked NXJ1 cursor, and the canonical snapshot digest. An optional
P11 NXO1 acknowledgement is checked only against current native metadata; the
separate outbox repository and its command history are not qualified here. Opaque
message/media metadata bytes are compared without decoding them; MediaBox file
payloads, UI read authority, sending and independent codecs are not qualified.
No payloads, database paths, or account/source identifiers enter the report.
"""
from __future__ import annotations

import argparse
import base64
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import tempfile
import uuid

TABLE_IDS = (2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 18, 20,
             28, 29, 30, 31, 32, 33, 34, 39, 44, 45, 46, 47, 49, 52, 55, 56,
             58, 59, 62, 63, 64, 71, 72, 73, 75, 76, 77, 81, 82, 83, 84, 85)
TABLES = sorted([f"t{value}" for value in TABLE_IDS] + ["ft41"])
NXH = f"t{0x4e584831}"
NXJ = f"t{0x4e584a31}"
MAX_KEY = 1024 * 1024
MAX_VALUE = 8 * 1024 * 1024
MAX_OUTBOX_CANDIDATES = 65_536


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "Duplicate JSON field")
        result[key] = value
    return result


def decode(value):
    return json.loads(value, object_pairs_hook=unique_object)


def integer(value, minimum=0):
    require(type(value) is int and minimum <= value < 2**63, "Invalid cursor integer")
    return value


def canonical_uuid(value):
    require(isinstance(value, str), "Invalid source identity")
    try:
        canonical = str(uuid.UUID(value))
    except (ValueError, AttributeError):
        raise ValueError("Invalid source identity") from None
    require(canonical == value, "Noncanonical source identity")
    return value


def is_hash(value):
    return isinstance(value, str) and len(value) == 64 and all(c in "0123456789abcdef" for c in value)


def frame(hasher, value):
    if value is None:
        hasher.update(b"-1:")
    else:
        require(isinstance(value, str), "Invalid hash field")
        data = value.encode("utf-8")
        hasher.update(str(len(data)).encode() + b":" + data)


def framed_hash(fields):
    hasher = hashlib.sha256()
    for field in fields:
        frame(hasher, field)
    return hasher.hexdigest()


def b64(value):
    return base64.b64encode(value).decode("ascii")


def unbase64(value, limit):
    require(isinstance(value, str), "Invalid raw base64 type")
    try:
        result = base64.b64decode(value, validate=True)
    except (ValueError, TypeError):
        raise ValueError("Invalid raw base64") from None
    require(len(result) <= limit and b64(result) == value, "Noncanonical or oversized raw base64")
    return result


def file_state(path):
    require(path.is_file() and not path.is_symlink(), "Expected an existing regular database file")
    stat = path.stat()
    require(stat.st_nlink == 1, "Database hard links are not a stopped snapshot")
    hasher = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(block)
    return path.resolve(strict=True), stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns, hasher.hexdigest()


def stopped(path):
    for suffix in ("-journal", "-wal", "-shm"):
        sidecar = path.with_name(path.name + suffix)
        require(not sidecar.exists() and not sidecar.is_symlink(), "Database has SQLite sidecars; use a cleanly stopped copy")


def connect(path):
    db = sqlite3.connect(path.resolve().as_uri() + "?mode=ro&immutable=1", uri=True)
    db.execute("PRAGMA query_only=ON")
    db.execute("BEGIN")
    require(db.execute("PRAGMA quick_check").fetchone() == ("ok",), "SQLite integrity failure")
    require(db.execute("PRAGMA foreign_key_check").fetchone() is None, "SQLite reference integrity failure")
    return db


def one(db, sql, parameters=()):
    rows = db.execute(sql, parameters).fetchmany(2)
    require(len(rows) == 1, "Missing or duplicate source metadata")
    return rows[0]


def native_metadata(db):
    require(db.execute(f"SELECT count(*) FROM {NXH} WHERE key IS NULL OR key NOT IN (?,?)",
                       (b"\x00", b"\x08")).fetchone()[0] == 0,
            "Native history has pending, failed or unsealed capture evidence")
    meta = decode(one(db, f"SELECT value FROM {NXH} WHERE key=?", (b"\x00",))[0])
    require(set(meta) == {"version", "sourceID", "sourceEpoch", "tables", "lastSequence", "lastTransactionID",
                          "lastFingerprint", "acknowledgedSequence", "acknowledgedTransactionID",
                          "acknowledgedFingerprint", "nativeVersion"}, "Invalid native history metadata shape")
    require(meta["version"] == 1 and meta["tables"] == TABLES, "Unexpected native history scope or schema")
    canonical_uuid(meta["sourceID"]); canonical_uuid(meta["sourceEpoch"])
    sequence = integer(meta["lastSequence"], 1)
    require(meta["lastTransactionID"] == f"{meta['sourceEpoch']}:{sequence}" and is_hash(meta["lastFingerprint"]),
            "Invalid native committed cursor")
    require(integer(meta["acknowledgedSequence"], 1) == sequence
            and meta["acknowledgedTransactionID"] == meta["lastTransactionID"]
            and meta["acknowledgedFingerprint"] == meta["lastFingerprint"], "Native history is not fully acknowledged")
    user_version = one(db, "SELECT value FROM t0 WHERE key=1")[0]
    require(isinstance(user_version, bytes) and len(user_version) == 4
            and int.from_bytes(user_version, "little", signed=True) == 25, "Unsupported native schema version")
    version = db.execute("SELECT value FROM t0 WHERE key=3").fetchone()
    if version is None:
        current_version = 0
    else:
        require(isinstance(version[0], bytes) and len(version[0]) == 8, "Invalid native transaction version bytes")
        current_version = int.from_bytes(version[0], "little", signed=True)
    require(integer(meta["nativeVersion"]) == current_version, "Unobserved native commit after history capture")
    return meta


def native_draft_cursor(db):
    zero = bytes(8)
    require(db.execute(f"SELECT 1 FROM {NXJ} WHERE key=?", ((-1).to_bytes(8, "big", signed=True),)).fetchone() is None,
            "Native draft capture is fenced")
    meta = decode(one(db, f"SELECT value FROM {NXJ} WHERE key=?", (zero,))[0])
    require(meta.get("version") == 1, "Unsupported native draft schema")
    source = canonical_uuid(meta["sourceID"])
    sequence = integer(meta["lastSequence"])
    acknowledged = integer(meta["acknowledgedSequence"])
    require(acknowledged <= sequence, "Invalid draft ACK cursor")
    if acknowledged == sequence:
        event_id, fingerprint = meta.get("acknowledgedEventID"), meta.get("acknowledgedFingerprint")
    else:
        event = decode(one(db, f"SELECT value FROM {NXJ} WHERE key=?", (sequence.to_bytes(8, "big", signed=True),))[0])
        require(set(event) == {"sequence", "eventID", "kind", "chatID", "threadID", "beforeBase64", "afterBase64"}, "Invalid native draft event")
        require(event["sequence"] == sequence, "Native draft cursor event differs")
        event_id = event["eventID"]
        fingerprint = framed_hash([source, str(sequence), event_id, event["kind"], event["chatID"],
                                   event["threadID"], event["beforeBase64"], event["afterBase64"]])
    require((sequence == 0 and event_id is None and fingerprint is None)
            or (sequence > 0 and event_id == f"{source}:{sequence}" and is_hash(fingerprint)), "Invalid draft cursor witness")
    return {"sourceID": source, "lastSequence": sequence, "lastEventID": event_id, "lastFingerprint": fingerprint}


def native_outbox_acknowledgement(db, meta, draft):
    """Only P11's exact acknowledgement key is optional; no pending evidence is."""
    rows = db.execute(f"SELECT value FROM {NXH} WHERE key=?", (b"\x08",)).fetchmany(2)
    if not rows:
        return None
    require(len(rows) == 1, "Duplicate native outbox acknowledgement")
    raw = rows[0][0]
    require(isinstance(raw, bytes) and 0 < len(raw) <= 16384, "Invalid native outbox acknowledgement bytes")
    receipt = decode(raw)
    require(isinstance(receipt, dict) and set(receipt) == {
        "sourceID", "sourceEpoch", "sequence", "fingerprint", "historyCursor", "draftCursor", "candidateCount"
    }, "Invalid native outbox acknowledgement shape")
    require(canonical_uuid(receipt["sourceID"]) == meta["sourceID"]
            and canonical_uuid(receipt["sourceEpoch"]) == meta["sourceEpoch"],
            "Native outbox acknowledgement source mismatch")
    integer(receipt["sequence"], 1)
    require(is_hash(receipt["fingerprint"]), "Invalid native outbox acknowledgement fingerprint")
    require(integer(receipt["candidateCount"]) <= MAX_OUTBOX_CANDIDATES,
            "Native outbox acknowledgement exceeds candidate limit")
    history = receipt["historyCursor"]
    fields = {"sourceID", "sourceEpoch", "lastSequence", "lastTransactionID", "lastFingerprint"}
    require(isinstance(history, dict) and set(history) == fields,
            "Invalid native outbox history cursor shape")
    integer(history["lastSequence"], 1)
    require(history == {key: meta[key] for key in fields}, "Native outbox history cursor mismatch")
    linked_draft = receipt["draftCursor"]
    require(isinstance(linked_draft, dict) and set(linked_draft) == {
        "sourceID", "lastSequence", "lastEventID", "lastFingerprint"
    }, "Invalid native outbox draft cursor shape")
    integer(linked_draft["lastSequence"])
    require(linked_draft == draft, "Native outbox draft cursor mismatch")
    return receipt


def fts_payload(columns):
    result = bytearray()
    for value in columns:
        if value is None:
            result += b"-1:"
        else:
            require(isinstance(value, bytes), "Invalid FTS raw column")
            result += str(len(value)).encode() + b":" + value
    return bytes(result)


def native_rows(db):
    existing = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    for table in TABLES:
        if table not in existing:
            continue
        if table == "ft41":
            for row in db.execute("SELECT rowid,CAST(collectionId AS BLOB),CAST(itemId AS BLOB),CAST(contents AS BLOB),CAST(tags AS BLOB) FROM ft41 ORDER BY rowid"):
                require(type(row[0]) is int and -(2**63) <= row[0] < 2**63, "Invalid FTS rowid")
                yield table, row[0].to_bytes(8, "big", signed=True), fts_payload(row[1:])
        else:
            schema = {row[1]: row[2].upper() for row in db.execute(f"PRAGMA table_info({table})")}
            require(schema.get("key") in {"INTEGER", "BLOB"} and "value" in schema, "Invalid native KV schema")
            for key, value in db.execute(f"SELECT key,CAST(value AS BLOB) FROM {table}"):
                if schema["key"] == "INTEGER":
                    require(type(key) is int and -(2**63) <= key < 2**63, "Invalid signed native key")
                    key = key.to_bytes(8, "big", signed=True)
                require(isinstance(key, bytes), "Invalid raw native key")
                yield table, key, b"" if value is None else value


def snapshot_hash(meta, rows, count):
    hasher = hashlib.sha256()
    for field in ["NXH1.snapshot.v1", meta["sourceID"], meta["sourceEpoch"], str(meta["lastSequence"]),
                  meta["lastTransactionID"], meta["lastFingerprint"], str(len(TABLES)), *TABLES, str(count)]:
        frame(hasher, field)
    for table, key, payload in rows:
        for field in (table, key, payload):
            frame(hasher, field)
    return hasher.hexdigest()


def verify(native_database, rust_database):
    paths = (Path(native_database), Path(rust_database))
    for path in paths:
        stopped(path)
    initial = [file_state(path) for path in paths]
    require(initial[0][:3] != initial[1][:3], "Native and Rust databases must be distinct")
    with closing(connect(paths[0])) as native, closing(connect(paths[1])) as rust, \
            tempfile.TemporaryDirectory(prefix="nexus-history-parity-") as temporary, \
            closing(sqlite3.connect(Path(temporary) / "ordered.sqlite")) as ordered:
        require(rust.execute("PRAGMA application_id").fetchone()[0] == 0x4e584831
                and rust.execute("PRAGMA user_version").fetchone()[0] == 1, "Not an NXH1 Rust database")
        meta = native_metadata(native)
        owner = one(rust, "SELECT source,epoch,tables_json FROM owner WHERE singleton=1")
        require(owner[:2] == (meta["sourceID"], meta["sourceEpoch"]) and decode(owner[2]) == TABLES,
                "Native/Rust source, epoch or table scope mismatch")
        sequence = one(rust, "SELECT sequence FROM clock WHERE singleton=1")[0]
        require(sequence == meta["lastSequence"], "Native/Rust committed cursor mismatch")
        require(one(rust, "SELECT count(*),min(sequence),max(sequence) FROM transactions") == (sequence, 1, sequence),
                "Incomplete Rust transaction receipt chain")
        for table in ("pending", "pending_chunks", "pending_keys"):
            require(rust.execute(f"SELECT count(*) FROM {table}").fetchone()[0] == 0, "Rust has uncommitted staged transaction data")
        transaction_id, fingerprint, manifest_json = one(rust, "SELECT transaction_id,fingerprint,manifest FROM transactions WHERE sequence=?", (sequence,))
        manifest = decode(manifest_json)
        require(transaction_id == meta["lastTransactionID"] and fingerprint == meta["lastFingerprint"]
                and manifest.get("sourceID") == meta["sourceID"] and manifest.get("sourceEpoch") == meta["sourceEpoch"]
                and manifest.get("sequence") == sequence and manifest.get("transactionID") == transaction_id
                and manifest.get("transactionFingerprint") == fingerprint and manifest.get("tables") == TABLES,
                "Committed receipt differs from native ACK")
        draft = native_draft_cursor(native)
        require(manifest.get("draftAfter") == draft, "Linked draft cursor differs from committed source")
        outbox_ack = native_outbox_acknowledgement(native, meta, draft)
        ordered.execute("CREATE TABLE native(table_name TEXT NOT NULL,key_b64 TEXT NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(table_name,key_b64)) WITHOUT ROWID")
        count = 0; raw_bytes = 0; per_table = dict.fromkeys(TABLES, 0)
        for table, key, value in native_rows(native):
            require(0 < len(key) <= MAX_KEY and len(value) <= MAX_VALUE, "Oversized or invalid native raw row")
            ordered.execute("INSERT INTO native VALUES(?,?,?)", (table, b64(key), b64(value)))
            count += 1; raw_bytes += len(value); per_table[table] += 1
        if outbox_ack is not None:
            require(outbox_ack["candidateCount"] == per_table["t11"],
                    "Native outbox candidate count differs from live unsent rows")
        expected_hash = snapshot_hash(meta, ordered.execute("SELECT table_name,key_b64,payload FROM native ORDER BY table_name,key_b64"), count)
        previous_identity = None; tombstones = 0; actual_count = 0
        for table, key, row_sequence, initial_sequence, initial_payload, payload, checksum in rust.execute(
                "SELECT table_name,key_b64,sequence,initial_sequence,initial_payload,payload,checksum FROM records ORDER BY table_name,key_b64"):
            require(table in TABLES, "Unexpected Rust row scope")
            require(previous_identity != (table, key), "Duplicate Rust raw identity")
            previous_identity = (table, key)
            unbase64(key, MAX_KEY)
            integer(row_sequence, 1); integer(initial_sequence, 1)
            require(initial_sequence <= row_sequence <= sequence, "Invalid raw row sequence")
            for encoded in (initial_payload, payload):
                if encoded is not None:
                    unbase64(encoded, MAX_VALUE)
            require(checksum == framed_hash(["NXH1.record.v1", table, key, str(row_sequence), str(initial_sequence), initial_payload, payload]),
                    "Rust raw row checksum mismatch")
            expected = ordered.execute("SELECT payload FROM native WHERE table_name=? AND key_b64=?", (table, key)).fetchone()
            if payload is None:
                require(expected is None, "Rust tombstone differs from native live row")
                tombstones += 1
            else:
                require(expected is not None and expected[0] == payload, "Missing, extra or different raw history bytes")
                actual_count += 1
        require(actual_count == count, "Missing Rust live rows")
        actual_hash = snapshot_hash(meta, rust.execute("SELECT table_name,key_b64,payload FROM records WHERE payload IS NOT NULL ORDER BY table_name,key_b64"), actual_count)
        require(actual_hash == expected_hash, "Canonical snapshot digest mismatch")
    for path, original in zip(paths, initial):
        stopped(path)
        require(file_state(path) == original, "Input identity or bytes changed during verification")
    return {"result": "PASS", "mirrorSequence": sequence, "tableScopeCount": len(TABLES), "matchedRawRows": count,
            "matchedRawBytes": raw_bytes, "rowsByTable": per_table, "tombstones": tombstones,
            "snapshotFingerprint": expected_hash, "nativeDatabaseSHA256": initial[0][-1], "rustDatabaseSHA256": initial[1][-1],
            "sourceEpochAndAcknowledgementMatched": True, "linkedDraftCursorMatched": True,
            "nativeOutboxReceiptMetadataMatched": outbox_ack is not None, "outboxRepositoryQualified": False,
            "runtimeAuthorityQualified": False, "networkSendingQualified": False, "mediaFilesQualified": False,
            "independentDecodingQualified": False, "historicalReplayAuditQualified": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-database", type=Path, required=True)
    parser.add_argument("--rust-database", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(verify(args.native_database, args.rust_database), indent=2))


if __name__ == "__main__":
    main()
