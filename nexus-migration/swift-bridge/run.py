#!/usr/bin/env python3
"""Build and run only the standalone Swift/Rust probe on synthetic host data."""
import argparse
import os
import platform
import sqlite3
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent


def run(args: list[str]) -> None:
    environment = os.environ.copy()
    environment["MACOSX_DEPLOYMENT_TARGET"] = "13.0"
    environment["IPHONEOS_DEPLOYMENT_TARGET"] = "17.0"
    subprocess.run(args, cwd=ROOT, check=True, env=environment)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apple-targets", action="store_true", help="Also compile device/simulator static libraries; does not launch or change the app")
    options = parser.parse_args()
    manifest = str(ROOT / "nexus-core-ffi/Cargo.toml")
    target_directory = ROOT / "nexus-core-ffi/target"
    # CARGO_TARGET_DIR is deliberately not inferred: all build output and the
    # exact linked artifact must agree even when invoked from a configured shell.
    if os.environ.get("CARGO_TARGET_DIR"):
        raise SystemExit("Unset CARGO_TARGET_DIR so the probe links its verified local build")
    run(["python3", str(ROOT / "nexus-migration/check_boundary.py"), "--pre-fetch"])
    run(["python3", str(ROOT / "nexus-migration/check_boundary.py")])
    architecture = platform.machine()
    if architecture not in ("arm64", "x86_64"):
        raise SystemExit("Unsupported host architecture")
    host_target = {"arm64": "aarch64-apple-darwin", "x86_64": "x86_64-apple-darwin"}[architecture]
    run(["cargo", "+1.97.0", "build", "--manifest-path", manifest, "--locked", "--offline", "--release",
         "--target", host_target, "--target-dir", str(target_directory)])
    swift_target = f"{architecture}-apple-macosx13.0"
    with tempfile.TemporaryDirectory(prefix="nexus-swift-rust-") as temporary:
        directory = Path(temporary)
        executable = directory / "bridge-smoke"
        run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
             "-D", "NEXUS_BRIDGE_TESTING", "-parse-as-library", "-I", str(HERE / "include"),
             str(HERE / "NexusRustBridge.swift"), str(HERE / "BridgeSmoke.swift"),
             str(target_directory / host_target / "release/libnexus_core_ffi.a"), "-o", str(executable)])
        run([str(executable), str(directory)])
        # The only fixture writer operates after the adapter has closed its own
        # freshly created synthetic database. No app or user path is accepted.
        with sqlite3.connect(directory / "swift.sqlite") as database:
            payload = database.execute("SELECT payload FROM snapshots WHERE account=? AND namespace=?", ("qa", "nexus.feed")).fetchone()[0]
            if not isinstance(payload, bytes) or not payload.endswith(b"}"):
                raise RuntimeError("Invalid synthetic snapshot fixture")
            payload = payload[:-1] + b',"future_number":' + b"9" * 400 + b"}"
            database.execute("UPDATE snapshots SET payload=? WHERE account=? AND namespace=?", (payload, "qa", "nexus.feed"))
        run([str(executable), str(directory), "--opaque-number"])
        # Verify the production adapter separately without test-only scheduling.
        run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
             "-typecheck", "-I", str(HERE / "include"), str(HERE / "NexusRustBridge.swift")])
    if options.apple_targets:
        for target, sdk, swift_target in (
            ("aarch64-apple-ios", "iphoneos", "arm64-apple-ios17.0"),
            ("aarch64-apple-ios-sim", "iphonesimulator", "arm64-apple-ios17.0-simulator"),
        ):
            run(["cargo", "+1.97.0", "build", "--manifest-path", manifest, "--locked", "--offline", "--release",
                 "--target", target, "--target-dir", str(target_directory)])
            sdk_path = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
            with tempfile.TemporaryDirectory(prefix="nexus-apple-bridge-link-") as output:
                run(["xcrun", "--sdk", sdk, "swiftc", "-sdk", sdk_path, "-target", swift_target,
                     "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                     "-emit-library", "-parse-as-library", "-I", str(HERE / "include"),
                     str(HERE / "NexusRustBridge.swift"),
                     str(target_directory / target / "release/libnexus_core_ffi.a"),
                     "-o", str(Path(output) / "libNexusBridgeProbe.dylib")])


if __name__ == "__main__":
    main()
