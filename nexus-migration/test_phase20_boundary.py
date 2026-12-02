"""Regression checks for plain history and selected-media preview hit testing."""
import copy
from pathlib import Path
import tempfile
import unittest

import check_boundary as boundary
import check_native_phase20 as replay


ROOT = Path(__file__).resolve().parents[1]
NATIVE_PATHS = {
    "submodules/MediaPickerUI/Sources/MediaPickerSelectedListNode.swift",
    "submodules/Postbox/Sources/MessageHistoryTable.swift",
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift",
}


class Phase20BoundaryTests(unittest.TestCase):
    def test_review_binds_parent_and_preserves_all_other_files(self):
        phase = boundary.phase20_approval()
        self.assertEqual(set(phase["nativeReviewedFiles"]), NATIVE_PATHS)
        self.assertEqual(phase["previousApprovalSHA256"], boundary.PHASE19_SHA256)
        tree = boundary.tree(ROOT, phase["parentCommit"])
        self.assertEqual(tree["telegram-ios"], ("160000", boundary.NATIVE_PIN))
        for name, record in phase["reviewedFiles"].items():
            self.assertEqual(boundary.blob_state(ROOT, tree[name]), record["origin"])
            self.assertEqual(boundary.blob_state(ROOT, boundary.tree(ROOT, boundary.PHASE21_PARENT)[name]),
                             record["approved"][-1])

    def test_next_patch_starts_at_exact_reviewed_history_sources(self):
        current = boundary.phase21_approval()
        self.assertEqual(current["previousApprovalSHA256"], boundary.PHASE20_SHA256)
        self.assertEqual(set(current["nativeReviewedFiles"]), (NATIVE_PATHS | {"NexusBridge/source-manifest.json"}) - {
            "submodules/MediaPickerUI/Sources/MediaPickerSelectedListNode.swift",
        })
        previous = boundary.phase20_approval()
        previous_native = boundary.phase15_approval()["nativeReviewedFiles"] | previous["nativeReviewedFiles"]
        for group in ("nativeReviewedFiles", "reviewedFiles"):
            for name, change in current[group].items():
                source = previous_native if group == "nativeReviewedFiles" else previous[group]
                self.assertEqual(change["origin"], source[name]["approved"][-1], name)
        for name, change in current["reviewedFiles"].items():
            self.assertEqual(boundary.blob_state(ROOT, boundary.tree(ROOT, boundary.PHASE22_PARENT)[name]),
                             change["approved"][-1], name)

    def test_stale_unrelated_or_privileged_states_are_refused(self):
        phase = boundary.phase20_approval()
        for key, value in (("nativeReviewedFiles", {}), ("serverActivation", True),
                           ("runtimeAuthority", "activate-server"), ("ffiSourceModules", ["new"]),
                           ("nativeBaselinePatchSHA256", "0" * 64), ("parentTree", "0" * 40)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                boundary.validate_phase20_approval({**phase, key: value})
        for filename in NATIVE_PATHS:
            altered = copy.deepcopy(phase)
            altered["nativeReviewedFiles"][filename]["approved"][-1]["mode"] = "100755"
            with self.subTest(filename=filename), self.assertRaises(ValueError):
                boundary.validate_phase20_approval(altered)

    def test_patch_and_ci_must_advance_together(self):
        phase = boundary.phase20_approval()
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            source_objects = boundary.git(ROOT, "rev-parse", "--path-format=absolute", "--git-path", "objects").decode().strip()
            (repo / ".git/objects/info/alternates").write_text(source_objects + "\n")
            before = boundary.tree(repo, phase["parentCommit"])
            current = dict(before)
            for path in phase["reviewedFiles"]:
                dest = repo / path
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(boundary.git(ROOT, "show", boundary.PHASE21_PARENT + ":" + path))
                current[path] = ("100644", boundary.git(repo, "hash-object", "-w", str(dest)).decode().strip())
            mixed = dict(before)
            mixed[replay.PATCH] = current[replay.PATCH]
            with self.assertRaisesRegex(ValueError, "Mixed P20 source/artifact generation in staged"):
                boundary.check_native_transition(repo, current, mixed, [], [], phase, "P20", {})
            boundary.check_native_transition(repo, current, current, [], [], phase, "P20", {})

    def test_exact_native_replacement_and_unsupported_modes(self):
        with tempfile.TemporaryDirectory() as name:
            repo = Path(name)
            boundary.git(repo, "init", "-q")
            def snapshot(content):
                states = {}
                for path in sorted(NATIVE_PATHS):
                    file = repo / path
                    file.parent.mkdir(exist_ok=True, parents=True)
                    file.write_text(f"// {path} {content}\n")
                    states[path] = ("100644", boundary.git(repo, "hash-object", "-w", str(file)).decode().strip())
                return states
            before, after = snapshot("old"), snapshot("current")
            records = {p: {"origin": boundary.blob_state(repo, before[p]),
                           "approved": [boundary.blob_state(repo, before[p]), boundary.blob_state(repo, after[p])]}
                       for p in after}
            self.assertEqual(set(replay.compare(before, after, records, repo, repo)), NATIVE_PATHS)
            for path in NATIVE_PATHS:
                for state in (before[path], ("100755", after[path][1])):
                    with self.subTest(path=path, state=state), self.assertRaises(ValueError):
                        replay.compare(before, {**after, path: state}, records, repo, repo)
            with self.assertRaises(ValueError):
                replay.compare(before, {**after, "extra": next(iter(after.values()))}, records, repo, repo)


if __name__ == "__main__":
    unittest.main()
