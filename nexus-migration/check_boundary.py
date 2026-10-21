#!/usr/bin/env python3
"""Enforce the additive, isolated Rust migration and reviewed P3 adapter boundary (Python 3.11+).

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
BASELINE_SHA256 = "e065c94533764b13a0890fdef989b59d400bc65f3806d8a44e8e71be6ff215ac"
DEPENDENCIES_SHA256 = "75bebbdea07676da79c9c012504b4780c30236ebb3a307fdcec1de5fab0622fa"
REGISTRY = "registry+https://github.com/rust-lang/crates.io-index"
BASELINE_ALLOWED_PREFIXES = ("nexus-core/", "nexus-migration/")
BASELINE_ALLOWED_FILES = (".github/workflows/independent-rust-core-ci.yml",)
ALLOWED_PREFIXES = BASELINE_ALLOWED_PREFIXES + ("nexus-core-ffi/",)
ALLOWED_FILES = BASELINE_ALLOWED_FILES
REVIEWED_DOCUMENTS = ("README.md", "PROJECT_MANIFEST.md")
PHASE3_SHA256 = "df9a9262e4529e933b3b21c7681ad325443f987796de843f06301c00b4ecbbf9"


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


def phase3_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase3-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE3_SHA256,
            "P3 approval changed; review and explicitly repin the adapter boundary")
    approval = json.loads(path.read_text())
    require(approval["schemaVersion"] == 1 and approval["addedPrefixes"] == ["nexus-core-ffi/"] and
            tuple(approval["reviewedDocuments"]) == REVIEWED_DOCUMENTS,
            "Unapproved P3 path exception")
    return approval


def reviewed_document(path: str, expected: dict) -> bool:
    return path in REVIEWED_DOCUMENTS and path in expected


def validate_document_bytes(path: str, data: bytes, approval: dict) -> None:
    require(hashlib.sha256(data).hexdigest() in approval["reviewedDocuments"][path],
            f"Unreviewed repository documentation content: {path}")


def compare_snapshot(expected: dict, actual: dict, label: str) -> None:
    changed = [path for path in sorted(expected.keys() | actual.keys())
               if not allowed(path) and not reviewed_document(path, expected) and expected.get(path) != actual.get(path)]
    require(not changed, f"Protected {label} paths changed: " + ", ".join(changed[:30]))


def check_tree_boundary(root: Path, checkpoint: str) -> dict:
    expected = tree(root, checkpoint)
    require(not any(allowed(path) for path in expected), "Migration paths already exist at checkpoint; baseline must precede this phase.")
    committed = tree(root, "HEAD")
    compare_snapshot(expected, committed, "committed")
    index = {}
    for entry in nul_paths(git(root, "ls-files", "--stage", "-z")):
        header, path = entry.split("\t", 1)
        mode, object_id, stage = header.split()
        require(stage == "0", f"Unmerged index entry: {path}")
        index[path] = (mode, object_id)
    compare_snapshot(expected, index, "staged")
    documents = [path for path in REVIEWED_DOCUMENTS if path in expected]
    if documents:
        approval = phase3_approval()
        for path in documents:
            require(expected[path][0] == "100644", f"Unexpected baseline document mode: {path}")
            for label, snapshot in (("committed", committed), ("staged", index)):
                require(path in snapshot and snapshot[path][0] == "100644",
                        f"Reviewed document deleted or mode changed in {label}: {path}")
                validate_document_bytes(path, git(root, "cat-file", "blob", snapshot[path][1]), approval)
            document = root / path
            require(document.is_file() and not document.is_symlink() and document.stat().st_mode & 0o111 == 0,
                    f"Reviewed document missing, symlink or executable: {path}")
            validate_document_bytes(path, document.read_bytes(), approval)
    for entry in nul_paths(git(root, "ls-files", "-v", "-z")):
        flag, path = entry[0], entry[2:]
        require(allowed(path) or (not flag.islower() and flag != "S"),
                f"Protected path is hidden by assume-unchanged/skip-worktree: {path}")
    dirty = nul_paths(git(root, "-c", "core.filemode=true", "diff-files", "--name-only", "-z",
                          "--no-ext-diff", "--ignore-submodules=dirty", "--"))
    require(not any(not allowed(path) and not reviewed_document(path, expected) for path in dirty),
            "Protected working-tree paths changed: " + ", ".join(path for path in dirty if not allowed(path) and not reviewed_document(path, expected)))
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
    return {"baselineTrackedPaths": len(expected), "protectedTrackedPaths": len(expected) - len(documents), "nativePatchedWorktree": "allowed; canonical patch replay is a separate check"}


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_baseline(root: Path) -> dict:
    baseline_path = root / "nexus-migration/baseline.json"
    require(sha256(baseline_path) == BASELINE_SHA256, "Immutable pre-migration baseline changed")
    baseline = json.loads(baseline_path.read_text())
    require(baseline.get("schemaVersion") == 1, "Unsupported baseline schema")
    checkpoint = baseline["checkpoint"]
    require(checkpoint["commit"] == CHECKPOINT and checkpoint["tree"] == CHECKPOINT_TREE,
            "Checkpoint pin changed")
    require(git(root, "rev-parse", CHECKPOINT + "^{tree}").decode().strip() == CHECKPOINT_TREE,
            "Checkpoint history missing or tree differs; use checkout fetch-depth: 0")
    require(baseline["allowedNewPrefixes"] == list(BASELINE_ALLOWED_PREFIXES) and baseline["allowedNewFiles"] == list(BASELINE_ALLOWED_FILES),
            "Allowed migration paths changed")
    approval = phase3_approval()
    for path in REVIEWED_DOCUMENTS:
        original_hash = hashlib.sha256(git(root, "show", CHECKPOINT + ":" + path)).hexdigest()
        require(approval["reviewedDocuments"][path][0] == original_hash,
                f"Reviewed documentation original differs from checkpoint: {path}")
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


def approved_dependencies() -> dict:
    path = Path(__file__).resolve().with_name("approved-dependencies.json")
    require(not path.is_symlink() and sha256(path) == DEPENDENCIES_SHA256,
            "Dependency approval record changed; review and explicitly repin the graph")
    approval = json.loads(path.read_text())
    require(approval["schemaVersion"] == 1, "Unsupported dependency approval schema")
    return approval


def check_lock(core: Path, approval: dict) -> None:
    path = core / "Cargo.lock"
    require(sha256(path) == approval["lockSHA256"], "Lockfile differs from the approved P2 graph")
    packages = tomllib.loads(path.read_text())["package"]
    external = [p for p in packages if p.get("source") is not None]
    expected = [{key: p[key] for key in ("name", "version", "source", "checksum")} for p in approval["packages"]]
    actual = [{key: p.get(key) for key in ("name", "version", "source", "checksum")} for p in external]
    require(sorted(actual, key=lambda p: (p["name"], p["version"])) == expected,
            "Lockfile registry packages/checksums differ from approval")
    local = [p for p in packages if p.get("source") is None]
    require(len(local) == 1 and local[0]["name"] == "nexus-core" and local[0]["version"] == "0.1.0",
            "Lockfile includes an unapproved local/legacy package")
    require(all(p["source"] == REGISTRY for p in external), "Only the approved crates.io source is permitted")


def check_rust_effects(source: str, relative: Path) -> None:
    """A conservative source gate, not a Rust compiler or filesystem sandbox."""
    parts = relative.parts
    storage = relative == Path("src/storage.rs") or parts[:2] == ("src", "storage")
    storage_test = len(parts) == 2 and parts[0] == "tests" and relative.name.startswith("storage_")
    filesystem = {"fs", "io", "path", "os"}
    ambient = {"env", "process", "thread"}
    forbidden = {"net"} | (set() if storage or storage_test else filesystem) | (set() if storage_test else ambient)
    # Include grouped use trees as well as fully qualified paths. Do not let a
    # root alias/glob hide an effect from this deliberately limited scanner.
    require(not re.search(r"\buse\s+(?:::)?std\s*(?:as\b|;|::\s*\*)", source),
            f"Root std aliases/globs are not permitted: {relative}")
    references = re.findall(r"\bstd\s*::\s*((?:[A-Za-z_]\w*\s*::\s*)*[A-Za-z_]\w*)", source)
    references += re.findall(r"\buse\s+(?:::)?std\s*::\s*\{([^;]*)\}\s*;", source)
    for reference in references:
        words = set(re.findall(r"[A-Za-z_]\w*", reference))
        require(not words.intersection(forbidden), f"Unapproved filesystem/network/process/environment effect: {relative}")
        require(not re.search(r"(?:^|[,{}])\s*(?:self\b|\*)", reference),
                f"Grouped std root alias/glob is not permitted: {relative}")
    # `os` exposes filesystem and socket APIs; allow only its concrete fs branch.
    for reference in references:
        if re.search(r"\bos\b", reference):
            require(re.search(r"\bos\s*::\s*(?:unix|windows)\s*::\s*fs\s*::", reference) is not None,
                    f"Only explicit std::os platform fs imports are permitted: {relative}")
    require(not re.search(r"\b(?:rusqlite|fs2)\b", source) or storage or storage_test,
            f"SQLite/file-lock dependency must remain inside storage or storage integration tests: {relative}")
    # Compiler environment/source expansion and root crate aliases would bypass
    # source isolation; ordinary strings (including SQL/JSON/URLs) are not paths.
    require(not re.search(r"\b(?:env|option_env|concat_idents)\s*!", source),
            f"Ambient compiler environment/source expansion is not permitted: {relative}")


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

    approval = approved_dependencies()
    require(manifest.get("dependencies") == approval["directDependencies"],
            "Direct dependencies/versions/features differ from the approved P2 graph")
    require(not manifest.get("features"), "Core feature switches are not approved")

    def no_extra_dependencies(value, root=False):
        if isinstance(value, dict):
            for key, child in value.items():
                if root and key == "dependencies":
                    continue
                require(not key.endswith("dependencies") or not child,
                        "Extra dev/build/target/workspace dependencies are not permitted")
                no_extra_dependencies(child)
        elif isinstance(value, list):
            for child in value:
                no_extra_dependencies(child)

    no_extra_dependencies(manifest, root=True)
    require(set(manifest.get("lib", {}).get("crate-type", [])) == {"rlib", "staticlib"}, "Core library types changed")
    require(manifest.get("lib", {}).get("path", "src/lib.rs") == "src/lib.rs", "Core library source must remain inside src/lib.rs")
    require(not any(key in manifest for key in ("bin", "example", "test", "bench")), "Explicit target source paths are not permitted")
    check_lock(core, approval)
    library = strip_rust_comments_and_strings((core / "src/lib.rs").read_text())
    require(re.search(r"#!\s*\[\s*forbid\s*\(\s*unsafe_code\s*\)\s*\]", library), "Core must forbid unsafe code at crate level")
    for path in sorted(core.rglob("*.rs")):
        if path.relative_to(core).parts[0] == "target":
            continue
        source = strip_rust_comments_and_strings(path.read_text())
        forbidden = re.search(r"\b(?:unsafe|extern|no_mangle)\b|#\s*\[[^]]*\b(?:export_name|link|path)\s*(?:=|\()|\binclude(?:_str|_bytes)?\s*!", source)
        require(forbidden is None, f"Core contains forbidden unsafe/FFI/external-source token in {path.relative_to(core)}")
        check_rust_effects(source, path.relative_to(core))


def validate_cargo_metadata(core: Path, metadata: dict, approval: dict) -> None:
    core = core.resolve()
    require(Path(metadata["workspace_root"]).resolve() == core.resolve(), "Cargo escaped the standalone core workspace")
    packages = metadata["packages"]
    local = [p for p in packages if p["source"] is None]
    require(len(local) == 1 and local[0]["name"] == "nexus-core" and local[0]["version"] == "0.1.0" and
            Path(local[0]["manifest_path"]).resolve() == core / "Cargo.toml",
            "Cargo graph includes a local/legacy package")
    require(metadata["workspace_members"] == [local[0]["id"]], "Unexpected workspace members")
    for target in local[0]["targets"]:
        require((set(target["kind"]) == {"rlib", "staticlib"} and
                 Path(target["src_path"]).resolve().is_relative_to(core / "src")) or
                (target["kind"] == ["test"] and Path(target["src_path"]).resolve().is_relative_to(core / "tests")),
                "Core target source/build script escaped the permitted library/tests")
    validate_registry_metadata(core, packages, approval)


def validate_registry_metadata(core: Path, packages: list[dict], approval: dict) -> None:
    expected = {(p["name"], p["version"]): p for p in approval["packages"]}
    external = [p for p in packages if p["source"] is not None]
    require(len(external) == len(expected) and {(p["name"], p["version"]) for p in external} == set(expected),
            "Cargo registry graph differs from approved packages")
    for package in external:
        approved = expected[(package["name"], package["version"])]
        require(package["source"] == approved["source"] == REGISTRY, "Unapproved Cargo registry/git source")
        manifest = Path(package["manifest_path"])
        require(not manifest.resolve().is_relative_to(core.parent) and sha256(manifest) == approved["manifestSHA256"],
                f"Dependency manifest differs from registry approval: {package['name']}")
        require(package["license"] == approved["license"], f"Declared dependency license changed: {package['name']}")
        targets = []
        for target in package["targets"]:
            if "custom-build" in target["kind"] or "proc-macro" in target["kind"]:
                source = Path(target["src_path"]).resolve()
                require(source.is_relative_to(manifest.parent.resolve()), "Dependency build target escaped its package")
                targets.append({"kind": target["kind"], "name": target["name"],
                                "path": str(source.relative_to(manifest.parent.resolve())), "sha256": sha256(source)})
        require(sorted(targets, key=lambda t: (t["kind"], t["name"])) == approved["buildTargets"],
                f"Unapproved dependency build script/procedural macro: {package['name']}")


def check_cargo_graph(core: Path) -> None:
    metadata = json.loads(command(["cargo", "metadata", "--manifest-path", "Cargo.toml", "--locked", "--offline", "--format-version", "1"], core))
    validate_cargo_metadata(core, metadata, approved_dependencies())


def check_ffi_sources(ffi: Path, approval: dict | None = None) -> None:
    approval = phase3_approval() if approval is None else approval
    require(ffi.is_dir() and not ffi.is_symlink(), "Missing independent FFI workspace")
    require(sha256(ffi / "Cargo.toml") == approval["ffiManifestSHA256"],
            "FFI manifest differs from the reviewed P3 boundary")
    require(sha256(ffi / "Cargo.lock") == approval["ffiLockSHA256"],
            "FFI lockfile differs from the reviewed P3 graph")
    manifest = tomllib.loads((ffi / "Cargo.toml").read_text())
    expected_dependencies = {
        "nexus-core": {"path": "../nexus-core"},
        "serde": {"version": "=1.0.228", "features": ["derive"]},
        "serde_json": {"version": "=1.0.150", "features": ["arbitrary_precision"]},
    }
    require(manifest.get("dependencies") == expected_dependencies,
            "FFI may depend only on the new core and its approved JSON dependencies")
    require(manifest.get("profile", {}).get("release", {}).get("panic") == "unwind",
            "FFI panic containment requires unwind in its standalone release profile")
    packages = tomllib.loads((ffi / "Cargo.lock").read_text())["package"]
    core_lock = tomllib.loads((ffi.parent / "nexus-core/Cargo.lock").read_text())["package"]
    external = lambda values: sorted((p for p in values if p.get("source")), key=lambda p: (p["name"], p["version"]))
    require(external(packages) == external(core_lock), "FFI registry graph differs from the approved core graph")
    local = sorted((p["name"], p["version"]) for p in packages if not p.get("source"))
    require(local == [("nexus-core", "0.1.0"), ("nexus-core-ffi", "0.1.0")],
            "FFI lock includes an unapproved local package")
    for path in sorted(ffi.rglob("*")):
        relative = path.relative_to(ffi)
        if relative.parts[0] == "target":
            continue
        require(not path.is_symlink(), f"FFI symlink is not permitted: {relative}")
        require(path.name != "build.rs" and ".cargo" not in relative.parts,
                f"FFI build script/configuration override is not permitted: {relative}")
        if path.suffix != ".rs":
            continue
        source = strip_rust_comments_and_strings(path.read_text())
        require(relative in (Path("src/lib.rs"), Path("src/engine.rs"), Path("src/tests.rs")) or
                (len(relative.parts) == 2 and relative.parts[0] == "tests"),
                f"Unreviewed FFI source module: {relative}")
        forbidden = r"#\s*\[[^]]*\b(?:export_name|link|path)\s*(?:=|\()|\binclude(?:_str|_bytes)?\s*!"
        require(not re.search(forbidden, source), f"FFI external-source/link escape: {relative}")
        if relative != Path("src/lib.rs"):
            require(not re.search(r"\b(?:unsafe|extern|no_mangle)\b", source),
                    f"Unsafe C ABI operations must remain in src/lib.rs: {relative}")
        require(not re.search(r"\b(?:env|option_env|concat_idents)\s*!", source),
                f"FFI compiler environment expansion is forbidden: {relative}")
        require(not re.search(r"\buse\s+(?:::)?std\s*(?:as\b|;|::\s*\*)", source),
                f"FFI root std alias/glob is forbidden: {relative}")
        references = re.findall(r"\bstd\s*::\s*((?:[A-Za-z_]\w*\s*::\s*)*[A-Za-z_]\w*)", source)
        references += re.findall(r"\buse\s+(?:::)?std\s*::\s*\{([^;]*)\}\s*;", source)
        denied = {"net", "os"}
        if relative.parts[0] != "tests" and relative != Path("src/tests.rs"):
            denied |= {"fs", "io", "env", "process", "thread"}
        for reference in references:
            require(not set(re.findall(r"[A-Za-z_]\w*", reference)).intersection(denied),
                    f"Unapproved FFI network/ambient effect: {relative}")
            require(not re.search(r"(?:^|[,{}])\s*(?:self\b|\*)", reference),
                    f"FFI grouped std root alias/glob is forbidden: {relative}")
        require(not re.search(r"\b(?:rusqlite|fs2)\b", source),
                f"FFI must access persistence through the core API: {relative}")
    if (ffi / "src/tests.rs").exists():
        library = strip_rust_comments_and_strings((ffi / "src/lib.rs").read_text())
        require(len(re.findall(r"\bmod\s+tests\s*;", library)) == 1 and
                re.search(r"#\s*\[\s*cfg\s*\(\s*test\s*\)\s*\]\s*mod\s+tests\s*;", library),
                "FFI src/tests.rs must be compiled only by #[cfg(test)] mod tests")
        engine = strip_rust_comments_and_strings((ffi / "src/engine.rs").read_text())
        require(not re.search(r"\bmod\s+tests\s*;", engine), "FFI test module must be owned by the cfg(test) library gate")


def validate_ffi_metadata(ffi: Path, metadata: dict, approval: dict) -> None:
    ffi = ffi.resolve()
    require(Path(metadata["workspace_root"]).resolve() == ffi, "FFI escaped its standalone workspace")
    local = [p for p in metadata["packages"] if p["source"] is None]
    expected = {"nexus-core": ffi.parent / "nexus-core", "nexus-core-ffi": ffi}
    require(len(local) == 2 and {p["name"] for p in local} == set(expected),
            "FFI metadata contains an unapproved local/legacy package")
    for package in local:
        base = expected[package["name"]]
        require(package["version"] == "0.1.0" and Path(package["manifest_path"]).resolve() == base / "Cargo.toml",
                "FFI local dependency identity/path changed")
        for target in package["targets"]:
            require((set(target["kind"]) == {"rlib", "staticlib"} and
                     Path(target["src_path"]).resolve().is_relative_to(base / "src")) or
                    (target["kind"] == ["test"] and Path(target["src_path"]).resolve().is_relative_to(base / "tests")),
                    "FFI build target escaped the approved library/tests")
    ffi_package = next(p for p in local if p["name"] == "nexus-core-ffi")
    require(metadata["workspace_members"] == [ffi_package["id"]], "FFI workspace has additional members")
    validate_registry_metadata(ffi, metadata["packages"], approval)


def check_ffi_graph(ffi: Path) -> None:
    metadata = json.loads(command(["cargo", "metadata", "--manifest-path", "Cargo.toml", "--locked", "--offline", "--format-version", "1"], ffi))
    validate_ffi_metadata(ffi, metadata, approved_dependencies())


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--pre-fetch", action="store_true",
                        help="Validate source/lock approvals before download; does not claim a full metadata-graph PASS")
    args = parser.parse_args()
    root = args.root.resolve()
    baseline = check_baseline(root)
    result = check_tree_boundary(root, CHECKPOINT)
    check_core_sources(root / "nexus-core")
    check_ffi_sources(root / "nexus-core-ffi")
    if not args.pre_fetch:
        check_cargo_graph(root / "nexus-core")
        check_ffi_graph(root / "nexus-core-ffi")
    print(json.dumps({"result": "PREFETCH_VALIDATED" if args.pre_fetch else "PASS", "checkpoint": CHECKPOINT, **result,
                      "independentWorkspacePackages": 2,
                      "reviewedDocumentationPaths": list(REVIEWED_DOCUMENTS),
                      "approvedExternalPackagesInFullLockGraph": len(approved_dependencies()["packages"]),
                      "downloadedMetadataVerified": not args.pre_fetch,
                      "preservedSharedFiles": len(baseline["native"]["sourceManifest"]["files"]),
                      "scope": "source and isolated bridge boundary; no shipping UI integration or release qualification"}, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, tomllib.TOMLDecodeError) as error:
        print(f"Migration boundary FAILED: {error}", file=sys.stderr)
        raise SystemExit(1)
