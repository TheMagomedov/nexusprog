"""Scoped empty-interface metadata changes must not hide draft loss."""
import copy
import importlib.util
from pathlib import Path
import sqlite3
from contextlib import closing
import struct
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("producer_semantic_qa", Path(__file__).with_name("run.py"))
qa = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qa)
native = qa.native


def encode(model):
    result = b""
    for key, (kind, value) in model.items():
        key = key.encode()
        result += bytes([len(key)]) + key + bytes([kind])
        if kind == 0:
            result += struct.pack("<i", value)
        elif kind == 2:
            result += struct.pack("b", int(value))
        elif kind in (4, 10):
            raw = value.encode() if kind == 4 else value
            result += struct.pack("<i", len(raw)) + raw
        elif kind == 5:
            digest, fields = value
            raw = encode(fields)
            result += struct.pack("<ii", digest, len(raw)) + raw
        elif kind == 6:
            result += struct.pack("<i", len(value)) + b"".join(struct.pack("<i", n) for n in value)
        elif kind == 8:
            result += struct.pack("<i", len(value))
            for digest, fields in value:
                raw = encode(fields)
                result += struct.pack("<ii", digest, len(raw)) + raw
        elif kind != 11:
            raise ValueError("test encoder does not support type")
    return result


def empty_model():
    return {
        "ts": (0, 100),
        "is": (5, (-2004565900, {
            "cm": (5, (-897196838, {"schemaVersion": (0, 1), "blocks": (8, [(-366659680, {
                "kind": (0, 0), "paragraph": (5, (1122543562, {
                    "style": (5, (-1846669340, {"kind": (0, 0)})), "runs": (6, [])}))})])})),
            "at": (5, (-2070791054, {"text": (4, ""), "attributes": (6, [])})),
            "as0": (0, 0), "as1": (0, 0)})),
        "dup;": (6, []), "replyMessageSubject": (11, None), "fm": (11, None),
        "fo": (11, None), "em": (11, None), "ss": (11, None), "as": (11, None),
        "hss": (11, None), "mrm": (0, 0), "mds": (11, None), "sip": (0, 0),
        "inputLanguage": (4, "ru-RU")}


def row(model):
    return encode({"associatedMessageIds": (6, []), "data": (10, encode({"opaqueData": (10, encode(model))}))})


class EmptyNativeStateTests(unittest.TestCase):
    def test_only_timestamp_and_language_can_change(self):
        before = empty_model()
        after = copy.deepcopy(before)
        after.update({"ts": (0, 101), "inputLanguage": (11, None)})
        self.assertEqual(native.verify_empty_metadata_change(row(before), row(after)), {
            "ts": {"before": 100, "after": 101}, "inputLanguage": {"before": "ru-RU", "after": None}})

    def test_nonempty_original_text_cannot_be_cleared(self):
        original = empty_model()
        original["is"][1][1]["at"][1][1]["text"] = (4, "original unsent text")
        with self.assertRaises(ValueError):
            native.verify_empty_metadata_change(row(original), row(empty_model()))

    def test_structural_content_cannot_hide_behind_empty_flat_text(self):
        original = empty_model()
        original["is"][1][1]["cm"][1][1]["blocks"][1][0][1]["paragraph"][1][1]["runs"] = (6, [1])
        with self.assertRaises(ValueError):
            native.empty_interface(row(original))

    def test_reply_forward_edit_media_selection_and_send_options_are_not_empty(self):
        for field in ("replyMessageSubject", "fm", "fo", "em", "ss", "as", "hss", "mds", "mrm", "sip"):
            with self.subTest(field=field):
                model = empty_model()
                model[field] = (0, 1)
                with self.assertRaises(ValueError):
                    native.empty_interface(row(model))
        for selection in ("as0", "as1"):
            model = empty_model()
            model["is"][1][1][selection] = (0, 1)
            with self.assertRaises(ValueError):
                native.empty_interface(row(model))

    def test_unknown_fields_schemas_and_types_fail_closed(self):
        for mutation in ("field", "version", "object", "type"):
            with self.subTest(mutation=mutation):
                model = empty_model()
                if mutation == "field":
                    model["unknown"] = (11, None)
                elif mutation == "version":
                    model["is"][1][1]["cm"][1][1]["schemaVersion"] = (0, 2)
                elif mutation == "object":
                    model["is"] = (5, (1234, model["is"][1][1]))
                raw = row(model)
                if mutation == "type":
                    raw = raw[:21] + bytes([99]) + raw[22:]
                with self.assertRaises(ValueError):
                    native.empty_interface(raw)

    def test_missing_duplicate_truncated_and_wrongly_typed_fields_fail(self):
        model = empty_model()
        del model["mds"]
        invalid = [row(model), row(empty_model())[:-1], row(empty_model()) + b"\xff",
                   row(empty_model()) + encode({"data": (10, b"")})]
        model = empty_model()
        model["ts"] = (4, "100")
        invalid.append(row(model))
        for raw in invalid:
            with self.subTest(length=len(raw)), self.assertRaises(ValueError):
                native.empty_interface(raw)

    def test_other_raw_field_cannot_be_reserialized(self):
        before = empty_model()
        after = copy.deepcopy(before)
        digest, fields = after["is"][1]
        after["is"] = (5, (digest, dict(reversed(list(fields.items())))))
        with self.assertRaisesRegex(ValueError, "non-metadata field changed"):
            native.verify_empty_metadata_change(row(before), row(after))

    def test_outer_and_opaque_field_reordering_are_rejected(self):
        before = row(empty_model())
        reordered_outer = b"".join(record[2] for record in reversed(list(native.fields(before).values())))
        reordered_opaque = row(dict(reversed(list(empty_model().items()))))
        for current in (reordered_outer, reordered_opaque):
            with self.subTest(payload=current[:8]), self.assertRaisesRegex(ValueError, "non-metadata"):
                native.verify_empty_metadata_change(before, current)

    def test_timestamp_cannot_move_backwards(self):
        model = empty_model()
        model["ts"] = (0, 99)
        with self.assertRaisesRegex(ValueError, "backwards"):
            native.verify_empty_metadata_change(row(empty_model()), row(model))


class ScopedPreservationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        root = Path(self.temporary.name)
        self.baseline = root / "baseline"
        self.account = root / "current/account-1"
        self.original = self.baseline / "nexus-telegram-local-preview/telegram-data/account-1"
        self.scope = {"accountID": "account-1", "peerID": "777", "threadID": None}
        for account in (self.original, self.account):
            (account / "postbox/db").mkdir(parents=True)
            with closing(sqlite3.connect(account / "postbox/db/db_sqlite")) as db, db:
                db.execute("CREATE TABLE t7(key BLOB PRIMARY KEY,value BLOB)")
                db.execute("INSERT INTO t7 VALUES(?,?)", (b"history", b"unchanged"))
                db.execute("CREATE TABLE t67(key INTEGER PRIMARY KEY,value BLOB)")
                db.executemany("INSERT INTO t67 VALUES(?,?)", [(777, row(empty_model())), (42, b"original other draft")])
                db.execute("CREATE TABLE t68(key BLOB PRIMARY KEY,value BLOB)")
                db.execute("INSERT INTO t68 VALUES(?,?)", (b"topic", b"original thread draft"))
            (account / "postbox/media").mkdir()
            (account / "postbox/media/telegram-local-file-source").write_bytes(b"original media")

    def tearDown(self):
        self.temporary.cleanup()

    def metadata_update(self):
        model = empty_model()
        model.update({"ts": (0, 101), "inputLanguage": (11, None)})
        self.update(self.account, "t67", 777, row(model))

    def update(self, account, table, key, payload):
        with closing(sqlite3.connect(account / "postbox/db/db_sqlite")) as db, db:
            if payload is None:
                db.execute(f"DELETE FROM {table} WHERE key=?", (key,))
            else:
                db.execute(f"UPDATE {table} SET value=? WHERE key=?", (payload, key))

    def verify(self):
        return qa.verify_preservation(self.baseline, self.account, self.scope)

    def test_authorized_target_has_separate_metadata_evidence(self):
        self.metadata_update()
        result = self.verify()
        self.assertEqual(result["preservedOriginalDraftRows"], 3)
        self.assertEqual(result["byteExactOriginalDraftRows"], 2)
        self.assertEqual(result["permittedEmptyEditorMetadataUpdates"][0]["scope"], {"peerID": "777", "threadID": None})
        with self.assertRaisesRegex(ValueError, "draft row"):
            qa.verify_preservation(self.baseline, self.account)

    def test_other_peer_and_thread_cannot_change(self):
        self.metadata_update()
        for table, key in (("t67", 42), ("t68", b"topic")):
            with self.subTest(table=table):
                original = b"original other draft" if table == "t67" else b"original thread draft"
                self.update(self.account, table, key, b"changed")
                with self.assertRaisesRegex(ValueError, "draft row"):
                    self.verify()
                self.update(self.account, table, key, original)

    def test_missing_target_row_is_rejected(self):
        self.update(self.account, "t67", 777, None)
        with self.assertRaisesRegex(ValueError, "draft row"):
            self.verify()

    def test_nonempty_original_is_rejected_even_when_bytes_match(self):
        model = empty_model()
        model["is"][1][1]["at"][1][1]["text"] = (4, "must survive")
        for account in (self.original, self.account):
            self.update(account, "t67", 777, row(model))
        with self.assertRaises(ValueError):
            self.verify()

    def test_wrong_account_or_non_nil_thread_is_rejected(self):
        for field, value in (("accountID", "account-2"), ("threadID", "123"), ("peerID", "0777")):
            with self.subTest(field=field):
                scope = {**self.scope, field: value}
                with self.assertRaises(ValueError):
                    qa.verify_preservation(self.baseline, self.account, scope)


if __name__ == "__main__":
    unittest.main()
