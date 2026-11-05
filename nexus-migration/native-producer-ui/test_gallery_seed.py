"""Bind gallery UI qualification to the sole imported synthetic QA image."""
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
import run as qa


class GallerySeedTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.receipt = {"deviceID": "owned-qa"}
        self.media = self.root / "Library/Developer/CoreSimulator/Devices/owned-qa/data/Media"
        (self.media / "PhotoData").mkdir(parents=True)
        (self.media / "DCIM/100APPLE").mkdir(parents=True)
        self.source = self.root / "nexus-synthetic-gallery.png"
        self.source.write_bytes(b"synthetic-only-test-photo")
        self.imported = self.media / "DCIM/100APPLE/IMG_0007.PNG"
        self.imported.write_bytes(self.source.read_bytes())
        before = [[i, f"sample-{i}", f"IMG_{i:04d}.JPG", "DCIM/100APPLE", 1.0 + i, 0] for i in range(1, 7)]
        (self.root / "preexisting-photos.json").write_text(json.dumps(before))
        asset = dict(zip(["pk", "uuid", "filename", "directory", "creationDate", "trashed"],
                         [7, "synthetic-owned", "IMG_0007.PNG", "DCIM/100APPLE", 815588094.3, 0]))
        self.seed = {"deviceID": "owned-qa", "importedAssets": 1, "dimensions": [480, 320],
                     "existingAssetsPreserved": 6, "libraryAssetCount": 7, "sourcePath": str(self.source),
                     "sourceSHA256": hashlib.sha256(self.source.read_bytes()).hexdigest(), "asset": asset,
                     "photoLabel": "Photo 5 нояб. 2026\u202fг., 19:14:54"}
        self.database = self.media / "PhotoData/Photos.sqlite"
        with closing(sqlite3.connect(self.database)) as db:
            db.execute("CREATE TABLE ZASSET(Z_PK INTEGER,ZUUID TEXT,ZFILENAME TEXT,ZDIRECTORY TEXT,ZDATECREATED REAL,ZTRASHEDSTATE INTEGER)")
            db.executemany("INSERT INTO ZASSET VALUES(?,?,?,?,?,?)", before + [list(asset.values())])
            db.commit()
        self.path = self.root / "gallery-seed.json"

    def verify(self):
        self.path.write_text(json.dumps(self.seed))
        with patch.object(Path, "home", return_value=self.root):
            return qa.verify_gallery_seed(self.path, self.root / "qa-receipt.json", self.receipt)

    def test_exact_owned_seed_is_bound(self):
        value = self.verify()
        self.assertEqual(value["assetUUID"], "synthetic-owned")
        self.assertEqual(value["sourceSHA256"], self.seed["sourceSHA256"])

    def test_wrong_device_source_or_imported_bytes_are_rejected(self):
        self.seed["deviceID"] = "other-device"
        with self.assertRaises(ValueError): self.verify()
        self.seed["deviceID"] = "owned-qa"
        self.imported.write_bytes(b"changed")
        with self.assertRaises(ValueError): self.verify()
        self.imported.write_bytes(self.source.read_bytes())
        self.seed["sourcePath"] = str(self.root / "elsewhere.png")
        with self.assertRaises(ValueError): self.verify()

    def test_another_asset_and_modified_original_library_are_rejected(self):
        self.seed["asset"]["uuid"] = "another-image"
        with self.assertRaises(ValueError): self.verify()
        self.seed["asset"]["uuid"] = "synthetic-owned"
        with closing(sqlite3.connect(self.database)) as db:
            db.execute("UPDATE ZASSET SET ZTRASHEDSTATE=1 WHERE Z_PK=1")
            db.commit()
        with self.assertRaises(ValueError): self.verify()

    def test_unreviewed_label_timestamp_or_membership_are_rejected(self):
        for key, value in [("photoLabel", "Photo another"), ("importedAssets", 2), ("libraryAssetCount", 8)]:
            original = self.seed[key]
            self.seed[key] = value
            with self.assertRaises(ValueError): self.verify()
            self.seed[key] = original


if __name__ == "__main__": unittest.main()
