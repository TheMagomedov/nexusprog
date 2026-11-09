#!/usr/bin/env python3
"""Offline CI entrypoint for exact-artifact auth crash checks, never live DBs.

Builds only the lib test executable, selects it from Cargo JSON, pins its bytes,
runs protocol/selection selftests and all 14 real crash cases. Every attempt owns
a new directory; failure evidence is preserved and no failed case is retried.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib
import json
import os
from pathlib import Path
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest

MAX_JSON = 32 * 1024 * 1024
MAX_STDERR = 8 * 1024 * 1024
QA_FILES = ("run_auth_crash_ci.py", "test_run_auth_crash_ci.py",
            "run_auth_crash_checks.py", "test_run_auth_crash_checks.py")
SELFTEST_COUNT = 15
LIB_KINDS = {"lib", "rlib", "staticlib", "cdylib", "dylib"}


class Failure(RuntimeError):
    pass


class Deadline:
    def __init__(self, seconds: float):
        if not 0 < seconds <= 1200:
            raise Failure("deadline must be in (0, 1200] seconds")
        self.started = time.monotonic()
        self.expires = self.started + seconds

    def remaining(self) -> float:
        remaining = self.expires - time.monotonic()
        if remaining <= 0:
            raise Failure("overall CI deadline elapsed; no automatic retry")
        return remaining


def sha256(path: Path) -> str:
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def unique_json(text: str):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise Failure("duplicate JSON field")
            result[key] = value
        return result
    try:
        return json.loads(text, object_pairs_hook=unique,
                          parse_constant=lambda _: (_ for _ in ()).throw(Failure("nonfinite JSON")))
    except (ValueError, UnicodeError) as exc:
        raise Failure("invalid Cargo JSON") from exc


def regular_file(path: Path) -> Path:
    if not path.is_absolute():
        raise Failure("artifact path must be absolute")
    try:
        info = path.lstat()
    except OSError as exc:
        raise Failure("artifact file is unavailable") from exc
    if not stat.S_ISREG(info.st_mode) or path.is_symlink() or path.resolve() != path:
        raise Failure("artifact must be a regular file without symlink aliases")
    return path


def library_metadata(value: dict, manifest: Path) -> dict:
    if type(value) is not dict or type(value.get("packages")) is not list:
        raise Failure("invalid metadata packages")
    packages = [p for p in value["packages"] if type(p) is dict and p.get("manifest_path") == str(manifest)]
    if len(packages) != 1:
        raise Failure("metadata must identify exactly one requested manifest")
    package = packages[0]
    if package.get("name") != "nexus-core" or type(package.get("id")) is not str:
        raise Failure("requested package is not nexus-core")
    targets = package.get("targets")
    if type(targets) is not list:
        raise Failure("invalid metadata targets")
    targets = [target for target in targets if type(target) is dict
               and target.get("name") == "nexus_core" and target.get("src_path") == str(manifest.parent / "src/lib.rs")]
    if len(targets) != 1:
        raise Failure("metadata must identify exactly one nexus_core lib source")
    target = targets[0]
    kinds = target.get("kind")
    if (type(kinds) is not list or not kinds or any(type(k) is not str or k not in LIB_KINDS for k in kinds)
            or target.get("test") is not True):
        raise Failure("metadata target is not a testable library")
    target_dir = value.get("target_directory")
    if type(target_dir) is not str or not Path(target_dir).is_absolute():
        raise Failure("invalid Cargo target_directory")
    return {"packageID": package["id"], "manifestPath": str(manifest),
            "targetName": "nexus_core", "sourcePath": target["src_path"],
            "targetKinds": kinds, "targetDirectory": str(Path(target_dir).resolve())}


def select_executable(lines: str, expected: dict) -> Path:
    if len(lines.encode("utf-8")) > MAX_JSON:
        raise Failure("Cargo JSON exceeds size bound")
    candidates = []
    finished = []
    for line in lines.splitlines():
        if not line:
            continue
        item = unique_json(line)
        if type(item) is not dict or type(item.get("reason")) is not str:
            raise Failure("Cargo message lacks reason")
        if item["reason"] == "build-finished":
            finished.append(item.get("success"))
        if item["reason"] != "compiler-artifact":
            continue
        if item.get("package_id") != expected["packageID"]:
            continue
        target = item.get("target")
        profile = item.get("profile")
        if type(target) is not dict or type(profile) is not dict:
            raise Failure("requested package artifact has malformed target/profile")
        if (item.get("manifest_path") != expected["manifestPath"]
                or target.get("name") != expected["targetName"]
                or target.get("src_path") != expected["sourcePath"]
                or target.get("kind") != expected["targetKinds"]
                or profile.get("test") is not True):
            continue
        executable = item.get("executable")
        if type(executable) is not str or not executable:
            raise Failure("exact lib test artifact has no executable")
        candidates.append(Path(executable))
    if len(finished) != 1 or finished[0] is not True:
        raise Failure("Cargo did not report exactly one successful build-finished")
    if len(candidates) != 1:
        raise Failure("Cargo must provide exactly one matching lib test executable")
    path = regular_file(candidates[0])
    if not path.is_relative_to(Path(expected["targetDirectory"])):
        raise Failure("executable escapes Cargo target_directory")
    if path.stat().st_mode & 0o111 == 0:
        raise Failure("Cargo test artifact is not executable")
    return path


def write_json(path: Path, value: dict):
    with path.open("x") as target:
        json.dump(value, target, indent=2, sort_keys=True)
        target.write("\n")
        target.flush()
        os.fsync(target.fileno())


def run_cargo(command: list[str], directory: Path, label: str, deadline: Deadline,
              environment: dict | None = None) -> dict:
    """Own a new process session, including compiler descendants, until completion.

    Only that new session is signalled on failure; SQL workers remain owned and
    cleaned up by the separate exact-PID crash harness.
    """
    phase = {"command": command, "passed": False}
    process = None
    stdout = directory / f"{label}.jsonl"
    stderr = directory / f"{label}-stderr.log"
    try:
        deadline.remaining()
        with stdout.open("xb") as out, stderr.open("xb") as err:
            process = subprocess.Popen(command, stdout=out, stderr=err, stdin=subprocess.DEVNULL,
                                       start_new_session=True, close_fds=True, env=environment)
            phase["ownedPID"] = process.pid
            while process.poll() is None:
                remaining = deadline.remaining()
                if stdout.stat().st_size > MAX_JSON or stderr.stat().st_size > MAX_STDERR:
                    raise Failure("Cargo log exceeded bounded evidence limit")
                time.sleep(min(0.05, remaining))
            phase["exitCode"] = process.wait()
        deadline.remaining()
        if stdout.stat().st_size > MAX_JSON or stderr.stat().st_size > MAX_STDERR:
            raise Failure("Cargo log exceeded bounded evidence limit")
        if phase["exitCode"] != 0:
            raise Failure(f"{label} failed; exact logs retained")
        phase["passed"] = True
        return phase
    except (Exception, KeyboardInterrupt) as exc:
        phase["failure"] = str(exc)
        raise
    finally:
        if process is not None and process.poll() is None:
            # New session ID is exactly this Popen PID; no user process-group,
            # global name matching, or inherited group is ever signalled.
            os.killpg(process.pid, signal.SIGKILL)
            phase["termination"] = "owned-cargo-session-sigkill"
            try:
                phase["exitCode"] = process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                phase["failure"] = "owned cargo session did not exit within cleanup grace"
        write_json(directory / f"{label}-receipt.json", phase)


def staged_harness(source: Path, directory: Path):
    staged = directory / "qa"
    staged.mkdir(mode=0o700)
    hashes = {}
    for name in QA_FILES:
        original = regular_file((source / name).resolve())
        destination = staged / name
        shutil.copyfile(original, destination)
        hashes[name] = sha256(original)
        if sha256(destination) != hashes[name]:
            raise Failure("QA source changed during private staging")
    write_json(directory / "qa-source-sha256.json", hashes)
    sys.path.insert(0, str(staged))
    # Invoked as an entrypoint, not imported into another app. Fail rather than
    # silently reuse an already loaded, potentially different protocol runner.
    if "run_auth_crash_checks" in sys.modules:
        raise Failure("protocol runner unexpectedly preloaded")
    return staged, importlib.import_module("run_auth_crash_checks")


def run_ci(manifest: Path, output_root: Path, seconds: float, cargo: str = "cargo") -> Path:
    deadline = Deadline(seconds)
    if os.name != "posix":
        raise Failure("owned SIGKILL crash checks require a POSIX host")
    manifest = regular_file(manifest.resolve())
    output_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if output_root.is_symlink() or not output_root.is_dir():
        raise Failure("invalid CI evidence root")
    directory = Path(tempfile.mkdtemp(prefix="auth-heads-ci-", dir=output_root)).resolve()
    receipt = {"schemaVersion": 1, "passed": False, "deadlineSeconds": seconds,
               "manifestPath": str(manifest), "scope": "offline synthetic fixtures only; no native activation"}
    original_phase = None
    harness = None
    try:
        staged, harness = staged_harness(Path(__file__).resolve().parent, directory)
        original_phase = harness.run_phase

        def bounded_phase(binary, case_directory, request, expected_event, timeout):
            remaining = deadline.remaining()
            result = original_phase(binary, case_directory, request, expected_event, min(timeout, remaining))
            deadline.remaining()
            return result

        harness.run_phase = bounded_phase
        with (directory / "selftests.log").open("x") as log:
            suite = unittest.defaultTestLoader.discover(str(staged), pattern="test_run_auth_crash*.py")
            selection_module = sys.modules["run_auth_crash_ci"]
            selection_cargo = selection_module.run_cargo

            def bounded_selftest_cargo(command, target, label, local_deadline, environment=None):
                local_deadline.expires = min(local_deadline.expires, deadline.expires)
                return selection_cargo(command, target, label, local_deadline, environment)

            selection_module.run_cargo = bounded_selftest_cargo
            result = unittest.TextTestRunner(stream=log, verbosity=2).run(suite)
            receipt["selftests"] = {"testsRun": result.testsRun, "failures": len(result.failures),
                                    "errors": len(result.errors), "passed": result.wasSuccessful()}
        deadline.remaining()
        if not result.wasSuccessful() or result.testsRun != SELFTEST_COUNT:
            raise Failure("protocol/selection selftests failed or did not execute")
        common = [cargo, "--offline", "--locked", "--manifest-path", str(manifest)]
        environment = os.environ.copy()
        environment["CARGO_TARGET_DIR"] = str(directory / "cargo-target")
        run_cargo([common[0], "metadata", *common[1:], "--no-deps", "--format-version", "1"],
                  directory, "cargo-metadata", deadline, environment)
        metadata = unique_json((directory / "cargo-metadata.jsonl").read_text())
        expected = library_metadata(metadata, manifest)
        if expected["targetDirectory"] != environment["CARGO_TARGET_DIR"]:
            raise Failure("Cargo target directory differs from this owned CI attempt")
        run_cargo([common[0], "test", *common[1:], "--lib", "--no-run", "--message-format=json"],
                  directory, "cargo-build", deadline, environment)
        binary = select_executable((directory / "cargo-build.jsonl").read_text(), expected)
        pin = sha256(binary)
        selection = {**expected, "executable": str(binary), "sha256": pin,
                     "manifestSHA256": sha256(manifest), "lockSHA256": sha256(manifest.parent / "Cargo.lock")}
        write_json(directory / "selection.json", selection)
        deadline.remaining()
        real = harness.run_suite(binary, pin, directory / "crash-evidence", harness.CASES, 30)
        exact = unique_json((real / "run-receipt.json").read_text())
        if (exact.get("passed") is not True or [c["case"] for c in exact["cases"]] != list(harness.CASES)
                or len(exact["cases"]) != 14):
            raise Failure("real crash receipt does not contain all 14 exact cases")
        deadline.remaining()
        receipt["crashReceipt"] = str((real / "run-receipt.json").relative_to(directory))
        receipt["crashReceiptSHA256"] = sha256(real / "run-receipt.json")
        receipt["binarySHA256"] = pin
        receipt["passed"] = True
        return directory
    except (Exception, KeyboardInterrupt) as exc:
        receipt["failure"] = str(exc)
        raise Failure(f"{exc}; preserved CI evidence: {directory}") from exc
    finally:
        if harness is not None and original_phase is not None:
            harness.run_phase = original_phase
        receipt["elapsedSeconds"] = round(time.monotonic() - deadline.started, 3)
        receipt["runnerSHA256"] = sha256(Path(__file__))
        write_json(directory / "ci-receipt.json", receipt)


def main() -> int:
    def interrupted(number, _frame):
        raise Failure(f"CI interrupted by signal {number}")
    signal.signal(signal.SIGTERM, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest-path", required=True, type=Path)
    parser.add_argument("--output-root", required=True, type=Path)
    parser.add_argument("--deadline-seconds", type=float, default=300)
    args = parser.parse_args()
    try:
        directory = run_ci(args.manifest_path, args.output_root, args.deadline_seconds)
        print(f"PASS: exact Cargo lib artifact, selftests and 14 crash cases; {directory}")
        return 0
    except (Failure, OSError) as exc:
        print(f"FAIL: {exc}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
