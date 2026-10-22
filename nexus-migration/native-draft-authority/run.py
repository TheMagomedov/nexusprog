#!/usr/bin/env python3
"""Compile the exact reviewed own snapshot/cache/gate code, without native table copies."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "nexus-migration"))
import check_boundary
from native_journal_sources import materialize
HARNESS = Path(__file__).with_name("NativeDraftAuthorityChecks.swift")
PREFERENCES = "submodules/Postbox/Sources/PreferencesView.swift"


def prefix_before(source: str, marker: str) -> str:
    if source.count(marker) != 1:
        raise ValueError("Production source boundary changed; review exact extraction")
    return source[:source.index(marker)]


def reviewed_native_preferences(root: Path) -> bytes:
    source = root / "telegram-ios" / PREFERENCES
    if source.is_symlink() or not source.is_file():
        raise ValueError("Native preference view requires the reviewed initialized checkout")
    data = source.read_bytes()
    state = {"mode": "100755" if source.stat().st_mode & 0o111 else "100644",
             "sha256": hashlib.sha256(data).hexdigest()}
    expected = check_boundary.phase8_approval()["nativeReviewedFiles"][PREFERENCES]["approved"][-1]
    if state != expected:
        raise ValueError("Native preference view differs from exact P8 approval")
    return data


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-preferences", action="store_true",
                        help="Also compile the exact approved native preference view; requires native checkout")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nexus-native-draft-authority-") as temporary:
        directory = Path(temporary)
        journal, _, authority = materialize(ROOT, directory, include_authority=True)
        journal_prefix = prefix_before(journal.read_text(), "\nfinal class NexusDraftJournalTable: Table {")
        authority_prefix = prefix_before(authority.read_text(), "\nfinal class NexusDraftAuthorityCoordinator {")
        # These are byte-for-byte prefixes of own reviewed source. The native
        # table/transaction integration is qualified only in the full app.
        journal_dto = directory / "JournalDTO.swift"
        authority_code = directory / "Authority.swift"
        journal_dto.write_text(journal_prefix)
        authority_code.write_text(authority_prefix)
        executable = directory / "checks"
        subprocess.run(["swiftc", "-parse-as-library", "-swift-version", "6",
                        "-strict-concurrency=complete", "-warnings-as-errors",
                        str(journal_dto), str(authority_code), str(HARNESS), "-o", str(executable)], check=True)
        subprocess.run([str(executable)], check=True)
        if args.native_preferences:
            # Capture approved bytes once; never compile a changing checkout or
            # commit a copy of the retained implementation into independent code.
            preferences = directory / "PreferencesView.swift"
            preferences.write_bytes(reviewed_native_preferences(ROOT))
            checks = Path(__file__).with_name("NativeDraftPreferenceViewChecks.swift")
            executable = directory / "preference-checks"
            subprocess.run(["swiftc", "-parse-as-library", "-swift-version", "6",
                            "-strict-concurrency=complete", "-warnings-as-errors",
                            str(preferences), str(checks), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)


if __name__ == "__main__":
    main()
