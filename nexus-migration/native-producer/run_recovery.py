#!/usr/bin/env python3
"""Test the exact approved producer scheduling policy and optional native worker.

The worker check uses the real existing SwiftSignalKit runtime and small fake
account/media services. It checks disposal and concurrency, not native codecs,
PhotoKit permissions, real message insertion, or Simulator behavior.
"""
from pathlib import Path
import argparse
import platform
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE.parent))
from native_journal_sources import _materialize

PREPARATION = "submodules/TelegramCore/Sources/PendingMessages/NexusProducerPreparation.swift"
BEGIN = "// BEGIN NEXUS PRODUCER RECOVERY SCHEDULE"
END = "// END NEXUS PRODUCER RECOVERY SCHEDULE"
WORKER_END = "\nprivate func nexusResolveProducerSources"


def exact_section(source: str, start: str, end: str) -> str:
    if source.count(start) != 1 or source.count(end) != 1:
        raise ValueError("Reviewed producer recovery section is ambiguous")
    first = source.index(start)
    last = source.index(end, first)
    return source[first:last]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--native-worker", action="store_true", help="also exercise the actual worker with host SwiftSignalKit and fake account/media services")
    args = parser.parse_args()
    architecture = platform.machine()
    if architecture not in ("arm64", "x86_64"):
        raise SystemExit("Unsupported host architecture")
    with tempfile.TemporaryDirectory(prefix="nexus-producer-recovery-") as temporary:
        directory = Path(temporary)
        extraction = directory / "approved"
        extraction.mkdir()
        (source_path,) = _materialize(ROOT, extraction, (PREPARATION,))
        source = source_path.read_text()
        policy = directory / "Schedule.swift"
        policy.write_text(exact_section(source, BEGIN, END))
        executable = directory / "schedule-checks"
        subprocess.run([
            "xcrun", "swiftc", "-target", f"{architecture}-apple-macosx14.0",
            "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
            "-parse-as-library", str(policy), str(HERE / "NativeProducerRecoveryScheduleChecks.swift"),
            "-o", str(executable),
        ], check=True, cwd=ROOT)
        subprocess.run([str(executable)], check=True, cwd=ROOT)
        if args.native_worker:
            # Validate the complete currently reviewed native overlay before
            # compiling the pre-existing runtime from its pinned checkout.
            subprocess.run([sys.executable, str(HERE.parent / "check_native_phase14.py"), "--working-tree"], check=True, cwd=ROOT)
            signal_source = ROOT / "telegram-ios/submodules/SSignalKit/SwiftSignalKit/Source"
            files = sorted(signal_source.glob("*.swift"))
            if not files or any(path.is_symlink() for path in files):
                raise ValueError("Native worker test requires the pinned SwiftSignalKit sources")
            library = directory / "libSwiftSignalKit.dylib"
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-emit-module", "-emit-library",
                "-module-name", "SwiftSignalKit", *(str(path) for path in files),
                "-emit-module-path", str(directory / "SwiftSignalKit.swiftmodule"), "-o", str(library),
            ], check=True, cwd=ROOT)
            worker = directory / "WorkerChecks.swift"
            worker.write_text(
                (HERE / "NativeProducerRecoveryWorkerFixtures.swift").read_text() + "\n"
                + exact_section(source, BEGIN, WORKER_END) + "\n"
                + (HERE / "NativeProducerRecoveryWorkerChecks.swift").read_text()
            )
            worker_executable = directory / "worker-checks"
            subprocess.run([
                "xcrun", "swiftc", "-swift-version", "5", "-warnings-as-errors", "-parse-as-library",
                "-I", str(directory), "-L", str(directory), "-lSwiftSignalKit",
                "-Xlinker", "-rpath", "-Xlinker", str(directory), str(worker), "-o", str(worker_executable),
            ], check=True, cwd=ROOT)
            subprocess.run([str(worker_executable)], check=True, cwd=ROOT)


if __name__ == "__main__":
    main()
