"""Verify the owned dispatch identity and shared networking manifest transition."""
import copy
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import check_boundary as boundary
import check_native_phase20 as replay


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = "NexusBridge/source-manifest.json"
AUTHORITY = "submodules/Postbox/Sources/NexusHistoryAuthority.swift"
PRODUCER = "submodules/TelegramUI/Sources/NexusLiveProducerTransport.swift"


class Phase23BoundaryTests(unittest.TestCase):
    def test_exact_origins_and_net_changes(self):
        phase = boundary.phase23_approval()
        p22 = boundary.phase22_approval()
        tree = boundary.tree(ROOT, phase["parentCommit"])
        self.assertEqual(tree["telegram-ios"], ("160000", boundary.NATIVE_PIN))
        self.assertEqual(set(phase["nativeReviewedFiles"]), {MANIFEST, AUTHORITY, PRODUCER})
        for name, change in phase["reviewedFiles"].items():
            self.assertEqual(change["origin"], boundary.blob_state(ROOT, tree[name]))
            self.assertEqual(change["origin"], p22["reviewedFiles"][name]["approved"][-1])
        self.assertEqual(phase["nativeBaselinePatchSHA256"], p22["reviewedFiles"][replay.PATCH]["approved"][-1]["sha256"])
        prior = {MANIFEST: boundary.phase21_approval(), AUTHORITY: p22, PRODUCER: boundary.phase13_approval()}
        for name, approval in prior.items():
            self.assertEqual(phase["nativeReviewedFiles"][name]["origin"],
                             approval["nativeReviewedFiles"][name]["approved"][-1])
        self.assertEqual(phase["nativeReviewedFiles"][MANIFEST]["approved"][-1]["sha256"],
                         "57a894cd1e402d4fd03d5c12a7021f50bb8ffff152782158bb94934b2c60be8c")

    def test_rejects_wider_scope_stale_baseline_and_wrong_modes(self):
        phase = boundary.phase23_approval()
        for key, value in (("runtimeAuthority", "send"), ("serverActivation", True),
                           ("ffiSourceModules", ["auth"]), ("nativeBaselinePatchSHA256", "0" * 64),
                           ("previousApprovalSHA256", "0" * 64), ("parentCommit", boundary.PHASE22_PARENT)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase23_approval({**phase, key: value})
        for collection in ("reviewedFiles", "nativeReviewedFiles"):
            for name in phase[collection]:
                altered = copy.deepcopy(phase)
                altered[collection][name]["approved"][-1]["mode"] = "100755"
                with self.subTest(path=name), self.assertRaises(ValueError):
                    boundary.validate_phase23_approval(altered)
            altered = copy.deepcopy(phase)
            altered[collection]["unexpected.swift"] = next(iter(altered[collection].values()))
            with self.assertRaises(ValueError):
                boundary.validate_phase23_approval(altered)

    def test_sources_manifest_and_workflow_advance_atomically_in_each_git_view(self):
        # A tiny repository covers both generations and the first native checkpoint
        # taken after the app shell changed. The historical comparison receives a
        # shell projected back to its reviewed origin in both Git snapshots.
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            manifest, workflow, shell = "native.patch", "replay.yml", "app.swift"
            def commit():
                boundary.git(repo, "add", ".")
                boundary.git(repo, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                             "commit", "-qm", "fixture")
                return boundary.git(repo, "rev-parse", "HEAD").decode().strip()
            for path in (manifest, workflow, shell):
                (repo / path).write_text("old\n")
            old = commit()
            (repo / shell).write_text("independent app\n")
            parent = commit()
            before = boundary.tree(repo, parent)
            for path in (manifest, workflow):
                (repo / path).write_text("current\n")
            after = boundary.tree(repo, commit())
            records = {}
            for path in (manifest, workflow):
                origin = boundary.blob_state(repo, before[path])
                records[path] = {"origin": origin, "approved": [origin, boundary.blob_state(repo, after[path])]}
            approval = {"parentCommit": parent, "parentTree": boundary.git(repo, "rev-parse", parent + "^{tree}").decode().strip(),
                        "reviewedFiles": records}
            views = ("committed", "staged", "working-tree")
            digest = boundary.sha256(repo / shell)
            with patch.object(boundary, "APP_ENTRY_PARENT", old), patch.object(boundary, "PHASE23_PARENT", parent), \
                    patch.object(boundary, "APP_ENTRY_SOURCES", {shell: (digest, "0" * 64)}):
                boundary.verify_app_entry(repo, before, after)
                def check(committed, staged, generations):
                    boundary.check_native_transition(repo, committed, staged, [], [], approval, "P23", {},
                                                     rest_generations=dict(zip(views, generations)))
                check(before, after, (False, True, True))
                with patch.object(boundary, "APP_ENTRY_SOURCES", {shell: ("0" * 64, digest)}), \
                        self.assertRaisesRegex(ValueError, "P23 checkpoint app entry differs"):
                    check(before, after, (False, True, True))
                for i, label in enumerate(views):
                    mismatched = [False, True, True]
                    mismatched[i] = not mismatched[i]
                    with self.subTest(label=label), self.assertRaisesRegex(ValueError, "REST text sources in " + label):
                        check(before, after, mismatched)
                mixed = {**after, workflow: before[workflow]}
                with self.assertRaisesRegex(ValueError, "Mixed P23 source/artifact generation in staged"):
                    check(before, mixed, (False, True, True))
                (repo / manifest).write_text("unreviewed\n")
                with self.assertRaisesRegex(ValueError, "Unreviewed P23 working-tree state"):
                    check(before, after, (False, True, True))


if __name__ == "__main__":
    unittest.main()
