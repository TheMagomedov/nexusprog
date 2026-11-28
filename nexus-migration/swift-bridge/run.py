#!/usr/bin/env python3
"""Verify Feed and isolated messaging contracts; optionally qualify a native export."""
import argparse
import os
import platform
import sqlite3
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT / "nexus-migration"))
from native_journal_sources import materialize, materialize_history, materialize_outbox, materialize_producer, materialize_producer_dtos


def run(args: list[str]) -> None:
    environment = os.environ.copy()
    environment["MACOSX_DEPLOYMENT_TARGET"] = "14.0"
    environment["IPHONEOS_DEPLOYMENT_TARGET"] = "17.0"
    subprocess.run(args, cwd=ROOT, check=True, env=environment)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apple-targets", action="store_true", help="Also compile device/simulator static libraries; does not launch or change the app")
    parser.add_argument("--import-native", nargs=3, metavar=("EXPORT", "DATABASE", "REPORT"),
                        help="Import a read-only native export into an explicitly chosen isolated Rust database and verify all JSON fields")
    options = parser.parse_args()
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
    run(["python3", str(ROOT / "telegram-integration/scripts/prepare_rust_feed.py"),
         "--platform", "all" if options.apple_targets else "host"])
    isolated_archives = target_directory / "apple-feed"
    feed_sources = [str(ROOT / "nexus-chat-swift/Sources/NexusFeed" / name) for name in (
        "FeedCoreModels.swift", "FeedModels.swift", "FeedRepository.swift",
        "RustFeedTransport.swift", "RustFeedMediaInspection.swift", "RustFeedRepository.swift",
    )]
    swift_target = f"{architecture}-apple-macosx14.0"
    if options.import_native:
        messaging_store_probe(isolated_archives / host_target / "libnexus_core_ffi.a", swift_target, options.import_native)
        return
    auth_probe = str(ROOT / "nexus-migration/server-auth/run.py")
    run([sys.executable, auth_probe, "--library", str(isolated_archives / host_target / "libnexus_core_ffi.a")])
    run([sys.executable, auth_probe, "--durable-probe", "--library", str(isolated_archives / host_target / "libnexus_core_ffi.a")]
        + (["--ios-typecheck"] if options.apple_targets else []))
    # Mandatory catalog-only vertical slice; Security is injected, SQLite and C ABI are real.
    run([sys.executable, auth_probe, "--catalog-storage-probe", "--library", str(isolated_archives / host_target / "libnexus_core_ffi.a")])
    run([sys.executable, auth_probe, "--transport-faults"])
    run([sys.executable, auth_probe, "--vault-checks"])
    run([sys.executable, auth_probe, "--pending-vault-checks"])
    run([sys.executable, auth_probe, "--immutable-object-checks"])
    run([sys.executable, auth_probe, "--vault-locks"])
    run([sys.executable, auth_probe, "--http-checks"])
    with tempfile.TemporaryDirectory(prefix="nexus-swift-rust-") as temporary:
        directory = Path(temporary)
        executable = directory / "bridge-smoke"
        run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
             "-D", "NEXUS_BRIDGE_TESTING", "-parse-as-library", "-I", str(HERE / "include"),
             str(HERE / "NexusRustBridge.swift"), str(HERE / "BridgeSmoke.swift"),
             str(isolated_archives / host_target / "libnexus_core_ffi.a"), "-o", str(executable)])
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
    with tempfile.TemporaryDirectory(prefix="nexus-feed-contract-") as temporary:
        executable = Path(temporary) / "feed-parity"
        collision = Path(temporary) / "sqlite-collision.o"
        run(["xcrun", "clang", "-target", swift_target, "-Wall", "-Werror", "-c", str(HERE / "SQLiteCollision.c"), "-o", str(collision)])
        run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
             "-D", "NEXUS_RUST_FEED", "-parse-as-library", "-I", str(HERE / "include"),
             *feed_sources, str(ROOT / "nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift"),
             str(HERE / "FeedParity.swift"), str(isolated_archives / host_target / "libnexus_core_ffi.a"), str(collision),
             "-o", str(executable)])
        run([str(executable)])
    with tempfile.TemporaryDirectory(prefix="nexus-draft-contract-") as temporary:
        executable = Path(temporary) / "messaging-draft-parity"
        run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
             "-parse-as-library", "-I", str(HERE / "include"),
             str(HERE / "MessagingDraftBridge.swift"), str(HERE / "MessagingDraftParity.swift"),
             str(isolated_archives / host_target / "libnexus_core_ffi.a"), "-o", str(executable)])
        run([str(executable)])
    messaging_store_probe(isolated_archives / host_target / "libnexus_core_ffi.a", swift_target)
    messaging_operation_probe(isolated_archives / host_target / "libnexus_core_ffi.a", swift_target)
    run(["python3", str(ROOT / "nexus-migration/native-draft-journal/run.py")])
    run(["python3", str(ROOT / "nexus-migration/native-draft-authority/run.py")])
    run(["python3", str(ROOT / "nexus-migration/native-history-authority/run.py"), "--debug"])
    run(["python3", str(ROOT / "nexus-migration/native-producer/run.py")])
    run(["python3", str(HERE / "run_native_history_transport_checks.py")])
    run(["python3", str(HERE / "run_native_producer_transport_checks.py")])
    with tempfile.TemporaryDirectory(prefix="nexus-reviewed-history-") as native_directory:
        history_directory = Path(native_directory) / "history"
        outbox_directory = Path(native_directory) / "outbox"
        producer_directory = Path(native_directory) / "producer"
        producer_dto_directory = Path(native_directory) / "producer-dtos"
        history_directory.mkdir()
        outbox_directory.mkdir()
        producer_directory.mkdir()
        producer_dto_directory.mkdir()
        _, history_transport = materialize_history(ROOT, history_directory)
        (outbox_transport,) = materialize_outbox(ROOT, outbox_directory)
        (producer_transport,) = materialize_producer(ROOT, producer_directory)
        producer_dtos = materialize_producer_dtos(ROOT, producer_dto_directory)
        fixture = Path(native_directory) / "fixture"
        run(["python3", str(ROOT / "nexus-migration/native-history-journal/run.py"), "--emit-fixture", str(fixture)])
        with tempfile.TemporaryDirectory(prefix="nexus-live-producer-contract-") as temporary:
            executable = Path(temporary) / "native-producer-parity"
            run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                 "-parse-as-library", "-I", str(HERE / "include"), str(history_transport), str(outbox_transport), str(producer_transport), str(producer_dtos), str(HERE / "NativeProducerParity.swift"),
                 str(isolated_archives / host_target / "libnexus_core_ffi.a"), "-o", str(executable)])
            run([str(executable), str(fixture / "outbox-fixture")])
        with tempfile.TemporaryDirectory(prefix="nexus-live-history-contract-") as temporary:
            executable = Path(temporary) / "native-history-parity"
            run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                 "-parse-as-library", "-I", str(HERE / "include"), str(history_transport), str(outbox_transport), str(HERE / "NativeHistoryParity.swift"),
                 str(isolated_archives / host_target / "libnexus_core_ffi.a"), "-o", str(executable)])
            run([str(executable), str(fixture)])
        if options.apple_targets:
            for target, sdk, swift_target in (
                ("aarch64-apple-ios", "iphoneos", "arm64-apple-ios17.0"),
                ("aarch64-apple-ios-sim", "iphonesimulator", "arm64-apple-ios17.0-simulator"),
            ):
                sdk_path = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
                with tempfile.TemporaryDirectory(prefix="nexus-history-apple-link-") as output:
                    run(["xcrun", "--sdk", sdk, "swiftc", "-sdk", sdk_path, "-target", swift_target,
                         "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                         "-emit-library", "-parse-as-library", "-I", str(HERE / "include"), str(history_transport), str(outbox_transport), str(producer_transport),
                         str(isolated_archives / target / "libnexus_core_ffi.a"),
                         "-o", str(Path(output) / "libNexusHistoryBridgeProbe.dylib")])
    swift_target = f"{architecture}-apple-macosx14.0"
    with tempfile.TemporaryDirectory(prefix="nexus-reviewed-journal-") as native_directory:
        native_journal, live_journal_transport = materialize(ROOT, Path(native_directory))
        # Compile the real native Codable DTO definitions, without substituting a
        # test encoder or pulling the storage implementation into this host probe.
        journal_source = native_journal.read_text()
        dto_marker = "\nstruct NexusDraftJournalKey: Hashable {"
        if journal_source.count(dto_marker) != 1:
            raise RuntimeError("Native journal DTO boundary changed; review the production serialization probe")
        with tempfile.TemporaryDirectory(prefix="nexus-live-journal-contract-") as temporary:
            executable = Path(temporary) / "native-journal-parity"
            dto_source = Path(temporary) / "NativeJournalDTO.swift"
            dto_source.write_text(journal_source.split(dto_marker)[0])
            run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                 "-parse-as-library", "-I", str(HERE / "include"),
                 str(dto_source), str(live_journal_transport), str(HERE / "NativeJournalParity.swift"),
                 str(isolated_archives / host_target / "libnexus_core_ffi.a"), "-o", str(executable)])
            run([str(executable)])
        with tempfile.TemporaryDirectory(prefix="nexus-native-snapshot-contract-") as temporary:
            executable = Path(temporary) / "native-snapshot-parity"
            run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                 "-parse-as-library", "-I", str(HERE / "include"),
                 str(live_journal_transport), str(HERE / "NativeSnapshotParity.swift"),
                 str(isolated_archives / host_target / "libnexus_core_ffi.a"), "-o", str(executable)])
            run([str(executable)])
        if options.apple_targets:
            for target, sdk, swift_target in (
                ("aarch64-apple-ios", "iphoneos", "arm64-apple-ios17.0"),
                ("aarch64-apple-ios-sim", "iphonesimulator", "arm64-apple-ios17.0-simulator"),
            ):
                sdk_path = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
                with tempfile.TemporaryDirectory(prefix="nexus-apple-bridge-link-") as output:
                    run(["xcrun", "--sdk", sdk, "swiftc", "-sdk", sdk_path, "-target", swift_target,
                         "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                         "-emit-library", "-parse-as-library", "-I", str(HERE / "include"),
                         str(HERE / "NexusRustBridge.swift"), str(HERE / "MessagingDraftBridge.swift"), str(HERE / "MessagingStoreBridge.swift"), str(live_journal_transport), *feed_sources, "-D", "NEXUS_RUST_FEED",
                         str(isolated_archives / target / "libnexus_core_ffi.a"),
                         "-o", str(Path(output) / "libNexusBridgeProbe.dylib")])


