#!/usr/bin/env python3
"""Replay the pinned native source snapshot without building or modifying it.

Only the top-level telegram-ios submodule needs to be initialized. Nested
gitlinks remain at the exact upstream pins; patches that modify those pins or
their contents are rejected. This is a source reproducibility check, not a
device build, signing, privacy, or release qualification.
"""

import argparse
import ast
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
import tempfile


def run(arguments, cwd, *, data=None):
    result = subprocess.run(
        [str(value) for value in arguments], cwd=cwd, input=data,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True,
    )
    return result.stdout


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def literal_assignment(path, name):
    for node in ast.parse(path.read_text()).body:
        if isinstance(node, ast.Assign) and any(
            isinstance(target, ast.Name) and target.id == name for target in node.targets
        ):
            return ast.literal_eval(node.value)
    raise ValueError(f"Missing literal {name} in {path.name}")


def safe_path(value):
    path = PurePosixPath(value)
    require(value and not path.is_absolute() and ".." not in path.parts
            and ".git" not in path.parts and str(path) == value,
            f"Unsafe snapshot path: {value}")
    return path


def tree_entries(repository, revision):
    entries = {}
    for record in run(["git", "ls-tree", "-r", "-z", revision], repository).split(b"\0"):
        if record:
            metadata, path = record.split(b"\t", 1)
            mode, kind, object_id = metadata.decode().split()
            entries[path.decode()] = (mode, kind, object_id)
    return entries


def verify(root):
    native = root / "telegram-ios"
    integration = root / "telegram-integration"
    pin = literal_assignment(integration / "scripts/nexus_telegram.py", "UPSTREAM_COMMIT")
    require(isinstance(pin, str) and re.fullmatch(r"[0-9a-f]{40}", pin), "Invalid upstream pin")
    # The index is also usable before the parent integration's first commit.
    # In a CI checkout it is identical to the committed parent tree.
    gitlink = run(["git", "ls-files", "--stage", "-z", "--", "telegram-ios"], root)
    require(gitlink == f"160000 {pin} 0\ttelegram-ios\0".encode(),
            "Parent telegram-ios gitlink differs from UPSTREAM_COMMIT")
    require(run(["git", "rev-parse", "HEAD"], native).decode().strip() == pin,
            "Initialize telegram-ios at the pinned upstream commit")

    original_tree = tree_entries(native, pin)
    nested_pins = {path: value[2] for path, value in original_tree.items() if value[0] == "160000"}
    patches = sorted((integration / "patches").glob("*.patch"))
    require(patches, "No native integration patches found")
    patch_hashes = {path.name: digest(path) for path in patches}
    paths = set()
    for patch in patches:
        records = run(["git", "apply", "--numstat", "-z", patch], native).split(b"\0")
        for record in records:
            if not record:
                continue
            fields = record.split(b"\t", 2)
            require(len(fields) == 3 and fields[2], "Patch renames require explicit replay support")
            path = fields[2].decode()
            safe_path(path)
            require(path != ".gitmodules" and not any(
                path == nested or path.startswith(nested + "/") for nested in nested_pins
            ), f"Patch changes pinned submodule configuration or contents: {path}")
            require(not path.startswith("NexusBridge/Modules/"), "Generated mirror must not be in the patch")
            require(path not in original_tree or original_tree[path][0] in ("100644", "100755"),
                    f"Unsupported patched upstream file mode: {path}")
            paths.add(path)

    with tempfile.TemporaryDirectory(prefix="nexus-native-source-replay-") as directory:
        replay = Path(directory)
        run(["git", "init", "-q"], replay)
        # Read upstream objects without copying the whole repository or writing
        # to its object database. All replay objects and files stay temporary.
        objects = run(["git", "rev-parse", "--git-path", "objects"], native).decode().strip()
        objects = (native / objects).resolve()
        (replay / ".git/objects/info/alternates").write_text(str(objects) + "\n")
        run(["git", "read-tree", pin], replay)
        baseline_tree = run(["git", "write-tree"], replay).strip()
        checkout = sorted((paths & original_tree.keys()) | {".gitmodules"})
        run(["git", "checkout-index", "--index", "--stdin", "-z"], replay,
            data=b"".join(path.encode() + b"\0" for path in checkout))
        for patch in patches:
            run(["git", "apply", "--index", "--check", patch], replay)
            run(["git", "apply", "--index", patch], replay)
        patched_tree = run(["git", "write-tree"], replay).decode().strip()
        replay_pins = {path: value[2] for path, value in tree_entries(replay, patched_tree).items()
                       if value[0] == "160000"}
        require(replay_pins == nested_pins, "Patch changed nested submodule pins")

        bridge = replay / "NexusBridge"
        sync = bridge / "sync_modules.py"
        manifest = json.loads((bridge / "source-manifest.json").read_text())
        modules = literal_assignment(sync, "MODULES")
        require(list(modules) == manifest["modules"], "Manifest module list differs from sync contract")
        source = root / "nexus-chat-swift/Sources"
        actual = {}
        for module in modules:
            require(re.fullmatch(r"[A-Za-z][A-Za-z0-9]*", module), "Invalid module name")
            require((source / module).is_dir(), f"Missing source module: {module}")
            for path in sorted((source / module).rglob("*")):
                require(not path.is_symlink(), f"Source symlink is unsupported: {path.relative_to(source)}")
                if path.is_file() and not path.name.startswith("."):
                    actual[path.relative_to(source).as_posix()] = digest(path)
        require(actual == manifest["files"],
                "Parent sources differ from the pinned mirror manifest (including missing or added files)")
        for path in manifest["files"]:
            safe_path(path)
        run([sys.executable, sync, "--bootstrap", "--source", source], replay)
        run([sys.executable, sync, "--check"], replay)

        for patch in reversed(patches):
            run(["git", "apply", "--index", "--reverse", "--check", patch], replay)
            run(["git", "apply", "--index", "--reverse", patch], replay)
        require(run(["git", "write-tree"], replay).strip() == baseline_tree,
                "Reversing patches did not restore the exact upstream tree")
        for path in checkout:
            file = replay / path
            mode, _, object_id = original_tree[path]
            require(file.is_file() and not file.is_symlink(), f"Upstream file not restored: {path}")
            require(run(["git", "hash-object", "--", path], replay).decode().strip() == object_id,
                    f"Upstream bytes not restored: {path}")
            require(bool(file.stat().st_mode & 0o111) == (mode == "100755"),
                    f"Upstream executable bit not restored: {path}")
        require(all(not os.path.lexists(replay / path) for path in paths - original_tree.keys()),
                "A new patch path remains after reversal")

    require(patch_hashes == {path.name: digest(path) for path in patches}, "Patch changed during replay")
    return {
        "result": "PASS", "scope": "source replay only; no device build or signing",
        "upstream": pin, "nestedSubmodulePins": nested_pins,
        "patchSHA256": patch_hashes, "patchPaths": len(paths),
        "mirroredModules": len(modules), "mirroredFiles": len(actual),
        "applyAndReverse": "PASS", "sourceSnapshot": "PASS",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    args = parser.parse_args()
    try:
        print(json.dumps(verify(args.root.resolve()), indent=2, sort_keys=True))
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print(f"Source replay failed: {error}", file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError):
            print(error.stderr.decode(errors="replace"), file=sys.stderr)
        raise SystemExit(1)


if __name__ == "__main__":
    main()
