"""Guard the outgoing attribute decoder against unrelated native authority changes."""
import copy
from pathlib import Path
import unittest

import check_boundary as boundary


class OutgoingAttributeBoundary(unittest.TestCase):
    def test_patch_and_workflow_start_at_the_reviewed_checkpoint(self):
        root = Path(__file__).resolve().parents[1]
        phase = boundary.phase22_approval()
        parent = boundary.tree(root, phase["parentCommit"])
        for name, record in phase["reviewedFiles"].items():
            with self.subTest(name=name):
                self.assertEqual(record["origin"], boundary.blob_state(root, parent[name]))
        patch = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"
        previous_patch = boundary.phase21_approval()["reviewedFiles"][patch]["approved"][-1]
        self.assertEqual(phase["nativeBaselinePatchSHA256"], previous_patch["sha256"])

    def test_refuses_unreviewed_capabilities_and_native_paths(self):
        phase = boundary.phase22_approval()
        for key, value in (("serverActivation", True), ("runtimeAuthority", "send"),
                           ("previousApprovalSHA256", "0" * 64), ("ffiSourceModules", ["auth"])):
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase22_approval({**phase, key: value})
        for name in phase["nativeReviewedFiles"]:
            altered = copy.deepcopy(phase)
            altered["nativeReviewedFiles"][name]["approved"][-1]["mode"] = "100755"
            with self.subTest(name=name), self.assertRaises(ValueError):
                boundary.validate_phase22_approval(altered)
        altered = copy.deepcopy(phase)
        altered["nativeReviewedFiles"]["NexusBridge/source-manifest.json"] = next(iter(altered["nativeReviewedFiles"].values()))
        with self.assertRaises(ValueError):
            boundary.validate_phase22_approval(altered)
