"""Exact E2EE security-overlay regressions; all mutations use temporary repos."""
from pathlib import Path
import copy
import hashlib
import unittest
from unittest.mock import patch

import check_boundary as boundary
import test_boundary as historical


EXPECTED_FILES = (
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.toml",
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.lock",
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/Info.plist",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/ios-arm64/libnexus_e2ee_core.a",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/ios-arm64_x86_64-simulator/libnexus_e2ee_core_simulator.a",
)


class SecurityBoundaryTests(unittest.TestCase):
    # Reuse only fixture helpers. Do not inherit/discover the 98 historical tests
    # again; their independent suite must still run unchanged.
    git = historical.BoundaryTests.git
    check = historical.BoundaryTests.check

    def setUp(self):
        historical.BoundaryTests.setUp(self)
        self.original_checkpoint = self.checkpoint
        self.before = {}
        self.after = {}
        for index, name in enumerate(EXPECTED_FILES):
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            self.before[name] = f"original E2EE artifact {index}\n".encode()
            self.after[name] = f"reviewed security artifact {index}\n".encode()
            if name.endswith(".a"):
                self.before[name] += b"\x00\x01binary origin"
                self.after[name] += b"\x00\x02binary replacement"
            path.write_bytes(self.before[name])
        self.neighbour = "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/src/lib.rs"
        path = self.root / self.neighbour
        path.parent.mkdir(parents=True)
        path.write_bytes(b"protected implementation\n")
        self.git("add", ".")
        self.git("commit", "-qm", "security origin fixture")
        self.checkpoint = self.git("rev-parse", "HEAD").strip()
        records = {
            name: {"origin": self.state(self.before[name]),
                   "approved": [self.state(self.before[name]), self.state(self.after[name])]}
            for name in EXPECTED_FILES
        }
        self.security.update(parentCommit=self.checkpoint,
                             parentTree=self.git("rev-parse", "HEAD^{tree}").strip(),
                             reviewedFiles=records)

    @staticmethod
    def state(data, mode="100644"):
        return {"mode": mode, "sha256": hashlib.sha256(data).hexdigest()}

    def restore_fixture(self):
        # self.root belongs exclusively to the TemporaryDirectory from setUp.
        self.git("reset", "--hard", self.security["parentCommit"])

    def test_december_rebuild_requires_one_generation_in_each_git_view(self):
        names = [name for name in EXPECTED_FILES if name.endswith((".lock", "simulator.a"))]
        self.assertEqual(len(names), 2)
        for name in names:
            (self.root / name).write_bytes(self.after[name])
        self.git("add", *names)
        self.git("commit", "-qm", "November libraries")
        previous = self.git("rev-parse", "HEAD").strip()
        updated = {name: b"December reviewed " + self.after[name] for name in names}
        digests = {name: hashlib.sha256(data).hexdigest() for name, data in updated.items()}

        def verify():
            committed = boundary.tree(self.root, "HEAD")
            staged = boundary.tree(self.root, self.git("write-tree").strip())
            return boundary.project_e2ee_update(self.root, committed, staged)

        with patch.object(boundary, "E2EE_DECEMBER_ARTIFACTS", digests), patch.object(
            boundary, "E2EE_DECEMBER_PARENT", previous
        ):
            self.assertEqual(verify(), {})
            (self.root / names[0]).write_bytes(updated[names[0]])
            with self.assertRaisesRegex(ValueError, "Mixed December.*working-tree"):
                verify()
            (self.root / names[1]).write_bytes(updated[names[1]])
            self.assertEqual(set(verify()), set(names))
            self.git("add", names[0])
            with self.assertRaisesRegex(ValueError, "Mixed December.*staged"):
                verify()
            self.git("commit", "-qm", "one mixed artifact")
            self.git("add", names[1])
            with self.assertRaisesRegex(ValueError, "Mixed December.*committed"):
                verify()
            self.git("commit", "-qm", "all rebuilt artifacts")
            self.assertEqual(set(verify()), set(names))
            (self.root / names[0]).write_bytes(b"unreviewed")
            with self.assertRaisesRegex(ValueError, "Unreviewed December E2EE working-tree"):
                verify()

    def test_exact_six_transitions_accept_worktree_index_and_head(self):
        self.check()
        for name in EXPECTED_FILES:
            (self.root / name).write_bytes(self.after[name])
        self.check()
        self.git("add", *EXPECTED_FILES)
        self.check()
        self.git("commit", "-qm", "exact security artifacts")
        result = self.check()
        self.assertEqual(result["reviewedIntegrationPaths"], 6)

    def test_each_layer_can_use_a_different_coherent_generation(self):
        for head_new, index_new, work_new in ((False, False, True), (False, True, False),
                                              (True, False, True), (True, True, False)):
            with self.subTest(head_new=head_new, index_new=index_new, work_new=work_new):
                self.restore_fixture()
                if head_new:
                    for name in EXPECTED_FILES:
                        (self.root / name).write_bytes(self.after[name])
                    self.git("add", *EXPECTED_FILES)
                    self.git("commit", "-qm", "coherent replacement HEAD")
                for name in EXPECTED_FILES:
                    (self.root / name).write_bytes((self.after if index_new else self.before)[name])
                self.git("add", *EXPECTED_FILES)
                for name in EXPECTED_FILES:
                    (self.root / name).write_bytes((self.after if work_new else self.before)[name])
                self.check()

    def test_mixed_source_and_artifact_generations_reject_in_each_layer(self):
        # Every source/manifest/binary is tested as the single new item and as
        # the single stale item. Other Git layers remain internally coherent.
        for name in EXPECTED_FILES:
            for one_new in (True, False):
                for layer in ("working-tree", "staged", "committed"):
                    with self.subTest(name=name, one_new=one_new, layer=layer):
                        self.restore_fixture()
                        for other in EXPECTED_FILES:
                            use_new = (other == name) == one_new
                            (self.root / other).write_bytes((self.after if use_new else self.before)[other])
                        if layer in {"staged", "committed"}:
                            self.git("add", *EXPECTED_FILES)
                        if layer == "committed":
                            self.git("commit", "-qm", "mixed fixture generation")
                        if layer != "working-tree":
                            for other in EXPECTED_FILES:
                                (self.root / other).write_bytes(self.after[other])
                        if layer == "committed":
                            self.git("add", *EXPECTED_FILES)
                        with self.assertRaisesRegex(ValueError,
                                                    "Mixed security source/artifact generation in " + layer):
                            self.check()

    def test_unreviewed_bytes_on_each_file_reject_in_every_git_layer(self):
        for name in EXPECTED_FILES:
            for layer in ("working-tree", "staged", "committed"):
                with self.subTest(name=name, layer=layer):
                    self.restore_fixture()
                    path = self.root / name
                    path.write_bytes(self.after[name] + b"unreviewed delta")
                    if layer in {"staged", "committed"}:
                        self.git("add", name)
                    if layer == "committed":
                        self.git("commit", "-qm", "unreviewed fixture content")
                    if layer != "working-tree":
                        path.write_bytes(self.after[name])
                    if layer == "committed":
                        self.git("add", name)
                    with self.assertRaisesRegex(ValueError, f"Unreviewed security {layer} state"):
                        self.check()

    def test_deletion_rejects_worktree_staged_and_committed_even_when_restored(self):
        name = EXPECTED_FILES[-1]
        for layer in ("working-tree", "staged", "committed"):
            with self.subTest(layer=layer):
                self.restore_fixture()
                path = self.root / name
                path.unlink()
                if layer in {"staged", "committed"}:
                    self.git("add", "-u", name)
                if layer == "committed":
                    self.git("commit", "-qm", "deleted fixture artifact")
                if layer != "working-tree":
                    path.write_bytes(self.after[name])
                if layer == "committed":
                    self.git("add", name)
                with self.assertRaisesRegex(ValueError, f"Unreviewed security {layer} state"):
                    self.check()

    def test_executable_mode_rejects_all_layers_even_with_core_filemode_false(self):
        self.git("config", "core.filemode", "false")
        name = EXPECTED_FILES[0]
        for layer in ("working-tree", "staged", "committed"):
            with self.subTest(layer=layer):
                self.restore_fixture()
                path = self.root / name
                path.chmod(0o755)
                if layer in {"staged", "committed"}:
                    self.git("update-index", "--chmod=+x", name)
                    path.chmod(0o644)
                if layer == "committed":
                    self.git("commit", "-qm", "executable fixture artifact")
                    self.git("update-index", "--chmod=-x", name)
                with self.assertRaisesRegex(ValueError, f"Unreviewed security {layer} state"):
                    self.check()
                path.chmod(0o644)

    def test_symlink_rejects_all_layers_even_when_target_bytes_are_approved(self):
        name = EXPECTED_FILES[1]
        target = self.root / "nexus-migration/same-approved-bytes"
        target.parent.mkdir()
        target.write_bytes(self.after[name])
        for layer in ("working-tree", "staged", "committed"):
            with self.subTest(layer=layer):
                self.restore_fixture()
                path = self.root / name
                path.unlink()
                path.symlink_to(target)
                if layer in {"staged", "committed"}:
                    self.git("add", name)
                if layer == "committed":
                    self.git("commit", "-qm", "symlink fixture artifact")
                if layer != "working-tree":
                    path.unlink()
                    path.write_bytes(self.after[name])
                if layer == "committed":
                    self.git("add", name)
                with self.assertRaisesRegex(ValueError, f"Unreviewed security {layer} state"):
                    self.check()

    def test_each_reviewed_file_still_rejects_hidden_index_flags(self):
        for name in EXPECTED_FILES:
            for flag in ("assume-unchanged", "skip-worktree"):
                with self.subTest(name=name, flag=flag):
                    self.git("update-index", "--" + flag, name)
                    try:
                        (self.root / name).write_bytes(self.after[name])
                        with self.assertRaisesRegex(ValueError, "hidden"):
                            self.check()
                    finally:
                        self.git("update-index", "--no-" + flag, name)
                        self.restore_fixture()

    def test_neighbour_changes_cannot_hide_in_the_same_e2ee_prefix(self):
        for name in (self.neighbour, "LICENSE"):
            for layer in ("working-tree", "staged", "committed"):
                with self.subTest(name=name, layer=layer):
                    self.restore_fixture()
                    path = self.root / name
                    original = path.read_bytes()
                    path.write_bytes(b"unreviewed neighbour\n")
                    if layer in {"staged", "committed"}:
                        self.git("add", name)
                    if layer == "committed":
                        self.git("commit", "-qm", "unreviewed neighbour fixture")
                    if layer != "working-tree":
                        path.write_bytes(original)
                    if layer == "committed":
                        self.git("add", name)
                    with self.assertRaisesRegex(ValueError, f"Protected {layer} paths changed"):
                        self.check()

    def test_new_neighbour_and_renamed_artifact_are_not_prefix_exceptions(self):
        new = self.root / "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/extra.a"
        new.write_bytes(b"unreviewed neighbour")
        with self.assertRaisesRegex(ValueError, "outside migration"):
            self.check()
        new.unlink()
        self.git("mv", EXPECTED_FILES[-1], str(new.relative_to(self.root)))
        with self.assertRaisesRegex(ValueError, "Protected staged paths changed"):
            self.check()

    def test_parent_tree_and_each_origin_are_verified_against_git(self):
        original_tree = self.security["parentTree"]
        self.security["parentTree"] = "0" * 40
        with self.assertRaisesRegex(ValueError, "Security checkpoint"):
            self.check()
        self.security["parentTree"] = original_tree
        for name in EXPECTED_FILES:
            record = self.security["reviewedFiles"][name]
            with self.subTest(name=name):
                record["origin"] = self.state(self.after[name])
                try:
                    with self.assertRaisesRegex(ValueError, "Security origin"):
                        self.check()
                finally:
                    record["origin"] = self.state(self.before[name])

    def test_parent_without_original_files_cannot_supply_a_fake_origin(self):
        self.security.update(parentCommit=self.original_checkpoint,
                             parentTree=self.git("rev-parse", self.original_checkpoint + "^{tree}").strip())
        with self.assertRaisesRegex(ValueError, "Security origin"):
            self.check()

    def test_security_overlay_keeps_the_latest_native_phase_frozen(self):
        name = "app/source.swift"
        path = self.root / name
        old = path.read_bytes()
        new = b"reviewed P16 accessibility implementation\n"
        self.phase16.update(parentCommit=self.checkpoint,
                            parentTree=self.security["parentTree"],
                            reviewedFiles={name: {"origin": self.state(old),
                                                  "approved": [self.state(old), self.state(new)]}})
        path.write_bytes(new)
        self.git("add", name)
        self.git("commit", "-qm", "P16 state before security overlay")
        self.security.update(parentCommit=self.git("rev-parse", "HEAD").strip(),
                             parentTree=self.git("rev-parse", "HEAD^{tree}").strip())
        for artifact in EXPECTED_FILES:
            (self.root / artifact).write_bytes(self.after[artifact])
        self.check()
        # This content was approved historically by P16. The later security
        # parent must freeze it, rather than widening all earlier approvals.
        path.write_bytes(old)
        with self.assertRaisesRegex(ValueError, "Security protected working-tree"):
            self.check()

    def test_literal_approval_has_six_paths_and_preserves_dependency_and_native_pins(self):
        approved = self.real_security_approval()
        self.assertEqual(set(approved["reviewedFiles"]), set(EXPECTED_FILES))
        self.assertEqual(set(boundary.SECURITY_20261109_FILES), set(EXPECTED_FILES))
        self.assertEqual(approved["previousNativeApprovalSHA256"], boundary.PHASE16_SHA256)
        self.assertEqual(approved["independentCoreDependencyApprovalSHA256"], boundary.PHASE4_DEPENDENCIES_SHA256)
        boundary.validate_security_20261109_approval(approved)

    def test_schema_and_authority_fields_reject_changes_and_boolean_coercion(self):
        approved = self.real_security_approval()
        changes = [
            ("schemaVersion", True), ("schemaVersion", 1.0), ("schemaVersion", "1"),
            ("schemaVersion", 2), ("parentCommit", None), ("parentTree", "0" * 40),
            ("previousNativeApprovalSHA256", "0" * 64),
            ("independentCoreDependencyApprovalSHA256", "0" * 64),
            ("nativePatchSHA256", "0" * 64), ("advisory", "another-advisory"),
            ("dependency", "another-package"), ("fromVersion", "0.9.0"), ("toVersion", "*"),
            ("runtimePolicyUnchanged", False), ("runtimePolicyUnchanged", 1),
            ("serverActivation", True), ("serverActivation", 0),
            ("reviewedFiles", []), ("reviewedFiles", None), ("extra", True),
        ]
        for key, value in changes:
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                boundary.validate_security_20261109_approval({**approved, key: value})
        for key in approved:
            altered = copy.deepcopy(approved)
            del altered[key]
            with self.subTest(missing=key), self.assertRaises(ValueError):
                boundary.validate_security_20261109_approval(altered)
        for value in (None, [], "approval", 1):
            with self.subTest(top_level=value), self.assertRaises(ValueError):
                boundary.validate_security_20261109_approval(value)

    def test_path_list_cannot_expand_omit_alias_or_traverse(self):
        approved = self.real_security_approval()
        original = EXPECTED_FILES[0]
        for replacement in ("nexus-chat-swift/**", self.neighbour,
                            original.upper(), "../" + original, "/" + original):
            altered = copy.deepcopy(approved)
            altered["reviewedFiles"][replacement] = altered["reviewedFiles"].pop(original)
            with self.subTest(replacement=replacement), self.assertRaises(ValueError):
                boundary.validate_security_20261109_approval(altered)
        for mutation in ("add", "omit"):
            altered = copy.deepcopy(approved)
            if mutation == "add":
                altered["reviewedFiles"][self.neighbour] = copy.deepcopy(altered["reviewedFiles"][original])
            else:
                del altered["reviewedFiles"][original]
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                boundary.validate_security_20261109_approval(altered)

    def test_record_shapes_modes_hashes_and_third_states_are_rejected(self):
        approved = self.real_security_approval()
        name = EXPECTED_FILES[0]
        origin = approved["reviewedFiles"][name]["origin"]
        replacement = approved["reviewedFiles"][name]["approved"][1]
        records = [None, [], {"origin": origin},
                   {"origin": None, "approved": [None, replacement]},
                   {"origin": origin, "approved": [origin, origin]},
                   {"origin": origin, "approved": [replacement, origin]},
                   {"origin": origin, "approved": (origin, replacement)},
                   {"origin": origin, "approved": [origin, replacement, None]},
                   {"origin": origin, "approved": [origin, replacement], "extra": True}]
        for mode in ("100755", "120000", "160000", 100644):
            records.append({"origin": origin, "approved": [origin, {**replacement, "mode": mode}]})
        for digest in ("0" * 63, "G" * 64, replacement["sha256"].upper(), 1, None):
            records.append({"origin": origin, "approved": [origin, {**replacement, "sha256": digest}]})
        for record in records:
            altered = copy.deepcopy(approved)
            altered["reviewedFiles"][name] = record
            with self.subTest(record=record), self.assertRaises(ValueError):
                boundary.validate_security_20261109_approval(altered)

    def test_raw_approval_pin_rejects_extra_bytes_and_symlink_without_touching_real_file(self):
        original = Path(boundary.__file__).resolve().with_name("security-20261109-approval.json").read_bytes()
        directory = self.root / "private-approval-copy"
        directory.mkdir()
        approval = directory / "security-20261109-approval.json"
        approval.write_bytes(original)
        with patch.object(boundary, "__file__", str(directory / "check_boundary.py")):
            self.real_security_approval()
            approval.write_bytes(original + b"\n")
            with self.assertRaisesRegex(ValueError, "Security approval changed"):
                self.real_security_approval()
            target = directory / "same-reviewed-bytes.json"
            target.write_bytes(original)
            approval.unlink()
            approval.symlink_to(target)
            with self.assertRaisesRegex(ValueError, "Security approval changed"):
                self.real_security_approval()


if __name__ == "__main__":
    unittest.main()
