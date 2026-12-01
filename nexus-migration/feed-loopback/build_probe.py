"""Link a small Feed probe against an existing debug SwiftPM build and its Rust archive."""
import hashlib
from pathlib import Path
import platform
import subprocess

ROOT = Path(__file__).resolve().parents[2]


def compile_probe(build, binary, source):
    modules = ["NexusCore", "NexusDomain", "NexusSecurity", "NexusNetworking", "NexusPersistence", "NexusDesignSystem",
               "NexusLocalization", "NexusMessaging", "NexusFeed"]
    if (build / "NexusAppFeature.build/ServerFeedForwarding.swift.o").is_file():
        modules.append("NexusChatList")
    objects = []
    for module in modules:
        files = sorted((build / (module + ".build")).glob("*.o"))
        if not files:
            raise ValueError("Missing compiled " + module)
        objects.extend(files)
    objects += [build / "NexusAppFeature.build" / (name + ".swift.o") for name in ("ServerFeedRepository", "ServerFeedComments", "ServerFeedMediaResources")]
    for name in ("ServerFeedInteractions", "ServerFeedPublication", "ServerFeedPostPublication",
                 "ServerFeedForwardJournal", "ServerFeedForwarding"):
        implementation = build / "NexusAppFeature.build" / (name + ".swift.o")
        if implementation.is_file():
            objects.append(implementation)
    archive = build / "libnexus_core_ffi.a"
    if not archive.is_file() or not all(path.is_file() for path in objects):
        raise ValueError("Build the matching NexusAppFeature target and host Rust archive")
    target = f"{platform.machine()}-apple-macos{platform.mac_ver()[0]}"
    subprocess.run(["xcrun", "swiftc", "-target", target, "-parse-as-library", "-swift-version", "6", "-I", build / "Modules",
                    "-I", ROOT / "nexus-migration/swift-bridge/include", source, *objects,
                    archive, "-lsqlite3", "-o", binary], check=True)
    with archive.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()
