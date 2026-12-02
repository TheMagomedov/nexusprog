"""Extract real digest-pinned additions using a minimal root, never modify source."""
from pathlib import Path
import copy
import hashlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import check_boundary
import native_journal_sources as sources


class NativeJournalSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.repository = Path(__file__).resolve().parents[1]
        cls.patch_bytes = (cls.repository / sources.PATCH).read_bytes()
        cls.approval = check_boundary.phase32_approval()
        cls.records = (check_boundary.phase7_approval()["nativeReviewedFiles"] |
                       check_boundary.phase8_approval()["nativeReviewedFiles"] | check_boundary.phase9_approval()["nativeReviewedFiles"] | check_boundary.phase10_approval()["nativeReviewedFiles"] | check_boundary.phase11_approval()["nativeReviewedFiles"] | check_boundary.phase12_approval()["nativeReviewedFiles"] | check_boundary.phase13_approval()["nativeReviewedFiles"] | check_boundary.phase14_approval()["nativeReviewedFiles"] | check_boundary.phase15_approval()["nativeReviewedFiles"] | check_boundary.phase16_approval()["nativeReviewedFiles"] | check_boundary.phase17_approval()["nativeReviewedFiles"] | check_boundary.phase18_approval()["nativeReviewedFiles"] | check_boundary.phase19_approval()["nativeReviewedFiles"] | check_boundary.phase20_approval()["nativeReviewedFiles"] | check_boundary.phase21_approval()["nativeReviewedFiles"] | check_boundary.phase22_approval()["nativeReviewedFiles"] | check_boundary.phase23_approval()["nativeReviewedFiles"] | check_boundary.phase25_approval()["nativeReviewedFiles"] | check_boundary.phase25_accessibility_approval()["nativeReviewedFiles"] | check_boundary.phase26_approval()["nativeReviewedFiles"] | check_boundary.phase27_approval()["nativeReviewedFiles"] | check_boundary.phase28_approval()["nativeReviewedFiles"] | check_boundary.phase29_approval()["nativeReviewedFiles"] | check_boundary.phase30_approval()["nativeReviewedFiles"] | check_boundary.phase31_approval()["nativeReviewedFiles"] | cls.approval["nativeReviewedFiles"])
        cls.expected = {}
        for name in (sources.JOURNAL, sources.TRANSPORT, sources.MIRROR, sources.AUTHORITY,
                     sources.HISTORY_JOURNAL, sources.HISTORY_TRANSPORT, sources.HISTORY_MIRROR,
                     sources.OUTBOX_TRANSPORT, sources.PRODUCER_TRANSPORT, sources.PRODUCER_RECEIPTS,
                     sources.PRODUCER_MODELS, sources.PRODUCER_PREPARATION):
            # Hashes come from the pinned approval; extraction is independent of
            # whether this developer's native checkout is initialized.
            cls.expected[name] = cls.records[name]["approved"][-1]

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="nexus-source-extraction-test-")
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        self.root = self.directory / "root"
        self.patch_path = self.root / sources.PATCH
        self.patch_path.parent.mkdir(parents=True)
        self.patch_path.write_bytes(self.patch_bytes)
        self.output = self.directory / "output"
        self.output.mkdir()

    def native_file(self, name, body):
        path = self.root / "telegram-ios" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(body)
        return path

    def test_reviewed_sources_extract_without_native_checkout_and_no_other_patch_paths(self):
        self.assertFalse((self.root / "telegram-ios").exists())
        journal, transport = sources.materialize(self.root, self.output)
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, {sources.JOURNAL, sources.TRANSPORT})
        self.assertEqual((journal, transport), (self.output / sources.JOURNAL, self.output / sources.TRANSPORT))
        for name in actual:
            self.assertEqual(check_boundary.working_state(self.output / name), self.expected[name])

    def assert_source_lineage(self, name, record, first_change):
        # An unchanged path keeps its bytes. Each later replacement must begin
        # at the previous reviewed bytes, including changes outside the latest phase.
        labels = [str(n) for n in (*range(first_change, 24), 25)] + ["25_accessibility", "26", "27", "28"]
        for number in labels:
            transition = getattr(check_boundary, f"phase{number}_approval")()["nativeReviewedFiles"]
            if name in transition:
                next_record = transition[name]
                self.assertEqual(next_record["origin"], record["approved"][-1], (number, name))
                record = next_record
        self.assertEqual(self.records[name], record, name)

    def test_phase14_preserves_p13_source_identities_and_rejects_previous_patch(self):
        current = check_boundary.phase14_approval()
        previous = check_boundary.phase13_approval()
        self.assertEqual(current["previousApprovalSHA256"], check_boundary.PHASE13_SHA256)
        self.assertEqual(set(current["nativeReviewedFiles"]), {"submodules/Postbox/Sources/Postbox.swift"})
        for name, record in previous["nativeReviewedFiles"].items():
            self.assert_source_lineage(name, record, 14)
        old_patch = subprocess.check_output(["git", "show",
            current["parentCommit"] + ":" + sources.PATCH], cwd=self.repository)
        self.assertEqual(hashlib.sha256(old_patch).hexdigest(), current["nativeBaselinePatchSHA256"])
        self.patch_path.write_bytes(old_patch)
        with self.assertRaisesRegex(ValueError, "Native patch is not reviewed"):
            sources.materialize_producer(self.root, self.output)

    def test_phase15_preserves_p14_source_identities_and_rejects_previous_patch(self):
        current = check_boundary.phase15_approval()
        previous = check_boundary.phase14_approval()
        self.assertEqual(current["previousApprovalSHA256"], check_boundary.PHASE14_SHA256)
        self.assertEqual(set(current["nativeReviewedFiles"]), {"NexusBridge/source-manifest.json"})
        for name, record in previous["nativeReviewedFiles"].items():
            self.assert_source_lineage(name, record, 15)
        for name, record in check_boundary.phase13_approval()["nativeReviewedFiles"].items():
            self.assert_source_lineage(name, record, 14)
        old_patch = subprocess.check_output(["git", "show",
            current["parentCommit"] + ":" + sources.PATCH], cwd=self.repository)
        self.assertEqual(hashlib.sha256(old_patch).hexdigest(), current["nativeBaselinePatchSHA256"])
        self.patch_path.write_bytes(old_patch)
        with self.assertRaisesRegex(ValueError, "Native patch is not reviewed"):
            sources.materialize_producer(self.root, self.output)

    def test_phase16_preserves_producer_and_auth_sources_and_rejects_previous_patch(self):
        current = check_boundary.phase16_approval()
        previous = check_boundary.phase15_approval()
        self.assertEqual(current["previousApprovalSHA256"], check_boundary.PHASE15_SHA256)
        self.assertEqual(set(current["nativeReviewedFiles"]), {
            "submodules/CallListUI/Sources/CallListControllerNode.swift",
            "submodules/TelegramUI/Sources/ChatController.swift",
            "submodules/MediaPickerUI/Sources/MediaPickerPhotoToolbarView.swift",
            "submodules/TelegramUI/Components/GlassBarButtonComponent/Sources/GlassBarButtonComponent.swift",
        })
        prior = (check_boundary.phase13_approval()["nativeReviewedFiles"] |
                 check_boundary.phase14_approval()["nativeReviewedFiles"] | previous["nativeReviewedFiles"])
        later = [check_boundary.phase17_approval(), check_boundary.phase18_approval(),
                 check_boundary.phase19_approval(), check_boundary.phase20_approval(), check_boundary.phase21_approval(), check_boundary.phase22_approval(), check_boundary.phase23_approval(), check_boundary.phase25_approval(), check_boundary.phase25_accessibility_approval(), check_boundary.phase26_approval(), check_boundary.phase27_approval(), check_boundary.phase28_approval(), check_boundary.phase29_approval(), check_boundary.phase30_approval(), check_boundary.phase31_approval(), self.approval]
        for name, record in prior.items():
            expected = record["approved"][-1]
            for phase in [current, *later]:
                if change := phase["nativeReviewedFiles"].get(name):
                    self.assertEqual(change["origin"], expected, name)
                    expected = change["approved"][-1]
            self.assertEqual(self.records[name]["approved"][-1], expected, name)
        old_patch = subprocess.check_output(["git", "show",
            current["parentCommit"] + ":" + sources.PATCH], cwd=self.repository)
        self.assertEqual(hashlib.sha256(old_patch).hexdigest(), current["nativeBaselinePatchSHA256"])
        self.patch_path.write_bytes(old_patch)
        with self.assertRaisesRegex(ValueError, "Native patch is not reviewed"):
            sources.materialize_producer(self.root, self.output)

    def test_native_checkout_mismatch_rejected_without_overwriting_actual_bytes(self):
        path = self.native_file(sources.JOURNAL, b"local unreviewed source\n")
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize(self.root, self.output)
        self.assertEqual(path.read_bytes(), b"local unreviewed source\n")

    def test_history_sources_extract_without_native_checkout_or_retained_tables(self):
        self.assertFalse((self.root / "telegram-ios").exists())
        paths = sources.materialize_history(self.root, self.output, include_mirror=True)
        names = (sources.HISTORY_JOURNAL, sources.HISTORY_TRANSPORT, sources.HISTORY_MIRROR)
        self.assertEqual(paths, tuple(self.output / name for name in names))
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, set(names))
        for name in names:
            self.assertEqual(check_boundary.working_state(self.output / name), self.expected[name])
        self.assertFalse((self.output / sources.HISTORY_SQLITE).exists())

    def test_outbox_transport_extracts_without_native_checkout_or_native_sender(self):
        self.assertFalse((self.root / "telegram-ios").exists())
        paths = sources.materialize_outbox(self.root, self.output)
        self.assertEqual(paths, (self.output / sources.OUTBOX_TRANSPORT,))
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, {sources.OUTBOX_TRANSPORT})
        self.assertEqual(check_boundary.working_state(paths[0]), self.expected[sources.OUTBOX_TRANSPORT])

    def test_outbox_transport_rejects_checkout_mismatch_and_predecessor_state(self):
        (transport,) = sources.materialize_outbox(self.root, self.output)
        wrong = self.native_file(sources.OUTBOX_TRANSPORT, transport.read_bytes() + b"\n// unreviewed\n")
        shutil.rmtree(self.output)
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize_outbox(self.root, self.output)
        self.assertTrue(wrong.read_bytes().endswith(b"// unreviewed\n"))
        wrong.unlink()
        shutil.rmtree(self.output)
        self.output.mkdir()
        altered = copy.deepcopy(check_boundary.phase13_approval())
        original = self.records[sources.OUTBOX_TRANSPORT]["approved"][-1]
        altered["nativeReviewedFiles"][sources.OUTBOX_TRANSPORT]["approved"] = [
            original, {"mode": "100644", "sha256": "0" * 64}]
        with patch.object(check_boundary, "phase13_approval", return_value=altered):
            with self.assertRaisesRegex(ValueError, "Extracted native source differs"):
                sources.materialize_outbox(self.root, self.output)

    def test_producer_transport_extracts_without_native_checkout_or_native_sender(self):
        self.assertFalse((self.root / "telegram-ios").exists())
        paths = sources.materialize_producer(self.root, self.output)
        self.assertEqual(paths, (self.output / sources.PRODUCER_TRANSPORT,))
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, {sources.PRODUCER_TRANSPORT})
        self.assertEqual(check_boundary.working_state(paths[0]), self.expected[sources.PRODUCER_TRANSPORT])

    def test_producer_transport_rejects_checkout_mismatch_and_predecessor_state(self):
        (transport,) = sources.materialize_producer(self.root, self.output)
        wrong = self.native_file(sources.PRODUCER_TRANSPORT, transport.read_bytes() + b"\n// unreviewed\n")
        shutil.rmtree(self.output)
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize_producer(self.root, self.output)
        self.assertTrue(wrong.read_bytes().endswith(b"// unreviewed\n"))
        wrong.unlink()
        shutil.rmtree(self.output)
        self.output.mkdir()
        altered = copy.deepcopy(check_boundary.phase32_approval())
        original = self.records[sources.PRODUCER_TRANSPORT]["approved"][-1]
        altered["nativeReviewedFiles"][sources.PRODUCER_TRANSPORT] = {
            "origin": original, "approved": [original, {"mode": "100644", "sha256": "0" * 64}]}
        with patch.object(check_boundary, "phase32_approval", return_value=altered):
            with self.assertRaisesRegex(ValueError, "Extracted native source differs"):
                sources.materialize_producer(self.root, self.output)

    def test_producer_receipts_extracts_without_native_checkout_or_native_sender(self):
        self.assertFalse((self.root / "telegram-ios").exists())
        paths = sources.materialize_producer_receipts(self.root, self.output)
        self.assertEqual(paths, (self.output / sources.PRODUCER_RECEIPTS,))
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, {sources.PRODUCER_RECEIPTS})
        self.assertEqual(check_boundary.working_state(paths[0]), self.expected[sources.PRODUCER_RECEIPTS])

    def test_producer_receipts_rejects_checkout_mismatch_and_predecessor_state(self):
        (transport,) = sources.materialize_producer_receipts(self.root, self.output)
        wrong = self.native_file(sources.PRODUCER_RECEIPTS, transport.read_bytes() + b"\n// unreviewed\n")
        shutil.rmtree(self.output)
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize_producer_receipts(self.root, self.output)
        self.assertTrue(wrong.read_bytes().endswith(b"// unreviewed\n"))
        wrong.unlink()
        shutil.rmtree(self.output)
        self.output.mkdir()
        altered = copy.deepcopy(check_boundary.phase13_approval())
        original = self.records[sources.PRODUCER_RECEIPTS]["approved"][-1]
        altered["nativeReviewedFiles"][sources.PRODUCER_RECEIPTS]["approved"] = [
            original, {"mode": "100644", "sha256": "0" * 64}]
        with patch.object(check_boundary, "phase13_approval", return_value=altered):
            with self.assertRaisesRegex(ValueError, "Extracted native source differs"):
                sources.materialize_producer_receipts(self.root, self.output)

    def test_producer_dtos_extract_actual_scope_and_witness_without_native_checkout(self):
        self.assertFalse((self.root / "telegram-ios").exists())
        dto = sources.materialize_producer_dtos(self.root, self.output)
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, {sources.PRODUCER_MODELS, sources.PRODUCER_PREPARATION, "NativeProducerDTO.swift"})
        for name in (sources.PRODUCER_MODELS, sources.PRODUCER_PREPARATION):
            self.assertEqual(check_boundary.working_state(self.output / name), self.expected[name])
        source = dto.read_text()
        self.assertIn("struct NexusProducerScope: Codable", source)
        self.assertIn("struct NexusProducerDraftWitness: Codable", source)
        self.assertIn("func nexusObject<", source)
        self.assertNotIn("import Postbox", source)
        self.assertNotIn("func nexusExecutePreparation", source)

    def test_producer_dtos_reject_checkout_mismatch_without_altering_it(self):
        sources.materialize_producer_dtos(self.root, self.output)
        wrong = self.native_file(sources.PRODUCER_PREPARATION,
            (self.output / sources.PRODUCER_PREPARATION).read_bytes() + b"\n// unreviewed\n")
        shutil.rmtree(self.output)
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize_producer_dtos(self.root, self.output)
        self.assertTrue(wrong.read_bytes().endswith(b"// unreviewed\n"))

    def test_producer_dtos_reject_missing_duplicate_or_reordered_section_boundary(self):
        sources.materialize_producer_dtos(self.root, self.output)
        models = self.output / sources.PRODUCER_MODELS
        preparation = self.output / sources.PRODUCER_PREPARATION
        original = models.read_text()
        start = "struct NexusProducerScope: Codable {"
        end = "\nstruct NexusProducerPayload: Codable {"
        variants = (
            original.replace(start, "struct ChangedScope: Codable {"),
            original + "\n" + start,
            end + original.replace(end, "\nstruct ChangedPayload: Codable {"),
        )
        for source in variants:
            with self.subTest(source=source[:50]):
                models.write_text(source)
                with patch.object(sources, "_materialize", return_value=(models, preparation)):
                    with self.assertRaisesRegex(ValueError, "Producer DTO boundary changed"):
                        sources.materialize_producer_dtos(self.root, self.output)

    def test_history_transport_mismatch_rejected_without_altering_checkout(self):
        journal, transport = sources.materialize_history(self.root, self.output)
        self.native_file(sources.HISTORY_JOURNAL, journal.read_bytes())
        wrong = self.native_file(sources.HISTORY_TRANSPORT, transport.read_bytes() + b"\n// unreviewed\n")
        shutil.rmtree(self.output)
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize_history(self.root, self.output)
        self.assertTrue(wrong.read_bytes().endswith(b"// unreviewed\n"))

    def test_directory_helper_source_extracts_without_checkout_and_rejects_mismatching_mirror(self):
        self.assertFalse((self.root / "telegram-ios").exists())
        journal, transport, mirror = sources.materialize(self.root, self.output, include_mirror=True)
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, {sources.JOURNAL, sources.TRANSPORT, sources.MIRROR})
        for name in actual:
            self.assertEqual(check_boundary.working_state(self.output / name), self.expected[name])
        self.native_file(sources.JOURNAL, journal.read_bytes())
        self.native_file(sources.TRANSPORT, transport.read_bytes())
        actual_mirror = self.native_file(sources.MIRROR, mirror.read_bytes() + b"\n// unreviewed\n")
        shutil.rmtree(self.output)
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize(self.root, self.output, include_mirror=True)
        self.assertTrue(actual_mirror.read_bytes().endswith(b"\n// unreviewed\n"))

    def test_authority_extracts_exact_own_source_without_other_native_tables(self):
        journal, transport, mirror, authority = sources.materialize(
            self.root, self.output, include_mirror=True, include_authority=True)
        actual = {str(p.relative_to(self.output)) for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, {sources.JOURNAL, sources.TRANSPORT, sources.MIRROR, sources.AUTHORITY})
        for name in actual:
            self.assertEqual(check_boundary.working_state(self.output / name), self.expected[name])
        for source in (journal, transport, mirror):
            self.native_file(str(source.relative_to(self.output)), source.read_bytes())
        bad = self.native_file(sources.AUTHORITY, authority.read_bytes() + b"\n// unreviewed\n")
        shutil.rmtree(self.output)
        self.output.mkdir()
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize(self.root, self.output, include_authority=True)
        self.assertTrue(bad.read_bytes().endswith(b"// unreviewed\n"))

    def test_current_history_transport_and_authority_match_the_new_patch(self):
        paths = sources.materialize_history(self.root, self.output, include_authority=True)
        for name in (sources.HISTORY_AUTHORITY, sources.HISTORY_TRANSPORT):
            current = self.records[name]
            self.assertIn(self.output / name, paths)
            self.assertEqual(check_boundary.working_state(self.output / name), current["approved"][-1])
            self.assertNotEqual(current["origin"], current["approved"][-1])
        for name in self.approval["nativeReviewedFiles"].keys() - {sources.HISTORY_AUTHORITY, sources.HISTORY_TRANSPORT}:
            self.assertFalse((self.output / name).exists())
        self.patch_path.write_bytes(subprocess.check_output(["git", "show",
            self.approval["parentCommit"] + ":" + sources.PATCH], cwd=self.repository))
        with tempfile.TemporaryDirectory() as missing:
            with self.assertRaisesRegex(ValueError, "Native patch is not reviewed"):
                sources.materialize_history(self.root, Path(missing), include_authority=True)

    def test_unreviewed_patch_rejected_before_any_source_extraction(self):
        self.patch_path.write_bytes(self.patch_bytes + b"\nUnreviewed extra bytes\n")
        with self.assertRaisesRegex(ValueError, "Native patch is not reviewed"):
            sources.materialize(self.root, self.output)
        self.assertEqual(list(self.output.iterdir()), [])

    def test_previous_approved_patch_cannot_stand_in_for_current_host_source(self):
        altered = copy.deepcopy(self.approval)
        original = check_boundary.working_state(self.patch_path)
        altered["reviewedFiles"][sources.PATCH]["approved"] = [
            original, {"mode": "100644", "sha256": "0" * 64}]
        with patch.object(check_boundary, "phase32_approval", return_value=altered):
            with self.assertRaisesRegex(ValueError, "Native patch is not reviewed"):
                sources.materialize(self.root, self.output)
        self.assertEqual(list(self.output.iterdir()), [])

    def test_previous_approved_source_or_patch_mode_cannot_be_used_as_current(self):
        altered = copy.deepcopy(self.approval)
        original = self.records[sources.TRANSPORT]["approved"][-1]
        altered["nativeReviewedFiles"][sources.TRANSPORT] = {
            "origin": original, "approved": [original, {"mode": "100644", "sha256": "0" * 64}]}
        with patch.object(check_boundary, "phase32_approval", return_value=altered):
            with self.assertRaisesRegex(ValueError, "Extracted native source differs"):
                sources.materialize(self.root, self.output)
        shutil.rmtree(self.output)
        self.output.mkdir()
        self.patch_path.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "Native patch is not reviewed"):
            sources.materialize(self.root, self.output)

    def test_optional_native_capture_rejects_missing_mode_hash_and_symlink(self):
        with self.assertRaisesRegex(ValueError, "initialized reviewed checkout"):
            sources._captured_native_source(self.root, sources.HISTORY_SQLITE)
        body = b"// exact synthetic own helper carrier\n"
        path = self.native_file(sources.HISTORY_SQLITE, body)
        (self.root / "telegram-ios/.git").write_text("gitdir: synthetic-test-only\n")
        approved = copy.deepcopy(self.approval)
        approved["nativeReviewedFiles"][sources.HISTORY_SQLITE] = {
            "origin": None,
            "approved": [None, {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}]}
        with patch.object(check_boundary, "phase13_approval", return_value=approved):
            self.assertEqual(sources._captured_native_source(self.root, sources.HISTORY_SQLITE), (body, "100644"))
            path.chmod(0o755)
            with self.assertRaisesRegex(ValueError, "current exact approval"):
                sources._captured_native_source(self.root, sources.HISTORY_SQLITE)
            path.chmod(0o644)
            path.write_bytes(body + b"changed\n")
            with self.assertRaisesRegex(ValueError, "current exact approval"):
                sources._captured_native_source(self.root, sources.HISTORY_SQLITE)
            path.unlink()
            target = self.directory / "outside.swift"
            target.write_bytes(body)
            path.symlink_to(target)
            with self.assertRaisesRegex(ValueError, "initialized reviewed checkout"):
                sources._captured_native_source(self.root, sources.HISTORY_SQLITE)

    def test_nonempty_or_symlink_destination_rejected_without_erasure(self):
        marker = self.output / "keep.txt"
        marker.write_text("keep existing content")
        with self.assertRaisesRegex(ValueError, "fresh temporary"):
            sources.materialize(self.root, self.output)
        self.assertEqual(marker.read_text(), "keep existing content")
        link = self.directory / "linked-output"
        link.symlink_to(self.output, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "fresh temporary"):
            sources.materialize(self.root, link)

    def test_deleted_or_dangling_native_source_is_not_treated_as_absent_checkout(self):
        native = self.root / "telegram-ios"
        native.mkdir()
        (native / ".git").write_text("gitdir: deliberately-uninitialized-fixture\n")
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize(self.root, self.output)
        shutil.rmtree(self.output)
        self.output.mkdir()
        (native / ".git").unlink()
        missing = native / sources.JOURNAL
        missing.parent.mkdir(parents=True)
        missing.symlink_to(self.directory / "missing.swift")
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize(self.root, self.output)

    def test_extracted_hash_and_native_file_mode_are_checked_separately(self):
        altered = copy.deepcopy(check_boundary.phase8_approval())
        altered["nativeReviewedFiles"][sources.TRANSPORT]["approved"] = [
            {"mode": "100644", "sha256": hashlib.sha256(b"different").hexdigest()}
        ]
        with patch.object(check_boundary, "phase8_approval", return_value=altered):
            with self.assertRaisesRegex(ValueError, "Extracted native source differs"):
                sources.materialize(self.root, self.output)
        shutil.rmtree(self.output)
        self.output.mkdir()
        extracted = self.directory / "reference"
        extracted.mkdir()
        journal, transport = sources.materialize(self.root, extracted)
        self.native_file(sources.JOURNAL, journal.read_bytes()).chmod(0o755)
        self.native_file(sources.TRANSPORT, transport.read_bytes())
        with self.assertRaisesRegex(ValueError, "Native checkout differs"):
            sources.materialize(self.root, self.output)


if __name__ == "__main__":
    unittest.main()
