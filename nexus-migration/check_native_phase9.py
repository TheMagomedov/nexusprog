#!/usr/bin/env python3
"""Replay immutable P6/P7/P8 deltas and the exact P9 live-history mirror delta."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import tempfile

import check_boundary as boundary
import check_native_phase6 as previous
import check_native_phase7 as journal
import check_native_phase8 as drafts

PATCH = previous.PATCH


def compare(before: dict, after: dict, records: dict, before_root: Path, after_root: Path) -> list[str]:
    changed = [path for path in sorted(before.keys() | after.keys()) if before.get(path) != after.get(path)]
    boundary.require(set(changed) <= records.keys(),
                     "Unreviewed P9 native changes: " + ", ".join(path for path in changed if path not in records))
    for path, record in records.items():
        origin = boundary.blob_state(before_root, before.get(path))
        actual = boundary.blob_state(after_root, after.get(path))
        boundary.require(origin == record["origin"], "Native P8 origin changed: " + path)
        boundary.require(actual in record["approved"], "Unreviewed native P9 content: " + path)
    previous.check_source_whitespace(changed, before, after, before_root, after_root)
    return changed


def verify(root: Path, *, working_tree: bool = False) -> dict:
    approvals = [boundary.phase6_approval(), boundary.phase7_approval(),
                 boundary.phase8_approval(), boundary.phase9_approval()]
    native = root / "telegram-ios"
    boundary.require(boundary.git(native, "rev-parse", "HEAD").decode().strip() == boundary.NATIVE_PIN,
                     "Native source is not at the preserved upstream pin")
    patches = [boundary.git(root, "show", item["parentCommit"] + ":" + PATCH) for item in approvals]
    for phase, patch, item in zip(("P5", "P6", "P7", "P8"), patches, approvals):
        boundary.require(hashlib.sha256(patch).hexdigest() == item["nativeBaselinePatchSHA256"],
                         phase + " native patch differs from its immutable checkpoint")
    patches.append((root / PATCH).read_bytes())
    changes = []
    with tempfile.TemporaryDirectory(prefix="nexus-phase9-native-") as name:
        directories = [Path(name) / suffix for suffix in ("p5", "p6", "p7", "p8", "after")]
        snapshots = []
        patch_paths = set()
        for directory, patch in zip(directories, patches):
            directory.mkdir()
            snapshot, patch_paths = previous.replay(root, patch, directory)
            snapshots.append(snapshot)
        for index, comparator in enumerate((previous.compare, journal.compare, drafts.compare, compare)):
            changes.append(comparator(snapshots[index], snapshots[index + 1],
                                      approvals[index]["nativeReviewedFiles"],
                                      directories[index], directories[index + 1]))
        if working_tree:
            for path in sorted(patch_paths | previous.unmasked_working_paths(native, boundary.NATIVE_PIN)):
                expected = boundary.blob_state(directories[-1], snapshots[-1].get(path))
                boundary.require(boundary.working_state(native / path) == expected,
                                 "Native working tree differs from reviewed P9 replay: " + path)
    return {"result": "PASS", "parent": approvals[-1]["parentCommit"],
            "historicalP6ChangedPaths": changes[0], "historicalP7ChangedPaths": changes[1],
            "historicalP8ChangedPaths": changes[2], "nativeChangedPaths": changes[3],
            "workingTreeChecked": working_tree, "runtimeAuthority": approvals[-1]["runtimeAuthority"]}


def main() -> None:
    import json
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))


if __name__ == "__main__":
    main()
