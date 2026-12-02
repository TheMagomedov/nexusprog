#!/usr/bin/env python3
"""Typecheck or link the Swift auth probes and independent startup host.

Never builds Rust, changes app/native sources, writes Keychain or performs HTTP.
"""
import argparse
import hashlib
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
INCLUDE = HERE.parent / "swift-bridge/include"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, help="Exact existing host libnexus_core_ffi.a to link")
    parser.add_argument("--catalog-storage-probe", action="store_true", help="Typecheck or link the catalog-only Rust storage session with injected secure objects")
    parser.add_argument("--build-account-catalog-host", type=Path, metavar="EXECUTABLE", help="Link the independent existing-account startup host at the given output path")
    parser.add_argument("--durable-probe", action="store_true", help="Typecheck or link the durable-flow and synthetic pending-vault ABI probe")
    parser.add_argument("--transport-faults", action="store_true", help="Run the synthetic fault ABI instead of Rust")
    parser.add_argument("--vault-checks", action="store_true", help="Run own vault checks with synthetic backing only")
    parser.add_argument("--vault-locks", action="store_true", help="Run isolated temporary host file-lock checks")
    parser.add_argument("--pending-vault-checks", action="store_true", help="Run pending-flow CAS and cancellation checks with synthetic backing")
    parser.add_argument("--immutable-object-checks", action="store_true", help="Run immutable auth-object checks with injected Security API only")
    parser.add_argument("--http-checks", action="store_true", help="Run synthetic URLProtocol checks without real networking")
    parser.add_argument("--ios-typecheck", action="store_true", help="Also strictly typecheck foundation sources for iOS 17 device and simulator")
    args = parser.parse_args()
    if sum((args.transport_faults, args.vault_checks, args.vault_locks, args.pending_vault_checks, args.http_checks, args.immutable_object_checks, args.library is not None)) > 1:
        parser.error("Choose only one execution mode")
    if args.build_account_catalog_host and (not args.library or args.catalog_storage_probe or args.durable_probe):
        parser.error("--build-account-catalog-host requires --library and its own executable entry point")
    if args.catalog_storage_probe and args.durable_probe:
        parser.error("Choose only one ABI probe")
    if (args.durable_probe or args.catalog_storage_probe) and any((args.transport_faults, args.vault_checks, args.vault_locks, args.pending_vault_checks, args.http_checks, args.immutable_object_checks)):
        parser.error("ABI probes are only compatible with --library and --ios-typecheck")
    architecture = platform.machine()
    if platform.system() != "Darwin" or architecture not in ("arm64", "x86_64"):
        parser.error("Requires an Apple host Swift toolchain and Security.framework")
    common = ["xcrun", "swiftc", "-target", architecture + "-apple-macosx14.0",
               "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
               "-parse-as-library", "-I", str(INCLUDE)]
    context = [str(HERE / "NexusAuthOwnerContext.swift")]
    if args.ios_typecheck:
        foundation = context + [str(HERE / name) for name in (
            "NexusServerAuth.swift", "NexusAuthHTTP.swift", "NexusAuthProfile.swift",
            "NexusAuthVault.swift", "NexusPendingAuthVault.swift", "NexusPendingAuthWire.swift",
            "NexusImmutableAuthObjects.swift", "NexusAuthCatalogStorage.swift", "NexusAccountInstallation.swift", "NexusAccountCatalogRuntime.swift", "NexusAppAccountStartup.swift")]
        for sdk_name, target in (("iphoneos", "arm64-apple-ios17.0"),
                                 ("iphonesimulator", "arm64-apple-ios17.0-simulator")):
            sdk = subprocess.check_output(["xcrun", "--sdk", sdk_name, "--show-sdk-path"], text=True).strip()
            subprocess.run(["xcrun", "swiftc", "-target", target, "-sdk", sdk,
                            "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
                            "-I", str(INCLUDE), "-typecheck", *foundation], check=True)
            print("PASS: Swift 6 strict foundation typecheck:", target)
    if args.vault_checks or args.vault_locks or args.pending_vault_checks or args.http_checks or args.immutable_object_checks:
        execution_args = []
        if args.immutable_object_checks:
            vector = HERE / "fixtures/immutable-object-vector-v1.json"
            vector_sha256 = "9ae40b1853d038b1703a8c302b2baccc77a02d87351ed9bce227c7876f586a2f"
            if hashlib.sha256(vector.read_bytes()).hexdigest() != vector_sha256:
                raise RuntimeError("Rust immutable-object golden vector changed; review contract before running")
            command = common + [str(HERE / "NexusImmutableAuthObjects.swift"), str(HERE / "ImmutableObjectChecks.swift")]
            execution_args = [str(vector)]
        elif args.http_checks:
            command = common + context + [str(HERE / "NexusAuthHTTP.swift"), str(HERE / "HTTPChecks.swift"), "-D", "NEXUS_HTTP_TESTING"]
        elif args.pending_vault_checks:
            command = common + [str(HERE / name) for name in (
                "NexusAuthVault.swift", "NexusPendingAuthVault.swift", "PendingVaultChecks.swift")]
        else:
            command = common + [str(HERE / "NexusAuthVault.swift"), str(HERE / ("VaultLockChecks.swift" if args.vault_locks else "VaultChecks.swift"))]
        with tempfile.TemporaryDirectory(prefix="nexus-auth-vault-") as temporary:
            executable = Path(temporary) / "vault-checks"
            subprocess.run(command + ["-framework", "Security", "-o", str(executable)], check=True)
            if args.immutable_object_checks and hashlib.sha256(vector.read_bytes()).hexdigest() != vector_sha256:
                raise RuntimeError("Rust immutable-object golden vector changed while compiling")
            subprocess.run([str(executable), *execution_args], check=True)
        return
    if args.transport_faults:
        command = common + context + [str(HERE / "NexusServerAuth.swift"), str(HERE / "AuthTransportFaultProbe.swift")]
        with tempfile.TemporaryDirectory(prefix="nexus-auth-faults-") as temporary:
            executable = Path(temporary) / "auth-transport-faults"
            object_file = Path(temporary) / "fault-abi.o"
            subprocess.run(["xcrun", "clang", "-target", architecture + "-apple-macosx14.0", "-std=c11",
                            "-Wall", "-Wextra", "-Werror", "-c", str(HERE / "FaultABI.c"), "-o", str(object_file)], check=True)
            subprocess.run(command + [str(object_file), "-framework", "Security", "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)
        return
    if args.catalog_storage_probe or args.build_account_catalog_host:
        entry = "AccountCatalogHost.swift" if args.build_account_catalog_host else "CatalogStorageProbe.swift"
        command = common + [str(HERE / name) for name in (
            "NexusImmutableAuthObjects.swift", "NexusAuthCatalogStorage.swift", "NexusAccountInstallation.swift", "NexusAccountCatalogRuntime.swift", "NexusAppAccountStartup.swift", entry)]
    elif args.durable_probe:
        command = common + context + [str(HERE / name) for name in (
            "NexusServerAuth.swift", "NexusAuthHTTP.swift", "NexusAuthVault.swift", "NexusPendingAuthVault.swift",
            "NexusPendingAuthWire.swift", "PendingAuthProbe.swift")] + ["-D", "NEXUS_HTTP_TESTING"]
    else:
        command = common + context + [str(HERE / "NexusServerAuth.swift"), str(HERE / "NexusAuthHTTP.swift"), str(HERE / "NexusAuthProfile.swift"),
                                      str(HERE / "ServerAuthProbe.swift"), "-D", "NEXUS_HTTP_TESTING"]
    if args.library is None:
        subprocess.run(command + ["-typecheck"], check=True)
        print("PASS: Swift 6 strict-concurrency typecheck; ABI execution not run")
        return
    library = args.library.resolve(strict=True)
    if not library.is_file() or library.suffix != ".a":
        parser.error("--library must identify an existing host static archive")
    digest = hashlib.sha256(library.read_bytes()).hexdigest()
    with tempfile.TemporaryDirectory(prefix="nexus-auth-abi-") as temporary:
        executable = Path(temporary) / "server-auth-probe"
        subprocess.run(command + [str(library), "-framework", "Security", "-o", str(executable)], check=True)
        if hashlib.sha256(library.read_bytes()).hexdigest() != digest:
            raise RuntimeError("Supplied Rust archive changed while linking")
        if args.build_account_catalog_host:
            shutil.copy2(executable, args.build_account_catalog_host)
        else:
            subprocess.run([str(executable)], check=True)
    print("Linked host archive SHA-256:", digest)


if __name__ == "__main__":
    main()
