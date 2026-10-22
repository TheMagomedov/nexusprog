"""Current raw draft parity must not overstate native/Rust or no-send evidence."""
import base64
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

import verify_live_draft_snapshot as snapshot


RAW_OWNER = ("-8123456789012345678", "90000001")
OWNER = {"accountID": "native-account:" + RAW_OWNER[0], "actorID": "peer:" + RAW_OWNER[1]}


def encoded(value):
    return base64.b64encode(value).decode("ascii")


def native_row(kind, peer, value, thread=None, prefix=-123):
    key = peer.to_bytes(8, "big", signed=True)
    integer = None
    if kind == "chat":
        table, integer = "drafts", str(peer)
    elif kind == "thread":
        table = "threadDrafts"
        key += thread.to_bytes(8, "big", signed=True)
    else:
        table = "composerPreferences"
        key = prefix.to_bytes(4, "big", signed=True) + key
    return {"table": table, "keyBase64": encoded(key), "integerKey": integer, "valueBase64": encoded(value)}


class LiveDraftSnapshotTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nexus-live-draft-snapshot-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.export = self.root / "export"
        self.baseline = self.root / "baseline"
        self.database = self.root / "mirror.sqlite"
        self.rows = [
            native_row("chat", -(2**63), b"\x00\xffraw chat/unknown"),
            native_row("chat", 2**63-1, "Русский 🙂".encode()),
            native_row("thread", -(2**62), b"thread\x00body", 2**63-1),
            native_row("thread", 2**63-1, b"other\xffthread", -(2**63)),
            native_row("persistent", 2**53+1, b"saved\x00preference"),
        ]

    def package(self, destination, rows=None, streams=True, overrides=None, owner=None):
        destination.mkdir()
        rows = self.rows if rows is None else rows
        contents = {"raw.ndjson": ("rawTables", b"".join(json.dumps(row).encode() + b"\n" for row in rows))}
        if streams:
            contents.update({"messages.ndjson": ("messages", b'{"test":"unchanged message"}\n'),
                             "pending.ndjson": ("pending", b""), "resources.ndjson": ("resources", b"[]\n"),
                             "media/raw.bin": ("media", b"\x00\xffimage")})
        contents.update(overrides or {})
        files = []
        for name, (kind, data) in contents.items():
            path = destination / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            files.append({"path": name, "kind": kind, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()})
        manifest = {"format": "nexus.messaging.export", "version": 1, "context": owner or OWNER,
                    "files": files, "issues": []}
        (destination / "export.json").write_text(json.dumps(manifest))

    def create_database(self, rows=None, extra=()):
        rows = self.rows if rows is None else rows
        records = [(snapshot.native_scope(row), row["valueBase64"]) for row in rows] + list(extra)
        with closing(sqlite3.connect(self.database)) as db, db:
            # This fixture models the subset queried by this raw-parity tool.
            # Rust tests separately qualify the real schema/receipt algorithm.
            db.executescript("""
                PRAGMA application_id=1314409009;
                PRAGMA user_version=1;
                CREATE TABLE owner(singleton INTEGER PRIMARY KEY,account TEXT,actor TEXT,source TEXT);
                CREATE TABLE clock(singleton INTEGER PRIMARY KEY,sequence INTEGER);
                CREATE TABLE receipts(sequence INTEGER PRIMARY KEY);
                CREATE TABLE records(scope BLOB,payload TEXT,sequence INTEGER REFERENCES receipts(sequence));
            """)
            db.execute("INSERT INTO owner VALUES(1,?,?,?)", (*RAW_OWNER, "synthetic-source"))
            db.execute("INSERT INTO clock VALUES(1,?)", (len(records),))
            for n, (identity, payload) in enumerate(records, start=1):
                scope = dict(zip(("kind", "chatID", "threadID"), identity))
                db.execute("INSERT INTO receipts VALUES(?)", (n,))
                db.execute("INSERT INTO records VALUES(?,?,?)", (json.dumps(scope).encode(), payload, n))

    def mutate(self, sql, parameters=()):
        with closing(sqlite3.connect(self.database)) as db, db:
            db.execute(sql, parameters)

    def ready(self, baseline=False):
        self.package(self.export)
        self.create_database()
        if baseline:
            self.package(self.baseline, rows=[])

    def test_signed_int64_keys_thread_scopes_and_preference_prefix_are_exact(self):
        expected = [("chat", str(-(2**63)), None), ("chat", str(2**63-1), None),
                    ("thread", str(-(2**62)), str(2**63-1)),
                    ("thread", str(2**63-1), str(-(2**63))),
                    ("persistent", str(2**53+1), None)]
        self.assertEqual([snapshot.native_scope(row) for row in self.rows], expected)
        self.ready()
        before = self.database.read_bytes()
        result = snapshot.verify(self.export, self.database)
        self.assertEqual(result["matchedRawDraftRows"], 5)
        self.assertEqual(result["matchedRawBytes"], sum(len(base64.b64decode(row["valueBase64"])) for row in self.rows))
        self.assertEqual(self.database.read_bytes(), before)
        self.assertFalse(result["runtimeAuthorityQualified"])
        self.assertNotIn("nativeAuthority", result)
        self.assertFalse(result["independentDecodingQualified"])
        self.assertFalse(result["messagePendingAndMediaUnchanged"])
        report = json.dumps(result)
        self.assertNotIn(OWNER["accountID"], report)
        self.assertNotIn(OWNER["actorID"], report)
        self.assertNotIn("Русский", report)

    def test_integer_key_disagreement_or_bad_key_length_is_rejected(self):
        row = dict(self.rows[0], integerKey=str(2**63-1))
        with self.assertRaisesRegex(ValueError, "identity"):
            snapshot.native_scope(row)
        for table in ("drafts", "threadDrafts", "composerPreferences"):
            with self.subTest(table=table), self.assertRaisesRegex(ValueError, "key"):
                snapshot.native_scope({"table": table, "keyBase64": encoded(b"wrong")})

    def test_prefixed_owner_mapping_preserves_signed_int64_boundaries(self):
        self.assertEqual(snapshot.mirror_owner(OWNER), RAW_OWNER)
        for account, actor in ((-(2**63), 2**63-1), (2**63-1, -(2**63)),
                               (2**53+1, -(2**53+1)), (0, -1)):
            with self.subTest(account=account, actor=actor):
                self.assertEqual(snapshot.mirror_owner({"accountID": f"native-account:{account}",
                                                       "actorID": f"peer:{actor}"}), (str(account), str(actor)))

    def test_owner_namespace_confusion_or_missing_prefix_is_rejected(self):
        for key, values in (("accountID", (RAW_OWNER[0], "peer:" + RAW_OWNER[0],
                                           "Native-account:1", "native-account:native-account:1", "xnative-account:1")),
                            ("actorID", (RAW_OWNER[1], "native-account:" + RAW_OWNER[1],
                                         "Peer:1", "peer:peer:1", "xpeer:1"))):
            for value in values:
                with self.subTest(key=key, value=value), self.assertRaisesRegex(ValueError, "owner"):
                    snapshot.mirror_owner(dict(OWNER, **{key: value}))
        for value in (None, {}, {"accountID": OWNER["accountID"]},
                      {"accountID": OWNER["accountID"], "actorID": 90000001}):
            with self.subTest(context=value), self.assertRaisesRegex(ValueError, "owner"):
                snapshot.mirror_owner(value)

    def test_owner_integer_coercion_and_overflow_are_rejected(self):
        malformed = ("", "-", "+1", "01", "-01", "-0", " 1", "1 ", "1\n", "1.0", "1e0",
                     "١", "１", "1:2", "--1", str(2**63), str(-(2**63)-1), "9" * 4097)
        for key, prefix in (("accountID", "native-account:"), ("actorID", "peer:")):
            for raw in malformed:
                with self.subTest(key=key, raw=raw[:30]), self.assertRaisesRegex(ValueError, "owner"):
                    snapshot.mirror_owner(dict(OWNER, **{key: prefix + raw}))

    def test_mirror_owner_comparison_does_not_normalize_wrong_or_swapped_ids(self):
        self.ready()
        for account, actor in ((str(int(RAW_OWNER[0]) + 1), RAW_OWNER[1]),
                               (RAW_OWNER[0], str(int(RAW_OWNER[1]) + 1)),
                               (RAW_OWNER[1], RAW_OWNER[0]),
                               (OWNER["accountID"], OWNER["actorID"]),
                               (RAW_OWNER[0], "0" + RAW_OWNER[1])):
            self.mutate("UPDATE owner SET account=?,actor=?", (account, actor))
            with self.subTest(account=account, actor=actor), self.assertRaisesRegex(ValueError, "owner mismatch"):
                snapshot.verify(self.export, self.database)
        self.mutate("UPDATE owner SET account=?,actor=?", RAW_OWNER)
        self.assertEqual(snapshot.verify(self.export, self.database)["result"], "PASS")

    def test_cleared_tombstone_is_allowed_only_when_native_row_is_absent(self):
        self.package(self.export)
        self.create_database(extra=[(("chat", "cleared", None), None)])
        self.assertEqual(snapshot.verify(self.export, self.database)["tombstones"], 1)
        self.mutate("UPDATE records SET payload=NULL WHERE sequence=1")
        with self.assertRaisesRegex(ValueError, "tombstone"):
            snapshot.verify(self.export, self.database)

    def test_duplicate_tombstones_do_not_escape_identity_validation(self):
        self.package(self.export)
        self.create_database(extra=[(("chat", "cleared", None), None), (("chat", "cleared", None), None)])
        with self.assertRaisesRegex(ValueError, "Duplicate Rust identity"):
            snapshot.verify(self.export, self.database)

    def test_owner_mismatch_payload_change_and_missing_current_row_fail(self):
        self.ready()
        self.mutate("UPDATE owner SET actor='wrong-owner'")
        with self.assertRaisesRegex(ValueError, "owner"):
            snapshot.verify(self.export, self.database)
        self.mutate("UPDATE owner SET actor=?", (RAW_OWNER[1],))
        self.mutate("UPDATE records SET payload=? WHERE sequence=1", (encoded(b"different"),))
        with self.assertRaisesRegex(ValueError, "bytes differ"):
            snapshot.verify(self.export, self.database)
        self.mutate("DELETE FROM records WHERE sequence=1")
        with self.assertRaisesRegex(ValueError, "Missing or extra"):
            snapshot.verify(self.export, self.database)

    def test_missing_receipt_and_foreign_key_failure_are_not_successful_parity(self):
        self.ready()
        self.mutate("DELETE FROM receipts WHERE sequence=1")
        with self.assertRaisesRegex(ValueError, "reference integrity"):
            snapshot.verify(self.export, self.database)
        self.mutate("DELETE FROM records WHERE sequence=1")
        with self.assertRaisesRegex(ValueError, "Missing replay receipt"):
            snapshot.verify(self.export, self.database)

    def test_manifest_checksum_or_duplicate_field_is_rejected(self):
        self.ready()
        raw = self.export / "raw.ndjson"
        raw.write_bytes(raw.read_bytes() + b"\n")
        with self.assertRaisesRegex(ValueError, "checksum"):
            snapshot.verify(self.export, self.database)
        with self.assertRaisesRegex(ValueError, "Duplicate JSON"):
            snapshot.decode('{"afterBase64":"YQ==","afterBase64":null}')

    def test_no_send_requires_same_owner_and_all_required_unchanged_streams(self):
        self.ready(baseline=True)
        report = snapshot.verify(self.export, self.database, self.baseline)
        self.assertTrue(report["messagePendingAndMediaUnchanged"])
        manifest = self.baseline / "export.json"
        value = json.loads(manifest.read_text())
        value["context"]["actorID"] = "peer:90000002"
        manifest.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "baseline owner"):
            snapshot.verify(self.export, self.database, self.baseline)
        value["context"] = OWNER
        value["files"] = [item for item in value["files"] if item["kind"] != "pending"]
        manifest.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "requires one"):
            snapshot.verify(self.export, self.database, self.baseline)

    def test_absent_baseline_streams_cannot_vacuously_claim_no_send(self):
        self.package(self.export, streams=False)
        self.package(self.baseline, streams=False)
        self.create_database()
        with self.assertRaisesRegex(ValueError, "requires one"):
            snapshot.verify(self.export, self.database, self.baseline)

    def test_changed_message_queue_or_media_fails_no_send_even_if_drafts_match(self):
        self.ready()
        for index, (name, kind) in enumerate((("messages.ndjson", "messages"), ("pending.ndjson", "pending"),
                                             ("resources.ndjson", "resources"), ("media/raw.bin", "media"))):
            baseline = self.root / f"baseline-{index}"
            self.package(baseline, overrides={name: (kind, b"changed")})
            with self.subTest(kind=kind), self.assertRaisesRegex(ValueError, "changed from"):
                snapshot.verify(self.export, self.database, baseline)

    def test_sidecars_and_file_symlinks_prevent_stopped_snapshot_claim(self):
        self.ready()
        before = self.database.read_bytes()
        for suffix in ("-wal", "-shm", "-journal"):
            sidecar = self.database.with_name(self.database.name + suffix)
            sidecar.write_bytes(b"retained sidecar")
            with self.subTest(suffix=suffix), self.assertRaisesRegex(ValueError, "sidecars"):
                snapshot.verify(self.export, self.database)
            self.assertEqual(sidecar.read_bytes(), b"retained sidecar")
            sidecar.unlink()
        self.assertEqual(self.database.read_bytes(), before)
        alias = self.root / "mirror-link.sqlite"
        alias.symlink_to(self.database)
        with self.assertRaisesRegex(ValueError, "existing mirror"):
            snapshot.verify(self.export, alias)

    def test_same_bytes_file_replacement_is_detected_by_identity_recheck(self):
        self.ready()
        original_package = snapshot.package
        calls = 0
        def replaced(path):
            nonlocal calls
            result = original_package(path)
            calls += 1
            if calls == 2:
                replacement = self.root / "replacement.sqlite"
                replacement.write_bytes(self.database.read_bytes())
                replacement.replace(self.database)
            return result
        with patch.object(snapshot, "package", side_effect=replaced), self.assertRaisesRegex(ValueError, "Inputs changed"):
            snapshot.verify(self.export, self.database)


if __name__ == "__main__":
    unittest.main()
