"""Materialize only the reviewed journal sources; no native checkout required."""
from pathlib import Path
import hashlib
import subprocess

import check_boundary

JOURNAL = "submodules/Postbox/Sources/NexusDraftJournal.swift"
TRANSPORT = "submodules/TelegramUI/Sources/NexusLiveDraftTransport.swift"
AUTHORITY = "submodules/Postbox/Sources/NexusDraftAuthority.swift"
MIRROR = "submodules/TelegramUI/Sources/NexusLiveDraftMirror.swift"
PATCH = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"


def materialize(root: Path, destination: Path, *, include_mirror: bool = False,
                include_authority: bool = False) -> tuple[Path, ...]:
    if destination.is_symlink() or not destination.is_dir() or any(destination.iterdir()):
        raise ValueError("Source extraction requires a fresh temporary directory")
    approval = check_boundary.phase8_approval()
    records = check_boundary.phase7_approval()["nativeReviewedFiles"] | approval["nativeReviewedFiles"]
    patch = (root / PATCH).read_bytes()
    digest = hashlib.sha256(patch).hexdigest()
    if not any(s and s["sha256"] == digest for s in approval["reviewedFiles"][PATCH]["approved"]):
        raise ValueError("Native patch is not reviewed")
    names = (JOURNAL, TRANSPORT) + ((MIRROR,) if include_mirror else ()) + ((AUTHORITY,) if include_authority else ())
    command = ["git", "apply", "--whitespace=nowarn", *("--include=" + name for name in names)]
    subprocess.run([*command, "--check"], input=patch, cwd=destination, check=True, capture_output=True)
    subprocess.run(command, input=patch, cwd=destination, check=True, capture_output=True)
    result = []
    for name in names:
        source = destination / name
        if not source.is_file() or source.is_symlink():
            raise ValueError("Missing reviewed journal source")
        states = records[name]["approved"]
        state = check_boundary.working_state(source)
        if state not in states:
            raise ValueError("Extracted native source differs from exact approval")
        native = root / "telegram-ios"
        actual = native / name
        initialized = (native / ".git").exists() or (native / ".git").is_symlink()
        if actual.is_symlink() or ((actual.exists() or initialized) and check_boundary.working_state(actual) != state):
            raise ValueError("Native checkout differs from reviewed source")
        result.append(source)
    return tuple(result)
