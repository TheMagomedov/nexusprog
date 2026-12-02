#!/usr/bin/env python3
"""Update a viewing checkout to origin/main and open its native iPhone 17 Pro preview."""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import platform
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PATCHES = "telegram-integration/patches"
NATIVE = "telegram-ios"
MANIFEST = "NexusBridge/source-manifest.json"
MODULES = "NexusBridge/Modules/"


def git(repo, *args, data=None, env=None):
    return subprocess.run(["git", "-C", repo, *args], input=data, stdout=subprocess.PIPE,
                          env=env, check=True).stdout


def revision(repo, name):
    return git(repo, "rev-parse", "--verify", name).decode().strip()


def safe_path(name):
    path = PurePosixPath(name)
    if path.is_absolute() or not path.parts or path.as_posix() != name or any(
        p == ".." or p.casefold() == ".git" for p in path.parts
    ):
        raise ValueError(f"Unexpected repository path: {name}")
    return name


def native_tree(root, commit, index):
    """Materialize the pinned patch and verified shared Swift mirror in a temporary Git index."""
    native = root / NATIVE
    env = dict(os.environ, GIT_INDEX_FILE=str(index))
    git(native, "read-tree", revision(root, f"{commit}:{NATIVE}"), env=env)
    names = git(root, "ls-tree", "--name-only", "-z", f"{commit}:{PATCHES}").split(b"\0")
    for item in names:
        if item.endswith(b".patch"):
            name = safe_path(item.decode())
            patch = git(root, "show", f"{commit}:{PATCHES}/{name}")
            git(native, "apply", "--cached", "--whitespace=nowarn", "-", data=patch, env=env)
    files = json.loads(git(native, "show", f":{MANIFEST}", env=env))["files"]
    records = bytearray()
    for name, expected in files.items():
        name = safe_path(name)
        contents = git(root, "show", f"{commit}:nexus-chat-swift/Sources/{name}")
        if hashlib.sha256(contents).hexdigest() != expected:
            raise ValueError(f"Unverified shared source in {commit}: {name}")
        blob = git(native, "hash-object", "-w", "--stdin", data=contents).strip()
        records.extend(b"100644 " + blob + b"\t" + (MODULES + name).encode() + b"\0")
    git(native, "update-index", "-z", "--index-info", data=bytes(records), env=env)
    return git(native, "write-tree", env=env).decode().strip()


def file_version(native, name):
    path = native / safe_path(name)
    if any(p.is_symlink() for p in path.parents if p != native and native in p.parents):
        raise ValueError(f"Local symlink in path: {name}")
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return "000000", "0" * 40
    if not stat.S_ISREG(mode):
        raise ValueError(f"Expected a regular file: {name}")
    return ("100755" if mode & 0o111 else "100644",
            git(native, "hash-object", "--no-filters", "--", name).decode().strip())


def advance_overlay(root, old, new):
    native = root / NATIVE
    if revision(native, "HEAD") != revision(root, f"{old}:{NATIVE}") or (
        revision(root, f"{old}:{NATIVE}") != revision(root, f"{new}:{NATIVE}")
    ):
        raise ValueError("The native base changed. Use a fresh main clone for this version.")
    git(native, "diff", "--cached", "--quiet", "HEAD", "--")
    with tempfile.TemporaryDirectory(prefix="nexus-preview-index-") as directory:
        before = native_tree(root, old, Path(directory) / "before")
        after = native_tree(root, new, Path(directory) / "after")
    raw = git(native, "diff-tree", "-r", "--raw", "--no-renames", "--no-abbrev", "-z", before, after)
    records = raw.split(b"\0")
    missing = []
    for header, raw_name in zip(records[::2], records[1::2]):
        old_mode, new_mode, old_blob, new_blob, _ = header.decode()[1:].split()
        name = raw_name.decode()
        current = file_version(native, name)
        if current == (new_mode, new_blob):
            continue  # Interrupted update already installed these exact bytes.
        if current != (old_mode, old_blob):
            raise ValueError(f"Local change in native checkout: {name}. Preserved; preview update stopped.")
        missing.append(name)
    if missing:
        delta = git(native, "--literal-pathspecs", "diff", "--no-renames", "--binary", "--full-index",
                    "--no-ext-diff", "--no-textconv", before, after, "--", *missing)
        git(native, "apply", "--check", "--whitespace=nowarn", "-", data=delta)
        git(native, "apply", "--whitespace=nowarn", "-", data=delta)


