import copy
import fcntl
import json
import os
from pathlib import Path
import tempfile
import shutil
import unittest
from unittest.mock import patch

import export_feed as exporter


ACCOUNT = "synthetic-учётная-запись"
OWNER = "synthetic-owner"
MEDIA_ID = "A1D224EE-72EE-4693-B57F-D2BB9ED97696"


def fixture():
    media = {"id": MEDIA_ID, "relativePath": MEDIA_ID + ".jpg", "width": 2,
             "height": 2, "byteCount": 5, "kind": "photo"}
    post = {"id": "post-1", "author": {"id": OWNER, "name": "Synthetic owner"},
            "kind": "text", "category": "design", "title": "", "body": "Exact text 🫶",
            "tags": [], "media": [copy.deepcopy(media)], "createdAt": 812345678.125,
            "likeCount": 2, "isLiked": True, "isSaved": True, "isFollowingAuthor": False,
            "comments": [{"id": "comment-1", "postID": "post-1", "author": {"id": OWNER, "name": "Owner"},
                          "body": "Keep", "createdAt": 812345679.5}], "isCuratorPick": False,
            "isRemoved": False, "isIllustrative": False}
    snapshot = {"preferences": {}, "collections": [{"id": "collection-1", "name": "Keep", "postIDs": ["post-1"]}],
                "reports": [], "audit": [], "roleGrants": [],
                "draft": {"id": "draft-1", "kind": "text", "category": "design", "title": "", "body": "Draft",
                          "tags": [], "media": []}}
    return {"schema": 1, "accountID": ACCOUNT, "ownerID": OWNER, "posts": [post], "snapshot": snapshot,
            "media": [media], "commentDrafts": {"post-1": {"id": "draft-comment-1", "postID": "post-1",
                "body": "Unsent draft", "media": [], "replyToCommentID": "comment-1"}},
            "futureExtension": {"large": 123456789012345678901234567890, "unchanged": "opaque"}}


class ExportTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name).resolve()
        self.source = self.root / "account"
        self.destination = self.root / "export"
        self.source.mkdir()
        (self.source / "media").mkdir()
        (self.source / "media" / (MEDIA_ID + ".jpg")).write_bytes(b"photo")
        (self.source / "media" / "orphan.bin").write_bytes(b"keep orphan too")
        self.write(fixture())

    def tearDown(self):
        self.temporary.cleanup()

    def write(self, value):
        raw = json.dumps(value, ensure_ascii=False, indent=2).encode("utf-8") + b"\n"
        (self.source / "feed-v1.json").write_bytes(raw)
        return raw

    def export(self, **kwargs):
        return exporter.export(self.source, self.destination, ACCOUNT, OWNER,
                               source_quiescent=True, **kwargs)

    def source_bytes(self):
        return {str(p.relative_to(self.source)): p.read_bytes() for p in self.source.rglob("*") if p.is_file()}

    def test_actual_swift_codable_fixture(self):
        source = Path(__file__).parent / "fixtures" / "swift-codable-v1"
        synthetic_copy = self.root / "swift-fixture"
        shutil.copytree(source, synthetic_copy)
        receipt = exporter.export(synthetic_copy, self.destination, ACCOUNT, OWNER, source_quiescent=True)
        self.assertEqual(receipt["counts"]["ownedMedia"], 2)
        self.assertEqual(receipt, exporter.verify(self.destination))
        self.assertEqual((source / "feed-v1.json").read_bytes(), (self.destination / "feed-v1.json").read_bytes())

    def test_empty_media_symlink_is_rejected_in_verify(self):
        doc = fixture()
        doc["posts"][0]["media"] = []
        doc["media"] = []
        self.write(doc)
        for path in (self.source / "media").iterdir():
            path.unlink()
        self.export()
        (self.destination / "media").rmdir()
        elsewhere = self.root / "elsewhere"
        elsewhere.mkdir()
        (self.destination / "media").symlink_to(elsewhere, target_is_directory=True)
        with self.assertRaises(exporter.ExportError):
            exporter.verify(self.destination)

    def test_second_exporter_cannot_take_destination(self):
        lock = self.root / ".export.export.lock"
        with lock.open("wb") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with self.assertRaises(exporter.ExportError):
                self.export()
        self.assertFalse(self.destination.exists())

    def test_future_schema_and_unexpected_source_file_refused(self):
        doc = fixture()
        doc["schema"] = 2
        self.write(doc)
        with self.assertRaises(exporter.ExportError):
            self.export()
        self.write(fixture())
        (self.source / "future-storage").write_bytes(b"never delete")
        with self.assertRaises(exporter.ExportError):
            self.export()
        self.assertEqual((self.source / "future-storage").read_bytes(), b"never delete")

    def test_exact_bytes_unknown_fields_dates_media_and_original_unchanged(self):
        before = self.source_bytes()
        metadata = {p: (self.source / p).stat().st_mtime_ns for p in before}
        receipt = self.export()
        self.assertFalse(receipt["domainImportReady"])
        self.assertEqual(before, self.source_bytes())
        self.assertEqual(metadata, {p: (self.source / p).stat().st_mtime_ns for p in before})
        for path, data in before.items():
            self.assertEqual(data, (self.destination / path).read_bytes())
        self.assertEqual(receipt["counts"]["orphanFiles"], 1)
        self.assertEqual(exporter.verify(self.destination), receipt)

    def test_requires_quiescent_writer_confirmation(self):
        with self.assertRaises(exporter.ExportError):
            exporter.export(self.source, self.destination, ACCOUNT, OWNER)
        self.assertFalse(self.destination.exists())

    def test_idempotence_and_refuse_new_snapshot_in_existing_destination(self):
        first = self.export()
        self.assertEqual(first, self.export())
        doc = fixture()
        doc["posts"][0]["body"] = "Changed"
        self.write(doc)
        with self.assertRaises(exporter.ExportError):
            self.export()
        self.assertEqual(first, exporter.verify(self.destination))

    def test_resume_interruption_after_payload_copy(self):
        def stop(_):
            raise RuntimeError("simulated stop")
        with self.assertRaises(RuntimeError):
            self.export(after_copy=stop)
        self.assertFalse(self.destination.exists())
        self.assertEqual(self.export(), exporter.verify(self.destination))

    def test_resume_after_marker_removed_before_final_rename(self):
        original = os.rename
        def fail_publish(source, destination):
            if destination == self.destination:
                raise OSError("simulated interrupted final rename")
            return original(source, destination)
        with patch.object(exporter.os, "rename", side_effect=fail_publish):
            with self.assertRaises(OSError):
                self.export()
        self.assertEqual(self.export(), exporter.verify(self.destination))

    def test_source_mutation_between_copy_and_final_scan_does_not_publish(self):
        def change(_):
            doc = fixture()
            doc["posts"][0]["body"] = "changed during read"
            self.write(doc)
        with self.assertRaises(exporter.ExportError):
            self.export(after_copy=change)
        self.assertFalse(self.destination.exists())
        with self.assertRaises(exporter.ExportError):
            self.export()  # partial belongs to old snapshot; no overwrite

    def test_missing_owned_media_refused_before_destination_created(self):
        (self.source / "media" / (MEDIA_ID + ".jpg")).unlink()
        with self.assertRaises(exporter.ExportError):
            self.export()
        self.assertFalse(self.destination.exists())

    def test_symlink_and_hardlink_refused(self):
        original = self.source / "media" / (MEDIA_ID + ".jpg")
        outside = self.root / "outside"
        original.rename(outside)
        original.symlink_to(outside)
        with self.assertRaises((exporter.ExportError, OSError)):
            self.export()
        original.unlink()
        os.link(outside, original)
        with self.assertRaises(exporter.ExportError):
            self.export()
        self.assertEqual(outside.read_bytes(), b"photo")

    def test_destination_must_not_be_source_or_its_child(self):
        for path in (self.source, self.source / "export", self.root):
            with self.assertRaises(exporter.ExportError):
                exporter.export(self.source, path, ACCOUNT, OWNER, source_quiescent=True)

    def test_account_and_owner_identity_required(self):
        for account, owner in (("another-account", OWNER), (ACCOUNT, "another-owner")):
            with self.assertRaises(exporter.ExportError):
                exporter.export(self.source, self.destination, account, owner, source_quiescent=True)

    def test_duplicate_keys_and_nonfinite_json_rejected(self):
        for raw in (b'{"schema":1,"schema":1}', b'{"schema":NaN}'):
            (self.source / "feed-v1.json").write_bytes(raw)
            with self.assertRaises(exporter.ExportError):
                self.export()

    def test_duplicate_post_and_dangling_references_rejected(self):
        for mutation in (
            lambda d: d["posts"].append(copy.deepcopy(d["posts"][0])),
            lambda d: d["posts"][0]["comments"][0].update(postID="wrong-post"),
            lambda d: d["snapshot"]["collections"][0].update(postIDs=["missing"]),
            lambda d: d["commentDrafts"]["post-1"].update(replyToCommentID="missing"),
            lambda d: d.update(commentDrafts=[]),
        ):
            doc = fixture()
            mutation(doc)
            self.write(doc)
            with self.assertRaises(exporter.ExportError):
                self.export()

    def test_media_path_and_descriptor_tampering_rejected(self):
        for mutation in (
            lambda d: d["media"][0].update(relativePath="../../outside"),
            lambda d: d["posts"][0]["media"][0].update(byteCount=6),
            lambda d: d["media"][0].update(byteCount=6),
        ):
            doc = fixture()
            mutation(doc)
            self.write(doc)
            with self.assertRaises(exporter.ExportError):
                self.export()

    def test_modified_export_or_extra_file_not_verified(self):
        self.export()
        path = self.destination / "media" / "orphan.bin"
        path.write_bytes(b"tampered")
        with self.assertRaises(exporter.ExportError):
            exporter.verify(self.destination)
        path.write_bytes(b"keep orphan too")
        (self.destination / "media" / "extra").write_bytes(b"unknown")
        with self.assertRaises(exporter.ExportError):
            exporter.verify(self.destination)

    def test_snapshot_id_checks_receipt_changes(self):
        self.export()
        path = self.destination / "export.json"
        receipt = json.loads(path.read_text())
        receipt["snapshotID"] = "0" * 64
        path.write_text(json.dumps(receipt))
        with self.assertRaises(exporter.ExportError):
            exporter.verify(self.destination)

    def test_legacy_64_mib_limit_no_truncation(self):
        manifest = self.source / "feed-v1.json"
        with manifest.open("wb") as handle:
            handle.truncate(exporter.MAX_MANIFEST + 1)
        with self.assertRaises(exporter.ExportError):
            self.export()
        self.assertEqual(manifest.stat().st_size, exporter.MAX_MANIFEST + 1)

    def test_partial_tampering_never_overwritten(self):
        def stop(_):
            raise RuntimeError("stop")
        with self.assertRaises(RuntimeError):
            self.export(after_copy=stop)
        copied = self.root / ".export.partial" / "feed-v1.json"
        copied.write_bytes(b"tampered")
        with self.assertRaises(exporter.ExportError):
            self.export()
        self.assertEqual(copied.read_bytes(), b"tampered")


if __name__ == "__main__":
    unittest.main()
