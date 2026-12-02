"""Read the installed chat cache through the reviewed SQL and Rust cursor."""
import unittest

import check_boundary as boundary
from test_phase28_boundary import FeedSourceGenerationChecks, ROOT

PRODUCT = "6c587159162242331323d524d79dfd33a9a0ae83"


class ChatHistoryReleaseTests(FeedSourceGenerationChecks, unittest.TestCase):
    load_approval = staticmethod(boundary.phase32_approval)
    load_previous = staticmethod(boundary.phase31_approval)
    group = "P32 offline history"
    previous_sha = boundary.PHASE31_SHA256
    release = "HEAD"
    path_count = 17
    mode_probe = "nexus-chat-swift/Sources/NexusPersistence/RustMessageHistoryPage.swift"
    symlink_target = "NexusDatabase.swift"

    def test_only_reviewed_existing_mirror_hashes_can_advance(self):
        # This generation adds no shared native module, file or patch.
        patch = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"
        record = self.load_previous()["reviewedFiles"][patch]["approved"][-1]
        self.assertEqual(self.approval["nativeReviewedFiles"], {})
        self.assertEqual(self.approval["nativeBaselinePatchSHA256"], record["sha256"])
        for revision in (self.approval["parentCommit"], PRODUCT, self.release,
                         boundary.git(ROOT, "write-tree").decode().strip()):
            snapshot = boundary.tree(ROOT, revision)
            self.assertEqual(boundary.blob_state(ROOT, snapshot[patch]), record)
            self.assertEqual(snapshot["telegram-ios"], ("160000", boundary.NATIVE_PIN))
        self.assertEqual(boundary.working_state(ROOT / patch), record)

    def test_full_source_inventory_and_ci_cover_sqlite_and_ffi_regressions(self):
        scopes = ("nexus-core", "nexus-core-ffi", "nexus-chat-swift", "nexus-migration/history-pages-ui")
        diff = boundary.git(ROOT, "diff", "--name-only", self.approval["parentCommit"], PRODUCT, "--", *scopes)
        source = boundary.tree(ROOT, PRODUCT)
        paths = set(diff.decode().splitlines())
        self.assertEqual(paths, self.approval["sourceSHA256"].keys())
        self.assertEqual(len(paths), 16)
        workflow = (ROOT / ".github/workflows/native-source-ci.yml").read_text()
        filters = [item.strip()[3:-1] for item in workflow.split("  pull_request:")[0].splitlines()
                   if item.strip().startswith('- "') and item.strip().endswith('"')]
        for path in paths:
            with self.subTest(path=path):
                self.assertEqual(boundary.blob_state(ROOT, source[path]),
                                 {"sha256": self.approval["sourceSHA256"][path], "mode": "100644"})
                self.assertTrue(any(path == f or f.endswith("/**") and path.startswith(f[:-2]) for f in filters))
        self.assertIn("python3 -m unittest discover -s nexus-migration -p test_phase32_boundary.py", workflow)
        rust_ci = (ROOT / ".github/workflows/independent-rust-core-ci.yml").read_text()
        for crate in ("nexus-core", "nexus-core-ffi"):
            self.assertIn(f"test --manifest-path {crate}/Cargo.toml --locked --offline --all-targets", rust_ci)
        swift_ci = (ROOT / boundary.SWIFT_CI_WORKFLOW).read_text()
        self.assertIn("verify_native_release.sh --scope swift", swift_ci)
