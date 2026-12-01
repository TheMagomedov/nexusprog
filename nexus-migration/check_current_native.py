#!/usr/bin/env python3
"""Replay every approved native change from the pinned source to the current patch."""
import argparse
from functools import partial
import json
from pathlib import Path

import check_boundary as boundary
import check_native_phase20 as history


def compare_feed_accessibility(before, after, records, before_root, after_root):
    changed = history.compare(before, after, records, before_root, after_root, phase=25.1)
    manifest = "NexusBridge/source-manifest.json"
    boundary.require(changed == [manifest], "Only the retained source manifest may change for P25 accessibility")
    verify_feed_accessibility_manifest((before_root / manifest).read_bytes(), (after_root / manifest).read_bytes())
    return changed


def verify_feed_accessibility_manifest(before: bytes, after: bytes):
    expected = json.loads(before)
    picker = boundary.FEED_PICKER.removeprefix("nexus-chat-swift/Sources/")
    approval = boundary.phase25_accessibility_approval()
    boundary.require(picker in expected["files"], "The P25 source manifest must already contain the mode picker")
    expected["files"][picker] = approval["sourceSHA256"][boundary.FEED_PICKER]
    boundary.require(json.loads(after) == expected, "The P25 accessibility manifest must advance only the mode picker hash")


def verify(root: Path, *, working_tree: bool = False) -> dict:
    return history.verify(root, working_tree=working_tree, later_phases=(
        (boundary.phase21_approval, partial(history.compare, phase=21)),
        (boundary.phase22_approval, partial(history.compare, phase=22)),
        (boundary.phase23_approval, partial(history.compare, phase=23)),
        (boundary.phase25_approval, partial(history.compare, phase=25)),
        (boundary.phase25_accessibility_approval, compare_feed_accessibility),
    ), phase_numbers=tuple(range(6, 24)) + (25, 25.1))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))
