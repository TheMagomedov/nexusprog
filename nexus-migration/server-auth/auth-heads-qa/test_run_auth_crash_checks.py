"""Protocol-only runner tests. Fake workers are not SQLite crash evidence."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

import run_auth_crash_checks as runner


FAKE_WORKER = '''#!__PYTHON__
import json, sys
from pathlib import Path
request = json.loads(Path("auth-heads-request.json").read_text())
behavior = __BEHAVIOR__
mode = request["mode"]
event = {"schemaVersion": 1, "event": {"prepare":"prepared", "crash":"checkpoint", "verify":"verified"}[mode],
         "case": request["case"], "nonce": request["nonce"], "stage": request["stage"],
         "operationId": None if request["case"] == "initialize" else "50" * 16}
if behavior == "early-exit" and mode == "crash":
    sys.exit(0)
if behavior == "timeout" and mode == "crash":
    sys.stdin.buffer.read(1)
    raise RuntimeError("unexpected timeout unblock")
if behavior == "oversized" and mode == "crash":
    sys.stderr.write("x" * (3 * 1024 * 1024))
    sys.stderr.flush()
if behavior == "wrong-nonce" and mode == "crash":
    event["nonce"] = "0" * 32
if behavior == "wrong-stage" and mode == "crash":
    event["stage"] = "other_commit"
line = "NEXUS_AUTH_HEADS_EVENT " + json.dumps(event, separators=(",", ":"))
print(line, flush=True)
if behavior == "duplicate" and mode == "prepare":
    print(line, flush=True)
if behavior == "verify-fails" and mode == "verify":
    sys.exit(7)
if mode == "crash":
    sys.stdin.buffer.read(1)
    raise RuntimeError("checkpoint unexpectedly resumed")
'''


class RunnerProtocolTests(unittest.TestCase):
    def setUp(self):
        evidence = Path(__file__).resolve().parent / "protocol-test-evidence"
        evidence.mkdir(exist_ok=True)
        self.root = Path(tempfile.mkdtemp(prefix="runner-selftest-", dir=evidence))

    def binary(self, behavior):
        path = self.root / "fake-worker"
        path.write_text(FAKE_WORKER.replace("__PYTHON__", sys.executable)
                        .replace("__BEHAVIOR__", repr(behavior)))
        path.chmod(0o700)
        return path

    def execute(self, behavior, cases=("pending_publish_after_commit",), timeout=10):
        binary = self.binary(behavior)
        return runner.run_suite(binary, runner.sha256(binary), self.root / "runs", cases, timeout)

    def test_success_requires_owned_sigkill_and_fresh_verifier(self):
        root = self.execute("pass", ("initialize_before_commit", "pending_publish_after_commit"))
        receipt = json.loads((root / "run-receipt.json").read_text())
        self.assertTrue(receipt["passed"])
        self.assertEqual(len(receipt["cases"]), 2)
        for case in receipt["cases"]:
            self.assertEqual([p["mode"] for p in case["phases"]], ["prepare", "crash", "verify"])
            self.assertEqual(case["phases"][1]["exitCode"], -9)
            self.assertEqual(case["phases"][1]["termination"], "owned-checkpoint-sigkill")
            self.assertNotEqual(case["phases"][1]["ownedPID"], case["phases"][2]["ownedPID"])

    def test_wrong_nonce_stage_early_exit_timeout_duplicate_and_verifier_failure_fail(self):
        base = self.root
        for behavior, expected in (("wrong-nonce", "exact phase"), ("wrong-stage", "exact phase"),
                                   ("early-exit", "without required"), ("timeout", "deadline"),
                                   ("duplicate", "duplicate"), ("verify-fails", "worker failed"),
                                   ("oversized", "bounded evidence")):
            with self.subTest(behavior=behavior):
                # Each attempt is a distinct synthetic case; no failed case is
                # retried or silently removed by the runner.
                self.root = base / behavior
                self.root.mkdir()
                with self.assertRaisesRegex(runner.CheckFailure, expected):
                    self.execute(behavior, timeout=2 if behavior == "timeout" else 10)
                receipts = list((self.root / "runs").glob("*/run-receipt.json"))
                self.assertEqual(len(receipts), 1)
                self.assertFalse(json.loads(receipts[0].read_text())["passed"])
                case = receipts[0].parent / "pending_publish_after_commit"
                failed = [json.loads(p.read_text()) for p in case.glob("*-receipt.json")]
                self.assertTrue(any(not p["passed"] for p in failed))
                if behavior != "verify-fails":
                    self.assertFalse((case / "verify-receipt.json").exists())

    def test_wrong_binary_pin_never_launches_a_worker(self):
        binary = self.binary("pass")
        with self.assertRaisesRegex(runner.CheckFailure, "differs from SHA256"):
            runner.run_suite(binary, "0" * 64, self.root / "runs", (runner.CASES[0],))
        receipt_path = next((self.root / "runs").glob("*/run-receipt.json"))
        receipt = json.loads(receipt_path.read_text())
        self.assertFalse(receipt["passed"])
        self.assertEqual(receipt["cases"], [])

    def test_duplicate_boolean_extra_and_wrong_operation_event_fields_are_rejected(self):
        request = {"case": "catalog_publish", "nonce": "1" * 32, "stage": "before_commit"}
        event = {"schemaVersion": 1, "event": "checkpoint", **request, "operationId": "50" * 16}
        self.assertEqual(runner.validate_event(runner.PREFIX + json.dumps(event).encode(), request, "checkpoint"), event)
        for change in ({"schemaVersion": True}, {"extra": True}, {"operationId": None}):
            with self.subTest(change=change), self.assertRaises(runner.CheckFailure):
                runner.validate_event(runner.PREFIX + json.dumps({**event, **change}).encode(), request, "checkpoint")
        duplicate = json.dumps(event)[:-1] + ',"nonce":"' + request["nonce"] + '"}'
        with self.assertRaisesRegex(runner.CheckFailure, "invalid structured"):
            runner.validate_event(runner.PREFIX + duplicate.encode(), request, "checkpoint")


if __name__ == "__main__":
    unittest.main()
