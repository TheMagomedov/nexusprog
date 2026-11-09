"""Cargo selection and deadline failures; these are not SQLite crash evidence."""
import copy
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

import run_auth_crash_ci as ci


class CargoSelectionTests(unittest.TestCase):
    def setUp(self):
        base = Path(__file__).resolve().parent / "selection-test-evidence"
        base.mkdir(exist_ok=True)
        self.root = Path(tempfile.mkdtemp(prefix="selector-", dir=base)).resolve()
        self.manifest = self.root / "Cargo.toml"
        self.manifest.write_text("[package]\nname='nexus-core'\n")
        self.target = self.root / "target"
        self.target.mkdir()
        self.binary = self.target / "nexus_core-test"
        self.binary.write_bytes(b"synthetic executable marker; never launched")
        self.binary.chmod(0o700)
        self.lib = {"name": "nexus_core", "src_path": str(self.root / "src/lib.rs"),
                    "kind": ["rlib", "staticlib"], "test": True}
        self.metadata = {"packages": [{"name": "nexus-core", "id": "path+file:///owned/core#nexus-core@0.1.0",
                                       "manifest_path": str(self.manifest), "targets": [self.lib]}],
                         "target_directory": str(self.target)}
        self.expected = ci.library_metadata(self.metadata, self.manifest)
        self.artifact = {"reason": "compiler-artifact", "package_id": self.expected["packageID"],
                         "manifest_path": str(self.manifest), "target": self.lib,
                         "profile": {"test": True}, "fresh": True, "executable": str(self.binary)}
        self.finished = {"reason": "build-finished", "success": True}

    def select(self, *items):
        return ci.select_executable("\n".join(json.dumps(x) for x in items), self.expected)

    def test_exact_library_selected_among_unrelated_artifacts(self):
        other = {**self.artifact, "package_id": "registry+other#dependency@1.0"}
        integration = copy.deepcopy(self.artifact)
        integration["target"]["kind"] = ["test"]
        integration["target"]["src_path"] = str(self.root / "tests/storage.rs")
        self.assertEqual(self.select(other, integration, self.artifact, self.finished), self.binary)

    def test_absent_duplicate_and_non_successful_build_receipts_fail(self):
        for items in [(self.artifact,), (self.finished,), (self.artifact, self.artifact, self.finished),
                      (self.artifact, self.finished, self.finished),
                      (self.artifact, {**self.finished, "success": False}),
                      (self.artifact, {**self.finished, "success": 1})]:
            with self.subTest(items=items), self.assertRaises(ci.Failure):
                self.select(*items)

    def test_foreign_package_manifest_target_source_kind_and_profile_fail(self):
        changes = [("package_id", "path+file:///foreign#nexus-core@0.1.0"),
                   ("manifest_path", str(self.root / "foreign/Cargo.toml")),
                   ("profile", {"test": False}), ("profile", {"test": 1}),
                   ("profile", {"test": "true"}), ("executable", None)]
        for field, value in changes:
            with self.subTest(field=field, value=value), self.assertRaises(ci.Failure):
                self.select({**self.artifact, field: value}, self.finished)
        for field, value in [("name", "other"), ("src_path", str(self.root / "other.rs")),
                             ("kind", ["bin"]), ("kind", ["test"]), ("kind", ["rlib", "bin"])]:
            artifact = copy.deepcopy(self.artifact)
            artifact["target"][field] = value
            with self.subTest(field=field, value=value), self.assertRaises(ci.Failure):
                self.select(artifact, self.finished)

    def test_relative_missing_nonexecutable_outside_and_symlink_paths_fail(self):
        outside = self.root / "outside"
        outside.write_bytes(b"outside"); outside.chmod(0o700)
        link = self.target / "symlink"
        link.symlink_to(self.binary)
        for executable in ["relative", str(self.target / "missing"), str(outside), str(link), str(self.target)]:
            with self.subTest(executable=executable), self.assertRaises(ci.Failure):
                self.select({**self.artifact, "executable": executable}, self.finished)
        self.binary.chmod(0o600)
        with self.assertRaises(ci.Failure):
            self.select(self.artifact, self.finished)

    def test_ancestor_symlink_executable_alias_is_not_accepted(self):
        alias = self.root / "target-alias"
        alias.symlink_to(self.target, target_is_directory=True)
        with self.assertRaises(ci.Failure):
            self.select({**self.artifact, "executable": str(alias / self.binary.name)}, self.finished)

    def test_malformed_duplicate_and_bounded_json_fail_closed(self):
        for value in ["not json", "[]", '{"reason":"build-finished","reason":"other"}',
                      '{"reason":"build-finished","success":NaN}']:
            with self.subTest(value=value), self.assertRaises(ci.Failure):
                ci.select_executable(value, self.expected)
        with mock.patch.object(ci, "MAX_JSON", 10), self.assertRaises(ci.Failure):
            self.select(self.artifact, self.finished)
        with self.assertRaises(ci.Failure):
            self.select({**self.artifact, "target": []}, self.finished)

    def test_metadata_requires_exact_unique_manifest_library_and_package(self):
        changes = []
        wrong = copy.deepcopy(self.metadata); wrong["packages"][0]["name"] = "foreign"; changes.append(wrong)
        duplicate = copy.deepcopy(self.metadata); duplicate["packages"] *= 2; changes.append(duplicate)
        duplicate = copy.deepcopy(self.metadata); duplicate["packages"][0]["targets"] *= 2; changes.append(duplicate)
        for field, value in [("kind", ["bin"]), ("test", 1), ("src_path", "foreign.rs")]:
            wrong = copy.deepcopy(self.metadata); wrong["packages"][0]["targets"][0][field] = value; changes.append(wrong)
        for value in changes:
            with self.subTest(value=value), self.assertRaises(ci.Failure):
                ci.library_metadata(value, self.manifest)


