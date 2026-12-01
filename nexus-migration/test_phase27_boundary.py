"""Verify that the three secondary Feed views and their native mirror move together."""
import json
from pathlib import Path
import tempfile
import unittest

import check_boundary as boundary
import check_current_native as native

ROOT = Path(__file__).resolve().parents[1]


class SecondaryFeedReleaseTests(unittest.TestCase):
    def test_release_and_each_partial_rollback_in_real_git_views(self):
        approval = boundary.phase27_approval()
        parent = boundary.source_parent(ROOT, boundary.PHASE27_PARENT, boundary.PHASE27_PARENT_TREE, "P27")
        release = boundary.tree(ROOT, boundary.PHASE28_PARENT)
        paths = set(approval["sourceSHA256"]) | set(approval["reviewedFiles"])
        self.assertEqual(len(paths), 9)

        def verify(root, label, snapshot=None):
            return boundary.feed_release_generation(root, parent, approval, label, snapshot, group="P27 Feed pages")

        self.assertFalse(verify(ROOT, "predecessor", parent))
        self.assertEqual(set(verify(ROOT, "P27 release", release)), paths)
        committed = boundary.tree(ROOT, "HEAD")
        staged = boundary.tree(ROOT, boundary.git(ROOT, "write-tree").decode().strip())
        projected = boundary.project_feed_history(ROOT, (("committed", committed), ("staged", staged)))
        self.assertTrue(paths <= projected.keys())
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            objects = boundary.git(ROOT, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode().strip()
            (repo / ".git/objects/info/alternates").write_text(objects + "\n")
            for path in sorted(paths):
                boundary.git(repo, "update-index", "--add", "--cacheinfo", *release[path], path)
            boundary.git(repo, "checkout-index", "-a")
            for path in sorted(paths):
                with self.subTest(path=path):
                    if path in parent:
                        boundary.git(repo, "update-index", "--cacheinfo", *parent[path], path)
                        (repo / path).write_bytes(boundary.git(ROOT, "cat-file", "blob", parent[path][1]))
                    else:
                        boundary.git(repo, "update-index", "--force-remove", "--", path)
                        (repo / path).unlink()
                    index = boundary.tree(repo, boundary.git(repo, "write-tree").decode().strip())
                    for mode, snapshot in (("staged", index), ("working", None)):
                        with self.assertRaisesRegex(ValueError, "Mixed P27 Feed pages"):
                            verify(repo, mode, snapshot)
                    boundary.git(repo, "update-index", "--add", "--cacheinfo", *release[path], path)
                    boundary.git(repo, "checkout-index", "--force", "--", path)

    def test_manifest_updates_only_four_existing_files(self):
        approval = boundary.phase27_approval()
        expected = {p.removeprefix("nexus-chat-swift/Sources/"): approval["sourceSHA256"][p] for p in boundary.PHASE27_MIRROR}
        before = {"modules": ["NexusFeed"], "files": {p: "old" for p in expected} | {"other": "keep"}}
        after = before | {"files": before["files"] | expected}
        encode = lambda obj: json.dumps(obj).encode()
        native.verify_pages_manifest(encode(before), encode(after))
        for bad in (before, after | {"files": after["files"] | {"other": "different"}}, after | {"modules": []}):
            with self.assertRaises(ValueError):
                native.verify_pages_manifest(encode(before), encode(bad))
