#!/usr/bin/env python3
"""Compile the exact reviewed P10 history read provider and bounded-cache checks."""
import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "nexus-migration"))
from native_journal_sources import materialize_history

HARNESS = Path(__file__).with_name("NativeHistoryAuthorityChecks.swift")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--debug", action="store_true", help="Also typecheck the native projection-proof branch")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-native-history-authority-") as temporary:
        directory = Path(temporary)
        journal, _, authority = materialize_history(ROOT, directory, include_authority=True)
        source = journal.read_text()
        marker = "\nstruct NexusHistoryChange:"
        if source.count(marker) != 1:
            raise ValueError("Reviewed journal DTO extraction boundary changed")
        dto = directory / "JournalDTO.swift"
        dto.write_text(source[:source.index(marker)])
        executable = directory / "checks"
        command = ["swiftc", "-parse-as-library", "-swift-version", "6",
                   "-strict-concurrency=complete", "-warnings-as-errors"]
        if args.debug:
            command.append("-DDEBUG")
        command += [str(dto), str(authority), str(HARNESS), "-o", str(executable)]
        subprocess.run(command, check=True)
        subprocess.run([str(executable)], check=True)


if __name__ == "__main__":
    main()
