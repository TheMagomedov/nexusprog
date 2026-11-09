"""P17 exact-scope regressions; every mutation is in an owned temporary repo."""
from pathlib import Path
import copy
import hashlib
import unittest
from unittest.mock import patch

import check_boundary as boundary
import check_native_phase17 as native
import test_boundary as historical
from test_security_boundary import EXPECTED_FILES as SECURITY_FILES


ROOT_FILES = (
    "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
    ".github/workflows/native-source-ci.yml",
)
NATIVE_FILES = (
    "submodules/TelegramUI/Components/NavigationBarImpl/Sources/NavigationBarImpl.swift",
    "submodules/TelegramUI/Components/NavigationBarImpl/Sources/NavigationButtonNode.swift",
    "submodules/MediaPickerUI/Sources/MediaPickerScreen.swift",
    "submodules/LegacyComponents/Sources/TGMediaPickerGalleryInterfaceView.m",
    "submodules/MediaPickerUI/Sources/MediaPickerPhotoToolbarView.swift",
)


class Phase17BoundaryTests(unittest.TestCase):
    # Compose helpers only: do not rediscover the historical/security tests.
    git = historical.BoundaryTests.git
    check = historical.BoundaryTests.check

    def setUp(self):
        historical.BoundaryTests.setUp(self)
        self.original_checkpoint = self.checkpoint
        self.before = {name: f"P16 root artifact {index}\n".encode()
                       for index, name in enumerate(ROOT_FILES)}
        self.after = {name: f"P17 root artifact {index}\n".encode()
                      for index, name in enumerate(ROOT_FILES)}
        self.write_generation(self.before)
        self.git("add", *ROOT_FILES)
        self.git("commit", "-qm", "P17 origin fixture")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        self.phase17.update(parentCommit=self.checkpoint,
                            parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                            reviewedFiles=self.records(self.before, self.after))

    @staticmethod
    def state(data):
        return {"mode": "100644", "sha256": hashlib.sha256(data).hexdigest()}

    @classmethod
    def records(cls, before, after):
        return {name: {"origin": cls.state(data),
                       "approved": [cls.state(data), cls.state(after[name])]}
                for name, data in before.items()}

    def write_generation(self, files):
        for name, data in files.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)

    def restore_fixture(self):
        self.git("reset", "--hard", self.phase17["parentCommit"])

    def isolate_layer(self, names, layer, restored):
        if layer in {"staged", "committed"}:
            self.git("add", "--", *names)
        if layer == "committed":
            self.git("commit", "-qm", "adversarial fixture state")
        if layer != "working-tree":
            self.write_generation(restored)
        if layer == "committed":
            self.git("add", "--", *names)

    def test_exact_pair_accepts_worktree_index_and_head(self):
        self.check()
        self.write_generation(self.after)
        self.check()
        self.git("add", *ROOT_FILES)
        self.check()
        self.git("commit", "-qm", "reviewed P17 pair")
        self.assertEqual(self.check()["reviewedIntegrationPaths"], 2)

    def test_each_layer_can_have_a_distinct_coherent_generation(self):
        for head_new, index_new, work_new in ((False, False, True), (False, True, False),
                                              (True, False, True), (True, True, False)):
            with self.subTest(head=head_new, index=index_new, work=work_new):
                self.restore_fixture()
                if head_new:
                    self.write_generation(self.after)
                    self.git("add", *ROOT_FILES)
                    self.git("commit", "-qm", "reviewed P17 HEAD")
                self.write_generation(self.after if index_new else self.before)
                self.git("add", *ROOT_FILES)
                self.write_generation(self.after if work_new else self.before)
                self.check()

    def test_mixed_patch_and_workflow_rejects_every_layer(self):
        for changed in ROOT_FILES:
            for layer in ("working-tree", "staged", "committed"):
                with self.subTest(changed=changed, layer=layer):
                    self.restore_fixture()
                    self.write_generation({changed: self.after[changed]})
                    self.isolate_layer(ROOT_FILES, layer, self.after)
                    with self.assertRaisesRegex(ValueError, "Mixed P17 source/artifact generation in " + layer):
                        self.check()

    def test_unreviewed_bytes_and_deletion_reject_each_layer(self):
        for name in ROOT_FILES:
            for delete in (False, True):
                for layer in ("working-tree", "staged", "committed"):
                    with self.subTest(name=name, delete=delete, layer=layer):
                        self.restore_fixture()
                        path = self.root / name
                        if delete:
                            path.unlink()
                        else:
                            path.write_bytes(self.after[name] + b"unreviewed mutation\n")
                        self.isolate_layer(ROOT_FILES, layer, self.after)
                        with self.assertRaisesRegex(ValueError, "Unreviewed P17 " + layer + " state"):
                            self.check()

    def test_modes_reject_each_layer_even_when_git_ignores_filemode(self):
        self.git("config", "core.filemode", "false")
        for name in ROOT_FILES:
            for layer in ("working-tree", "staged", "committed"):
                with self.subTest(name=name, layer=layer):
                    self.restore_fixture()
                    path = self.root / name
                    path.chmod(0o755)
                    if layer != "working-tree":
                        self.git("update-index", "--chmod=+x", name)
                        path.chmod(0o644)
                    if layer == "committed":
                        self.git("commit", "-qm", "unreviewed executable fixture")
                        self.git("update-index", "--chmod=-x", name)
                    try:
                        with self.assertRaisesRegex(ValueError, "Unreviewed P17 " + layer + " state"):
                            self.check()
                    finally:
                        path.chmod(0o644)

    def test_symlinks_reject_even_when_target_bytes_match(self):
        target = self.root / "nexus-migration/approved-fixture-bytes"
        target.parent.mkdir()
        for name in ROOT_FILES:
            for layer in ("working-tree", "staged", "committed"):
                with self.subTest(name=name, layer=layer):
                    self.restore_fixture()
                    target.write_bytes(self.before[name])
                    path = self.root / name
                    path.unlink()
                    path.symlink_to(target)
                    if layer != "working-tree":
                        self.git("add", name)
                    if layer == "committed":
                        self.git("commit", "-qm", "unreviewed symlink fixture")
                    if layer != "working-tree":
                        path.unlink()
                        path.write_bytes(self.before[name])
                    if layer == "committed":
                        self.git("add", name)
                    with self.assertRaisesRegex(ValueError, "Unreviewed P17 " + layer + " state"):
                        self.check()

    def test_reviewed_paths_cannot_be_hidden_from_git(self):
        for name in ROOT_FILES:
            for flag in ("assume-unchanged", "skip-worktree"):
                with self.subTest(name=name, flag=flag):
                    self.git("update-index", "--" + flag, name)
                    try:
                        with self.assertRaisesRegex(ValueError, "hidden"):
                            self.check()
                    finally:
                        self.git("update-index", "--no-" + flag, name)

    def test_adjacent_root_path_is_not_a_prefix_exception(self):
        for name in (".github/workflows/unreviewed.yml", "telegram-integration/patches/extra.patch"):
            path = self.root / name
            path.write_bytes(b"unreviewed neighbour\n")
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "outside migration"):
                self.check()
            path.unlink()
        self.git("mv", ROOT_FILES[0], "telegram-integration/patches/renamed.patch")
        with self.assertRaisesRegex(ValueError, "Protected staged paths changed"):
            self.check()

    def test_parent_tree_and_origin_are_checked_against_git(self):
        original_tree = self.phase17["parentTree"]
        self.phase17["parentTree"] = "0" * 40
        with self.assertRaisesRegex(ValueError, "P17 checkpoint"):
            self.check()
        self.phase17["parentTree"] = original_tree
        for name in ROOT_FILES:
            record = self.phase17["reviewedFiles"][name]
            record["origin"] = self.state(self.after[name])
            try:
                with self.subTest(name=name), self.assertRaisesRegex(ValueError, "P17 origin"):
                    self.check()
            finally:
                record["origin"] = self.state(self.before[name])
        self.phase17.update(parentCommit=self.original_checkpoint,
                            parentTree=self.git("rev-parse", self.original_checkpoint + "^{tree}").strip())
        with self.assertRaisesRegex(ValueError, "P17 origin"):
            self.check()

    def test_latest_security_generation_cannot_revert_in_any_layer(self):
        old = {name: f"security before {index}\n".encode() for index, name in enumerate(SECURITY_FILES)}
        new = {name: f"security after {index}\n".encode() for index, name in enumerate(SECURITY_FILES)}
        self.write_generation(old)
        self.git("add", *SECURITY_FILES)
        self.git("commit", "-qm", "security before fixture")
        self.security.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                             parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                             reviewedFiles=self.records(old, new))
        self.write_generation(new)
        self.git("add", *SECURITY_FILES)
        self.git("commit", "-qm", "security current fixture")
        self.phase17.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                            parentTree=self.git("rev-parse", "HEAD^{tree}").strip())
        self.write_generation(self.after)
        self.check()
        # Earlier security approval allows either coherent generation. P17 must
        # freeze the patched generation even behind staged/worktree restoration.
        for layer in ("working-tree", "staged", "committed"):
            with self.subTest(layer=layer):
                self.restore_fixture()
                self.write_generation(old)
                self.isolate_layer(SECURITY_FILES, layer, new)
                with self.assertRaisesRegex(ValueError, "P17 protected " + layer + " paths changed"):
                    self.check()

    def test_historical_origin_is_not_replaced_by_latest_approval(self):
        middle = {name: self.before[name] + b"P16 reviewed correction\n" for name in ROOT_FILES}
        self.phase16.update(parentCommit=self.checkpoint,
                            parentTree=self.phase17["parentTree"],
                            reviewedFiles=self.records(self.before, middle))
        self.write_generation(middle)
        self.git("add", *ROOT_FILES)
        self.git("commit", "-qm", "P16 reviewed fixture")
        self.phase17.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                            parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                            reviewedFiles=self.records(middle, self.after))
        self.write_generation(self.after)
        self.check()
        self.write_generation(self.before)
        with self.assertRaisesRegex(ValueError, "Unreviewed P17 working-tree state"):
            self.check()
        self.write_generation(self.after)
        name = ROOT_FILES[0]
        self.phase16["reviewedFiles"][name]["origin"] = self.state(middle[name])
        with self.assertRaisesRegex(ValueError, "P16 origin differs"):
            self.check()

    def test_literal_scope_is_exact_and_keeps_native_security_and_dependency_pins(self):
        approved = self.real_phase17_approval()
        self.assertEqual(set(approved["reviewedFiles"]), set(ROOT_FILES))
        self.assertEqual(set(approved["nativeReviewedFiles"]), set(NATIVE_FILES))
        self.assertEqual(approved["previousApprovalSHA256"], boundary.PHASE16_SHA256)
        self.assertEqual(approved["previousSecurityApprovalSHA256"], boundary.SECURITY_20261109_SHA256)
        self.assertEqual(approved["dependencyApprovalSHA256"], boundary.PHASE4_DEPENDENCIES_SHA256)
        boundary.validate_phase17_approval(approved)

    def test_schema_cannot_enable_server_auth_queue_ffi_or_change_history(self):
        approved = self.real_phase17_approval()
        changes = [
            ("schemaVersion", True), ("schemaVersion", 1.0), ("schemaVersion", "1"),
            ("parentCommit", None), ("parentTree", "0" * 40),
            ("previousApprovalSHA256", "0" * 64), ("previousSecurityApprovalSHA256", "0" * 64),
            ("dependencyApprovalSHA256", "0" * 64), ("nativeBaselinePatchSHA256", "0" * 64),
            ("runtimeAuthority", "rust-auth-and-queue"), ("serverActivation", True),
            ("serverActivation", 0), ("ffiSourceModules", ["auth"]),
            ("reviewedFiles", None), ("nativeReviewedFiles", []),
            ("scope", " "), ("extra", True),
        ]
        for key, value in changes:
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                boundary.validate_phase17_approval({**approved, key: value})
        for key in approved:
            altered = copy.deepcopy(approved)
            del altered[key]
            with self.subTest(missing=key), self.assertRaises(ValueError):
                boundary.validate_phase17_approval(altered)
        for value in (None, [], "approval", 1):
            with self.subTest(value=value), self.assertRaises(ValueError):
                boundary.validate_phase17_approval(value)

    def test_both_path_sets_reject_extra_omitted_alias_traversal_and_prefix(self):
        approved = self.real_phase17_approval()
        for field in ("reviewedFiles", "nativeReviewedFiles"):
            first = next(iter(approved[field]))
            for replacement in ("submodules/**", "submodules/Postbox/Sources/Auth.swift",
                                first.upper(), "../" + first, "/" + first):
                altered = copy.deepcopy(approved)
                altered[field][replacement] = altered[field].pop(first)
                with self.subTest(field=field, replacement=replacement), self.assertRaises(ValueError):
                    boundary.validate_phase17_approval(altered)
            for add in (False, True):
                altered = copy.deepcopy(approved)
                if add:
                    altered[field][first + ".extra"] = copy.deepcopy(altered[field][first])
                else:
                    del altered[field][first]
                with self.subTest(field=field, add=add), self.assertRaises(ValueError):
                    boundary.validate_phase17_approval(altered)

    def test_both_record_sets_reject_mode_deletion_third_state_and_bad_hash(self):
        approved = self.real_phase17_approval()
        for field in ("reviewedFiles", "nativeReviewedFiles"):
            name = next(iter(approved[field]))
            origin, replacement = approved[field][name]["approved"]
            bad_records = [None, [], {"origin": origin},
                           {"origin": None, "approved": [None, replacement]},
                           {"origin": origin, "approved": [origin, origin]},
                           {"origin": origin, "approved": [replacement, origin]},
                           {"origin": origin, "approved": [origin, replacement, None]}]
            for mode in ("100755", "120000", "160000", 100644):
                bad_records.append({"origin": origin, "approved": [origin, {**replacement, "mode": mode}]})
            for digest in (None, 1, "G" * 64, "0" * 63, replacement["sha256"].upper()):
                bad_records.append({"origin": origin, "approved": [origin, {**replacement, "sha256": digest}]})
            for record in bad_records:
                altered = copy.deepcopy(approved)
                altered[field][name] = record
                with self.subTest(field=field, record=record), self.assertRaises(ValueError):
                    boundary.validate_phase17_approval(altered)

    def test_approval_raw_hash_and_symlink_are_checked(self):
        original = Path(boundary.__file__).resolve().with_name("phase17-approval.json").read_bytes()
        directory = self.root / "private-approval-copy"
        directory.mkdir()
        target = directory / "phase17-approval.json"
        target.write_bytes(original)
        with patch.object(boundary, "__file__", str(directory / "check_boundary.py")):
            self.real_phase17_approval()
            target.write_bytes(original + b"\n")
            with self.assertRaisesRegex(ValueError, "P17 approval changed"):
                self.real_phase17_approval()
            same = directory / "approved-bytes.json"
            same.write_bytes(original)
            target.unlink()
            target.symlink_to(same)
            with self.assertRaisesRegex(ValueError, "P17 approval changed"):
                self.real_phase17_approval()

    def native_fixture(self):
        old = {name: f"// native before {index}\n".encode() for index, name in enumerate(NATIVE_FILES)}
        new = {name: f"// native after {index}\n".encode() for index, name in enumerate(NATIVE_FILES)}
        self.write_generation(old)
        self.git("add", *NATIVE_FILES)
        self.git("commit", "-qm", "native origin fixture")
        before = boundary.tree(self.root, "HEAD")
        self.write_generation(new)
        self.git("add", *NATIVE_FILES)
        self.git("commit", "-qm", "native replacement fixture")
        return before, boundary.tree(self.root, "HEAD"), self.records(old, new)

    def test_native_comparator_requires_all_five_exact_replacements(self):
        before, after, records = self.native_fixture()
        self.assertEqual(set(native.compare(before, after, records, self.root, self.root)), set(NATIVE_FILES))
        for name in NATIVE_FILES:
            for state in (before[name], None):
                altered = dict(after)
                if state is None:
                    del altered[name]
                else:
                    altered[name] = state
                with self.subTest(name=name, state=state), self.assertRaisesRegex(ValueError, "Unreviewed native P17 content"):
                    native.compare(before, altered, records, self.root, self.root)

    def test_native_comparator_rejects_extra_path_modes_and_wrong_origin(self):
        before, after, records = self.native_fixture()
        extra = dict(after)
        extra["submodules/Postbox/Sources/Auth.swift"] = next(iter(after.values()))
        with self.assertRaisesRegex(ValueError, "Unreviewed P17 native changes"):
            native.compare(before, extra, records, self.root, self.root)
        for name in NATIVE_FILES:
            for mode in ("100755", "120000"):
                altered = dict(after)
                altered[name] = (mode, after[name][1])
                with self.subTest(name=name, mode=mode), self.assertRaisesRegex(ValueError, "Unreviewed native P17 content"):
                    native.compare(before, altered, records, self.root, self.root)
            altered = dict(before)
            altered[name] = after[name]
            with self.subTest(origin=name), self.assertRaisesRegex(ValueError, "Native P16 origin changed"):
                native.compare(altered, after, records, self.root, self.root)


if __name__ == "__main__":
    unittest.main()
