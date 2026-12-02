"""Materialize current exact own journal sources; no native checkout required."""
from pathlib import Path
import hashlib
import subprocess

import check_boundary

JOURNAL = "submodules/Postbox/Sources/NexusDraftJournal.swift"
TRANSPORT = "submodules/TelegramUI/Sources/NexusLiveDraftTransport.swift"
AUTHORITY = "submodules/Postbox/Sources/NexusDraftAuthority.swift"
MIRROR = "submodules/TelegramUI/Sources/NexusLiveDraftMirror.swift"
HISTORY_JOURNAL = "submodules/Postbox/Sources/NexusHistoryJournal.swift"
HISTORY_TRANSPORT = "submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift"
HISTORY_MIRROR = "submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift"
HISTORY_AUTHORITY = "submodules/Postbox/Sources/NexusHistoryAuthority.swift"
OUTBOX_TRANSPORT = "submodules/TelegramUI/Sources/NexusLiveOutboxTransport.swift"
PRODUCER_TRANSPORT = "submodules/TelegramUI/Sources/NexusLiveProducerTransport.swift"
PRODUCER_RECEIPTS = "submodules/Postbox/Sources/NexusProducerCommand.swift"
PRODUCER_MODELS = "submodules/TelegramCore/Sources/PendingMessages/NexusProducerCommand.swift"
PRODUCER_PREPARATION = "submodules/TelegramCore/Sources/PendingMessages/NexusProducerPreparation.swift"
HISTORY_SQLITE = "submodules/Postbox/Sources/SqliteValueBox.swift"
PATCH = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"


def materialize(root: Path, destination: Path, *, include_mirror: bool = False,
                include_authority: bool = False) -> tuple[Path, ...]:
    names = (JOURNAL, TRANSPORT) + ((MIRROR,) if include_mirror else ()) + ((AUTHORITY,) if include_authority else ())
    return _materialize(root, destination, names)


def materialize_history(root: Path, destination: Path, *, include_mirror: bool = False,
                        include_sqlite: bool = False, include_authority: bool = False) -> tuple[Path, ...]:
    # Existing native files cannot be reconstructed by applying an add-only
    # patch to an empty tree. The optional method harness requires a real
    # checkout and one hash-checked temporary snapshot, never a repository copy.
    sqlite = _captured_native_source(root, HISTORY_SQLITE) if include_sqlite else None
    names = (HISTORY_JOURNAL, HISTORY_TRANSPORT) + ((HISTORY_MIRROR,) if include_mirror else ()) + ((HISTORY_AUTHORITY,) if include_authority else ())
    result = _materialize(root, destination, names)
    if sqlite is not None:
        target = destination / HISTORY_SQLITE
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(sqlite[0])
        target.chmod(0o755 if sqlite[1] == "100755" else 0o644)
        result += (target,)
    return result


def materialize_outbox(root: Path, destination: Path) -> tuple[Path, ...]:
    """Extract the exact own command-journal transport, without native codecs."""
    return _materialize(root, destination, (OUTBOX_TRANSPORT,))


def materialize_producer(root: Path, destination: Path) -> tuple[Path, ...]:
    """Extract the exact own producer transport, without native codecs or UI."""
    return _materialize(root, destination, (PRODUCER_TRANSPORT,))


def materialize_producer_receipts(root: Path, destination: Path) -> tuple[Path, ...]:
    """Extract the exact native producer receipt/context boundary for its harness."""
    return _materialize(root, destination, (PRODUCER_RECEIPTS,))


def materialize_producer_dtos(root: Path, destination: Path) -> Path:
    """Compile the production recovered-draft JSON boundary, not a fixture codec."""
    models, preparation = _materialize(root, destination, (PRODUCER_MODELS, PRODUCER_PREPARATION))

    def section(source: str, start: str, end: str) -> str:
        if source.count(start) != 1 or source.count(end) != 1:
            raise ValueError("Producer DTO boundary changed; review the serialization probe")
        first, last = source.index(start), source.index(end)
        if last <= first:
            raise ValueError("Producer DTO boundary changed; review the serialization probe")
        return source[first:last]

    model_source = models.read_text()
    result = destination / "NativeProducerDTO.swift"
    result.write_text("import Foundation\n\n" +
        section(model_source, "func nexusObject<", "\nfunc nexusNativeID(") + "\n\n" +
        section(model_source, "struct NexusProducerScope: Codable {", "\nstruct NexusProducerPayload: Codable {") + "\n\n" +
        section(preparation.read_text(), "struct NexusProducerDraftWitness: Codable {", "\nfunc nexusSameProducerDraft(") + "\n")
    return result


