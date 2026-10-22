#!/usr/bin/env python3
"""Test the exact approved production history transport against an adversarial C ABI.

No Rust build, simulator, user database, or initialized native checkout is needed.
Production Swift is extracted from the reviewed patch into a temporary directory.
"""
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "nexus-migration"))
from native_journal_sources import materialize_history, materialize_outbox


def main() -> None:
    architecture = platform.machine()
    if architecture not in ("arm64", "x86_64"):
        raise SystemExit("Unsupported host architecture")
    with tempfile.TemporaryDirectory(prefix="nexus-history-transport-checks-") as temporary:
        directory = Path(temporary)
        history_sources = directory / "history"
        history_sources.mkdir()
        _, transport = materialize_history(ROOT, history_sources)
        outbox_sources = directory / "outbox"
        outbox_sources.mkdir()
        (outbox,) = materialize_outbox(ROOT, outbox_sources)
        executable = directory / "transport-checks"
        subprocess.run([
            "xcrun", "swiftc", "-target", f"{architecture}-apple-macosx14.0",
            "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
            "-parse-as-library", "-I", str(HERE / "include"), str(transport), str(outbox),
            str(HERE / "NativeHistoryTransportChecks.swift"), "-o", str(executable),
        ], check=True, cwd=ROOT)
        subprocess.run([str(executable)], check=True, cwd=ROOT)


if __name__ == "__main__":
    main()
