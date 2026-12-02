"""Check durable Feed actions as one release across Git views and the retained build."""
import copy
import json
from pathlib import Path
import tempfile
import unittest

import check_boundary as boundary
import check_current_native as native

ROOT = Path(__file__).resolve().parents[1]
PATCH = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"
DATABASE = "nexus-chat-swift/Sources/NexusPersistence/NexusDatabase.swift"


class FeedCommandBoundaryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.approval = boundary.phase26_approval()
        cls.parent = boundary.source_parent(ROOT, boundary.PHASE26_PARENT, boundary.PHASE26_PARENT_TREE, "P26")
        cls.paths = set(cls.approval["sourceSHA256"]) | set(cls.approval["reviewedFiles"])

    def current(self, root, label, snapshot=None):
        return boundary.feed_release_generation(root, self.parent, self.approval, label, snapshot,
                                                group="P26 Feed commands")

    def test_all_three_actual_views_advance_together_and_preserve_p24_and_p25_predecessors(self):
        release = boundary.tree(ROOT, boundary.PHASE27_PARENT)
        origins = self.current(ROOT, "historical P26 release", release)
        self.assertEqual(origins.keys(), self.paths)
        self.assertEqual(origins[DATABASE]["sha256"], boundary.ATTACHMENT_DISPATCH_SOURCES[DATABASE])
        feed = boundary.phase25_approval()["sourceSHA256"]
        for name in self.paths & feed.keys():
            self.assertEqual(origins[name]["sha256"], feed[name])
        committed = boundary.tree(ROOT, "HEAD")
        staged = boundary.tree(ROOT, boundary.git(ROOT, "write-tree").decode().strip())
        projected = boundary.project_feed_history(ROOT, (("committed", committed), ("staged", staged)))
        self.assertTrue(self.paths <= projected.keys())
        self.assertFalse(self.current(ROOT, "parent", self.parent))
        self.assertEqual(self.parent["telegram-ios"], ("160000", boundary.NATIVE_PIN))
        self.assertEqual(self.approval["previousApprovalSHA256"], boundary.PHASE25_ACCESSIBILITY_SHA256)

    def test_each_of_the_twenty_five_single_path_rollbacks_is_rejected_by_real_index_and_working_views(self):
        committed = boundary.tree(ROOT, boundary.PHASE27_PARENT)
        # Use the actual immutable Git objects, but keep the test index and all writes private.
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            objects = boundary.git(ROOT, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode().strip()
            (repo / ".git/objects/info/alternates").write_text(objects + "\n")
            for path in sorted(self.paths):
                boundary.git(repo, "update-index", "--add", "--cacheinfo", *committed[path], path)
            boundary.git(repo, "checkout-index", "-a")
            self.assertEqual(len(self.paths), 25)
            for path in sorted(self.paths):
                with self.subTest(path=path):
                    if path in self.parent:
                        boundary.git(repo, "update-index", "--cacheinfo", *self.parent[path], path)
                        (repo / path).write_bytes(boundary.git(repo, "cat-file", "blob", self.parent[path][1]))
                    else:
                        boundary.git(repo, "update-index", "--force-remove", "--", path)
                        (repo / path).unlink()
                    staged = boundary.tree(repo, boundary.git(repo, "write-tree").decode().strip())
                    with self.assertRaisesRegex(ValueError, "Mixed P26 Feed commands generation in staged"):
                        self.current(repo, "staged", staged)
                    with self.assertRaisesRegex(ValueError, "Mixed P26 Feed commands generation in working-tree"):
                        self.current(repo, "working-tree")
                    self.assertTrue(self.current(repo, "committed", committed))
                    boundary.git(repo, "update-index", "--add", "--cacheinfo", *committed[path], path)
                    boundary.git(repo, "checkout-index", "-f", "--", path)
            (repo / DATABASE).chmod(0o755)
            with self.assertRaisesRegex(ValueError, "Unreviewed P26 Feed commands working-tree source"):
                self.current(repo, "working-tree")

    def test_replay_preserves_all_other_files_resources_module_membership_and_source_revision(self):
        sources = self.approval["sourceSHA256"]
        expected = {path.removeprefix("nexus-chat-swift/Sources/"): sources[path] for path in boundary.PHASE26_MIRROR}
        self.assertEqual(len(expected), 7)
        other = "NexusFeed/Other.swift"
        original = {"modules": ["NexusFeed"], "sourceRevision": "keep", "resources": ["icon.png"],
                    "files": {key: "old" for key in expected} | {other: "keep"}}
        accepted = copy.deepcopy(original)
        accepted["files"].update(expected)
        encode = lambda x: json.dumps(x).encode()
        native.verify_commands_manifest(encode(original), encode(accepted))
        for key, value in (("files", original["files"]), ("files", accepted["files"] | {other: "changed"}),
                           ("modules", ["NexusFeed", "NexusAppFeature"]), ("sourceRevision", "changed"),
                           ("resources", [])):
            with self.subTest(field=key), self.assertRaisesRegex(ValueError, "reviewed mirror hashes"):
                native.verify_commands_manifest(encode(original), encode(accepted | {key: value}))


class LoopbackCIBoundaryTests(unittest.TestCase):
    def test_only_the_new_step_is_present_and_the_existing_filters_cover_all_probe_sources(self):
        before = boundary.git(ROOT, "show", boundary.LOOPBACK_CI_PARENT + ":" + boundary.SWIFT_CI_WORKFLOW)
        released = boundary.git(ROOT, "show", boundary.PHASE30_PARENT + ":" + boundary.SWIFT_CI_WORKFLOW)
        self.assertEqual(released, boundary.swift_ci_with_loopbacks(before))
        self.assertIn(b'      - "nexus-migration/**"', before)
        self.assertIn(b"  pull_request:\n  merge_group:", before)
        for directory in ("attachment", "feed", "feed-interaction"):
            self.assertTrue((ROOT / "nexus-migration" / (directory + "-loopback") / "run.py").is_file())
        script = (ROOT / "nexus-chat-swift/scripts/verify_native_release.sh").read_text()
        self.assertIn('NEXUS_SWIFT_SCRATCH_PATH:-$swift_root/.build/ci-scratch', script)
        self.assertIn('--scratch-path "$scratch_path"', script)

    def test_real_git_views_reject_removing_or_softening_the_step_and_represent_its_exact_predecessor(self):
        records = boundary.phase4_approval()["reviewedFiles"]
        head = boundary.PHASE30_PARENT
        historical = boundary.tree(ROOT, boundary.LOOPBACK_CI_PARENT)
        committed = boundary.tree(ROOT, head)
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            objects = boundary.git(ROOT, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode().strip()
            (repo / ".git/objects/info/alternates").write_text(objects + "\n")
            boundary.git(repo, "update-ref", "HEAD", head)
            f = repo / boundary.SWIFT_CI_WORKFLOW
            f.parent.mkdir(parents=True)
            new = boundary.git(ROOT, "show", head + ":" + boundary.SWIFT_CI_WORKFLOW)
            f.write_bytes(new)
            old = boundary.git(repo, "cat-file", "blob", historical[boundary.SWIFT_CI_WORKFLOW][1])
            actual = {boundary.SWIFT_CI_WORKFLOW: committed[boundary.SWIFT_CI_WORKFLOW]}
            staged = actual.copy()
            projected = boundary.project_loopback_ci(repo, actual, staged, records)
            self.assertEqual(actual[boundary.SWIFT_CI_WORKFLOW], historical[boundary.SWIFT_CI_WORKFLOW])
            self.assertEqual(staged[boundary.SWIFT_CI_WORKFLOW], historical[boundary.SWIFT_CI_WORKFLOW])
            self.assertEqual(projected[boundary.SWIFT_CI_WORKFLOW], records[boundary.SWIFT_CI_WORKFLOW]["approved"][-1])
            for bad in (old, new.replace(b"feed-interaction-loopback/run.py", b"feed-loopback/run.py"),
                        new.replace(b"      - name: Verify attachment", b"      - continue-on-error: true\n        name: Verify attachment")):
                f.write_bytes(bad)
                with self.assertRaisesRegex(ValueError, "Unreviewed Swift loopback CI in working-tree"):
                    boundary.project_loopback_ci(repo, committed.copy(), committed.copy(), records)
                boundary.git(repo, "add", boundary.SWIFT_CI_WORKFLOW)
                invalid = boundary.tree(repo, boundary.git(repo, "write-tree").decode().strip())
                f.write_bytes(new)
                with self.assertRaisesRegex(ValueError, "Unreviewed Swift loopback CI in staged"):
                    boundary.project_loopback_ci(repo, committed.copy(), invalid.copy(), records)
                with self.assertRaisesRegex(ValueError, "Unreviewed Swift loopback CI in committed"):
                    boundary.project_loopback_ci(repo, invalid.copy(), committed.copy(), records)


if __name__ == "__main__":
    unittest.main()
