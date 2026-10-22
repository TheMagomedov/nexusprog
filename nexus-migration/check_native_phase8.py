#!/usr/bin/env python3
"""Verify historical P6/P7 and exact P8 committed-draft deltas without device builds."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import tempfile

import check_boundary as boundary
import check_native_phase6 as previous
import check_native_phase7 as journal

PATCH = previous.PATCH


def compare(before: dict, after: dict, records: dict, before_root: Path, after_root: Path) -> list[str]:
    changed = [path for path in sorted(before.keys() | after.keys()) if before.get(path) != after.get(path)]
    boundary.require(set(changed) <= records.keys(),
                     "Unreviewed P8 native changes: " + ", ".join(path for path in changed if path not in records))
    for path, record in records.items():
        origin = boundary.blob_state(before_root, before.get(path))
        actual = boundary.blob_state(after_root, after.get(path))
        boundary.require(origin == record["origin"], "Native P7 origin changed: " + path)
        boundary.require(actual in record["approved"], "Unreviewed native P8 content: " + path)
    previous.check_source_whitespace(changed, before, after, before_root, after_root)
    return changed


def verify(root: Path, *, working_tree: bool = False) -> dict:
    approval = boundary.phase8_approval()
    p7_approval = boundary.phase7_approval()
    p6_approval = boundary.phase6_approval()
    native = root / "telegram-ios"
    boundary.require(boundary.git(native, "rev-parse", "HEAD").decode().strip() == boundary.NATIVE_PIN,
                     "Native source is not at the preserved upstream pin")
    patches = [boundary.git(root, "show", item["parentCommit"] + ":" + PATCH)
               for item in (p6_approval, p7_approval, approval)]
    for phase, patch, item in zip(("P5", "P6", "P7"), patches, (p6_approval, p7_approval, approval)):
        boundary.require(hashlib.sha256(patch).hexdigest() == item["nativeBaselinePatchSHA256"],
                         phase + " native patch differs from its immutable checkpoint")
    patches.append((root / PATCH).read_bytes())
    with tempfile.TemporaryDirectory(prefix="nexus-phase8-native-") as name:
        directories = [Path(name) / suffix for suffix in ("p5", "p6", "p7", "after")]
        snapshots = []
        patch_paths = set()
        for directory, patch in zip(directories, patches):
            directory.mkdir()
            snapshot, patch_paths = previous.replay(root, patch, directory)
            snapshots.append(snapshot)
        p6_changed = previous.compare(snapshots[0], snapshots[1], p6_approval["nativeReviewedFiles"],
                                      directories[0], directories[1])
        p7_changed = journal.compare(snapshots[1], snapshots[2], p7_approval["nativeReviewedFiles"],
                                     directories[1], directories[2])
        changed = compare(snapshots[2], snapshots[3], approval["nativeReviewedFiles"], directories[2], directories[3])
        if working_tree:
            for path in sorted(patch_paths | previous.unmasked_working_paths(native, boundary.NATIVE_PIN)):
                expected = boundary.blob_state(directories[3], snapshots[3].get(path))
                boundary.require(boundary.working_state(native / path) == expected,
                                 "Native working tree differs from reviewed P8 replay: " + path)
    return {"result": "PASS", "parent": approval["parentCommit"],
            "historicalP6ChangedPaths": p6_changed, "historicalP7ChangedPaths": p7_changed,
            "nativeChangedPaths": changed, "workingTreeChecked": working_tree,
            "runtimeAuthority": approval["runtimeAuthority"]}


def main() -> None:
    import json
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))


if __name__ == "__main__":
    main()
