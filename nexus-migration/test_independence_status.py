"""The full-status ledger must not drop capabilities or manufacture completion."""
import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import render_independence_status as status


class IndependenceLedgerTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nexus-status-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.directory = self.root / "nexus-migration"
        self.directory.mkdir()
        self.original = status.load()
        (self.directory / "catalogue").mkdir()
        for name in self.original["catalogueSHA256"]:
            (self.directory / "catalogue" / name).write_bytes((status.HERE / "catalogue" / name).read_bytes())
        for name in {name for row in self.original["features"] for name in row["evidence"]}:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes((status.HERE.parent / name).read_bytes())
        mock = patch.object(status, "HERE", self.directory)
        mock.start()
        self.addCleanup(mock.stop)

    def write(self, ledger):
        (self.directory / "independence-status.json").write_text(json.dumps(ledger))

    def test_exact_catalogue_coverage_and_explicit_incomplete_result(self):
        self.write(self.original)
        actual = status.load()
        self.assertEqual(len(actual["features"]), 239)
        self.assertFalse(actual["independentApplicationComplete"])
        self.assertFalse(actual["nativeSourceRetirementAllowed"])
        self.assertIn("239", status.render(actual))

    def test_missing_duplicate_invented_or_relabelled_capability_rejects(self):
        for change in ("missing", "duplicate", "invented", "baseline", "complete", "retire", "area", "foreign-feed", "foreign-draft", "foreign-messaging", "messaging-evidence", "foreign-journal", "journal-evidence", "foreign-committed", "committed-evidence", "evidence", "disabled", "historical", "catalogue"):
            ledger = copy.deepcopy(self.original)
            first = ledger["features"][0]
            if change == "missing": ledger["features"].pop()
            elif change == "duplicate": ledger["features"][-1] = copy.deepcopy(first)
            elif change == "invented": first["id"] = "CHAT-999"
            elif change == "baseline": first["baselineStatus"] = "backend_pending"
            elif change == "complete": ledger["independentApplicationComplete"] = True
            elif change == "retire": ledger["nativeSourceRetirementAllowed"] = True
            elif change == "area": ledger["areaDependencies"]["NAV"].pop("native")
            elif change == "foreign-feed": first["migrationStatus"] = "feed_core_integrated"
            elif change == "foreign-draft": first["migrationStatus"] = "draft_slice_in_progress"
            elif change == "foreign-messaging": first["migrationStatus"] = "messaging_store_isolated_partial"
            elif change == "messaging-evidence":
                next(row for row in ledger["features"] if row["id"] == "CHAT-002")["evidence"] = ["nexus-migration/INDEPENDENCE.md"]
            elif change == "foreign-journal": first["migrationStatus"] = "draft_journal_live_partial"
            elif change == "journal-evidence":
                next(row for row in ledger["features"] if row["id"] == "CHAT-018")["evidence"] = ["nexus-migration/INDEPENDENCE.md"]
            elif change == "foreign-committed": first["migrationStatus"] = "draft_committed_reads_partial"
            elif change == "committed-evidence":
                row = next(row for row in ledger["features"] if row["id"] == "CHAT-018")
                row["migrationStatus"] = "draft_committed_reads_partial"
                row["ownCodeState"] = "rust_committed_draft_reads_partial"
                row["evidence"] = ["nexus-migration/INDEPENDENCE.md"]
            elif change == "evidence": first["evidence"] = ["../outside"]
            elif change == "disabled":
                next(row for row in ledger["features"] if row["baselineStatus"] == "disabled_by_design")["migrationStatus"] = "not_yet_independent"
            elif change == "historical":
                next(row for row in ledger["features"] if row["baselineStatus"] == "historical_only")["migrationStatus"] = "not_yet_independent"
            elif change == "catalogue": ledger["catalogueSHA256"]["platform.json"] = "0" * 64
            self.write(ledger)
            with self.subTest(change=change), self.assertRaises(ValueError):
                status.load()


if __name__ == "__main__":
    unittest.main()
