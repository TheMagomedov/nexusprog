#!/usr/bin/env python3
"""Verify historical P6 and exact P7 native draft-journal deltas without device builds."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import tempfile

import check_boundary as boundary
import check_native_phase6 as previous

PATCH = previous.PATCH


def compare(before: dict, after: dict, records: dict, before_root: Path, after_root: Path) -> list[str]:
    changed = [path for path in sorted(before.keys() | after.keys()) if before.get(path) != after.get(path)]
    boundary.require(set(changed) <= records.keys(),
                     "Unreviewed P7 native changes: " + ", ".join(path for path in changed if path not in records))
    for path, record in records.items():
        origin = boundary.blob_state(before_root, before.get(path))
        actual = boundary.blob_state(after_root, after.get(path))
        boundary.require(origin == record["origin"], "Native P6 origin changed: " + path)
        boundary.require(actual in record["approved"], "Unreviewed native P7 content: " + path)
    previous.check_source_whitespace(changed, before, after, before_root, after_root)
    return changed


def verify(root: Path, *, working_tree: bool = False) -> dict:
    approval = boundary.phase7_approval()
    historical = boundary.phase6_approval()
    native = root / "telegram-ios"
    boundary.require(boundary.git(native, "rev-parse", "HEAD").decode().strip() == boundary.NATIVE_PIN,
                     "Native source is not at the preserved upstream pin")
    p5_patch = boundary.git(root, "show", historical["parentCommit"] + ":" + PATCH)
    p6_patch = boundary.git(root, "show", approval["parentCommit"] + ":" + PATCH)
    boundary.require(hashlib.sha256(p5_patch).hexdigest() == historical["nativeBaselinePatchSHA256"],
                     "Historical P5 native patch differs from its immutable checkpoint")
    boundary.require(hashlib.sha256(p6_patch).hexdigest() == approval["nativeBaselinePatchSHA256"],
                     "P6 native patch differs from its immutable checkpoint")
    current_patch = (root / PATCH).read_bytes()
    with tempfile.TemporaryDirectory(prefix="nexus-phase7-native-") as name:
        temporary = Path(name)
        p5_root, p6_root, after_root = (temporary / suffix for suffix in ("p5", "p6", "after"))
        for directory in (p5_root, p6_root, after_root):
            directory.mkdir()
        p5, _ = previous.replay(root, p5_patch, p5_root)
        p6, _ = previous.replay(root, p6_patch, p6_root)
        historical_changed = previous.compare(p5, p6, historical["nativeReviewedFiles"], p5_root, p6_root)
        after, patch_paths = previous.replay(root, current_patch, after_root)
        changed = compare(p6, after, approval["nativeReviewedFiles"], p6_root, after_root)
        if working_tree:
            for path in sorted(patch_paths | previous.unmasked_working_paths(native, boundary.NATIVE_PIN)):
                expected = boundary.blob_state(after_root, after.get(path))
                boundary.require(boundary.working_state(native / path) == expected,
                                 "Native working tree differs from reviewed P7 replay: " + path)
    return {"result": "PASS", "parent": approval["parentCommit"],
            "historicalP6ChangedPaths": historical_changed, "nativeChangedPaths": changed,
            "workingTreeChecked": working_tree, "runtimeAuthority": approval["runtimeAuthority"]}


def main() -> None:
    import json
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))


if __name__ == "__main__":
    main()