def finish_update(root, old, new):
    if revision(root, "HEAD") not in (old, new):
        raise ValueError("The preview checkout changed during an update. Local files were preserved.")
    if (root / NATIVE / MANIFEST).is_file() and (
        revision(root, f"{old}:{PATCHES}") != revision(root, f"{new}:{PATCHES}")
        or revision(root, f"{old}:{NATIVE}") != revision(root, f"{new}:{NATIVE}")
    ):
        advance_overlay(root, old, new)
    git(root, "-c", "submodule.recurse=false", "merge", "--no-autostash", "--ff-only", new)


def update(root, local):
    if git(root, "symbolic-ref", "--short", "HEAD").strip() != b"main":
        raise ValueError("Run this command from the viewing checkout on the main branch.")
    for extra in ([], ["--cached"]):
        git(root, "diff", *extra, "--quiet", "--ignore-submodules=dirty", "--")
    journal = local / "preview-main-update.json"
    if journal.exists():
        pending = json.loads(journal.read_text())
        finish_update(root, pending["old"], pending["new"])
        journal.unlink()
    git(root, "fetch", "--no-recurse-submodules", "origin", "main")
    old, new = revision(root, "HEAD"), revision(root, "FETCH_HEAD")
    if old == new:
        return
    git(root, "merge-base", "--is-ancestor", old, new)
    # Persist both immutable endpoints before touching either working tree.
    with tempfile.NamedTemporaryFile(mode="w", dir=local, delete=False) as tmp:
        json.dump({"old": old, "new": new}, tmp)
        tmp.flush()
        os.fsync(tmp.fileno())
    os.replace(tmp.name, journal)
    finish_update(root, old, new)
    journal.unlink()


def prepare_cargo_cache(root):
    toolchain = "1.97.0"
    try:
        # "which" inspects the installed toolchain without requesting installation.
        subprocess.run(["rustup", "which", "--toolchain", toolchain, "cargo"], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (FileNotFoundError, subprocess.CalledProcessError) as error:
        raise ValueError(f"Install rustup and Rust with: rustup toolchain install {toolchain} "
                         "--profile minimal --target aarch64-apple-ios-sim") from error
    missing = []
    for crate in ("nexus-core", "nexus-core-ffi"):
        fetch = ["cargo", f"+{toolchain}", "fetch", "--manifest-path", f"{crate}/Cargo.toml", "--locked"]
        probe = subprocess.run([*fetch, "--offline"], cwd=root, capture_output=True, text=True)
        if probe.returncode:
            if ("attempting to make an HTTP request, but --offline was specified" not in probe.stderr
                    and "using offline mode (--offline)" not in probe.stderr):
                raise ValueError(f"Cargo could not check {crate}: {probe.stderr.strip()}")
            missing.append(fetch)
    if missing:
        subprocess.run([sys.executable, root / "nexus-migration/check_boundary.py", "--pre-fetch"],
                       cwd=root, check=True, env=dict(os.environ, RUSTUP_TOOLCHAIN=toolchain))
        for fetch in missing:
            subprocess.run(fetch, cwd=root, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", help="Existing simulator UDID (default: an available iPhone 17 Pro)")
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.exit(1, "The preview requires an Apple Silicon Mac with Xcode.\n")
    import fcntl
    local = ROOT / "telegram-integration/.local"
    local.mkdir(parents=True, exist_ok=True)
    native = ROOT / NATIVE
    driver = [sys.executable, ROOT / "telegram-integration/scripts/nexus_telegram.py"]
    try:
        with (local / "preview-main.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with (local / "build.lock").open("a") as build_lock:
                fcntl.flock(build_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                update(ROOT, local)
                prepare_cargo_cache(ROOT)
                if not (native / "build-input/nexus-preview.json").is_file():
                    subprocess.run([*driver, "bootstrap"], cwd=ROOT, check=True)
                subprocess.run([sys.executable, native / "NexusBridge/sync_modules.py", "--check"], cwd=ROOT, check=True)
                subprocess.run([sys.executable, ROOT / "nexus-migration/check_current_native.py", "--working-tree"],
                               cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
            subprocess.run([*driver, "run", "--demo", *(["--device", args.device] if args.device else [])],
                           cwd=ROOT, check=True)
            subprocess.run(["open", "-a", "Simulator", *(["--args", "-CurrentDeviceUDID", args.device]
                                                         if args.device else [])], check=True)
    except BlockingIOError:
        parser.exit(1, "Another preview update or native build is running.\n")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Preview stopped: {error}\n")


if __name__ == "__main__":
    main()
