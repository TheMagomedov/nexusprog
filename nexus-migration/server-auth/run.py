#!/usr/bin/env python3
"""Typecheck, or link a supplied host Rust library to the isolated Swift auth probe.

Never builds Rust, changes app/native sources, writes Keychain or performs HTTP.
"""
import argparse
import hashlib
from pathlib import Path
import platform
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
INCLUDE = HERE.parent / "swift-bridge/include"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, help="Exact existing host libnexus_core_ffi.a to link")
    parser.add_argument("--transport-faults", action="store_true", help="Run the synthetic fault ABI instead of Rust")
    parser.add_argument("--vault-checks", action="store_true", help="Run own vault checks with synthetic backing only")
    parser.add_argument("--vault-locks", action="store_true", help="Run isolated temporary host file-lock checks")
    parser.add_argument("--http-checks", action="store_true", help="Run synthetic URLProtocol checks without real networking")
    args = parser.parse_args()
    if sum((args.transport_faults, args.vault_checks, args.vault_locks, args.http_checks, args.library is not None)) > 1:
        parser.error("Choose only one execution mode")
    architecture = platform.machine()
    if platform.system() != "Darwin" or architecture not in ("arm64", "x86_64"):
        parser.error("Requires an Apple host Swift toolchain and Security.framework")
    common = ["xcrun", "swiftc", "-target", architecture + "-apple-macosx14.0",
               "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
               "-parse-as-library", "-I", str(INCLUDE)]
    context = [str(HERE / "NexusAuthOwnerContext.swift")]
    if args.vault_checks or args.vault_locks or args.http_checks:
        if args.http_checks:
            command = common + context + [str(HERE / "NexusAuthHTTP.swift"), str(HERE / "HTTPChecks.swift"), "-D", "NEXUS_HTTP_TESTING"]
        else:
            command = common + [str(HERE / "NexusAuthVault.swift"), str(HERE / ("VaultLockChecks.swift" if args.vault_locks else "VaultChecks.swift"))]
        with tempfile.TemporaryDirectory(prefix="nexus-auth-vault-") as temporary:
            executable = Path(temporary) / "vault-checks"
            subprocess.run(command + ["-framework", "Security", "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)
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
        subprocess.run([str(executable)], check=True)
    print("Linked host archive SHA-256:", digest)


if __name__ == "__main__":
    main()
