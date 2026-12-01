"""Account-scoped text publication advances one source generation and six existing native mirror entries."""
import copy
import json
from pathlib import Path
import tempfile
import unittest

import check_boundary as boundary
import check_current_native as native

ROOT = Path(__file__).resolve().parents[1]


class FeedSourceGenerationChecks:
    """Exercise an exact generation, including older byte states superseded at HEAD."""

    @classmethod
    def setUpClass(cls):
        cls.approval = cls.load_approval()
        cls.parent = boundary.source_parent(ROOT, cls.approval["parentCommit"], cls.approval["parentTree"], cls.group)
        cls.paths = cls.approval["sourceSHA256"].keys() | cls.approval["reviewedFiles"].keys()

    def verify(self, repo, label, snapshot=None):
        return boundary.feed_release_generation(repo, self.parent, self.approval, label, snapshot, group=self.group)

    def test_exact_predecessor_and_current_committed_index_and_working_sources(self):
        previous = self.load_previous()
        self.assertEqual(len(self.paths), self.path_count)
        self.assertEqual(self.parent["telegram-ios"], ("160000", boundary.NATIVE_PIN))
        self.assertFalse(self.verify(ROOT, "predecessor", self.parent))
        self.assertEqual(self.approval["previousApprovalSHA256"], self.previous_sha)
        release = boundary.tree(ROOT, self.release)
        origins = self.verify(ROOT, self.group, release)
        self.assertEqual(origins.keys(), self.paths)
        for name in origins.keys() & previous["sourceSHA256"].keys():
            self.assertEqual(origins[name]["sha256"], previous["sourceSHA256"][name])
        committed = boundary.tree(ROOT, "HEAD")
        staged = boundary.tree(ROOT, boundary.git(ROOT, "write-tree").decode().strip())
        projected = boundary.project_feed_history(ROOT, (("committed", committed), ("staged", staged)))
        self.assertTrue(self.paths <= projected.keys())
        for inventory in ("reviewedFiles", "nativeReviewedFiles"):
            for name, record in self.approval[inventory].items():
                self.assertEqual(record["origin"], previous[inventory][name]["approved"][-1])

    def test_every_single_file_rollback_in_real_commit_index_and_working_tree(self):
        release = boundary.tree(ROOT, self.release)
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            objects = boundary.git(ROOT, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode().strip()
            (repo / ".git/objects/info/alternates").write_text(objects + "\n")
            for path in sorted(self.paths):
                boundary.git(repo, "update-index", "--add", "--cacheinfo", *release[path], path)
            boundary.git(repo, "checkout-index", "-a")
            tree_id = boundary.git(repo, "write-tree").decode().strip()
            revision = self.commit_snapshot(repo, tree_id)
            for label, snapshot in (("committed", boundary.tree(repo, revision)),
                                    ("staged", boundary.tree(repo, tree_id)), ("working", None)):
                self.assertEqual(self.verify(repo, label, snapshot).keys(), self.paths)
            for path in sorted(self.paths):
                with self.subTest(path=path):
                    if path in self.parent:
                        boundary.git(repo, "update-index", "--cacheinfo", *self.parent[path], path)
                    else:
                        boundary.git(repo, "update-index", "--force-remove", "--", path)
                    tree_id = boundary.git(repo, "write-tree").decode().strip()
                    self.commit_snapshot(repo, tree_id)
                    for label, ref in (("staged", tree_id), ("committed", "HEAD")):
                        with self.assertRaisesRegex(ValueError, "Mixed " + self.group + " generation in " + label):
                            self.verify(repo, label, boundary.tree(repo, ref))
                    # An intact working file cannot mask a bad real index or HEAD, and vice versa.
                    self.assertEqual(self.verify(repo, "working").keys(), self.paths)
                    if path in self.parent:
                        boundary.git(repo, "checkout-index", "--force", "--", path)
                    else:
                        (repo / path).unlink()
                    boundary.git(repo, "update-index", "--add", "--cacheinfo", *release[path], path)
                    with self.assertRaisesRegex(ValueError, "Mixed " + self.group + " generation in working"):
                        self.verify(repo, "working")
                    boundary.git(repo, "checkout-index", "--force", "--", path)
            draft = repo / self.mode_probe
            draft.chmod(0o755)
            with self.assertRaisesRegex(ValueError, "Unreviewed " + self.group + " working source"):
                self.verify(repo, "working")
            draft.unlink()
            draft.symlink_to(self.symlink_target)
            with self.assertRaises(ValueError):
                self.verify(repo, "working")

    @staticmethod
    def commit_snapshot(repo, tree_id):
        revision = boundary.git(repo, "-c", "user.name=Feed QA", "-c", "user.email=qa@localhost",
                                "commit-tree", tree_id, "-m", "Isolated generation check").decode().strip()
        boundary.git(repo, "update-ref", "HEAD", revision)
        return revision

    def test_only_reviewed_existing_mirror_hashes_can_advance(self):
        sources = self.approval["sourceSHA256"]
        changes = {name.removeprefix("nexus-chat-swift/Sources/"): sources[name] for name in self.mirror}
        self.assertEqual(len(changes), self.mirror_count)
        other = "NexusFeed/Other.swift"
        before = {"schema": 1, "sourceRevision": "keep", "modules": ["NexusFeed"], "resources": ["icon.png"],
                  "files": {name: "old" for name in changes} | {other: "keep"}}
        after = copy.deepcopy(before)
        after["files"].update(changes)

        def verify(first, last):
            self.verify_manifest(json.dumps(first).encode(), json.dumps(last).encode())

        verify(before, after)
        for key in changes:
            with self.subTest(unchanged=key), self.assertRaisesRegex(ValueError, "only its reviewed mirror hashes"):
                verify(before, after | {"files": after["files"] | {key: "old"}})
            with self.subTest(missing=key), self.assertRaisesRegex(ValueError, "existing mirror file"):
                verify(before | {"files": {name: value for name, value in before["files"].items() if name != key}}, after)
        for field, altered in (("files", after["files"] | {other: "changed"}),
                               ("files", after["files"] | {"NexusAppFeature/ServerFeedPublication.swift": "extra"}),
                               ("modules", ["NexusAppFeature"]), ("resources", []), ("sourceRevision", "changed")):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, "only its reviewed mirror hashes"):
                verify(before, after | {field: altered})


class FeedPublicationReleaseTests(FeedSourceGenerationChecks, unittest.TestCase):
    load_approval = staticmethod(boundary.phase28_approval)
    load_previous = staticmethod(boundary.phase27_approval)
    verify_manifest = staticmethod(native.verify_publication_manifest)
    group = "P28 Feed publication"
    previous_sha = boundary.PHASE27_SHA256
    release = boundary.PHASE29_PARENT
    mirror = boundary.PHASE28_MIRROR
    path_count, mirror_count = 23, 6
    mode_probe = "nexus-chat-swift/Sources/NexusPersistence/ServerCommentDraft.swift"
    symlink_target = "NexusDatabase.swift"
