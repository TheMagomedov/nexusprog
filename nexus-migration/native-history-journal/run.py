#!/usr/bin/env python3
"""Compile the reviewed NXH1 journal verbatim against minimal storage doubles."""
import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "nexus-migration"))
from native_journal_sources import materialize_history


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sqlite-helper", action="store_true",
                        help="Also qualify the reviewed own SQLite capture helper; requires the native checkout")
    parser.add_argument("--emit-fixture", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-native-history-journal-") as temporary:
        sources = materialize_history(ROOT, Path(temporary), include_sqlite=args.sqlite_helper)
        source = sources[0]
        executable = Path(temporary) / "checks"
        subprocess.run([
            "swiftc", "-swift-version", "6", "-warnings-as-errors", str(source),
            str(Path(__file__).with_name("NativeHistoryJournalChecks.swift")), "-o", str(executable),
        ], check=True)
        fixture = ["--emit-fixture", str(args.emit_fixture)] if args.emit_fixture else []
        subprocess.run([str(executable), *fixture], check=True)
        if args.sqlite_helper:
            carrier = sources[-1].read_text()
            start = "    // Optional NXH1 capture."
            end = "    private let lock = NSRecursiveLock()"
            if carrier.count(start) != 1 or carrier.count(end) != 1:
                raise ValueError("Reviewed own SQLite helper markers changed")
            helper = carrier[carrier.index(start):carrier.index(end)]
            template = Path(__file__).with_name("NativeHistorySQLiteChecks.swift").read_text()
            if template.count("// PRODUCTION_HELPER") != 1:
                raise ValueError("SQLite test support marker changed")
            combined = Path(temporary) / "NativeHistorySQLiteChecks.swift"
            combined.write_text(template.replace("// PRODUCTION_HELPER", helper))
            sqlite_executable = Path(temporary) / "sqlite-checks"
            subprocess.run([
                "swiftc", "-swift-version", "6", "-warnings-as-errors", "-D", "NEXUS_HISTORY_SQLITE_CHECKS",
                str(source), str(Path(__file__).with_name("NativeHistoryJournalChecks.swift")),
                str(combined), "-o", str(sqlite_executable),
            ], check=True)
            subprocess.run([str(sqlite_executable)], check=True)


if __name__ == "__main__":
    main()
