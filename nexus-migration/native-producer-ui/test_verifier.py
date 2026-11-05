"""Reject false-positive durable checkpoints without launching an application."""
import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import sqlite3
from contextlib import closing
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("producer_ui_qa", Path(__file__).with_name("run.py"))
qa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qa)


def draft(revision, generation, text, consumed=None):
    raw = b"opaque-versioned-native-snapshot:" + text.encode()
    witness = {"scope": {"peerID": "90000004", "threadID": None}, "editorID": "editor-a",
               "generation": generation, "draftID": "draft-a", "revision": revision,
               "snapshotHash": hashlib.sha256(raw).hexdigest()}
    return {"witness": witness, "snapshotBase64": base64.b64encode(raw).decode(), "consumedBy": consumed}


def command(d, operation="operation-a", native="90000004:0:1"):
    return {"request": {"operationID": operation, "draft": d["witness"],
                        "payload": {"messages": [{"text": "A", "mediaReferences": []}]},
                        "consumptionProjectionBase64": base64.b64encode(b"empty-native-snapshot").decode()},
            "fingerprint": "f" * 64, "clientIDs": ["c" * 64], "randomIDs": ["23"], "leases": [],
            "receipt": {"operationID": operation, "fingerprint": "f" * 64, "nativeIDs": [native], "disposition": "applied"}}


def state(d, c=None):
    result = {"drafts": {d["witness"]["revision"]: d}, "heads": [d], "commands": {}, "preparations": {}, "members": [], "resources": {}}
    if c:
        operation = c["request"]["operationID"]
        result["commands"][operation] = c
        result["members"] = [("c" * 64, operation, 0, "23", "90000004:0:1", None)]
    return result


class VerifierTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        (self.root / "nexus-rust").mkdir()
        self.manifest = {"markerA": "A", "markerB": "B", "markerMedia": "image"}
        self.coordinator = qa.Coordinator(self.root, self.root / "scenario.json", self.manifest, "edit-held", self.root)

    def tearDown(self):
        self.temporary.cleanup()

    def test_payload_corruption_is_not_committed_evidence(self):
        with self.assertRaisesRegex(ValueError, "payload hash"):
            qa.decode_blob(b'{"revision":2}', hashlib.sha256(b'{"revision":1}').hexdigest())

    def test_equal_text_is_not_same_generation(self):
        a = draft(10, 2, "A")
        self.assertIsNone(self.coordinator.head(state(a), "A", a["witness"]))
        newer = draft(12, 4, "A")
        self.assertEqual(self.coordinator.head(state(newer), "A", a["witness"]), newer["witness"])

    def test_aba_does_not_accept_another_editor(self):
        a = draft(10, 2, "A")
        newer = draft(12, 4, "A")
        newer["witness"]["editorID"] = "different-editor"
        with self.assertRaisesRegex(ValueError, "identity changed"):
            self.coordinator.head(state(newer), "A", a["witness"])

    def test_first_durable_draft_must_match_explicit_receipt_scope(self):
        self.manifest["producerScope"] = {"accountID": "account-1", "peerID": "90000004", "threadID": None}
        value = draft(10, 2, "A")
        self.assertIsNotNone(self.coordinator.head(state(value), "A"))
        value["witness"]["scope"] = {"peerID": "90000005", "threadID": None}
        with self.assertRaisesRegex(ValueError, "authorized editor scope"):
            self.coordinator.head(state(value), "A")

    def test_consumed_current_draft_fails_before_recovery(self):
        with self.assertRaisesRegex(ValueError, "prematurely"):
            self.coordinator.head(state(draft(10, 2, "A", "other-operation")), "A")

    def test_missing_receipt_is_pending_not_success(self):
        d = draft(10, 2, "A")
        c = command(d)
        c["receipt"] = None
        self.assertFalse(qa.verify_command(c, state(d, c), self.coordinator.database))

    def test_wrong_native_receipt_identity_is_rejected(self):
        d = draft(10, 2, "A")
        c = command(d, native="90000004:0:999")
        with self.assertRaisesRegex(ValueError, "receipt IDs"):
            qa.verify_command(c, state(d, c), self.coordinator.database)

    def test_duplicate_operation_for_one_generation_fails(self):
        d = draft(10, 2, "A", "operation-a")
        c = command(d)
        s = state(d, c)
        second = command(d, "operation-b")
        s["commands"]["operation-b"] = second
        self.manifest["own-draft"] = d["witness"]
        with self.assertRaisesRegex(ValueError, "Duplicate command"):
            self.coordinator.own_command(s, "own-draft", "A")

    def test_another_generation_cannot_prove_own_consumption(self):
        submitted = draft(10, 2, "A")
        other = draft(11, 3, "A", "operation-a")
        c = command(other)
        s = state(other, c)
        self.manifest["own-draft"] = submitted["witness"]
        self.assertIsNone(self.coordinator.own_command(s, "own-draft", "A"))

    def test_missing_changed_and_escaped_media_fail(self):
        raw = b"synthetic source bytes"
        digest = hashlib.sha256(raw).hexdigest()
        root = Path(str(self.coordinator.database) + ".media")
        root.mkdir()
        path = root / digest
        lease = {"resourceID": "local-fixture", "ownedPath": str(path), "size": len(raw), "sha256": digest}
        s = {"resources": {"local-fixture": (digest, len(raw), str(path))}}
        with self.assertRaisesRegex(ValueError, "owned regular file"):
            qa.verify_leases([lease], s, self.coordinator.database)
        path.write_bytes(raw)
        qa.verify_leases([lease], s, self.coordinator.database)
        path.write_bytes(b"x" * len(raw))
        with self.assertRaisesRegex(ValueError, "media bytes"):
            qa.verify_leases([lease], s, self.coordinator.database)
        outside = self.root / "outside"
        outside.write_bytes(raw)
        path.unlink()
        path.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, "owned regular file"):
            qa.verify_leases([lease], s, self.coordinator.database)

    def test_original_history_cannot_disappear(self):
        baseline_group = self.root / "backup"
        baseline_account = baseline_group / "nexus-telegram-local-preview/telegram-data/account-1"
        for root in (baseline_account, self.root):
            directory = root / "postbox/db"
            directory.mkdir(parents=True)
            with closing(sqlite3.connect(directory / "db_sqlite")) as db, db:
                db.execute("CREATE TABLE t7(key BLOB PRIMARY KEY,value BLOB)")
                db.execute("INSERT INTO t7 VALUES(?,?)", (b"original", b"unchanged bytes"))
                db.execute("CREATE TABLE t67(key INTEGER PRIMARY KEY,value BLOB)")
                db.execute("INSERT INTO t67 VALUES(?,?)", (42, b"original unsent draft"))
                db.execute("CREATE TABLE t68(key BLOB PRIMARY KEY,value BLOB)")
            (root / "postbox/media").mkdir()
            (root / "postbox/media/telegram-local-file-original").write_bytes(b"unchanged media")
        self.assertEqual(qa.verify_preservation(baseline_group, self.root)["preservedOriginalHistoryRows"], 1)
        with closing(sqlite3.connect(self.root / "postbox/db/db_sqlite")) as db, db:
            db.execute("DELETE FROM t7")
        with self.assertRaisesRegex(ValueError, "history row"):
            qa.verify_preservation(baseline_group, self.root)

    def test_ack_without_history_row_is_not_success(self):
        d = draft(10, 2, "A", "operation-a")
        c = command(d)
        s = state(d, c)
        directory = self.root / "postbox/db"
        directory.mkdir(parents=True)
        with closing(sqlite3.connect(directory / "db_sqlite")) as db, db:
            db.execute("CREATE TABLE t7(key BLOB PRIMARY KEY,value BLOB)")
            db.execute(f"CREATE TABLE t{0x4E584331}(key BLOB PRIMARY KEY,value BLOB)")
            db.execute(f"INSERT INTO t{0x4E584331} VALUES(?,?)", (b"operation-a", json.dumps(c["receipt"]).encode()))
        with self.assertRaisesRegex(ValueError, "history row is missing"):
            qa.verify_command(c, s, self.coordinator.database)
        key = (90000004).to_bytes(8, "big", signed=True) + (0).to_bytes(4, "big", signed=True) + (100).to_bytes(4, "big", signed=True) + (1).to_bytes(4, "big", signed=True)
        with closing(sqlite3.connect(directory / "db_sqlite")) as db, db:
            db.execute("INSERT INTO t7 VALUES(?,?)", (key, b"native A bytes"))
        self.assertTrue(qa.verify_command(c, s, self.coordinator.database))
        duplicate_key = key[:-4] + (2).to_bytes(4, "big", signed=True)
        with closing(sqlite3.connect(directory / "db_sqlite")) as db, db:
            db.execute("INSERT INTO t7 VALUES(?,?)", (duplicate_key, b"native A bytes"))
        with self.assertRaisesRegex(ValueError, "projection count differs"):
            qa.verify_command(c, s, self.coordinator.database)

    def test_unrelated_lease_cannot_qualify_a_media_reference(self):
        d = draft(10, 2, "A", "operation-a")
        c = command(d)
        c["request"]["payload"]["messages"][0]["mediaReferences"] = [{"resourceIDs": ["missing"], "remoteResourceIDs": []}]
        with self.assertRaisesRegex(ValueError, "not owned by this command"):
            qa.verify_command(c, state(d, c), self.coordinator.database)

    def test_checkpoint_order_and_mode_are_strict(self):
        with self.assertRaisesRegex(ValueError, "order"):
            self.coordinator.check("draft-b")
        with self.assertRaisesRegex(ValueError, "not allowed"):
            self.coordinator.check("own-ack")

    def test_admission_hold_rejects_premature_native_projection(self):
        d = draft(10, 2, "A", "operation-a")
        c = command(d)
        c["receipt"] = None
        self.manifest.update({"markerAdmit": "A", "admit-draft": d["witness"]})
        self.coordinator.mode = "admit-held"
        self.coordinator.completed = ["admit-draft"]
        self.coordinator.database.touch()
        qa.atomic_json(self.root / "nexus-rust/producer-qa-status.json", {
            "phase": "AFTER_ADMIT", "operationID": "operation-a", "networkAuthorized": False})
        with patch.object(qa, "database_state", return_value=state(d, c)), patch.object(qa, "native_receipt", return_value=command(d)["receipt"]):
            with self.assertRaisesRegex(ValueError, "already projected"):
                self.coordinator.check("admit-held")

    def test_native_commit_hold_waits_for_real_native_receipt(self):
        d = draft(10, 2, "A", "operation-a")
        c = command(d)
        c["receipt"] = None
        self.manifest.update({"markerCommit": "A", "commit-draft": d["witness"]})
        self.coordinator.mode = "commit-held"
        self.coordinator.completed = ["commit-draft"]
        self.coordinator.database.touch()
        qa.atomic_json(self.root / "nexus-rust/producer-qa-status.json", {
            "phase": "AFTER_NATIVE_COMMIT", "operationID": "operation-a", "networkAuthorized": False})
        with patch.object(qa, "database_state", return_value=state(d, c)), patch.object(qa, "native_receipt", return_value=None):
            self.assertFalse(self.coordinator.check("commit-held"))
        with patch.object(qa, "database_state", return_value=state(d, c)), patch.object(qa, "native_receipt", return_value=command(d)["receipt"]):
            self.assertTrue(self.coordinator.check("commit-held"))
        self.assertEqual(self.manifest["commitNativeReceipt"]["nativeIDs"], ["90000004:0:1"])

    def test_second_tap_requires_a_second_runtime_invocation(self):
        d = draft(10, 2, "A")
        self.manifest["draft-a"] = d["witness"]
        s = state(d)
        s["preparations"]["operation-a"] = {"request": {"operationID": "operation-a", "draft": d["witness"],
            "payloadBase64": base64.b64encode(b"archived original A").decode()}}
        self.coordinator.completed = ["draft-a"]
        self.coordinator.database.touch()
        path = self.root / "nexus-rust/producer-qa-status.json"
        status = {"phase": "AFTER_PREPARE", "operationID": "operation-a", "networkAuthorized": False,
                  "invocationID": "4ea2cf65-fb5c-4c61-8e8e-c71c66f56921"}
        qa.atomic_json(path, status)
        with patch.object(qa, "database_state", return_value=s):
            self.assertTrue(self.coordinator.check("prepared-a"))
            self.assertFalse(self.coordinator.check("duplicate-a"))
            status["invocationID"] = "183e4e1d-d6c8-41db-8c6a-b959be4215f1"
            qa.atomic_json(path, status)
            self.assertTrue(self.coordinator.check("duplicate-a"))
        self.assertNotEqual(self.manifest["firstPrepareInvocation"], self.manifest["secondPrepareInvocation"])

    def test_diagnostic_recovery_requires_exact_unconsumed_endpoint(self):
        a, b, again = draft(2, 2, "A"), draft(4, 4, "B"), draft(6, 6, "A")
        s = state(again)
        s["drafts"] = {2: a, 4: b, 6: again}
        s["preparations"] = {"operation-a": {"request": {"draft": a["witness"]}}}
        scenario = {"markerA": "A", "markerB": "B", "draft-a": a["witness"], "draft-b": b["witness"],
                    "draft-a-again": again["witness"], "preparedOperation": "operation-a",
                    "firstPrepareInvocation": "first", "secondPrepareInvocation": "second", "modesPassed": []}
        qa.validate_observed_recovery(s, scenario)
        self.assertEqual(scenario["modesPassed"], [])
        again["consumedBy"] = "unexpected-operation"
        with self.assertRaisesRegex(ValueError, "generation changed"):
            qa.validate_observed_recovery(s, scenario)

    def test_missing_thread_draft_table_is_an_empty_lazy_table(self):
        baseline_group = self.root / "lazy-backup"
        baseline_account = baseline_group / "nexus-telegram-local-preview/telegram-data/account-1"
        for root in (baseline_account, self.root):
            directory = root / "postbox/db"
            directory.mkdir(parents=True)
            with closing(sqlite3.connect(directory / "db_sqlite")) as db, db:
                db.execute("CREATE TABLE t7(key BLOB PRIMARY KEY,value BLOB)")
                db.execute("INSERT INTO t7 VALUES(?,?)", (b"original", b"history"))
                db.execute("CREATE TABLE t67(key INTEGER PRIMARY KEY,value BLOB)")
                db.execute("INSERT INTO t67 VALUES(?,?)", (42, b"original unsent draft"))
            (root / "postbox/media").mkdir()
            (root / "postbox/media/telegram-local-file-original").write_bytes(b"unchanged media")
        self.assertEqual(qa.verify_preservation(baseline_group, self.root)["preservedOriginalDraftRows"], 1)


if __name__ == "__main__":
    unittest.main()
