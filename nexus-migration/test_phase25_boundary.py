"""Verify the Feed runtime and its single retained manifest delta as a unit."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

import check_boundary as boundary


ROOT = Path(__file__).resolve().parents[1]
PATCH = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"
MANIFEST = "NexusBridge/source-manifest.json"


class Phase25BoundaryTests(unittest.TestCase):
    def test_artifacts_start_at_last_native_generation(self):
        phase = boundary.phase25_approval()
        previous = boundary.phase23_approval()
        parent = boundary.tree(ROOT, phase["parentCommit"])
        self.assertEqual(parent["telegram-ios"], ("160000", boundary.NATIVE_PIN))
        self.assertEqual(set(phase["nativeReviewedFiles"]), {MANIFEST})
        self.assertEqual(phase["nativeReviewedFiles"][MANIFEST]["origin"],
                         previous["nativeReviewedFiles"][MANIFEST]["approved"][-1])
        for path, record in phase["reviewedFiles"].items():
            self.assertEqual(boundary.blob_state(ROOT, parent[path]), record["origin"])
            self.assertEqual(record["origin"], previous["reviewedFiles"][path]["approved"][-1])
        self.assertEqual(phase["nativeBaselinePatchSHA256"], phase["reviewedFiles"][PATCH]["origin"]["sha256"])
        self.assertIn("nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift", phase["sourceSHA256"])
        self.assertIn("nexus-core/src/server/feed.rs", phase["sourceSHA256"])

    def test_checkout_contains_the_complete_approved_feed_generation(self):
        phase = boundary.phase25_approval()
        parent = boundary.source_parent(ROOT, phase["parentCommit"], phase["parentTree"], "P25 Feed")
        # Re-run the historical check against the immutable release tree.
        release = boundary.tree(ROOT, boundary.PHASE25_ACCESSIBILITY_PARENT)
        self.assertTrue(boundary.feed_release_generation(ROOT, parent, phase, "committed", release))
        # Verify the same files also survive the actual checkout's projected successors.
        current = boundary.tree(ROOT, "HEAD")
        verified = boundary.project_feed_history(ROOT, (("committed", current),))
        self.assertTrue(phase["sourceSHA256"].keys() <= verified.keys())

    def test_retained_snapshot_has_only_the_shared_module_changes(self):
        phase = boundary.phase25_approval()

        def manifest(data):
            with tempfile.TemporaryDirectory() as name:
                directory = Path(name)
                subprocess.run(["git", "apply", "--include=" + MANIFEST, "-"], cwd=directory, input=data, check=True)
                return json.loads((directory / MANIFEST).read_text())

        before = manifest(boundary.git(ROOT, "show", phase["parentCommit"] + ":" + PATCH))
        current = manifest(boundary.git(ROOT, "show", boundary.PHASE25_ACCESSIBILITY_PARENT + ":" + PATCH))
        self.assertEqual(current["modules"], before["modules"])
        self.assertNotIn("NexusAppFeature", current["modules"])
        expected = dict(before["files"])
        for path, digest in phase["sourceSHA256"].items():
            if path.startswith("nexus-chat-swift/Sources/"):
                relative = path.removeprefix("nexus-chat-swift/Sources/")
                if relative.split("/", 1)[0] in current["modules"]:
                    expected[relative] = digest
        self.assertEqual(current["files"], expected)

    def test_inputs_cannot_mix_across_a_read_bridge_and_its_manifest(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            boundary.git(root, "init", "-q")

            def commit():
                boundary.git(root, "add", ".")
                boundary.git(root, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                             "commit", "-qm", "test fixture")
                return boundary.tree(root, "HEAD")

            (root / "store.swift").write_text("v1")
            (root / "native.patch").write_text("original")
            (root / "ci.yml").write_text("original ci")
            before = commit()
            (root / "store.swift").write_text("v2")
            (root / "reader.rs").write_text("new reader")
            (root / "native.patch").write_text("current")
            (root / "ci.yml").write_text("current ci")
            after = commit()
            approval = {
                "sourceSHA256": {path: boundary.sha256(root / path) for path in ["store.swift", "reader.rs"]},
                "reviewedFiles": {},
            }
            for path in ["native.patch", "ci.yml"]:
                origin = boundary.blob_state(root, before[path])
                approval["reviewedFiles"][path] = {
                    "origin": origin, "approved": [origin, boundary.blob_state(root, after[path])],
                }
            for label in ["committed", "staged"]:
                self.assertFalse(boundary.feed_release_generation(root, before, approval, label, before))
                origins = boundary.feed_release_generation(root, before, approval, label, after)
                self.assertIsNone(origins["reader.rs"])
                for changed in after:
                    mixed = dict(after)
                    if changed in before:
                        mixed[changed] = before[changed]
                    else:
                        del mixed[changed]
                    with self.subTest(view=label, path=changed), self.assertRaisesRegex(ValueError, "Mixed P25 Feed"):
                        boundary.feed_release_generation(root, before, approval, label, mixed)

            def working():
                return boundary.feed_release_generation(root, before, approval, "working-tree")

            self.assertTrue(working())
            (root / "reader.rs").chmod(0o755)
            with self.assertRaisesRegex(ValueError, "Unreviewed P25 Feed working-tree"):
                working()
            (root / "reader.rs").chmod(0o644)
            (root / "store.swift").write_text("v1")
            with self.assertRaisesRegex(ValueError, "Mixed P25 Feed"):
                working()
            (root / "store.swift").unlink()
            (root / "store.swift").symlink_to("native.patch")
            with self.assertRaisesRegex(ValueError, "Unreviewed P25 Feed working-tree"):
                working()


if __name__ == "__main__":
    unittest.main()