def messaging_store_probe(archive: Path, swift_target: str, native: list[str] | None = None) -> None:
    with tempfile.TemporaryDirectory(prefix="nexus-messaging-store-contract-") as temporary:
        executable = Path(temporary) / "messaging-store-parity"
        run(["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
             "-parse-as-library", "-I", str(HERE / "include"),
             str(HERE / "MessagingStoreBridge.swift"), str(HERE / "MessagingStoreParity.swift"),
             str(archive), "-o", str(executable)])
        run([str(executable), *(["--import-native", *native] if native else [])])


def messaging_operation_probe(archive: Path, swift_target: str) -> None:
    # Build the actual HTTP client, vaults and DTOs used by account-scoped GETs.
    with tempfile.TemporaryDirectory(prefix="nexus-operation-recovery-") as temporary:
        output = Path(temporary)
        modules = ("NexusCore", "NexusDomain", "NexusSecurity", "NexusNetworking")
        base = ["xcrun", "swiftc", "-target", swift_target, "-swift-version", "6",
                "-strict-concurrency=complete", "-parse-as-library", "-I", str(output), "-L", str(output)]
        linked: list[str] = []
        for module in modules:
            sources = sorted((ROOT / "nexus-chat-swift/Sources" / module).glob("*.swift"))
            run([*base, "-emit-library", "-emit-module", "-module-name", module, "-emit-module-path",
                 str(output / f"{module}.swiftmodule"), *map(str, sources), *linked,
                 "-o", str(output / f"lib{module}.dylib")])
            linked.append(f"-l{module}")
        executable = output / "messaging-operation-recovery"
        run([*base, "-warnings-as-errors", "-I", str(HERE / "include"), *linked,
             str(HERE / "MessagingStoreBridge.swift"), str(HERE / "MessagingOperationRecovery.swift"),
             str(HERE / "MessagingOperationRecoveryChecks.swift"), str(archive), "-o", str(executable)])
        run([str(executable)])


if __name__ == "__main__":
    main()
