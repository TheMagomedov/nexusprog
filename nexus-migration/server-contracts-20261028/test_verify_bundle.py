"""Adversarial checks for the offline contract intake integrity boundary."""
import json
from pathlib import Path
import shutil
import tempfile
import unittest

import verify_bundle


class BundleChecks(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nexus-contract-intake-")
        self.addCleanup(self.temporary.cleanup)
        parent = Path(self.temporary.name)
        source = Path(__file__).resolve().parent
        self.bundle = parent / source.name
        shutil.copytree(source, self.bundle, ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copy2(source.parent / "NEXUS_BACKEND_HANDOFF_RU.md", parent)

    def test_changed_source_bytes_are_rejected(self):
        file = self.bundle / "source/contracts/openapi.json"
        with file.open("ab") as stream:
            stream.write(b"\n")
        with self.assertRaisesRegex(ValueError, "Source size mismatch"):
            verify_bundle.verify(self.bundle)

    def test_index_cannot_hide_an_operation(self):
        file = self.bundle / "operation-index.json"
        value = json.loads(file.read_text())
        value["operations"].pop()
        file.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "Derived operation index drift"):
            verify_bundle.verify(self.bundle)

    def test_local_baseline_drift_is_rejected(self):
        file = self.bundle.parent / "NEXUS_BACKEND_HANDOFF_RU.md"
        with file.open("ab") as stream:
            stream.write(b"\n")
        with self.assertRaisesRegex(ValueError, "Original backend handoff differs"):
            verify_bundle.verify(self.bundle)

    def test_unsafe_manifest_path_is_rejected(self):
        file = self.bundle / "manifest.json"
        value = json.loads(file.read_text())
        value["archive_files"][0]["archive_path"] = "../outside.txt"
        file.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "Unsafe archive path"):
            verify_bundle.verify(self.bundle)

    def test_duplicate_json_keys_are_rejected(self):
        file = self.bundle / "manifest.json"
        file.write_text('{"format_version": 1, "format_version": 2}')
        with self.assertRaisesRegex(ValueError, "Duplicate JSON key"):
            verify_bundle.verify(self.bundle)


if __name__ == "__main__":
    unittest.main()
