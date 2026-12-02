"""Freeze account-scoped post publication through the real checkout, index, commit and native mirror."""
from pathlib import Path
import tempfile
import unittest

import check_boundary as boundary
import check_current_native as native
from test_phase28_boundary import FeedSourceGenerationChecks, ROOT


# The integrated product immediately before its native patch and approvals.
PRODUCT = "2dd5b95442c24eb113c1802b025e42eacbea16dc"


class PersonalPostReleaseTests(FeedSourceGenerationChecks, unittest.TestCase):
    load_approval = staticmethod(boundary.phase30_approval)
    load_previous = staticmethod(boundary.phase29_approval)
    verify_manifest = staticmethod(native.verify_post_publication_manifest)
    group = "P30 personal Feed posts"
    previous_sha = boundary.PHASE29_SHA256
    release = boundary.PHASE31_PARENT
    mirror = boundary.PHASE30_MIRROR
    path_count, mirror_count = 27, 6
    mode_probe = "nexus-chat-swift/Sources/NexusPersistence/ServerPostJournalStorage.swift"
    symlink_target = "NexusDatabase.swift"

    def test_inventory_covers_the_integrated_product_and_preserves_live_editor_input(self):
        # The merged product directly before its patch/approval. A later canonical merge may
        # also carry independently guarded chat changes outside this publication.
        changed = boundary.git(ROOT, "diff", "--name-only", self.approval["parentCommit"], PRODUCT, "--",
                               "nexus-chat-swift/Sources", "nexus-chat-swift/Tests", "nexus-core", "nexus-core-ffi")
        self.assertEqual(set(changed.decode().splitlines()), set(self.approval["sourceSHA256"]))
        path = "nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift"
        source = boundary.git(ROOT, "show", PRODUCT + ":" + path)
        self.assertIn(b"currentText: { store.draft.body }", source)
        self.assertIn(b"didEdit: { store.draft.body = $0 }, selection: selection", source)

    def test_native_ci_triggers_on_each_guarded_source_and_runs_both_generations(self):
        workflow = (ROOT / ".github/workflows/native-source-ci.yml").read_text()
        filters = [line.strip()[3:-1] for line in workflow.split("  pull_request:")[0].splitlines()
                   if line.strip().startswith('- "') and line.strip().endswith('"')]
        for name in self.approval["sourceSHA256"]:
            self.assertTrue(any(name == pattern or (pattern.endswith("/**") and name.startswith(pattern[:-2]))
                                for pattern in filters), name)
        for phase in (29, 30):
            self.assertIn(f"python3 -m unittest discover -s nexus-migration -p test_phase{phase}_boundary.py", workflow)

    def test_published_socket_probe_uses_its_verified_inputs_and_the_exact_preceding_ci_step(self):
        path = boundary.SWIFT_CI_WORKFLOW
        prior = boundary.git(ROOT, "show", boundary.PHASE30_PARENT + ":" + path)
        expected = boundary.swift_ci_with_post_loopback(prior)
        self.assertEqual(boundary.git(ROOT, "show", self.release + ":" + path), expected)
        original = boundary.git(ROOT, "show", boundary.LOOPBACK_CI_PARENT + ":" + path)
        self.assertEqual(prior, boundary.swift_ci_with_loopbacks(original))
        inputs = ("feed-post-publication-loopback/Probe.swift", "feed-post-publication-loopback/run.py",
                  "feed-interaction-loopback/run.py", "feed-loopback/run.py", "feed-loopback/build_probe.py")
        product = boundary.tree(ROOT, PRODUCT)
        committed = boundary.tree(ROOT, "HEAD")
        staged = boundary.tree(ROOT, boundary.git(ROOT, "write-tree").decode().strip())
        for name in inputs:
            name = "nexus-migration/" + name
            with self.subTest(path=name):
                self.assertEqual(boundary.tree(ROOT, self.release)[name], product[name])
                if name.endswith("/build_probe.py"):
                    # The P31 suite checks the exact successor helper in every current view.
                    continue
                self.assertEqual(committed[name], product[name])
                self.assertEqual(staged[name], product[name])
                self.assertEqual(boundary.working_state(ROOT / name), boundary.blob_state(ROOT, product[name]))

    def test_fourth_socket_step_cannot_be_removed_or_softened_in_any_actual_git_view(self):
        path = boundary.SWIFT_CI_WORKFLOW
        prior = boundary.git(ROOT, "show", boundary.PHASE30_PARENT + ":" + path)
        accepted = boundary.swift_ci_with_post_loopback(prior)
        self.assertNotEqual(prior, accepted)
        marker = b"      - name: Verify personal Feed post"
        verify_workflow_views(self, self.release, accepted, (
            prior, accepted.replace(marker, b"      - continue-on-error: true\n        name: Verify personal Feed post"),
            accepted.replace(b"feed-post-publication-loopback/run.py", b"feed-loopback/run.py"),
            accepted.replace(b"feed-interaction-loopback/run.py", b"feed-loopback/run.py")))


def verify_workflow_views(test, release, accepted, bad_versions):
    path = boundary.SWIFT_CI_WORKFLOW
    records = boundary.phase4_approval()["reviewedFiles"]
    with tempfile.TemporaryDirectory() as name:
        repo = Path(name)
        boundary.git(repo, "init", "-q")
        objects = boundary.git(ROOT, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode().strip()
        (repo / ".git/objects/info/alternates").write_text(objects + "\n")
        revision = boundary.git(ROOT, "rev-parse", release).decode().strip()
        valid = boundary.tree(ROOT, revision)
        test.assertEqual(boundary.git(ROOT, "show", revision + ":" + path), accepted)
        f = repo / path
        f.parent.mkdir(parents=True)
        for bad in bad_versions:
            with test.subTest(invalid=bad):
                boundary.git(repo, "update-ref", "HEAD", revision)
                boundary.git(repo, "read-tree", revision)
                f.write_bytes(accepted)
                index = boundary.tree(repo, boundary.git(repo, "write-tree").decode().strip())
                test.assertEqual(boundary.project_loopback_ci(repo, valid.copy(), index.copy(), records)[path],
                                 records[path]["approved"][-1])
                f.write_bytes(bad)
                with test.assertRaisesRegex(ValueError, "Unreviewed Swift loopback CI in working-tree"):
                    boundary.project_loopback_ci(repo, valid.copy(), index.copy(), records)
                boundary.git(repo, "add", path)
                ref = boundary.git(repo, "write-tree").decode().strip()
                f.write_bytes(accepted)
                with test.assertRaisesRegex(ValueError, "Unreviewed Swift loopback CI in staged"):
                    boundary.project_loopback_ci(repo, valid.copy(), boundary.tree(repo, ref), records)
                commit = boundary.git(repo, "-c", "user.name=Feed QA", "-c", "user.email=qa@localhost",
                                      "commit-tree", ref, "-p", revision, "-m", "Unapproved CI workflow").decode().strip()
                boundary.git(repo, "update-ref", "HEAD", commit)
                with test.assertRaisesRegex(ValueError, "Unreviewed Swift loopback CI in committed"):
                    boundary.project_loopback_ci(repo, boundary.tree(repo, "HEAD"), index.copy(), records)