class CargoProcessTests(unittest.TestCase):
    def root(self):
        base = Path(__file__).resolve().parent / "cargo-process-test-evidence"
        base.mkdir(exist_ok=True)
        return Path(tempfile.mkdtemp(prefix="owned-cargo-", dir=base))

    def test_deadline_kills_only_the_owned_session_and_preserves_failure_receipt(self):
        root = self.root()
        with self.assertRaisesRegex(ci.Failure, "deadline"):
            ci.run_cargo([sys.executable, "-c", "import time; time.sleep(30)"], root, "timeout", ci.Deadline(0.1))
        receipt = json.loads((root / "timeout-receipt.json").read_text())
        self.assertFalse(receipt["passed"])
        self.assertEqual(receipt["exitCode"], -9)
        self.assertEqual(receipt["termination"], "owned-cargo-session-sigkill")
        self.assertTrue((root / "timeout.jsonl").exists())

    def test_expired_deadline_never_launches_another_process(self):
        root = self.root()
        deadline = ci.Deadline(1)
        deadline.expires = 0
        with mock.patch.object(ci.subprocess, "Popen") as launch:
            with self.assertRaisesRegex(ci.Failure, "deadline"):
                ci.run_cargo([sys.executable, "-c", "raise SystemExit(0)"], root, "expired", deadline)
            launch.assert_not_called()
        receipt = json.loads((root / "expired-receipt.json").read_text())
        self.assertFalse(receipt["passed"])
        self.assertNotIn("ownedPID", receipt)

    def test_cargo_nonzero_preserves_logs_and_never_claims_success(self):
        root = self.root()
        with self.assertRaisesRegex(ci.Failure, "failed"):
            ci.run_cargo([sys.executable, "-c", "print('synthetic diagnostic');raise SystemExit(7)"], root, "failure", ci.Deadline(10))
        receipt = json.loads((root / "failure-receipt.json").read_text())
        self.assertEqual(receipt["exitCode"], 7)
        self.assertFalse(receipt["passed"])
        self.assertIn("synthetic diagnostic", (root / "failure.jsonl").read_text())

    def test_invalid_deadline_values_are_rejected(self):
        for value in [0, -1, 1201, float("nan"), float("inf")]:
            with self.subTest(value=value), self.assertRaises(ci.Failure):
                ci.Deadline(value)


if __name__ == "__main__":
    unittest.main()
