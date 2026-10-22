"""Exact own-source boundaries must fail closed when production layout changes."""
import importlib.util
import hashlib
import tempfile
from unittest.mock import patch
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("authority_runner", Path(__file__).with_name("native-draft-authority") / "run.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class AuthoritySourceBoundaryTests(unittest.TestCase):
    def test_prefix_preserves_exact_bytes_before_single_marker(self):
        prefix = "import Foundation\n// Own protocol: русский🙂\n"
        marker = "\nfinal class NativeOnly {"
        self.assertEqual(runner.prefix_before(prefix + marker + "\n}", marker), prefix)

    def test_native_preference_runner_accepts_only_final_mode_hash_and_real_file(self):
        with tempfile.TemporaryDirectory(prefix="nexus-preference-source-test-") as directory:
            root = Path(directory)
            source = root / "telegram-ios" / runner.PREFERENCES
            source.parent.mkdir(parents=True)
            body = b"// synthetic source byte fixture\n"
            source.write_bytes(body)
            approval = {"nativeReviewedFiles": {runner.PREFERENCES: {"approved": [None,
                {"mode": "100644", "sha256": hashlib.sha256(body).hexdigest()}]}}}
            with patch.object(runner.check_boundary, "phase8_approval", return_value=approval):
                self.assertEqual(runner.reviewed_native_preferences(root), body)
                source.write_bytes(body + b"unreviewed")
                with self.assertRaisesRegex(ValueError, "differs from exact"):
                    runner.reviewed_native_preferences(root)
                source.write_bytes(body)
                source.chmod(0o755)
                with self.assertRaisesRegex(ValueError, "differs from exact"):
                    runner.reviewed_native_preferences(root)
                source.unlink()
                with self.assertRaisesRegex(ValueError, "initialized checkout"):
                    runner.reviewed_native_preferences(root)
                target = root / "outside.swift"
                target.write_bytes(body)
                source.symlink_to(target)
                with self.assertRaisesRegex(ValueError, "initialized checkout"):
                    runner.reviewed_native_preferences(root)

    def test_missing_or_repeated_marker_cannot_silently_substitute_code(self):
        marker = "\nfinal class NativeOnly {"
        for source in ("unreviewed layout", marker + "\n}" + marker):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, "source boundary changed"):
                runner.prefix_before(source, marker)


if __name__ == "__main__":
    unittest.main()
