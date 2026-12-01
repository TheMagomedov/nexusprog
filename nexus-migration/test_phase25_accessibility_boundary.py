"""Verify the Feed mode picker, its Simulator regression and the exact native manifest together."""
import json
from pathlib import Path
import tempfile
import unittest

import check_boundary as boundary
import check_current_native as native


ROOT = Path(__file__).resolve().parents[1]
PATCH = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"
CI = ".github/workflows/native-source-ci.yml"


def current(root, parent, approval, view, snapshot=None):
    return boundary.feed_release_generation(root, parent, approval, view, snapshot, group="P25 accessibility")


class FeedAccessibilityTests(unittest.TestCase):
    def setUp(self):
        self.approval = boundary.phase25_accessibility_approval()
        self.parent = boundary.source_parent(ROOT, self.approval["parentCommit"], self.approval["parentTree"], "P25 accessibility")
        self.paths = set(self.approval["sourceSHA256"]) | set(self.approval["reviewedFiles"])

    def test_p25_approval_is_the_exact_parent_of_all_three_current_views(self):
        self.assertEqual(self.paths, {PATCH, CI, boundary.FEED_PICKER, boundary.FEED_DESIGN_TEST})
        self.assertEqual(self.approval["previousApprovalSHA256"], boundary.PHASE25_SHA256)
        self.assertEqual(self.approval["nativeReviewedFiles"]["NexusBridge/source-manifest.json"]["origin"],
                         boundary.phase25_approval()["nativeReviewedFiles"]["NexusBridge/source-manifest.json"]["approved"][-1])
        self.assertFalse(current(ROOT, self.parent, self.approval, "previous", self.parent))
        release = boundary.tree(ROOT, boundary.PHASE26_PARENT)
        self.assertEqual(set(current(ROOT, self.parent, self.approval, "release", release)), self.paths)
        # Each actual view must project all later operations before the historical proof.
        committed = boundary.tree(ROOT, "HEAD")
        staged = boundary.tree(ROOT, boundary.git(ROOT, "write-tree").decode().strip())
        projected = boundary.project_feed_history(ROOT, (("committed", committed), ("staged", staged)))
        self.assertTrue(self.paths <= projected.keys())


    def test_typed_replay_rejects_an_extra_mirror_hash_or_changed_module_membership(self):
        picker = boundary.FEED_PICKER.removeprefix("nexus-chat-swift/Sources/")
        old = {"modules": ["NexusFeed"], "files": {picker: "old", "NexusFeed/Other.swift": "unchanged"}}
        good = {"modules": ["NexusFeed"], "files": old["files"] | {picker: self.approval["sourceSHA256"][boundary.FEED_PICKER]}}
        encode = lambda x: json.dumps(x).encode()
        native.verify_feed_accessibility_manifest(encode(old), encode(good))
        for bad in (old, good | {"modules": ["NexusFeed", "NexusAppFeature"]},
                    good | {"files": good["files"] | {"NexusFeed/Other.swift": "different"}}):
            with self.assertRaisesRegex(ValueError, "must advance only its reviewed mirror hashes|requires an existing mirror file"):
                native.verify_feed_accessibility_manifest(encode(old), encode(bad))

    def test_a_real_index_cannot_mix_either_source_patch_or_ci_from_different_generations(self):
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            for path in self.paths:
                f = repo / path
                f.parent.mkdir(parents=True, exist_ok=True)
                f.write_bytes(boundary.git(ROOT, "show", self.approval["parentCommit"] + ":" + path))
            boundary.git(repo, "add", ".")
            parent = boundary.tree(repo, boundary.git(repo, "write-tree").decode().strip())
            for path in self.paths:
                (repo / path).write_bytes(boundary.git(ROOT, "show", boundary.PHASE26_PARENT + ":" + path))
            boundary.git(repo, "add", ".")
            boundary.git(repo, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "approved")
            approved = boundary.tree(repo, "HEAD")
            for changed in sorted(self.paths):
                with self.subTest(path=changed):
                    mode, blob = parent[changed]
                    boundary.git(repo, "update-index", "--cacheinfo", mode, blob, changed)
                    staged = boundary.tree(repo, boundary.git(repo, "write-tree").decode().strip())
                    with self.assertRaisesRegex(ValueError, "Mixed P25 accessibility generation in staged"):
                        current(repo, parent, self.approval, "staged", staged)
                    self.assertTrue(current(repo, parent, self.approval, "working-tree"))
                    self.assertTrue(current(repo, parent, self.approval, "committed", approved))
                    boundary.git(repo, "add", changed)
                    path = repo / changed
                    path.write_bytes(boundary.git(repo, "cat-file", "blob", blob))
                    with self.assertRaisesRegex(ValueError, "Mixed P25 accessibility generation in working-tree"):
                        current(repo, parent, self.approval, "working-tree")
                    path.write_bytes(boundary.git(ROOT, "show", boundary.PHASE26_PARENT + ":" + changed))
            (repo / PATCH).chmod(0o755)
            with self.assertRaisesRegex(ValueError, "Unreviewed P25 accessibility working-tree"):
                current(repo, parent, self.approval, "working-tree")
            (repo / PATCH).chmod(0o644)
            (repo / boundary.FEED_PICKER).unlink()
            (repo / boundary.FEED_PICKER).symlink_to(repo / CI)
            with self.assertRaisesRegex(ValueError, "Unreviewed P25 accessibility working-tree"):
                current(repo, parent, self.approval, "working-tree")


if __name__ == "__main__":
    unittest.main()
