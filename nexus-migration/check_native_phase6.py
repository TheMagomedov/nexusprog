#!/usr/bin/env python3
"""Verify the exact P5-to-P6 native export-only delta using disposable Git trees."""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import subprocess
import tempfile

import check_boundary as boundary

PATCH = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"


def replay(root: Path, patch: bytes, directory: Path) -> tuple[dict, set[str]]:
    native = root / "telegram-ios"
    boundary.git(directory, "init", "-q")
    objects = boundary.git(native, "rev-parse", "--git-path", "objects").decode().strip()
    objects = (native / objects).resolve()
    (directory / ".git/objects/info/alternates").write_text(str(objects) + "\n")
    boundary.git(directory, "read-tree", boundary.NATIVE_PIN)
    patch_file = directory / "reviewed.patch"
    patch_file.write_bytes(patch)
    paths = set()
    for entry in boundary.nul_paths(boundary.git(directory, "apply", "--numstat", "-z", str(patch_file))):
        fields = entry.split("\t", 2)
        boundary.require(len(fields) == 3 and fields[2], "Renames require explicit native review")
        path = fields[2]
        p = Path(path)
        boundary.require(not p.is_absolute() and ".." not in p.parts and ".git" not in p.parts,
                         "Unsafe native patch path")
        paths.add(path)
    original = boundary.tree(directory, boundary.NATIVE_PIN)
    # Only patch inputs are materialized, never the full app or its nested repos.
    checkout = sorted(paths & original.keys())
    for path in checkout:
        boundary.require(original[path][0] in {"100644", "100755"}, "Native patch changed a gitlink or unsupported mode")
    subprocess.run(["git", "checkout-index", "--index", "--stdin", "-z"], cwd=directory,
                   input=b"".join(path.encode() + b"\0" for path in checkout),
                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
    boundary.git(directory, "apply", "--index", "--check", str(patch_file))
    boundary.git(directory, "apply", "--index", str(patch_file))
    return boundary.tree(directory, boundary.git(directory, "write-tree").decode().strip()), paths


def check_source_whitespace(changed: list[str], before: dict, after: dict,
                            before_root: Path, after_root: Path) -> None:
    # Patch-container context may contain unchanged upstream whitespace. Check
    # the actual source delta independently of that artifact's .gitattributes.
    with tempfile.TemporaryDirectory(prefix="nexus-phase6-whitespace-") as name:
        temporary = Path(name)
        old, new = temporary / "before.swift", temporary / "after.swift"
        for path in changed:
            old.write_bytes(boundary.git(before_root, "cat-file", "blob", before[path][1]) if path in before else b"")
            new.write_bytes(boundary.git(after_root, "cat-file", "blob", after[path][1]) if path in after else b"")
            result = subprocess.run(
                ["git", "-c", "core.attributesFile=/dev/null", "-c",
                 "core.whitespace=blank-at-eol,blank-at-eof,space-before-tab", "diff",
                 "--no-index", "--no-ext-diff", "--check", "--", str(old), str(new)],
                cwd=temporary, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
            # --no-index returns 1 for an ordinary clean diff; --check emits
            # diagnostics for whitespace faults. Git errors also fail closed.
            boundary.require(result.returncode in (0, 1) and not result.stdout and not result.stderr,
                             "Native source whitespace check failed: " + path + "\n" +
                             (result.stdout + result.stderr).decode(errors="replace"))


def compare(before: dict, after: dict, records: dict, before_root: Path, after_root: Path) -> list[str]:
    changed = [p for p in sorted(before.keys() | after.keys()) if before.get(p) != after.get(p)]
    boundary.require(set(changed) <= records.keys(), "Unreviewed native changes: " + ", ".join(p for p in changed if p not in records))
    for name, record in records.items():
        origin = boundary.blob_state(before_root, before.get(name))
        actual = boundary.blob_state(after_root, after.get(name))
        boundary.require(origin == record["origin"], "Native P5 origin changed: " + name)
        boundary.require(actual in record["approved"], "Unreviewed native P6 content: " + name)
    check_source_whitespace(changed, before, after, before_root, after_root)
    return changed


def unmasked_working_paths(native: Path, revision: str) -> set[str]:
    for entry in boundary.nul_paths(boundary.git(native, "ls-files", "-v", "-z")):
        flag, path = entry[0], entry[2:]
        boundary.require(not flag.islower() and flag != "S",
                         "Native path hidden by assume-unchanged/skip-worktree: " + path)
    dirty = boundary.nul_paths(boundary.git(native, "-c", "core.filemode=true", "diff", "--no-ext-diff",
                                            "--name-only", "-z", revision, "--"))
    new = boundary.nul_paths(boundary.git(native, "ls-files", "--others", "--exclude-standard", "-z"))
    return set(dirty + new)


def verify(root: Path, *, working_tree: bool = False) -> dict:
    approval = boundary.phase6_approval()
    native = root / "telegram-ios"
    boundary.require(boundary.git(native, "rev-parse", "HEAD").decode().strip() == boundary.NATIVE_PIN,
                     "Native source is not at the preserved upstream pin")
    before_patch = boundary.git(root, "show", approval["parentCommit"] + ":" + PATCH)
    boundary.require(hashlib.sha256(before_patch).hexdigest() == approval["nativeBaselinePatchSHA256"],
                     "P5 native patch differs from its immutable checkpoint")
    after_patch = (root / PATCH).read_bytes()
    with tempfile.TemporaryDirectory(prefix="nexus-phase6-native-") as name:
        temporary = Path(name)
        before_root, after_root = temporary / "before", temporary / "after"
        before_root.mkdir()
        after_root.mkdir()
        before, _ = replay(root, before_patch, before_root)
        after, patch_paths = replay(root, after_patch, after_root)
        changed = compare(before, after, approval["nativeReviewedFiles"], before_root, after_root)
        if working_tree:
            for path in sorted(patch_paths | unmasked_working_paths(native, boundary.NATIVE_PIN)):
                expected = boundary.blob_state(after_root, after.get(path))
                boundary.require(boundary.working_state(native / path) == expected,
                                 "Native working tree differs from reviewed replay: " + path)
    return {"result": "PASS", "parent": approval["parentCommit"], "nativeChangedPaths": changed,
            "workingTreeChecked": working_tree, "runtimeAuthority": "native-authoritative"}


def main() -> None:
    import json
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--working-tree", action="store_true")
    args = parser.parse_args()
    print(json.dumps(verify(args.root.resolve(), working_tree=args.working_tree), indent=2))


if __name__ == "__main__":
    main()
