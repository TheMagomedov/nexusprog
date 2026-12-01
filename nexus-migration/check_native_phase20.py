#!/usr/bin/env python3
"""Verify P6–P20 against the native gitlink, retaining only consecutive snapshots."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile

import check_boundary as boundary
import check_native_phase19 as historical

previous = historical.previous
PATCH = previous.PATCH


def compare(before, after, records, before_root, after_root, *, phase=20):
    changed = sorted(p for p in before.keys() | after.keys() if before.get(p) != after.get(p))
    boundary.require(set(changed) == records.keys(), f"P{phase} native changes differ from the approved paths")
    for name, record in records.items():
        boundary.require(boundary.blob_state(before_root, before.get(name)) == record["origin"],
                         f"Native predecessor origin changed before P{phase}: " + name)
        boundary.require(boundary.blob_state(after_root, after.get(name)) == record["approved"][-1],
                         f"Unreviewed native P{phase} content: " + name)
    previous.check_source_whitespace(changed, before, after, before_root, after_root)
    return changed


def verify(root: Path, *, working_tree: bool = False, later_phases=(), phase_numbers=None) -> dict:
    native = root / "telegram-ios"
    boundary.require(boundary.git(native, "rev-parse", "HEAD").decode().strip() == boundary.NATIVE_PIN,
                     "Native source is not at the preserved upstream pin")
    phases = (
        (boundary.phase6_approval, previous.compare),
        (boundary.phase7_approval, historical.journal.compare),
        (boundary.phase8_approval, historical.drafts.compare),
        (boundary.phase9_approval, historical.history.compare),
        (boundary.phase10_approval, historical.committed.compare),
        (boundary.phase11_approval, historical.outbox.compare),
        (boundary.phase12_approval, historical.dispatch.compare),
        (boundary.phase13_approval, historical.producer.compare),
        (boundary.phase14_approval, historical.startup.compare),
        (boundary.phase15_approval, historical.presentation.compare),
        (boundary.phase16_approval, historical.accessibility.compare),
        (boundary.phase17_approval, historical.navigation.compare),
        (boundary.phase18_approval, historical.container.compare),
        (boundary.phase19_approval, historical.compare),
        (boundary.phase20_approval, compare),
    )
    phases += later_phases
    numbers = phase_numbers or tuple(range(6, 6 + len(phases)))
    boundary.require(len(numbers) == len(phases) and list(numbers) == sorted(set(numbers)), "Invalid replay phases")
    current_phase = numbers[-1]
    approvals = [load() for load, _ in phases]

    def baseline(approval):
        payload = boundary.git(root, "show", approval["parentCommit"] + ":" + PATCH)
        boundary.require(hashlib.sha256(payload).hexdigest() == approval["nativeBaselinePatchSHA256"],
                         "Native patch differs from the immutable checkpoint at " + approval["parentCommit"])
        return payload

    last = approvals[-1]
    current_path = root / PATCH
    boundary.require(boundary.working_state(current_path) == last["reviewedFiles"][PATCH]["approved"][-1],
                     f"Native P{current_phase} patch differs from the current exact approval")
    changes = {}
    with tempfile.TemporaryDirectory(prefix=f"nexus-phase{current_phase}-native-") as name:
        before_root = Path(name) / "p5"
        before_root.mkdir()
        before, _ = previous.replay(root, baseline(approvals[0]), before_root)
        for index, (approval, (_, comparator)) in enumerate(zip(approvals, phases)):
            number = numbers[index]
            is_current = number == current_phase
            payload = current_path.read_bytes() if is_current else baseline(approvals[index + 1])
            after_root = Path(name) / f"p{number}"
            after_root.mkdir()
            after, patch_paths = previous.replay(root, payload, after_root)
            key = "nativeChangedPaths" if is_current else f"historicalP{number}ChangedPaths"
            changes[key] = comparator(before, after, approval["nativeReviewedFiles"], before_root, after_root)
            shutil.rmtree(before_root)
            before_root, before = after_root, after
        if working_tree:
            for path in sorted(patch_paths | previous.unmasked_working_paths(native, boundary.NATIVE_PIN)):
                expected = boundary.blob_state(before_root, before.get(path))
                boundary.require(boundary.working_state(native / path) == expected,
                                 f"Native working tree differs from reviewed P{current_phase} replay: " + path)
    return {"result": "PASS", "parent": last["parentCommit"], **changes,
            "workingTreeChecked": working_tree, "runtimeAuthority": last["runtimeAuthority"]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))
