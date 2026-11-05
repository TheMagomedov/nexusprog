#!/usr/bin/env python3
"""Check the approved native command receipt, editor context and lease verifier."""
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE.parent))
from native_journal_sources import materialize_producer_receipts


def main() -> None:
    architecture = platform.machine()
    if architecture not in ("arm64", "x86_64"):
        raise SystemExit("Unsupported host architecture")
    with tempfile.TemporaryDirectory(prefix="nexus-native-producer-") as temporary:
        directory = Path(temporary)
        (source,) = materialize_producer_receipts(ROOT, directory)
        executable = directory / "checks"
        subprocess.run([
            "xcrun", "swiftc", "-target", f"{architecture}-apple-macosx14.0",
            "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
            "-parse-as-library", str(source), str(HERE / "NativeProducerReceiptChecks.swift"),
            "-o", str(executable),
        ], check=True, cwd=ROOT)
        subprocess.run([str(executable)], check=True, cwd=ROOT)
    subprocess.run([sys.executable, str(HERE / "run_recovery.py")], check=True, cwd=ROOT)


if __name__ == "__main__":
    main()
