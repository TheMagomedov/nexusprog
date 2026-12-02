"""Upgrade a real patched Git checkout with preserved local files and interrupted pulls."""
import hashlib
import json
from pathlib import Path
import tempfile
import subprocess
from unittest.mock import patch
import unittest

import preview_main as preview


class PreviewUpdateTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.native = self.root / preview.NATIVE
        self.native.mkdir()
        for repo in [self.root, self.native]:
            preview.git(repo, "init", "-q", "-b", "main")
            preview.git(repo, "config", "user.name", "Nexus Test")
            preview.git(repo, "config", "user.email", "test@example.invalid")
        (self.native / "base").write_text("upstream\n")
        preview.git(self.native, "add", "base")
        preview.git(self.native, "commit", "-qm", "base")
        pin = preview.revision(self.native, "HEAD")
        preview.git(self.root, "update-index", "--add", "--cacheinfo", f"160000,{pin},{preview.NATIVE}")
        self.source = "NexusFeed/Test.swift"
        self.mirror = self.native / preview.MODULES / self.source
        self.mirror.parent.mkdir(parents=True)
        self.shared = self.root / "nexus-chat-swift/Sources" / self.source
        self.shared.parent.mkdir(parents=True)
        self.manifest = self.native / preview.MANIFEST
        self.patch = self.root / preview.PATCHES / "001.patch"
        self.patch.parent.mkdir(parents=True)
        self.versions = []
        self.native_state = []
        for label in ["one", "two", "three"]:
            data = (label + "\n").encode()
            self.shared.write_bytes(data)
            self.manifest.write_text(json.dumps({"files": {self.source: hashlib.sha256(data).hexdigest()}}))
            (self.native / "base").write_text("base-" + label + "\n")
            preview.git(self.native, "add", "-N", preview.MANIFEST)
            self.patch.write_bytes(preview.git(self.native, "diff", "--binary", "HEAD"))
            preview.git(self.root, "add", str(self.patch), str(self.shared))
            preview.git(self.root, "commit", "-qm", label)
            self.versions.append(preview.revision(self.root, "HEAD"))
            self.native_state.append(((self.native / "base").read_bytes(), self.manifest.read_bytes(), data))
        self.install(0)

    def install(self, index):
        for path, data in zip((self.native / "base", self.manifest, self.mirror), self.native_state[index]):
            path.write_bytes(data)

    def assert_version(self, index):
        self.assertEqual(tuple(p.read_bytes() for p in (self.native / "base", self.manifest, self.mirror)),
                         self.native_state[index])

    def test_multiple_versions_and_interruption(self):
        first, second, third = self.versions
        cache = self.native / "cache.bin"
        cache.write_bytes(b"keep")
        preview.advance_overlay(self.root, first, second)
        self.assert_version(1)
        self.mirror.write_bytes(self.native_state[2][2])  # A previous attempt got this far.
        preview.advance_overlay(self.root, second, third)
        self.assert_version(2)
        preview.advance_overlay(self.root, second, third)
        self.install(0)
        preview.advance_overlay(self.root, first, third)
        self.assert_version(2)
        self.assertEqual(cache.read_bytes(), b"keep")

    def test_finished_pull_resumes_pending_revision_before_fetching_latest_main(self):
        first, second, third = self.versions
        with tempfile.TemporaryDirectory() as work:
            remote = Path(work) / "remote.git"
            preview.git(self.root, "clone", "--bare", "-q", str(self.root), str(remote))
            preview.git(self.root, "remote", "add", "origin", str(remote))
            preview.git(self.root, "switch", "-q", "--detach", first)
            preview.git(self.root, "branch", "-f", "main", first)
            preview.git(self.root, "switch", "-q", "main")
            local = Path(work)
            journal = local / "preview-main-update.json"
            journal.write_text(json.dumps({"old": first, "new": second}))
            self.mirror.write_bytes(self.native_state[1][2])
            preview.update(self.root, local)
            self.assert_version(2)
            self.assertEqual(preview.revision(self.root, "HEAD"), third)
            self.assertFalse(journal.exists())
            preview.update(self.root, local)
            self.assert_version(2)

    def test_locally_changed_mirror_is_preserved(self):
        self.mirror.write_text("manual edit")
        with self.assertRaisesRegex(ValueError, "Local change"):
            preview.advance_overlay(self.root, self.versions[0], self.versions[2])
        self.assertEqual(self.mirror.read_text(), "manual edit")
        self.assertEqual(self.manifest.read_bytes(), self.native_state[0][1])
        self.assertEqual((self.native / "base").read_bytes(), self.native_state[0][0])



class PreviewDependencyTests(unittest.TestCase):
    def test_only_fetches_missing_locked_dependencies_and_only_after_review(self):
        cache_miss = subprocess.CompletedProcess([], 101, "", "attempting to make an HTTP request, but --offline was specified")
        success = subprocess.CompletedProcess([], 0, "", "")
        root = Path("/fixture")
        with patch("preview_main.subprocess.run", side_effect=[success, success, cache_miss, success, success]) as run:
            preview.prepare_cargo_cache(root)
        calls = [call.args[0] for call in run.call_args_list]
        self.assertIn("--offline", calls[1])
        self.assertIn("--offline", calls[2])
        self.assertEqual(calls[3][-1], "--pre-fetch")
        self.assertEqual(calls[4], ["cargo", "+1.97.0", "fetch", "--manifest-path", "nexus-core-ffi/Cargo.toml", "--locked"])
        with patch("preview_main.subprocess.run", return_value=success) as run:
            preview.prepare_cargo_cache(root)
        self.assertEqual(run.call_count, 3)

    def test_invalid_lock_is_reported_without_network(self):
        invalid = subprocess.CompletedProcess([], 101, "", "the lock file needs to be updated but --locked was passed")
        with patch("preview_main.subprocess.run", side_effect=[subprocess.CompletedProcess([], 0), invalid]) as run:
            with self.assertRaisesRegex(ValueError, "lock file"):
                preview.prepare_cargo_cache(Path("/fixture"))
        self.assertEqual(run.call_count, 2)


if __name__ == "__main__":
    unittest.main()
