#!/usr/bin/env python3
"""Replay every approved native change from the pinned source to the current patch."""
import argparse
from functools import partial
import json
from pathlib import Path

import check_boundary as boundary
import check_native_phase20 as history


def verify(root: Path, *, working_tree: bool = False) -> dict:
    return history.verify(root, working_tree=working_tree, later_phases=(
        (boundary.phase21_approval, partial(history.compare, phase=21)),
        (boundary.phase22_approval, partial(history.compare, phase=22)),
        (boundary.phase23_approval, partial(history.compare, phase=23)),
        (boundary.phase25_approval, partial(history.compare, phase=25)),
    ), phase_numbers=tuple(range(6, 24)) + (25,))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))