def _captured_native_source(root: Path, name: str) -> tuple[bytes, str]:
    native = root / "telegram-ios"
    source = native / name
    if not (native / ".git").exists() or source.is_symlink() or not source.is_file():
        raise ValueError("Optional native method test requires an initialized reviewed checkout")
    before = source.stat()
    data = source.read_bytes()
    after = source.stat()
    mode = "100755" if before.st_mode & 0o111 else "100644"
    records = reviewed_native_sources(check_boundary.phase32_approval())
    expected = records[name]["approved"][-1]
    if (before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns, before.st_mode) != (
            after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns, after.st_mode):
        raise ValueError("Native source changed during capture")
    if {"mode": mode, "sha256": hashlib.sha256(data).hexdigest()} != expected:
        raise ValueError("Optional native source differs from current exact approval")
    return data, mode


def reviewed_native_sources(current):
    return (check_boundary.phase7_approval()["nativeReviewedFiles"] |
               check_boundary.phase8_approval()["nativeReviewedFiles"] |
               check_boundary.phase9_approval()["nativeReviewedFiles"] |
               check_boundary.phase10_approval()["nativeReviewedFiles"] |
               check_boundary.phase11_approval()["nativeReviewedFiles"] |
               check_boundary.phase12_approval()["nativeReviewedFiles"] |
               check_boundary.phase13_approval()["nativeReviewedFiles"] |
               check_boundary.phase14_approval()["nativeReviewedFiles"] |
               check_boundary.phase15_approval()["nativeReviewedFiles"] |
               check_boundary.phase16_approval()["nativeReviewedFiles"] |
               check_boundary.phase17_approval()["nativeReviewedFiles"] |
               check_boundary.phase18_approval()["nativeReviewedFiles"] | check_boundary.phase19_approval()["nativeReviewedFiles"] |
               check_boundary.phase20_approval()["nativeReviewedFiles"] | check_boundary.phase21_approval()["nativeReviewedFiles"] |
               check_boundary.phase22_approval()["nativeReviewedFiles"] | check_boundary.phase23_approval()["nativeReviewedFiles"] |
               check_boundary.phase25_approval()["nativeReviewedFiles"] | check_boundary.phase25_accessibility_approval()["nativeReviewedFiles"] |
               check_boundary.phase26_approval()["nativeReviewedFiles"] | check_boundary.phase27_approval()["nativeReviewedFiles"] | check_boundary.phase28_approval()["nativeReviewedFiles"] | check_boundary.phase29_approval()["nativeReviewedFiles"] | check_boundary.phase30_approval()["nativeReviewedFiles"] | check_boundary.phase31_approval()["nativeReviewedFiles"] | current["nativeReviewedFiles"])


def _materialize(root: Path, destination: Path, names: tuple[str, ...]) -> tuple[Path, ...]:
    if destination.is_symlink() or not destination.is_dir() or any(destination.iterdir()):
        raise ValueError("Source extraction requires a fresh temporary directory")
    approval = check_boundary.phase32_approval()
    records = reviewed_native_sources(approval)
    patch_path = root / PATCH
    if (patch_path.is_symlink() or not patch_path.is_file() or
            check_boundary.working_state(patch_path) != approval["reviewedFiles"][PATCH]["approved"][-1]):
        raise ValueError("Native patch is not reviewed")
    patch = patch_path.read_bytes()
    command = ["git", "apply", "--whitespace=nowarn", *("--include=" + name for name in names)]
    subprocess.run([*command, "--check"], input=patch, cwd=destination, check=True, capture_output=True)
    subprocess.run(command, input=patch, cwd=destination, check=True, capture_output=True)
    result = []
    for name in names:
        source = destination / name
        if not source.is_file() or source.is_symlink():
            raise ValueError("Missing reviewed journal source")
        expected = records[name]["approved"][-1]
        state = check_boundary.working_state(source)
        if state != expected:
            raise ValueError("Extracted native source differs from exact approval")
        native = root / "telegram-ios"
        actual = native / name
        initialized = (native / ".git").exists() or (native / ".git").is_symlink()
        if actual.is_symlink() or ((actual.exists() or initialized) and check_boundary.working_state(actual) != state):
            raise ValueError("Native checkout differs from reviewed source")
        result.append(source)
    return tuple(result)
