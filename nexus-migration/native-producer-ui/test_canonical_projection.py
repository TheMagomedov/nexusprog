"""Only an exact qualified own projection can normalize an empty editor."""
import base64
from contextlib import closing
import copy
import hashlib
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
from test_native_state import empty_model, encode, row
import run as qa


def canonical_model():
    value = empty_model()
    value["ts"] = (0, 101)
    value["is"][1][1]["cm"][1][1]["blocks"] = (6, [])
    return value


def projection_model(model=None):
    return {"version": (0, 1), "state": (5, (496797676, model or canonical_model())),
            "disabledURLPreviews": (6, []), "videoFrames": (6, []),
            "previewOptions": (5, (-266720515, {"positionBelowText": (2, True)}))}


class CanonicalSchemaTests(unittest.TestCase):
    def test_exact_known_empty_projection_is_required(self):
        after = canonical_model()
        after["inputLanguage"] = (11, None)
        projection = encode(projection_model())
        changes = qa.native.verify_empty_metadata_change(row(empty_model()), row(after), projection)
        self.assertEqual(changes["is"]["after"], "ownCanonicalEmptyBlocks")
        with self.assertRaises(ValueError):
            qa.native.verify_empty_metadata_change(row(empty_model()), row(after))
        with self.assertRaises(ValueError):
            qa.native.empty_interface(row(after))  # Cannot become a baseline.

    def test_nonempty_original_and_noncanonical_after_are_rejected(self):
        baseline = empty_model()
        baseline["is"][1][1]["at"][1][1]["text"] = (4, "must survive")
        with self.assertRaises(ValueError):
            qa.native.verify_empty_metadata_change(row(baseline), row(canonical_model()), encode(projection_model()))
        for kind, value in [(6, [0]), (6, [1]), (8, []), (11, None)]:
            after = canonical_model()
            after["is"][1][1]["cm"][1][1]["blocks"] = (kind, value)
            with self.subTest(kind=kind, value=value), self.assertRaises(ValueError):
                qa.native.verify_empty_metadata_change(row(empty_model()), row(after), encode(projection_model(after)))

    def test_projection_wrapper_unknown_types_extras_and_bools_are_rejected(self):
        for mutation in ("extra", "duplicate", "bool2", "version", "stateHash", "previewHash", "text", "selection", "reply", "unknown"):
            value = projection_model()
            if mutation == "extra": value["unknown"] = (11, None)
            elif mutation == "bool2": value["previewOptions"][1][1]["positionBelowText"] = (2, 2)
            elif mutation == "version": value["version"] = (0, 2)
            elif mutation == "stateHash": value["state"] = (5, (42, canonical_model()))
            elif mutation == "previewHash": value["previewOptions"] = (5, (42, {"positionBelowText": (2, True)}))
            elif mutation == "text": value["state"][1][1]["is"][1][1]["at"][1][1]["text"] = (4, "hidden")
            elif mutation == "selection": value["state"][1][1]["is"][1][1]["as1"] = (0, 1)
            elif mutation == "reply": value["state"][1][1]["replyMessageSubject"] = (0, 42)
            raw = encode(value)
            if mutation == "duplicate": raw += encode({"version": (0, 1)})
            elif mutation == "unknown": raw += b"\x01x\x63"
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                qa.native.consumption_projection(raw)

    def test_nonallowed_raw_fields_order_and_projection_bytes_are_checked(self):
        for mutation in ("inputOrder", "stateOrder", "cmOrder", "flatText", "style", "sip", "schema"):
            after = canonical_model()
            if mutation == "inputOrder":
                h, f = after["is"][1]; after["is"] = (5, (h, dict(reversed(list(f.items())))))
            elif mutation == "stateOrder": after = dict(reversed(list(after.items())))
            elif mutation == "cmOrder":
                h, f = after["is"][1][1]["cm"][1]; after["is"][1][1]["cm"] = (5, (h, dict(reversed(list(f.items())))))
            elif mutation == "flatText": after["is"][1][1]["at"][1][1]["text"] = (4, "nonempty")
            elif mutation == "style": after["is"][1][1]["cm"][1][1]["extraStyle"] = (0, 1)
            elif mutation == "sip": after["sip"] = (0, 1)
            elif mutation == "schema": after["is"][1][1]["cm"][1][1]["schemaVersion"] = (0, 2)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                qa.native.verify_empty_metadata_change(row(empty_model()), row(after), encode(projection_model()))


class BoundProjectionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.account = root / "current/account-1"
        self.baseline = root / "baseline"
        original = self.baseline / "nexus-telegram-local-preview/telegram-data/account-1"
        self.scope = {"peerID": "777", "threadID": None}
        self.marker = "Nexus producer QA own admission"
        self.operation = "own-operation"
        self.witness = {"scope": self.scope.copy(), "editorID": "own-editor", "draftID": "own-draft",
                        "generation": 4, "revision": 9, "snapshotHash": hashlib.sha256(self.marker.encode()).hexdigest()}
        self.receipt = {"operationID": self.operation, "fingerprint": "fingerprint", "nativeIDs": ["777:1:2"], "disposition": "applied"}
        projected = base64.b64encode(encode(projection_model())).decode()
        request = {"operationID": self.operation, "kind": "send", "scope": self.scope.copy(),
                   "draft": copy.deepcopy(self.witness), "preparationFingerprint": "prepared-fingerprint",
                   "consumptionProjectionBase64": projected, "payload": {"messages": [{"text": self.marker, "mediaReferences": []}]}}
        self.command = {"context": {"accountID": "1", "actorID": "self"}, "sourceID": "source", "sourceEpoch": "epoch",
                        "request": request, "fingerprint": "fingerprint", "clientIDs": ["client"], "randomIDs": ["123"],
                        "leases": [], "receipt": copy.deepcopy(self.receipt)}
        prepared = {"context": copy.deepcopy(self.command["context"]), "sourceID": "source", "sourceEpoch": "epoch",
                    "fingerprint": "prepared-fingerprint", "request": {"operationID": self.operation,
                    "scope": self.scope.copy(), "draft": copy.deepcopy(self.witness), "consumptionProjectionBase64": projected}}
        draft = {"witness": copy.deepcopy(self.witness), "snapshotBase64": base64.b64encode(self.marker.encode()).decode(), "consumedBy": self.operation}
        self.state = {"commands": {self.operation: self.command}, "preparations": {self.operation: prepared},
                      "drafts": {9: draft}, "heads": [draft], "members": [("client", self.operation, 0, "123", "777:1:2", None)], "resources": {}}
        self.scenario = {"producerScope": {"accountID": "account-1", **self.scope}, "draft-a": copy.deepcopy(self.witness),
                         "admit-draft": copy.deepcopy(self.witness), "admitRecoveredReceipt": copy.deepcopy(self.receipt),
                         "markerAdmit": self.marker, "modesPassed": ["admit-held"],
                         "admitOperation": self.operation,
                         "admitIdentity": {k: copy.deepcopy(self.command[k]) for k in ("clientIDs", "randomIDs", "fingerprint")}}
        self.mode = "admit-recover"
        for directory in (original, self.account):
            (directory / "postbox/db").mkdir(parents=True)
            (directory / "postbox/media").mkdir()
            (directory / "postbox/media/telegram-local-file-source").write_bytes(b"unchanged")
            with closing(sqlite3.connect(directory / "postbox/db/db_sqlite")) as db, db:
                db.execute("CREATE TABLE t7(key BLOB PRIMARY KEY,value BLOB)")
                db.execute("INSERT INTO t7 VALUES(?,?)", (self.message_key(1, 0, 1), b"original-history"))
                db.execute("CREATE TABLE t67(key INTEGER PRIMARY KEY,value BLOB)")
                db.executemany("INSERT INTO t67 VALUES(?,?)", [(777, row(empty_model())), (42, b"untouched original draft")])
                if directory == self.account:
                    after = canonical_model(); after["inputLanguage"] = (11, None)
                    db.execute("UPDATE t67 SET value=? WHERE key=777", [row(after)])
                    db.execute("INSERT INTO t7 VALUES(?,?)", (self.message_key(777, 1, 2), self.marker.encode()))
                    db.execute("CREATE TABLE t1314407217(key BLOB PRIMARY KEY,value BLOB)")
                    db.execute("INSERT INTO t1314407217 VALUES(?,?)", (self.operation.encode(), json.dumps(self.receipt).encode()))

    @staticmethod
    def message_key(peer, namespace, message):
        return peer.to_bytes(8, "big", signed=True) + namespace.to_bytes(4, "big", signed=True) + b"\0" * 4 + message.to_bytes(4, "big", signed=True)

    def proof(self, completed=None):
        with patch.object(qa, "database_state", return_value=self.state):
            return qa.canonical_projection_evidence(self.account, self.scope, self.scenario, self.mode,
                    qa.STAGES[self.mode] if completed is None else completed)

    def test_own_projection_has_separate_preservation_report(self):
        with patch.object(qa, "database_state", return_value=self.state):
            result = qa.verify_preservation(self.baseline, self.account, self.scenario["producerScope"],
                                           (self.scenario, self.mode, qa.STAGES[self.mode]))
        self.assertEqual(result["byteExactOriginalDraftRows"], 1)
        self.assertEqual(result["permittedCanonicalEmptyInputProjections"][0]["operationID"], self.operation)
        self.assertNotIn("is", result["permittedEmptyEditorMetadataUpdates"][0]["fields"])
        with self.assertRaises(ValueError): qa.verify_preservation(self.baseline, self.account, self.scenario["producerScope"])

    def test_missing_command_preparation_receipt_or_checkpoint_is_rejected(self):
        for part in ("commands", "preparations"):
            saved = self.state[part]; self.state[part] = {}
            with self.subTest(part=part), self.assertRaises(ValueError): self.proof()
            self.state[part] = saved
        saved = self.command["receipt"]; self.command["receipt"] = None
        with self.assertRaises(ValueError): self.proof()
        self.command["receipt"] = saved
        with self.assertRaises(ValueError): self.proof([])

    def test_foreign_scope_account_source_and_preparation_are_rejected(self):
        mutations = [(self.scenario["producerScope"], "accountID", "account-2"),
                     (self.command["request"]["scope"], "peerID", "888"),
                     (self.command["request"]["scope"], "threadID", "99"),
                     (self.command["context"], "accountID", "2"), (self.command, "sourceEpoch", "other"),
                     (self.command["request"], "preparationFingerprint", "other"),
                     (self.state["preparations"][self.operation]["request"], "consumptionProjectionBase64", "AA==")]
        for obj, key, value in mutations:
            saved = obj[key]; obj[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError): self.proof()
            obj[key] = saved

    def test_unrelated_same_peer_witness_text_and_forged_receipt_fail(self):
        for key, value in [("editorID", "other"), ("draftID", "other"), ("generation", 5), ("revision", 8), ("snapshotHash", "other")]:
            witness = self.command["request"]["draft"]; saved = witness[key]; witness[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError): self.proof()
            witness[key] = saved
        self.command["request"]["payload"]["messages"][0]["text"] = "unrelated same peer send"
        with self.assertRaises(ValueError): self.proof()
        self.command["request"]["payload"]["messages"][0]["text"] = self.marker
        for key, value in [("fingerprint", "other"), ("nativeIDs", ["777:1:99"]), ("operationID", "other")]:
            saved = self.scenario["admitRecoveredReceipt"][key]; self.scenario["admitRecoveredReceipt"][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError): self.proof()
            self.scenario["admitRecoveredReceipt"][key] = saved

    def test_commit_hold_without_rust_ack_requires_exact_tested_native_window(self):
        self.mode = "commit-held"
        self.scenario.update({"commit-draft": copy.deepcopy(self.witness), "commitNativeReceipt": copy.deepcopy(self.receipt),
            "commitOperation": self.operation, "commitIdentity": {k: self.command[k] for k in ("clientIDs", "randomIDs", "fingerprint")}, "markerCommit": self.marker})
        self.command["receipt"] = None
        self.state["members"] = [("client", self.operation, 0, "123", None, None)]
        self.assertEqual(self.proof()["disposition"], "nativeCommittedBeforeRustAcknowledgement")
        self.scenario["commitOperation"] = "different"
        with self.assertRaises(ValueError): self.proof()
        self.scenario["commitOperation"] = self.operation
        self.state["members"] = [("client", self.operation, 0, "wrong-random", None, None)]
        with self.assertRaises(ValueError): self.proof()
        self.state["members"] = [("client", self.operation, 0, "123", None, None)]
        with closing(sqlite3.connect(self.account / "postbox/db/db_sqlite")) as db, db:
            db.execute("DELETE FROM t1314407217")
        with self.assertRaises(ValueError): self.proof()

    def test_scenario_operation_and_member_identity_cannot_be_substituted(self):
        self.scenario["admitOperation"] = "another-legitimate-same-peer-operation"
        with self.assertRaises(ValueError): self.proof()
        self.scenario["admitOperation"] = self.operation
        self.scenario["admitIdentity"]["randomIDs"] = ["different"]
        with self.assertRaises(ValueError): self.proof()
        self.scenario["admitIdentity"]["randomIDs"] = ["123"]
        self.state["members"] = [("other-client", self.operation, 0, "123", "777:1:2", None)]
        with self.assertRaises(ValueError): self.proof()

    def test_prepared_new_editor_cannot_use_unqualified_old_projection(self):
        self.mode = "unchanged-held"
        self.scenario.update({"commit-draft": copy.deepcopy(self.witness), "commitRecoveredReceipt": copy.deepcopy(self.receipt), "markerCommit": self.marker,
            "commitOperation": self.operation, "commitIdentity": {k: copy.deepcopy(self.command[k]) for k in ("clientIDs", "randomIDs", "fingerprint")}})
        with self.assertRaises(ValueError): self.proof()
        self.scenario["modesPassed"].append("commit-recover")
        self.assertEqual(self.proof()["sourceMode"], "commit-recover")


if __name__ == "__main__": unittest.main()
