#!/usr/bin/env python3
"""Replay every approved native change from the pinned source to the current patch."""
import argparse
from functools import partial
import json
from pathlib import Path

import check_boundary as boundary
import check_native_phase20 as history


def verify_manifest_hashes(before: bytes, after: bytes, changes: dict, label: str):
    expected = json.loads(before)
    for source, digest in changes.items():
        name = source.removeprefix("nexus-chat-swift/Sources/")
        boundary.require(name in expected["files"] and expected["files"][name] != digest,
                         f"{label} requires an existing mirror file to advance: {name}")
        expected["files"][name] = digest
    boundary.require(json.loads(after) == expected, label + " must advance only its reviewed mirror hashes")


def verify_feed_accessibility_manifest(before: bytes, after: bytes):
    approval = boundary.phase25_accessibility_approval()
    verify_manifest_hashes(before, after, {boundary.FEED_PICKER: approval["sourceSHA256"][boundary.FEED_PICKER]},
                           "P25 accessibility")


def compare_feed_manifest(before, after, records, before_root, after_root, *, phase, verify):
    changed = history.compare(before, after, records, before_root, after_root, phase=phase)
    manifest = "NexusBridge/source-manifest.json"
    boundary.require(changed == [manifest], f"Only the retained source manifest may change for P{phase}")
    verify((before_root / manifest).read_bytes(), (after_root / manifest).read_bytes())
    return changed


def verify_commands_manifest(before: bytes, after: bytes):
    sources = boundary.phase26_approval()["sourceSHA256"]
    verify_manifest_hashes(before, after, {name: sources[name] for name in boundary.PHASE26_MIRROR}, "P26")


def verify_pages_manifest(before: bytes, after: bytes):
    sources = boundary.phase27_approval()["sourceSHA256"]
    verify_manifest_hashes(before, after, {name: sources[name] for name in boundary.PHASE27_MIRROR}, "P27")


def verify_publication_manifest(before: bytes, after: bytes):
    sources = boundary.phase28_approval()["sourceSHA256"]
    verify_manifest_hashes(before, after, {name: sources[name] for name in boundary.PHASE28_MIRROR}, "P28")


def verify_editor_manifest(before: bytes, after: bytes):
    sources = boundary.phase29_approval()["sourceSHA256"]
    verify_manifest_hashes(before, after, {name: sources[name] for name in boundary.PHASE29_MIRROR}, "P29")


def verify_post_publication_manifest(before: bytes, after: bytes):
    sources = boundary.phase30_approval()["sourceSHA256"]
    verify_manifest_hashes(before, after, {name: sources[name] for name in boundary.PHASE30_MIRROR}, "P30")


def verify_forward_manifest(before: bytes, after: bytes):
    sources = boundary.phase31_approval()["sourceSHA256"]
    expected = json.loads(before)
    for source in boundary.PHASE31_NEW_MIRROR:
        name = source.removeprefix("nexus-chat-swift/Sources/")
        boundary.require(name not in expected["files"], "P31 requires a new mirror file: " + name)
        expected["files"][name] = sources[source]
    existing = {name: sources[name] for name in boundary.PHASE31_MIRROR - boundary.PHASE31_NEW_MIRROR}
    verify_manifest_hashes(json.dumps(expected).encode(), after, existing, "P31")


def verify_avatar_manifest(before: bytes, after: bytes):
    sources = boundary.phase32_approval()["sourceSHA256"]
    verify_manifest_hashes(before, after, {name: sources[name] for name in boundary.PHASE32_MIRROR}, "P32")


def verify(root: Path, *, working_tree: bool = False) -> dict:
    return history.verify(root, working_tree=working_tree, later_phases=(
        (boundary.phase21_approval, partial(history.compare, phase=21)),
        (boundary.phase22_approval, partial(history.compare, phase=22)),
        (boundary.phase23_approval, partial(history.compare, phase=23)),
        (boundary.phase25_approval, partial(history.compare, phase=25)),
        (boundary.phase25_accessibility_approval, partial(compare_feed_manifest, phase=25.1, verify=verify_feed_accessibility_manifest)),
        (boundary.phase26_approval, partial(compare_feed_manifest, phase=26, verify=verify_commands_manifest)),
        (boundary.phase27_approval, partial(compare_feed_manifest, phase=27, verify=verify_pages_manifest)),
        (boundary.phase28_approval, partial(compare_feed_manifest, phase=28, verify=verify_publication_manifest)),
        (boundary.phase29_approval, partial(compare_feed_manifest, phase=29, verify=verify_editor_manifest)),
        (boundary.phase30_approval, partial(compare_feed_manifest, phase=30, verify=verify_post_publication_manifest)),
        (boundary.phase31_approval, partial(compare_feed_manifest, phase=31, verify=verify_forward_manifest)),
        (boundary.phase32_approval, partial(compare_feed_manifest, phase=32, verify=verify_avatar_manifest)),
    ), phase_numbers=tuple(range(6, 24)) + (25, 25.1, 26, 27, 28, 29, 30, 31, 32))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))
