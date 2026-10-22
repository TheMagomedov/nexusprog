"""Stopped current-byte parity is evidence, never a runtime migration claim."""
from contextlib import closing
import copy
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

import verify_live_history_snapshot as snapshot

SOURCE = "a1000000-1111-4444-8888-000000000001"
EPOCH = "b1000000-1111-4444-8888-000000000002"
DRAFT_SOURCE = "c1000000-1111-4444-8888-000000000003"
FP = "d" * 64


class LiveHistorySnapshotTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nexus-live-history-snapshot-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.native = self.root / "native.sqlite"
        self.rust = self.root / "rust.sqlite"
        self.ready()

    def mutate(self, path, sql, parameters=()):
        with closing(sqlite3.connect(path)) as db, db:
            db.execute(sql, parameters)

    def ready(self):
        for path in (self.native, self.rust):
            path.unlink(missing_ok=True)
        draft_event = {"sequence": 2, "eventID": DRAFT_SOURCE + ":2", "kind": "chat", "chatID": "90000001",
                       "threadID": None, "beforeBase64": "", "afterBase64": snapshot.b64(b"draft\x00\xff")}
        draft_fp = snapshot.framed_hash([DRAFT_SOURCE, "2", draft_event["eventID"], "chat", "90000001", None,
                                        draft_event["beforeBase64"], draft_event["afterBase64"]])
        draft_cursor = {"sourceID": DRAFT_SOURCE, "lastSequence": 2, "lastEventID": DRAFT_SOURCE + ":2", "lastFingerprint": draft_fp}
        self.meta = {"version": 1, "sourceID": SOURCE, "sourceEpoch": EPOCH, "tables": snapshot.TABLES,
                     "lastSequence": 1, "lastTransactionID": EPOCH + ":1", "lastFingerprint": FP,
                     "acknowledgedSequence": 1, "acknowledgedTransactionID": EPOCH + ":1",
                     "acknowledgedFingerprint": FP, "nativeVersion": 7}
        with closing(sqlite3.connect(self.native)) as db, db:
            db.executescript(f"""
                CREATE TABLE t0(key INTEGER PRIMARY KEY,value BLOB);
                CREATE TABLE {snapshot.NXH}(key BLOB PRIMARY KEY,value BLOB);
                CREATE TABLE {snapshot.NXJ}(key BLOB PRIMARY KEY,value BLOB);
                CREATE TABLE t2(key INTEGER PRIMARY KEY,value BLOB);
                CREATE TABLE t7(key BLOB PRIMARY KEY,value BLOB);
                CREATE TABLE t11(key BLOB PRIMARY KEY,value BLOB);
                CREATE TABLE t63(key BLOB PRIMARY KEY,value BLOB);
                CREATE VIRTUAL TABLE ft41 USING fts5(collectionId,itemId,contents,tags);
            """)
            db.executemany("INSERT INTO t0 VALUES(?,?)", [(1, (25).to_bytes(4, "little", signed=True)), (3, (7).to_bytes(8, "little", signed=True))])
            db.execute(f"INSERT INTO {snapshot.NXH} VALUES(?,?)", (b"\x00", json.dumps(self.meta).encode()))
            draft_meta = {"version": 1, "sourceID": DRAFT_SOURCE, "preferencePrefix": 45, "lastSequence": 2,
                          "acknowledgedSequence": 1, "acknowledgedEventID": DRAFT_SOURCE + ":1", "acknowledgedFingerprint": "e" * 64}
            db.executemany(f"INSERT INTO {snapshot.NXJ} VALUES(?,?)", [(bytes(8), json.dumps(draft_meta).encode()),
                ((2).to_bytes(8, "big", signed=True), json.dumps(draft_event).encode())])
            db.executemany("INSERT INTO t2 VALUES(?,?)", [(-(2**63), b"\x00\xffpeer"), (2**63-1, "Русский🙂".encode())])
            db.execute("INSERT INTO t7 VALUES(?,?)", (b"\x00\xffhistory", b"unknown-codec\xff"))
            db.execute("INSERT INTO t11 VALUES(?,?)", (b"\x00\xffunsent", None))
            db.execute("INSERT INTO t63 VALUES(?,?)", (b"thread-hole", b"\xfe\xfd"))
            db.execute("INSERT INTO ft41 VALUES('c','dup','hello','')")
            db.execute("INSERT INTO ft41 VALUES('c','dup',NULL,'')")
            db.execute("INSERT INTO ft41 VALUES('c','wide','Привет🙂','tag')")
            rows = list(snapshot.native_rows(db))
        manifest = {"sourceID": SOURCE, "sourceEpoch": EPOCH, "sequence": 1, "transactionID": EPOCH + ":1",
                    "transactionFingerprint": FP, "tables": snapshot.TABLES, "draftAfter": draft_cursor}
        with closing(sqlite3.connect(self.rust)) as db, db:
            # Models only the subset this tool qualifies. Rust's exact schema and
            # historical chunk/replay audit have separate Rust/ABI tests.
            db.executescript(f"""
                PRAGMA application_id={0x4e584831}; PRAGMA user_version=1;
                CREATE TABLE owner(singleton INTEGER PRIMARY KEY,source TEXT,epoch TEXT,tables_json BLOB);
                CREATE TABLE clock(singleton INTEGER PRIMARY KEY,sequence INTEGER);
                CREATE TABLE transactions(sequence INTEGER PRIMARY KEY,transaction_id TEXT,fingerprint TEXT,manifest BLOB);
                CREATE TABLE records(table_name TEXT,key_b64 TEXT,sequence INTEGER REFERENCES transactions(sequence),initial_sequence INTEGER REFERENCES transactions(sequence),initial_payload TEXT,payload TEXT,checksum TEXT,PRIMARY KEY(table_name,key_b64));
                CREATE TABLE pending(singleton INTEGER PRIMARY KEY,manifest BLOB);
                CREATE TABLE pending_chunks(chunk_index INTEGER PRIMARY KEY,changes BLOB);
                CREATE TABLE pending_keys(table_name TEXT,key_b64 TEXT);
            """)
            db.execute("INSERT INTO owner VALUES(1,?,?,?)", (SOURCE, EPOCH, json.dumps(snapshot.TABLES).encode()))
            db.execute("INSERT INTO clock VALUES(1,1)")
            db.execute("INSERT INTO transactions VALUES(1,?,?,?)", (EPOCH + ":1", FP, json.dumps(manifest).encode()))
            for table, key, value in rows:
                encoded_key, payload = snapshot.b64(key), snapshot.b64(value)
                checksum = snapshot.framed_hash(["NXH1.record.v1", table, encoded_key, "1", "1", None, payload])
                db.execute("INSERT INTO records VALUES(?,?,1,1,NULL,?,?)", (table, encoded_key, payload, checksum))
        self.rows = rows

    def verify(self):
        return snapshot.verify(self.native, self.rust)

    def outbox_receipt(self):
        with closing(sqlite3.connect(self.native)) as db:
            draft = snapshot.native_draft_cursor(db)
        return {"sourceID": SOURCE, "sourceEpoch": EPOCH, "sequence": 1, "fingerprint": "a" * 64,
                "historyCursor": {key: self.meta[key] for key in (
                    "sourceID", "sourceEpoch", "lastSequence", "lastTransactionID", "lastFingerprint")},
                "draftCursor": draft, "candidateCount": 1}

    def write_outbox_receipt(self, receipt):
        self.mutate(self.native, f"INSERT OR REPLACE INTO {snapshot.NXH} VALUES(?,?)",
                    (b"\x08", json.dumps(receipt).encode()))

    def update_meta(self, **changes):
        self.meta.update(changes)
        self.mutate(self.native, f"UPDATE {snapshot.NXH} SET value=? WHERE key=?", (json.dumps(self.meta).encode(), b"\x00"))

    def test_full_scope_binary_integer_fts_null_and_empty_match_without_writes(self):
        before = (self.native.read_bytes(), self.rust.read_bytes())
        result = self.verify()
        self.assertEqual(result["result"], "PASS")
        self.assertEqual(result["tableScopeCount"], 48)
        self.assertEqual(result["matchedRawRows"], 8)
        self.assertEqual(result["rowsByTable"]["ft41"], 3)
        self.assertEqual(result["rowsByTable"]["t11"], 1)
        self.assertEqual((self.native.read_bytes(), self.rust.read_bytes()), before)
        for key in ("runtimeAuthorityQualified", "networkSendingQualified", "mediaFilesQualified", "independentDecodingQualified", "historicalReplayAuditQualified"):
            self.assertFalse(result[key])
        report = json.dumps(result)
        for secret in (SOURCE, EPOCH, DRAFT_SOURCE, "Русский", str(self.native), "unknown-codec"):
            self.assertNotIn(secret, report)

    def test_optional_p11_outbox_acknowledgement_matches_current_metadata_without_writes(self):
        self.assertFalse(self.verify()["nativeOutboxReceiptMetadataMatched"])
        self.write_outbox_receipt(self.outbox_receipt())
        before = (self.native.read_bytes(), self.rust.read_bytes())
        result = self.verify()
        self.assertEqual(result["result"], "PASS")
        self.assertTrue(result["nativeOutboxReceiptMetadataMatched"])
        self.assertFalse(result["outboxRepositoryQualified"])
        self.assertEqual(result["matchedRawRows"], 8)
        self.assertEqual((self.native.read_bytes(), self.rust.read_bytes()), before)
        for private in (SOURCE, EPOCH, DRAFT_SOURCE):
            self.assertNotIn(private, json.dumps(result))

    def test_p11_empty_queue_receipt_preserves_zero_candidates(self):
        self.mutate(self.native, "DELETE FROM t11")
        self.mutate(self.rust, "DELETE FROM records WHERE table_name='t11'")
        receipt = self.outbox_receipt(); receipt["candidateCount"] = 0
        self.write_outbox_receipt(receipt)
        result = self.verify()
        self.assertTrue(result["nativeOutboxReceiptMetadataMatched"])
        self.assertEqual(result["rowsByTable"]["t11"], 0)
        self.assertEqual(result["matchedRawRows"], 7)

    def test_outbox_acknowledgement_rejects_malformed_bytes_and_extra_capture_keys(self):
        for raw in (b"[]", b"{", b" " * 16385, b'{"sourceID":1,"sourceID":2}', "not-a-blob", None):
            with self.subTest(raw_type=type(raw).__name__, length=len(raw) if raw is not None else 0):
                self.ready()
                self.mutate(self.native, f"INSERT INTO {snapshot.NXH} VALUES(?,?)", (b"\x08", raw))
                with self.assertRaises(ValueError): self.verify()
        for key in (b"\x08suffix", b"\x09", b"", None):
            with self.subTest(key=key):
                self.ready(); self.write_outbox_receipt(self.outbox_receipt())
                self.mutate(self.native, f"INSERT INTO {snapshot.NXH} VALUES(?,?)", (key, b"{}"))
                with self.assertRaisesRegex(ValueError, "pending"): self.verify()

    def test_outbox_acknowledgement_rejects_wrong_identity_cursor_shape_and_count(self):
        original = self.outbox_receipt()
        cases = [
            (("sourceID",), EPOCH), (("sourceID",), SOURCE.upper()), (("sourceEpoch",), SOURCE),
            (("sequence",), 0), (("sequence",), True), (("sequence",), 2**63),
            (("fingerprint",), "G" * 64), (("candidateCount",), -1), (("candidateCount",), True),
            (("candidateCount",), 65_537), (("candidateCount",), 0), (("candidateCount",), 2),
            (("historyCursor",), None), (("historyCursor", "sourceID"), EPOCH),
            (("historyCursor", "sourceEpoch"), SOURCE), (("historyCursor", "lastSequence"), True),
            (("historyCursor", "lastSequence"), 2), (("historyCursor", "lastTransactionID"), EPOCH + ":2"),
            (("historyCursor", "lastFingerprint"), "b" * 64), (("draftCursor",), None),
            (("draftCursor", "sourceID"), SOURCE), (("draftCursor", "lastSequence"), 1),
            (("draftCursor", "lastSequence"), True), (("draftCursor", "lastEventID"), DRAFT_SOURCE + ":1"),
            (("draftCursor", "lastFingerprint"), "b" * 64), (("extra",), False),
            (("historyCursor", "extra"), False), (("draftCursor", "extra"), False),
        ]
        for keys, value in cases:
            with self.subTest(keys=keys, value=value):
                self.ready()
                altered = copy.deepcopy(original)
                target = altered if len(keys) == 1 else altered[keys[0]]
                target[keys[-1]] = value
                self.write_outbox_receipt(altered)
                with self.assertRaises(ValueError): self.verify()
        for key in original:
            with self.subTest(missing=key):
                self.ready()
                altered = copy.deepcopy(original); del altered[key]
                self.write_outbox_receipt(altered)
                with self.assertRaises(ValueError): self.verify()

    def test_signed_integer_boundaries_are_big_endian(self):
        keys = {key for table, key, _ in self.rows if table == "t2"}
        self.assertEqual(keys, {(-(2**63)).to_bytes(8, "big", signed=True), (2**63-1).to_bytes(8, "big", signed=True)})

    def test_fts_duplicate_ids_and_null_are_distinct(self):
        rows = [(key, value) for table, key, value in self.rows if table == "ft41"]
        self.assertEqual(len(set(key for key, _ in rows)), 3)
        self.assertIn(b"1:c3:dup-1:0:", [value for _, value in rows])
        self.mutate(self.native, "UPDATE ft41 SET contents='' WHERE rowid=2")
        with self.assertRaisesRegex(ValueError, "different raw"): self.verify()

    def test_missing_extra_changed_rows_or_unsent_loss_rejected(self):
        cases = [("DELETE FROM records WHERE table_name='t11'", ()),
                 ("UPDATE records SET payload=? WHERE table_name='t7'", (snapshot.b64(b"changed"),)),
                 ("UPDATE records SET key_b64=? WHERE table_name='t63'", (snapshot.b64(b"different"),))]
        for sql, parameters in cases:
            with self.subTest(sql=sql):
                self.ready(); self.mutate(self.rust, sql, parameters)
                with self.assertRaises(ValueError): self.verify()

    def test_tombstone_only_matches_absent_native_row(self):
        key = snapshot.b64(b"deleted")
        checksum = snapshot.framed_hash(["NXH1.record.v1", "t7", key, "1", "1", None, None])
        self.mutate(self.rust, "INSERT INTO records VALUES(?,?,1,1,NULL,NULL,?)", ("t7", key, checksum))
        self.assertEqual(self.verify()["tombstones"], 1)
        self.mutate(self.native, "INSERT INTO t7 VALUES(?,?)", (b"deleted", b""))
        with self.assertRaisesRegex(ValueError, "tombstone"): self.verify()

    def test_wrong_source_epoch_scope_and_ack_are_rejected(self):
        cases = [("UPDATE owner SET source=?", (EPOCH,)), ("UPDATE owner SET epoch=?", (SOURCE,)),
                 ("UPDATE owner SET tables_json=?", (json.dumps(snapshot.TABLES[:-1]),))]
        for sql, parameters in cases:
            with self.subTest(sql=sql):
                self.ready(); self.mutate(self.rust, sql, parameters)
                with self.assertRaisesRegex(ValueError, "scope mismatch"): self.verify()
        self.ready(); self.update_meta(acknowledgedFingerprint="0" * 64)
        with self.assertRaisesRegex(ValueError, "acknowledged"): self.verify()

    def test_unobserved_native_version_or_unsupported_schema_rejected(self):
        self.mutate(self.native, "UPDATE t0 SET value=? WHERE key=3", ((8).to_bytes(8, "little", signed=True),))
        with self.assertRaisesRegex(ValueError, "Unobserved"): self.verify()
        self.ready(); self.mutate(self.native, "UPDATE t0 SET value=? WHERE key=1", ((26).to_bytes(4, "little", signed=True),))
        with self.assertRaisesRegex(ValueError, "schema"): self.verify()

    def test_pending_source_or_rust_chunks_are_not_completed_parity(self):
        for key in (b"\x01", b"\x03pending", b"\x04spool", b"\x06sort"):
            with self.subTest(key=key):
                self.ready(); self.mutate(self.native, f"INSERT INTO {snapshot.NXH} VALUES(?,?)", (key, b"unsealed"))
                with self.assertRaisesRegex(ValueError, "pending"): self.verify()
        for table, values in (("pending", (1, b"{}")), ("pending_chunks", (0, b"[]")), ("pending_keys", ("t7", "AA=="))):
            with self.subTest(table=table):
                self.ready(); self.mutate(self.rust, f"INSERT INTO {table} VALUES(?,?)", values)
                with self.assertRaisesRegex(ValueError, "staged"): self.verify()

    def test_linked_unacknowledged_draft_event_hash_checked(self):
        self.assertTrue(self.verify()["linkedDraftCursorMatched"])
        self.mutate(self.native, f"UPDATE {snapshot.NXJ} SET value=? WHERE key=?", (b"{}", (2).to_bytes(8, "big", signed=True)))
        with self.assertRaisesRegex(ValueError, "draft event"): self.verify()

    def test_sidecars_and_symlinks_rejected(self):
        for path in (self.native, self.rust):
            for suffix in ("-wal", "-shm", "-journal"):
                sidecar = Path(str(path) + suffix); sidecar.touch()
                with self.assertRaisesRegex(ValueError, "sidecars"): self.verify()
                sidecar.unlink()
        link = self.root / "link.sqlite"; link.symlink_to(self.native)
        with self.assertRaisesRegex(ValueError, "regular"): snapshot.verify(link, self.rust)

    def test_duplicate_json_and_noncanonical_base64_rejected(self):
        self.mutate(self.native, f"UPDATE {snapshot.NXH} SET value=?", (b'{"version":1,"version":1}',))
        with self.assertRaisesRegex(ValueError, "Duplicate JSON"): self.verify()
        self.ready(); self.mutate(self.rust, "UPDATE records SET payload='Zh==' WHERE table_name='t7'")
        with self.assertRaisesRegex(ValueError, "Noncanonical"): self.verify()

    def test_file_mutation_during_verification_rejected(self):
        original = snapshot.file_state
        calls = 0
        def changing(path):
            nonlocal calls
            calls += 1
            result = original(path)
            if calls == 3: return (*result[:-1], "0" * 64)
            return result
        with patch.object(snapshot, "file_state", side_effect=changing), self.assertRaisesRegex(ValueError, "changed"):
            self.verify()


if __name__ == "__main__":
    unittest.main()
