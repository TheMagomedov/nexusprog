#!/usr/bin/env python3
"""Enforce the additive phase-one Rust migration boundary (Python 3.11+).

This does not qualify app behaviour, licensing, cryptography or a release.
The native source-replay workflow separately checks the canonical Telegram
patches. Expected modifications inside the pinned native checkout are allowed;
its gitlink and all existing parent-tracked files remain protected.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tomllib

CHECKPOINT = "d99a1e7282567de49d2fc83d2119232684ead876"
CHECKPOINT_TREE = "4005d895aeb4db0249ab670fd6d229ee7112b7a8"
NATIVE_PIN = "6ad963e5b62d354da79040f388ae2b9132fb17b8"
ALLOWED_PREFIXES = ("nexus-core/", "nexus-migration/")
ALLOWED_FILES = (".github/workflows/independent-rust-core-ci.yml",)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def command(arguments: list[str], cwd: Path) -> bytes:
    result = subprocess.run(arguments, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    require(result.returncode == 0, f"Command failed: {' '.join(arguments[:3])}\n{result.stderr.decode(errors='replace')}")
    return result.stdout


def git(root: Path, *arguments: str) -> bytes:
    return command(["git", *arguments], root)


def allowed(path: str) -> bool:
    return path in ALLOWED_FILES or path.startswith(ALLOWED_PREFIXES)


def nul_paths(data: bytes) -> list[str]:
    return [value.decode() for value in data.split(b"\0") if value]


def tree(root: Path, revision: str) -> dict[str, tuple[str, str]]:
    result = {}
    for entry in nul_paths(git(root, "ls-tree", "-r", "-z", revision)):
        header, path = entry.split("\t", 1)
        mode, _kind, object_id = header.split()
        result[path] = (mode, object_id)
    return result


def compare_snapshot(expected: dict, actual: dict, label: str) -> None:
    changed = [path for path in sorted(expected.keys() | actual.keys())
               if not allowed(path) and expected.get(path) != actual.get(path)]
    require(not changed, f"Protected {label} paths changed: " + ", ".join(changed[:30]))


def check_tree_boundary(root: Path, checkpoint: str) -> dict:
    expected = tree(root, checkpoint)
    require(not any(allowed(path) for path in expected), "Migration paths already exist at checkpoint; baseline must precede this phase.")
    compare_snapshot(expected, tree(root, "HEAD"), "committed")
    index = {}
    for entry in nul_paths(git(root, "ls-files", "--stage", "-z")):
        header, path = entry.split("\t", 1)
        mode, object_id, stage = header.split()
        require(stage == "0", f"Unmerged index entry: {path}")
        index[path] = (mode, object_id)
    compare_snapshot(expected, index, "staged")
    for entry in nul_paths(git(root, "ls-files", "-v", "-z")):
        flag, path = entry[0], entry[2:]
        require(allowed(path) or (not flag.islower() and flag != "S"),
                f"Protected path is hidden by assume-unchanged/skip-worktree: {path}")
    dirty = nul_paths(git(root, "-c", "core.filemode=true", "diff-files", "--name-only", "-z",
                          "--no-ext-diff", "--ignore-submodules=dirty", "--"))
    require(not any(not allowed(path) for path in dirty),
            "Protected working-tree paths changed: " + ", ".join(path for path in dirty if not allowed(path)))
    new = nul_paths(git(root, "ls-files", "--others", "--exclude-standard", "-z"))
    require(not any(not allowed(path) for path in new),
            "New paths outside migration boundary: " + ", ".join(path for path in new if not allowed(path)))
    # A removed, initialized submodule must not be treated like an intentionally
    # uninitialized CI checkout; an existing checkout must remain at its gitlink.
    for path, (mode, object_id) in expected.items():
        if mode != "160000":
            continue
        native = root / path
        require(not native.is_symlink(), f"Submodule path became a symlink: {path}")
        if (native / ".git").exists():
            require(git(native, "rev-parse", "HEAD").decode().strip() == object_id,
                    f"Initialized submodule moved from checkpoint: {path}")
    return {"protectedTrackedPaths": len(expected), "nativePatchedWorktree": "allowed; canonical patch replay is a separate check"}


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_baseline(root: Path) -> dict:
    baseline = json.loads((root / "nexus-migration/baseline.json").read_text())
    require(baseline.get("schemaVersion") == 1, "Unsupported baseline schema")
    checkpoint = baseline["checkpoint"]
    require(checkpoint["commit"] == CHECKPOINT and checkpoint["tree"] == CHECKPOINT_TREE,
            "Checkpoint pin changed")
    require(git(root, "rev-parse", CHECKPOINT + "^{tree}").decode().strip() == CHECKPOINT_TREE,
            "Checkpoint history missing or tree differs; use checkout fetch-depth: 0")
    require(baseline["allowedNewPrefixes"] == list(ALLOWED_PREFIXES) and baseline["allowedNewFiles"] == list(ALLOWED_FILES),
            "Allowed migration paths changed")
    native = baseline["native"]
    require(native["gitlinkPath"] == "telegram-ios" and native["upstreamCommit"] == NATIVE_PIN, "Native pin changed")
    require(tree(root, CHECKPOINT)["telegram-ios"] == ("160000", NATIVE_PIN), "Checkpoint native gitlink differs")
    for path, expected_hash in (native["patches"] | native["sourceManifest"]["files"]).items():
        require(not Path(path).is_absolute() and ".." not in Path(path).parts, "Unsafe baseline path")
        checkpoint_hash = hashlib.sha256(git(root, "show", CHECKPOINT + ":" + path)).hexdigest()
        require(checkpoint_hash == expected_hash and sha256(root / path) == expected_hash,
                f"Protected source/patch SHA256 differs: {path}")
    # Receipts are private ignored historical evidence; require only safe paths
    # and digests here. CI must not fetch or print their signing/account metadata.
    receipts = baseline["historicalBuildEvidence"]["receiptSHA256"]
    for path, digest in receipts.items():
        require(path.startswith("telegram-integration/.local/testflight/1.1.0-259/") and
                ".." not in Path(path).parts and re.fullmatch(r"[a-f0-9]{64}", digest), "Invalid historical receipt reference")
    return baseline


def strip_rust_comments_and_strings(source: str) -> str:
    """Conservative lexer for boundary tokens; nested comments are supported."""
    pattern = re.compile(r'//[^\n]*|/\*|r(#+)?"|"')
    output = []
    cursor = 0
    while match := pattern.search(source, cursor):
        output.append(source[cursor:match.start()])
        token = match.group()
        if token.startswith("//"):
            cursor = match.end()
        elif token == "/*":
            depth, cursor = 1, match.end()
            while depth:
                nested = re.search(r"/\*|\*/", source[cursor:])
                require(nested is not None, "Unclosed Rust block comment")
                cursor += nested.end()
                depth += 1 if nested.group() == "/*" else -1
        else:
            delimiter = '"' + (match.group(1) or "") if token.startswith("r") else '"'
            cursor = match.end()
            if token.startswith("r"):
                end = source.find(delimiter, cursor)
                require(end >= 0, "Unclosed Rust raw string")
                cursor = end + len(delimiter)
            else:
                end = re.search(r'(?:\\.|[^"\\])*"', source[cursor:], re.S)
                require(end is not None, "Unclosed Rust string")
                cursor += end.end()
        output.append(" ")
    output.append(source[cursor:])
    return "".join(output)


def check_core_sources(core: Path) -> None:
    require(core.is_dir() and not core.is_symlink(), "Missing standalone nexus-core directory")
    for path in core.rglob("*"):
        if path.relative_to(core).parts[0] == "target":
            continue
        require(not path.is_symlink(), f"Core symlink is not permitted: {path.relative_to(core)}")
        require(path.name != "build.rs" and ".cargo" not in path.relative_to(core).parts,
                f"Core build script/configuration override is not permitted: {path.relative_to(core)}")
    manifest = tomllib.loads((core / "Cargo.toml").read_text())
    package = manifest["package"]
    require(package["name"] == "nexus-core" and package["version"] == "0.1.0" and
            package["edition"] == "2024" and package["rust-version"] == "1.85" and package.get("publish") is False,
            "Independent package identity, edition, MSRV or publish boundary changed")
    require(package.get("build", False) is False and "links" not in package and "workspace" not in package,
            "Core must not have a build script, native links or an external workspace")
    require(not any(key in manifest for key in ("patch", "replace")), "Core dependency overrides are not permitted")
    if workspace := manifest.get("workspace"):
        require(set(workspace) <= {"members", "default-members", "resolver"} and
                workspace.get("members") == ["."] and workspace.get("default-members", ["."]) == ["."] and
                workspace.get("resolver", "3") == "3", "Core workspace must contain only the current package")

    def no_dependencies(value):
        if isinstance(value, dict):
            for key, child in value.items():
                require(not key.endswith("dependencies") or not child, "Independent core must have no external, dev, build or target-specific dependencies")
                no_dependencies(child)
        elif isinstance(value, list):
            for child in value:
                no_dependencies(child)

    no_dependencies(manifest)
    require(set(manifest.get("lib", {}).get("crate-type", [])) == {"rlib", "staticlib"}, "Core library types changed")
    require(manifest.get("lib", {}).get("path", "src/lib.rs") == "src/lib.rs", "Core library source must remain inside src/lib.rs")
    require(not any(key in manifest for key in ("bin", "example", "test", "bench")), "Explicit target source paths are not permitted")
    lock = tomllib.loads((core / "Cargo.lock").read_text())
    require(lock.get("package") == [{"name": "nexus-core", "version": "0.1.0"}], "Lockfile contains another package or dependency source")
    library = strip_rust_comments_and_strings((core / "src/lib.rs").read_text())
    require(re.search(r"#!\s*\[\s*forbid\s*\(\s*unsafe_code\s*\)\s*\]", library), "Core must forbid unsafe code at crate level")
    for path in sorted(core.rglob("*.rs")):
        if path.relative_to(core).parts[0] == "target":
            continue
        source = strip_rust_comments_and_strings(path.read_text())
        forbidden = re.search(r"\b(?:unsafe|extern|no_mangle)\b|\b(?:export_name|link|path)\s*(?:=|\()|\binclude(?:_str|_bytes)?\s*!", source)
        require(forbidden is None, f"Core contains forbidden unsafe/FFI/external-source token in {path.relative_to(core)}")
        require(not re.search(r"\bstd\s*::\s*(?:fs|net|process|thread|env)\b|\buse\s+std\s*::\s*\{[^;]*(?:\bfs\b|\bnet\b|\bprocess\b|\bthread\b|\benv\b)", source),
                f"Phase-one core must not import filesystem/network/process/environment effects: {path.relative_to(core)}")


def check_cargo_graph(core: Path) -> None:
    metadata = json.loads(command(["cargo", "metadata", "--manifest-path", "Cargo.toml", "--locked", "--offline", "--format-version", "1"], core))
    require(Path(metadata["workspace_root"]).resolve() == core.resolve(), "Cargo escaped the standalone core workspace")
    packages = metadata["packages"]
    require(len(packages) == 1 and packages[0]["name"] == "nexus-core" and not packages[0]["dependencies"] and
            packages[0]["source"] is None and Path(packages[0]["manifest_path"]).resolve() == core / "Cargo.toml",
            "Cargo graph includes an external or legacy package")
    require(metadata["workspace_members"] == [packages[0]["id"]], "Unexpected workspace members")
    for target in packages[0]["targets"]:
        require("custom-build" not in target["kind"] and Path(target["src_path"]).resolve().is_relative_to(core),
                "Cargo target source/build script escaped the standalone core")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    root = args.root.resolve()
    baseline = check_baseline(root)
    result = check_tree_boundary(root, CHECKPOINT)
    check_core_sources(root / "nexus-core")
    check_cargo_graph(root / "nexus-core")
    print(json.dumps({"result": "PASS", "checkpoint": CHECKPOINT, **result,
                      "independentCargoPackages": 1, "externalDependencies": 0,
                      "preservedSharedFiles": len(baseline["native"]["sourceManifest"]["files"]),
                      "scope": "source boundary only; no UI integration or release qualification"}, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, tomllib.TOMLDecodeError) as error:
        print(f"Migration boundary FAILED: {error}", file=sys.stderr)
        raise SystemExit(1)
