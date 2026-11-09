#!/usr/bin/env python3
"""Owned-process crash verification; never operates on existing app databases.

The Rust cfg(test) worker owns SQL preparation and verification. This runner owns
the new working directories, request nonce, pinned executable, and SIGKILL.
Missing-request unit helpers alone are not crash coverage; this run is required.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets
import selectors
import signal
import stat
import subprocess
import tempfile
import time


PREFIX = b"NEXUS_AUTH_HEADS_EVENT "
REQUEST_FILE = "auth-heads-request.json"
WORKER = "storage::auth_heads::tests::external_crash_worker"
CASES = (
    "initialize_before_commit", "initialize_after_commit",
    "catalog_prepare_before_commit", "catalog_prepare_after_commit",
    "pending_prepare_before_commit", "pending_prepare_after_commit",
    "adoption_prepare_before_commit", "adoption_prepare_after_commit",
    "catalog_publish_before_commit", "catalog_publish_after_commit",
    "pending_publish_before_commit", "pending_publish_after_commit",
    "adoption_publish_before_commit", "adoption_publish_after_commit",
)
MAX_OUTPUT = 2 * 1024 * 1024
MAX_LINE = 64 * 1024


class CheckFailure(RuntimeError):
    pass


def sha256(path: Path) -> str:
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def write_json(path: Path, value: dict, *, exclusive: bool = True) -> None:
    flags = os.O_WRONLY | os.O_CREAT | (os.O_EXCL if exclusive else os.O_TRUNC)
    with os.fdopen(os.open(path, flags, 0o600), "w") as target:
        json.dump(value, target, sort_keys=True, indent=2)
        target.write("\n")
        target.flush()
        os.fsync(target.fileno())


def copy_pinned_binary(source: Path, expected_sha256: str, directory: Path) -> Path:
    if len(expected_sha256) != 64 or any(c not in "0123456789abcdef" for c in expected_sha256):
        raise CheckFailure("invalid binary SHA256 pin")
    info = source.lstat()
    if not stat.S_ISREG(info.st_mode) or source.is_symlink():
        raise CheckFailure("test binary must be a regular, nonsymlink file")
    binary_directory = directory / "binary"
    binary_directory.mkdir(mode=0o700)
    destination = binary_directory / "auth-heads-tests"
    digest = hashlib.sha256()
    with source.open("rb") as original, destination.open("xb") as target:
        while chunk := original.read(1024 * 1024):
            digest.update(chunk)
            target.write(chunk)
        target.flush()
        os.fsync(target.fileno())
    if digest.hexdigest() != expected_sha256:
        raise CheckFailure("test binary differs from SHA256 pin; no worker launched")
    destination.chmod(0o500)
    return destination


def validate_event(line: bytes, request: dict, expected_event: str) -> dict | None:
    if not line.startswith(PREFIX):
        return None
    def unique_object(pairs):
        value = {}
        for key, item in pairs:
            if key in value:
                raise ValueError("duplicate event field")
            value[key] = item
        return value
    try:
        event = json.loads(line[len(PREFIX):].decode("utf-8"), object_pairs_hook=unique_object)
    except (ValueError, UnicodeDecodeError) as exc:
        raise CheckFailure("invalid structured worker event") from exc
    expected = {"schemaVersion": 1, "event": expected_event,
                "case": request["case"], "nonce": request["nonce"],
                "stage": request["stage"],
                "operationId": None if request["case"] == "initialize" else "50" * 16}
    if type(event) is not dict or type(event.get("schemaVersion")) is not int or event != expected:
        raise CheckFailure("worker event does not match exact phase/case/nonce/schema")
    return event


def run_phase(binary: Path, case_directory: Path, request: dict,
              expected_event: str, timeout: float) -> dict:
    mode = request["mode"]
    write_json(case_directory / f"{mode}-request.json", request)
    # Only this newly owned directory contains this fixed worker request.
    write_json(case_directory / f"{REQUEST_FILE}.next", request)
    os.replace(case_directory / f"{REQUEST_FILE}.next", case_directory / REQUEST_FILE)
    command = [str(binary), "--exact", WORKER, "--nocapture", "--test-threads=1"]
    phase = {"mode": mode, "passed": False, "event": None,
             "termination": None, "exitCode": None}
    process = None
    selector = selectors.DefaultSelector()
    started = time.monotonic()
    output_size = 0
    pending = bytearray()
    seen_event = None
    try:
        with (case_directory / f"{mode}-stdout.log").open("xb") as stdout_log, \
             (case_directory / f"{mode}-stderr.log").open("xb") as stderr_log:
            process = subprocess.Popen(command, cwd=case_directory, stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0,
                                       close_fds=True)
            phase["ownedPID"] = process.pid
            for stream, label, log in ((process.stdout, "stdout", stdout_log),
                                       (process.stderr, "stderr", stderr_log)):
                os.set_blocking(stream.fileno(), False)
                selector.register(stream, selectors.EVENT_READ, (label, log))
            killed_at_checkpoint = False
            while selector.get_map():
                remaining = timeout - (time.monotonic() - started)
                if remaining <= 0:
                    raise CheckFailure("worker deadline elapsed; no automatic retry")
                for key, _ in selector.select(min(remaining, 0.1)):
                    data = os.read(key.fileobj.fileno(), 65536)
                    if not data:
                        selector.unregister(key.fileobj)
                        continue
                    label, log = key.data
                    log.write(data)
                    log.flush()
                    output_size += len(data)
                    if output_size > MAX_OUTPUT:
                        raise CheckFailure("worker output exceeded bounded evidence limit")
                    if label != "stdout":
                        continue
                    pending.extend(data)
                    while b"\n" in pending:
                        line, _, rest = pending.partition(b"\n")
                        pending[:] = rest
                        if len(line) > MAX_LINE:
                            raise CheckFailure("worker line exceeded protocol limit")
                        event = validate_event(bytes(line), request, expected_event)
                        if event is not None:
                            if seen_event is not None:
                                raise CheckFailure("duplicate worker checkpoint/result")
                            seen_event = event
                            phase["event"] = event
                    if len(pending) > MAX_LINE:
                        raise CheckFailure("unterminated worker line exceeded protocol limit")
                if mode == "crash" and seen_event is not None and not killed_at_checkpoint:
                    if process.poll() is not None:
                        raise CheckFailure("worker exited before owned SIGKILL")
                    # stdin stays open with no bytes until this exact owned PID
                    # is killed. No process-group/name-wide signal is used.
                    process.kill()
                    phase["termination"] = "owned-checkpoint-sigkill"
                    killed_at_checkpoint = True
            exit_code = process.wait(timeout=max(0.01, timeout - (time.monotonic() - started)))
            phase["exitCode"] = exit_code
            if pending:
                raise CheckFailure("worker emitted unterminated stdout evidence")
            if seen_event is None:
                raise CheckFailure("worker exited without required structured event")
            if mode == "crash":
                if not killed_at_checkpoint or exit_code != -signal.SIGKILL:
                    raise CheckFailure("checkpoint did not end with owned SIGKILL")
            elif exit_code != 0:
                raise CheckFailure("preparation/verification worker failed")
            phase["passed"] = True
            return phase
    except (Exception, KeyboardInterrupt) as exc:
        phase["failure"] = str(exc)
        raise
    finally:
        if process is not None:
            if process.poll() is None:
                process.kill()
                phase["termination"] = phase["termination"] or "owned-failure-cleanup-sigkill"
            try:
                phase["exitCode"] = process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                phase["failure"] = "owned child did not terminate after SIGKILL"
                phase["passed"] = False
            for stream in (process.stdin, process.stdout, process.stderr):
                if stream is not None:
                    stream.close()
        selector.close()
        phase["elapsedSeconds"] = round(time.monotonic() - started, 3)
        write_json(case_directory / f"{mode}-receipt.json", phase)


def run_suite(source_binary: Path, binary_sha256: str, output_root: Path,
              cases: tuple[str, ...] = CASES, timeout: float = 30.0) -> Path:
    if not cases or len(set(cases)) != len(cases) or any(c not in CASES for c in cases):
        raise CheckFailure("invalid or duplicate crash cases")
    if not 0 < timeout <= 60:
        raise CheckFailure("per-worker timeout must be in (0, 60] seconds")
    output_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if output_root.is_symlink() or not output_root.is_dir():
        raise CheckFailure("evidence root is not a regular owned-directory target")
    directory = Path(tempfile.mkdtemp(prefix="auth-heads-crash-", dir=output_root)).resolve()
    receipt = {"schemaVersion": 1, "binarySHA256": binary_sha256,
               "passed": False, "cases": [], "worker": WORKER,
               "scope": "new synthetic directories; owned process only; no app/Keychain/network"}
    try:
        binary = copy_pinned_binary(source_binary, binary_sha256, directory)
        for case in cases:
            case_directory = directory / case
            case_directory.mkdir(mode=0o700)
            nonce = secrets.token_hex(16)
            entry = {"case": case, "nonce": nonce, "passed": False, "phases": []}
            receipt["cases"].append(entry)
            stage = "before_commit" if case.endswith("_before_commit") else "after_commit"
            operation = case.removesuffix("_" + stage)
            for mode, event in (("prepare", "prepared"), ("crash", "checkpoint"), ("verify", "verified")):
                if sha256(binary) != binary_sha256:
                    raise CheckFailure("owned test artifact changed between stages")
                request = {"schemaVersion": 1, "mode": mode, "case": operation,
                           "nonce": nonce, "stage": stage}
                if mode != "prepare":
                    request["operationId"] = entry["phases"][0]["event"]["operationId"]
                entry["phases"].append(run_phase(binary, case_directory, request, event, timeout))
            entry["passed"] = True
        receipt["passed"] = True
        return directory
    except (Exception, KeyboardInterrupt) as exc:
        receipt["failure"] = str(exc)
        raise CheckFailure(f"{exc}; preserved evidence: {directory}") from exc
    finally:
        receipt["runnerSHA256"] = sha256(Path(__file__))
        write_json(directory / "run-receipt.json", receipt)


def main() -> int:
    def interrupted(number, _frame):
        raise CheckFailure(f"runner interrupted by signal {number}")
    signal.signal(signal.SIGTERM, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test-binary", required=True, type=Path)
    parser.add_argument("--binary-sha256", required=True)
    parser.add_argument("--output-root", required=True, type=Path)
    parser.add_argument("--case", action="append", choices=CASES)
    parser.add_argument("--timeout", type=float, default=30.0)
    args = parser.parse_args()
    try:
        directory = run_suite(args.test_binary, args.binary_sha256, args.output_root,
                              tuple(args.case) if args.case else CASES, args.timeout)
        print(f"PASS: {len(args.case) if args.case else len(CASES)} deterministic crash cases; {directory}")
        return 0
    except (CheckFailure, OSError) as exc:
        print(f"FAIL: {exc}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
