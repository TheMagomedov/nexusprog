"""Account-scoped text publication advances one source generation and six existing native mirror entries."""
import copy
import json
from pathlib import Path
import tempfile
import unittest

import check_boundary as boundary
import check_current_native as native

ROOT = Path(__file__).resolve().parents[1]
GROUP = "P28 Feed publication"


class FeedPublicationReleaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.approval = boundary.phase28_approval()
        cls.parent = boundary.source_parent(ROOT, boundary.PHASE28_PARENT, boundary.PHASE28_PARENT_TREE, "P28")
        cls.paths = cls.approval["sourceSHA256"].keys() | cls.approval["reviewedFiles"].keys()

    def verify(self, repo, label, snapshot=None):
        return boundary.feed_release_generation(repo, self.parent, self.approval, label, snapshot, group=GROUP)

    def test_exact_predecessor_and_current_committed_index_and_working_sources(self):
        previous = boundary.phase27_approval()
        self.assertEqual(len(self.paths), 23)
        self.assertEqual(self.parent["telegram-ios"], ("160000", boundary.NATIVE_PIN))
        self.assertFalse(self.verify(ROOT, "predecessor", self.parent))
        self.assertEqual(self.approval["previousApprovalSHA256"], boundary.PHASE27_SHA256)
        index = boundary.tree(ROOT, boundary.git(ROOT, "write-tree").decode().strip())
        for label, snapshot in (("committed", boundary.tree(ROOT, "HEAD")), ("staged", index), ("working", None)):
            origins = self.verify(ROOT, label, snapshot)
            self.assertEqual(origins.keys(), self.paths)
            for name in origins.keys() & previous["sourceSHA256"].keys():
                self.assertEqual(origins[name]["sha256"], previous["sourceSHA256"][name])
        for inventory in ("reviewedFiles", "nativeReviewedFiles"):
            for name, record in self.approval[inventory].items():
                self.assertEqual(record["origin"], previous[inventory][name]["approved"][-1])

    def test_every_single_file_rollback_in_real_commit_index_and_working_tree(self):
        release = boundary.tree(ROOT, "HEAD")
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            objects = boundary.git(ROOT, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode().strip()
            (repo / ".git/objects/info/alternates").write_text(objects + "\n")
            for path in sorted(self.paths):
                boundary.git(repo, "update-index", "--add", "--cacheinfo", *release[path], path)
            boundary.git(repo, "checkout-index", "-a")
            for path in sorted(self.paths):
                with self.subTest(path=path):
                    if path in self.parent:
                        boundary.git(repo, "update-index", "--cacheinfo", *self.parent[path], path)
                    else:
                        boundary.git(repo, "update-index", "--force-remove", "--", path)
                    tree_id = boundary.git(repo, "write-tree").decode().strip()
                    revision = boundary.git(repo, "-c", "user.name=Feed QA", "-c", "user.email=qa@localhost",
                                            "commit-tree", tree_id, "-m", "Isolated partial rollback").decode().strip()
                    boundary.git(repo, "update-ref", "HEAD", revision)
                    for label, ref in (("staged", tree_id), ("committed", "HEAD")):
                        with self.assertRaisesRegex(ValueError, "Mixed P28 Feed publication generation in " + label):
                            self.verify(repo, label, boundary.tree(repo, ref))
                    # An intact working file cannot mask a bad real index or HEAD, and vice versa.
                    self.assertEqual(self.verify(repo, "working").keys(), self.paths)
                    if path in self.parent:
                        boundary.git(repo, "checkout-index", "--force", "--", path)
                    else:
                        (repo / path).unlink()
                    boundary.git(repo, "update-index", "--add", "--cacheinfo", *release[path], path)
                    with self.assertRaisesRegex(ValueError, "Mixed P28 Feed publication generation in working"):
                        self.verify(repo, "working")
                    boundary.git(repo, "checkout-index", "--force", "--", path)
            draft = repo / "nexus-chat-swift/Sources/NexusPersistence/ServerCommentDraft.swift"
            draft.chmod(0o755)
            with self.assertRaisesRegex(ValueError, "Unreviewed P28 Feed publication working source"):
                self.verify(repo, "working")
            draft.unlink()
            draft.symlink_to("NexusDatabase.swift")
            with self.assertRaises(ValueError):
                self.verify(repo, "working")

    def test_only_the_six_reviewed_existing_hashes_can_advance(self):
        sources = self.approval["sourceSHA256"]
        changes = {name.removeprefix("nexus-chat-swift/Sources/"): sources[name] for name in boundary.PHASE28_MIRROR}
        self.assertEqual(len(changes), 6)
        other = "NexusFeed/Other.swift"
        before = {"schema": 1, "sourceRevision": "keep", "modules": ["NexusFeed"], "resources": ["icon.png"],
                  "files": {name: "old" for name in changes} | {other: "keep"}}
        after = copy.deepcopy(before)
        after["files"].update(changes)

        def verify(first, last):
            native.verify_publication_manifest(json.dumps(first).encode(), json.dumps(last).encode())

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
