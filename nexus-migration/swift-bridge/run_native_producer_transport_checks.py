#!/usr/bin/env python3
"""Exercise the exact approved producer transport against an adversarial C ABI."""
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "nexus-migration"))
from native_journal_sources import materialize_history, materialize_producer


def main() -> None:
    architecture = platform.machine()
    if architecture not in ("arm64", "x86_64"):
        raise SystemExit("Unsupported host architecture")
    with tempfile.TemporaryDirectory(prefix="nexus-producer-transport-checks-") as temporary:
        directory = Path(temporary)
        history_directory = directory / "history"
        producer_directory = directory / "producer"
        history_directory.mkdir()
        producer_directory.mkdir()
        _, history = materialize_history(ROOT, history_directory)
        (producer,) = materialize_producer(ROOT, producer_directory)
        executable = directory / "checks"
        subprocess.run([
            "xcrun", "swiftc", "-target", f"{architecture}-apple-macosx14.0",
            "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
            "-parse-as-library", "-I", str(HERE / "include"), str(history), str(producer),
            str(HERE / "NativeProducerTransportChecks.swift"), "-o", str(executable),
        ], check=True, cwd=ROOT)
        subprocess.run([str(executable)], check=True, cwd=ROOT)


if __name__ == "__main__":
    main()
