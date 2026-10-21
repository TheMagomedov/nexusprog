#!/usr/bin/env python3
"""Compile the actual native journal against a minimal in-memory ValueBox double."""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "nexus-migration"))
from native_journal_sources import materialize
HARNESS = Path(__file__).with_name("NativeDraftJournalChecks.swift")
DIRECTORY_HARNESS = Path(__file__).with_name("NativeDraftDirectoryChecks.swift")


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="nexus-native-draft-journal-") as temporary:
        source, _, mirror_source = materialize(ROOT, Path(temporary), include_mirror=True)
        executable = Path(temporary) / "checks"
        subprocess.run([
            "swiftc", "-swift-version", "6", "-warnings-as-errors",
            str(source), str(HARNESS), "-o", str(executable),
        ], check=True)
        subprocess.run([str(executable)], check=True)
        mirror = mirror_source.read_text()
        start = "private func nexusLiveDraftDirectory(_ account: Account) throws -> URL {"
        end = "\n/// Only redacted status:"
        if mirror.count(start) != 1 or mirror.count(end) != 1:
            raise SystemExit("Production directory helper markers changed; review this extraction.")
        helper = mirror[mirror.index(start):mirror.index(end)]
        combined = Path(temporary) / "DirectoryChecks.swift"
        combined.write_text("import Foundation\nimport Darwin\n" + helper + "\n" + DIRECTORY_HARNESS.read_text())
        directory_checks = Path(temporary) / "directory-checks"
        subprocess.run([
            "swiftc", "-parse-as-library", "-swift-version", "6", "-warnings-as-errors",
            str(combined), "-o", str(directory_checks),
        ], check=True)
        subprocess.run([str(directory_checks)], check=True)


if __name__ == "__main__":
    main()
