#!/usr/bin/env python3
"""Build the pinned Feed C boundary for Apple consumers; no binaries are committed.

SQLite and the Rust runtime are localized inside one relocatable object before
archiving. Only the four C ABI symbols remain global, so an application's other
database library cannot interpose on the independent core's SQLite calls.
"""
import argparse
import fcntl
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / "nexus-core-ffi/target/apple-feed"
HEADERS = ROOT / "nexus-migration/swift-bridge/include"
EXPORTS = {"_nexus_bridge_call", "_nexus_bridge_response_size", "_nexus_bridge_response_copy", "_nexus_bridge_response_release"}


def run(command, **kwargs):
    return subprocess.run([str(part) for part in command], check=True, **kwargs)


def publish_archive(source, destination):
    if destination.exists() and destination.read_bytes() == source.read_bytes():
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=destination.parent, delete=False) as output:
        temporary = Path(output.name)
        try:
            with source.open("rb") as stream:
                shutil.copyfileobj(stream, output)
            output.flush()
            os.fsync(output.fileno())
            temporary.chmod(0o644)
            os.replace(temporary, destination)
        finally:
            temporary.unlink(missing_ok=True)


def prepare(target, architecture, apple_platform, minimum):
    environment = os.environ.copy()
    for key in ("CARGO_TARGET_DIR", "CARGO_BUILD_TARGET", "RUSTFLAGS", "CARGO_ENCODED_RUSTFLAGS", "LIBSQLITE3_FLAGS", "LIBSQLITE3_SYS_USE_PKG_CONFIG"):
        if environment.get(key):
            raise ValueError(f"Unset {key} for the pinned Apple Feed build")
    environment["MACOSX_DEPLOYMENT_TARGET"] = "14.0"
    environment["IPHONEOS_DEPLOYMENT_TARGET"] = "17.0"
    run(["cargo", "+1.97.0", "build", "--manifest-path", ROOT / "nexus-core-ffi/Cargo.toml", "--locked", "--offline", "--release", "--target", target,
         "--target-dir", ROOT / "nexus-core-ffi/target"], env=environment, cwd=ROOT)
    source = ROOT / "nexus-core-ffi/target" / target / "release/libnexus_core_ffi.a"
    output = OUTPUT / target
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="link-", dir=output) as temporary:
        work = Path(temporary)
        exports = work / "exports.txt"
        exports.write_text("\n".join(sorted(EXPORTS)) + "\n")
        run(["xcrun", "ld", "-r", "-arch", architecture, "-platform_version", apple_platform, minimum, minimum,
             "-all_load", source, "-o", work / "combined.o"])
        run(["xcrun", "nmedit", "-s", exports, "-o", work / "private.o", work / "combined.o"])
        symbols = run(["xcrun", "nm", "--no-llvm-bc", "-gUj", work / "private.o"], capture_output=True, text=True).stdout.splitlines()
        if set(symbols) != EXPORTS:
            raise ValueError("Unexpected global symbols in the Rust Feed boundary")
        archive = work / "libnexus_core_ffi.a"
        run(["xcrun", "libtool", "-static", "-o", archive, work / "private.o"])
        destination = output / archive.name
        # Preserve timestamp when code has not changed, avoiding needless relinks.
        publish_archive(archive, destination)
    return destination


def prepare_requested():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=("host", "simulator", "device", "all"), default="all")
    parser.add_argument("--swift-package", action="store_true", help="Also create the ignored SwiftPM XCFramework (requires all)")
    options = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() not in ("arm64", "x86_64"):
        raise ValueError("Apple tools and a supported Mac are required")
    if options.swift_package and options.platform != "all":
        raise ValueError("Swift package preparation requires all targets")
    run(["python3", ROOT / "nexus-migration/check_boundary.py", "--pre-fetch"], cwd=ROOT)
    run(["python3", ROOT / "nexus-migration/check_boundary.py"], cwd=ROOT)
    host = ("aarch64-apple-darwin", "arm64", "macos", "14.0") if platform.machine() == "arm64" else ("x86_64-apple-darwin", "x86_64", "macos", "14.0")
    targets = {"host": host, "simulator": ("aarch64-apple-ios-sim", "arm64", "ios-simulator", "17.0"), "device": ("aarch64-apple-ios", "arm64", "ios", "17.0")}
    archives = {}
    for name, spec in targets.items():
        if options.platform in (name, "all"):
            archives[name] = prepare(*spec)
    bridge = ROOT / "telegram-ios/NexusBridge/Rust"
    if bridge.parent.is_dir():
        for name in ("simulator", "device"):
            if name in archives:
                destination = bridge / "generated" / name / "libnexus_core_ffi.a"
                destination.parent.mkdir(parents=True, exist_ok=True)
                publish_archive(archives[name], destination)
    if options.swift_package:
        intel_simulator = prepare("x86_64-apple-ios", "x86_64", "ios-simulator", "17.0")
        universal = OUTPUT / "universal-simulator/libnexus_core_ffi.a"
        universal.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="lipo-", dir=OUTPUT) as temporary:
            fat = Path(temporary) / universal.name
            run(["xcrun", "lipo", "-create", archives["simulator"], intel_simulator, "-output", fat])
            run(["xcrun", "lipo", fat, "-verify_arch", "arm64", "x86_64"])
            publish_archive(fat, universal)
        archives["simulator"] = universal
        destination = ROOT / "nexus-chat-swift/Vendor/NexusRustC.xcframework"
        with tempfile.TemporaryDirectory(prefix="xcframework-", dir=OUTPUT) as temporary:
            prepared = Path(temporary) / destination.name
            headers = Path(temporary) / "include"
            # Xcode flattens static XCFramework Headers into one include root.
            # Namespace this module to coexist with the existing E2EE C module.
            shutil.copytree(HEADERS, headers / "NexusRustC")
            command = ["xcrun", "xcodebuild", "-create-xcframework"]
            for archive in archives.values():
                command += ["-library", archive, "-headers", headers]
            run(command + ["-output", prepared])
            if destination.exists():
                # This exact generated artifact is ignored and always reproducible.
                shutil.rmtree(destination)
            shutil.copytree(prepared, destination)
    print("Independent Rust Feed Apple artifacts are ready.")


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    # Simulator, contract tests and package builds can be launched together.
    # Serialize writers; individual archives are also atomically replaced so
    # a linker that already started can never observe a partial copy.
    with (OUTPUT / "prepare.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        prepare_requested()


if __name__ == "__main__":
    main()
