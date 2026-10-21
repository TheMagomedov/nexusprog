"""Synthetic tests only; never runs Xcode, UI tests, or a simulator."""

import hashlib
import importlib.util
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch
import zlib

SPEC = importlib.util.spec_from_file_location(
    "collect_visual_baseline", Path(__file__).with_name("collect_visual_baseline.py")
)
tool = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(tool)


def png(width=2, height=3):
    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress((b"\0" + b"\0\0\0" * width) * height))
        + chunk(b"IEND", b"")
    )


class BaselineCollectionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nexus-baseline-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.bundle = self.root / "Synthetic.xcresult"
        self.bundle.mkdir()
        (self.bundle / "Info.plist").write_text("<plist>synthetic fixture</plist>")
        self.output = self.root / "export"
        self.calls = []
        self.device = "SYNTHETIC-QA-ONLY"
        self.bad_attachment = False

    def fake_tool(self, args, timeout):
        self.calls.append(args)
        if args == ["version"]:
            return "xcresulttool synthetic"
        if args[:3] == ["get", "test-results", "summary"]:
            return json.dumps({
                "title": "Synthetic", "result": "Failed", "finishTime": 123,
                "totalTestCount": 3, "passedTests": 1, "failedTests": 1, "skippedTests": 1,
                "testFailures": [{"failureText": "PRIVATE_DIAGNOSTIC"}],
            })
        if args[:3] == ["get", "test-results", "tests"]:
            return json.dumps({
                "devices": [{"deviceId": self.device, "deviceName": "QA"}],
                "testPlanConfigurations": [],
                "testNodes": [{
                    "nodeType": "UI test bundle", "name": "Synthetic",
                    "children": [
                        {
                            "nodeType": "Test Case", "name": name,
                            "nodeIdentifier": "Demo/" + name, "result": status,
                            "children": [{"nodeType": "Failure Message", "name": "PRIVATE_DIAGNOSTIC"}],
                        } for name, status in [
                            ("testPass()", "Passed"), ("testFail()", "Failed"), ("testSkip()", "Skipped"),
                        ]
                    ],
                }],
            })
        if args[:3] == ["get", "test-results", "test-details"]:
            identifier = args[args.index("--test-id") + 1]
            return json.dumps({
                "testIdentifier": identifier, "testName": identifier.split("/")[-1],
                "testResult": "Failed" if "Fail" in identifier else "Passed",
                "testRuns": [{"nodeType": "Test Case Run", "name": "run 1", "result": "Failed" if "Fail" in identifier else "Passed"}],
                "testDescription": "PRIVATE_DIAGNOSTIC",
            })
        if args[:2] == ["export", "attachments"]:
            exported = Path(args[args.index("--output-path") + 1])
            exported.mkdir()
            (exported / "pass.png").write_bytes(png())
            (exported / "fail.png").write_bytes(png(4, 5))
            (exported / "diagnostic.txt").write_text("PRIVATE_DIAGNOSTIC")
            attachment = lambda filename, failure: {
                "exportedFileName": filename,
                "suggestedHumanReadableName": "Same / title",
                "isAssociatedWithFailure": failure,
                "deviceId": self.device, "deviceName": "QA",
                "configurationName": "Synthetic", "repetitionNumber": 1,
            }
            manifest = [
                {"testIdentifier": "Demo/testPass()", "attachments": [attachment("pass.png", False)]},
                {"testIdentifier": "Demo/testFail()", "attachments": [attachment("fail.png", True), attachment("diagnostic.txt", True)]},
            ]
            if self.bad_attachment:
                manifest[0]["attachments"][0]["exportedFileName"] = "../escape.png"
            (exported / "manifest.json").write_text(json.dumps(manifest))
            return ""
        self.fail(f"Unexpected documented command: {args}")

    def collect(self):
        with patch.object(tool, "run_tool", side_effect=self.fake_tool):
            return tool.collect(self.bundle, self.output, self.device, 5)

    def test_inventory_has_hashes_dimensions_honest_statuses_and_no_diagnostics(self):
        manifest = self.collect()
        self.assertEqual(manifest["summary"]["result"], "Failed")
        self.assertEqual(manifest["testStatusCounts"], {"Passed": 1, "Failed": 1, "Skipped": 1})
        self.assertFalse(manifest["pixelParityVerified"])
        self.assertEqual(manifest["imageCount"], 2)
        self.assertEqual([item["testStatus"] for item in manifest["screenshots"]], ["Passed", "Failed"])
        self.assertEqual(manifest["screenshots"][1]["dimensions"], {"width": 4, "height": 5})
        for item in manifest["screenshots"]:
            image = self.output / item["path"]
            self.assertEqual(item["sha256"], hashlib.sha256(image.read_bytes()).hexdigest())
            self.assertTrue((self.output / item["testMetadataPath"]).is_file())
            self.assertEqual(item["statusScope"], "aggregate_test_case")
        self.assertEqual(len(manifest["excludedAttachments"]), 1)
        self.assertFalse(any("--only-failures" in args for args in self.calls))
        for path in self.output.rglob("*.json"):
            self.assertNotIn("PRIVATE_DIAGNOSTIC", path.read_text())
        self.assertFalse(list(self.root.glob(".nexus-visual-export-*")))

    def test_device_mismatch_does_not_export_or_publish_any_images(self):
        with patch.object(tool, "run_tool", side_effect=self.fake_tool):
            with self.assertRaises(tool.CollectionError):
                tool.collect(self.bundle, self.output, "OTHER-DEVICE", 5)
        self.assertFalse(self.output.exists())
        self.assertFalse(any(args[:2] == ["export", "attachments"] for args in self.calls))

    def test_existing_output_is_never_overwritten(self):
        self.output.mkdir()
        marker = self.output / "keep"
        marker.write_text("original")
        with self.assertRaises(tool.CollectionError):
            self.collect()
        self.assertEqual(marker.read_text(), "original")
        self.assertEqual(self.calls, [])

    def test_traversal_attachment_aborts_without_publishing_partial_inventory(self):
        self.bad_attachment = True
        with self.assertRaises(tool.CollectionError):
            self.collect()
        self.assertFalse(self.output.exists())
        self.assertFalse(list(self.root.glob(".nexus-visual-export-*")))

    def test_png_and_jpeg_header_dimensions_and_malformed_image(self):
        image = self.root / "image.png"
        image.write_bytes(png(11, 17))
        self.assertEqual(tool.image_dimensions(image), ("png", 11, 17))
        image.write_bytes(b"not an image")
        with self.assertRaises(tool.CollectionError):
            tool.image_dimensions(image)
        jpeg = self.root / "frame.jpg"
        jpeg.write_bytes(b"\xff\xd8\xff\xc0" + struct.pack(">H B H H B", 8, 8, 23, 42, 1))
        self.assertEqual(tool.image_dimensions(jpeg), ("jpeg", 42, 23))

    def test_unknown_status_is_not_success(self):
        self.assertEqual(tool.result(None), "unknown")
        self.assertEqual(tool.result("FutureStatus"), "unknown")
        self.assertEqual(tool.result("Expected Failure"), "Expected Failure")

    def test_input_bundle_is_never_used_as_output(self):
        with self.assertRaises(tool.CollectionError):
            tool.collect(self.bundle, self.bundle / "output", self.device, 5)


if __name__ == "__main__":
    unittest.main()
