"""Pure distribution-boundary tests; never build, sign, or contact Apple."""

import argparse
from copy import deepcopy
from datetime import datetime, timedelta, timezone
import hashlib
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
from unittest.mock import patch
import zlib

import nexus_testflight as release


class DistributionBoundaryTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 10, 8, tzinfo=timezone.utc)
        self.cert = b"unit-test-public-certificate"
        self.identity = hashlib.sha1(self.cert).hexdigest().upper()
        self.args = argparse.Namespace(version="1.1.0", build="258", bundle_id="com.example.nexus",
            team_id="ABCDE12345", app_store_id="123456789", identity=self.identity, url_scheme="nexus")
        self.profile = {"Name": "Fixture Store", "UUID": "fixture-profile", "TeamIdentifier": [self.args.team_id],
            "CreationDate": self.now - timedelta(days=1), "ExpirationDate": self.now + timedelta(days=1),
            "DeveloperCertificates": [self.cert], "Entitlements": {
                "application-identifier": f"{self.args.team_id}.{self.args.bundle_id}",
                "com.apple.developer.team-identifier": self.args.team_id,
                "keychain-access-groups": [f"{self.args.team_id}.{self.args.bundle_id}"],
                "get-task-allow": False, "beta-reports-active": True}}
        self.info = {"CFBundleIdentifier": self.args.bundle_id, "CFBundleShortVersionString": self.args.version,
            "CFBundleVersion": self.args.build, "NEXUSLocalPreview": True,
            "CFBundleSupportedPlatforms": ["iPhoneOS"], "CFBundleName": "Nexus", "CFBundleDisplayName": "Nexus",
            "CFBundleURLTypes": [{"CFBundleURLSchemes": ["nexus"]}]}

    def validate(self, profile):
        return release.validate_profile(profile, self.args.bundle_id, self.args.team_id, self.identity, self.now)

    def test_exact_distribution_profile_accepts(self):
        self.assertEqual(self.validate(self.profile)["uuid"], "fixture-profile")

    def test_profile_with_multiple_certificates_is_not_ambiguous(self):
        profile = deepcopy(self.profile)
        profile["DeveloperCertificates"].append(b"another public certificate")
        with self.assertRaisesRegex(ValueError, "exactly one certificate"):
            self.validate(profile)

    def test_development_adhoc_enterprise_or_missing_distribution_marker_rejects(self):
        for mutate in [lambda p: p.update(ProvisionedDevices=[]), lambda p: p.update(ProvisionsAllDevices=True),
                       lambda p: p["Entitlements"].update({"get-task-allow": True}),
                       lambda p: p["Entitlements"].pop("beta-reports-active")]:
            with self.subTest(mutate=mutate):
                profile = deepcopy(self.profile)
                mutate(profile)
                with self.assertRaises(ValueError):
                    self.validate(profile)

    def test_expired_future_wrong_identity_team_or_bundle_rejects(self):
        mutations = [lambda p: p.update(ExpirationDate=self.now),
            lambda p: p.update(CreationDate=self.now + timedelta(days=1)),
            lambda p: p.update(DeveloperCertificates=[b"other certificate"]),
            lambda p: p.update(TeamIdentifier=["OTHER12345"]),
            lambda p: p["Entitlements"].update({"application-identifier": "ABCDE12345.*"})]
        for mutate in mutations:
            with self.subTest(mutate=mutate):
                profile = deepcopy(self.profile)
                mutate(profile)
                with self.assertRaises(ValueError):
                    self.validate(profile)

    def test_naive_profile_dates_are_utc(self):
        profile = deepcopy(self.profile)
        profile["ExpirationDate"] = profile["ExpirationDate"].replace(tzinfo=None)
        profile["CreationDate"] = profile["CreationDate"].replace(tzinfo=None)
        self.validate(profile)

    def test_device_offline_artifact_metadata_accepts(self):
        release.validate_app_metadata(self.info, self.profile["Entitlements"], self.args)

    def test_missing_beta_or_unscoped_keychain_group_rejects(self):
        for key, value in [("beta-reports-active", False), ("keychain-access-groups", []),
                           ("keychain-access-groups", [f"{self.args.team_id}.*"]),
                           ("keychain-access-groups", [f"{self.args.team_id}.{self.args.bundle_id}", "another.group"])]:
            entitlements = deepcopy(self.profile["Entitlements"])
            entitlements[key] = value
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                release.validate_app_metadata(self.info, entitlements, self.args)

    def test_simulator_unmarked_wrong_version_or_upstream_scheme_rejects(self):
        for key, value in [("CFBundleSupportedPlatforms", ["iPhoneSimulator"]), ("NEXUSLocalPreview", False),
                           ("CFBundleVersion", "257"), ("CFBundleIdentifier", "com.example.other"),
                           ("CFBundleURLTypes", [{"CFBundleURLSchemes": ["tg"]}])]:
            info = deepcopy(self.info)
            info[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                release.validate_app_metadata(info, self.profile["Entitlements"], self.args)

    def test_network_capabilities_and_debugger_reject(self):
        for key, value in [("get-task-allow", True), ("com.apple.security.application-groups", ["group.example"]),
                           ("aps-environment", "production"), ("com.apple.developer.siri", True),
                           ("com.apple.developer.icloud-services", ["CloudKit"])]:
            entitlements = deepcopy(self.profile["Entitlements"])
            entitlements[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                release.validate_app_metadata(self.info, entitlements, self.args)

    def test_command_is_release_device_with_separate_configuration_and_symbols(self):
        locations = release.paths(self.args)
        command = release.build_command(self.args, {"bazel": "/fixture/bazel", "xcode": "26.5"}, locations)
        for flag in ["--nosystem_rc", "--nohome_rc", "--noworkspace_rc", "opt", "--ios_multi_cpus=arm64",
                     "--apple_generate_dsym", "--output_groups=+dsyms", "--define=nexusLocalPreview=1",
                     "--@build_bazel_rules_swift//swift:copt=-DNEXUS_LOCAL_PREVIEW"]:
            self.assertIn(flag, command)
        self.assertFalse(any("DEBUG" in value or "sim_arm64" in value or "disableProvisioningProfiles" in value for value in command))
        self.assertFalse(any("signing_certificate_name" in value or "ios_signing_cert_name" in value for value in command))
        self.assertNotIn(self.identity, " ".join(command))
        self.assertIn(f"--override_module=build_configuration={locations['config']}", command)
        self.assertNotIn(str(release.TELEGRAM / "build-input/configuration-repository"), str(locations["config"]))
        self.assertIn("NexusTelegramTestFlight", str(locations["bazel_root"]))

    def test_only_embedded_apple_swift_runtime_is_exempt_from_symbols(self):
        app = Path("/fixture/Nexus.app")
        self.assertFalse(release.requires_dsym(app / "Frameworks/libswiftCore.dylib", app))
        for binary in [app / "Nexus", app / "Frameworks/TelegramUIFramework.framework/TelegramUIFramework",
                       app / "Frameworks/OtherSDK.dylib", app / "Resources/libswiftCore.dylib"]:
            self.assertTrue(release.requires_dsym(binary, app))

    def test_codesign_certificate_prefix_uses_attached_optional_argument(self):
        app = Path("/fixture/Nexus.app")
        certificate = b"extracted-public-certificate"

        def fake_run(command, **kwargs):
            self.assertEqual(command[:2], ["codesign", "-d"])
            self.assertEqual(command[-1], app)
            self.assertEqual(len(command), 4)
            self.assertTrue(command[2].startswith("--extract-certificates="))
            prefix = command[2].split("=", 1)[1]
            Path(prefix + "0").write_bytes(certificate)

        with patch.object(release, "run", side_effect=fake_run):
            self.assertEqual(release.signing_certificate_sha1(app), hashlib.sha1(certificate).hexdigest().upper())

    def test_configuration_keeps_simulator_inputs_and_excludes_local_rc(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            integration, telegram = root / "integration", root / "telegram"
            integration.mkdir(); telegram.mkdir()
            (integration / "configuration.example.json").write_text('{"bundle_id":"simulator","api_hash":"placeholder"}')
            (telegram / ".bazelrc").write_text('build --features=dead_strip\ntry-import %workspace%/.bazelrc.local\n')
            simulator = telegram / "build-input/configuration-repository/variables.bzl"
            simulator.parent.mkdir(parents=True)
            simulator.write_text("simulator must remain identical")
            self.args.profile = root / "fixture.mobileprovision"
            self.args.profile.write_bytes(b"test-profile")
            locations = {"config": root / "testflight/config", "rc": root / "testflight/private.bazelrc"}
            with patch.object(release, "INTEGRATION", integration), patch.object(release, "TELEGRAM", telegram):
                release.write_configuration(self.args, {"bazel": "/fixture/bazel"}, locations)
            content = (locations["config"] / "variables.bzl").read_text()
            self.assertIn('telegram_api_hash = ""', content)
            self.assertIn('telegram_api_id = "0"', content)
            self.assertIn('telegram_aps_environment = ""', content)
            self.assertNotIn("try-import", locations["rc"].read_text())
            self.assertEqual(simulator.read_text(), "simulator must remain identical")

    def privacy_fixture(self, root):
        app, sources = root / "Nexus.app", root / "sources"
        empty = {"NSPrivacyTracking": False, "NSPrivacyTrackingDomains": [],
                 "NSPrivacyCollectedDataTypes": [], "NSPrivacyAccessedAPITypes": []}
        for relative, source_relative in release.privacy_manifest_locations().items():
            data = deepcopy(empty)
            if relative == "PrivacyInfo.xcprivacy":
                data["NSPrivacyAccessedAPITypes"] = [{"NSPrivacyAccessedAPIType": category,
                    "NSPrivacyAccessedAPITypeReasons": sorted(reasons)} for category, reasons in release.PRIVACY_REASONS.items()]
            for path in [app / relative, sources / source_relative]:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(plistlib.dumps(data))
            if source_relative.startswith("SDKs/"):
                name = Path(source_relative).parts[1]
                (app / relative).with_name("Info.plist").write_bytes(plistlib.dumps({
                    "CFBundlePackageType": "BNDL", "CFBundleIdentifier": f"{self.args.bundle_id}.privacy.{name}"}))
        return app, sources

    def test_nine_privacy_manifests_match_individual_source_contracts(self):
        with tempfile.TemporaryDirectory() as temporary:
            app, sources = self.privacy_fixture(Path(temporary))
            receipt = release.verify_privacy_manifests(app, self.args.bundle_id, sources)
            self.assertEqual(len(receipt), 9)
            self.assertTrue(all(item["sourceSHA256"] == item["artifactSHA256"] for item in receipt))

    def test_missing_or_misplaced_framework_manifest_rejects(self):
        with tempfile.TemporaryDirectory() as temporary:
            app, sources = self.privacy_fixture(Path(temporary))
            manifest = app / "Frameworks/TelegramCoreFramework.framework/PrivacyInfo.xcprivacy"
            manifest.rename(manifest.with_name("IncorrectlyPlaced.xcprivacy"))
            with self.assertRaisesRegex(ValueError, "Missing privacy manifest"):
                release.verify_privacy_manifests(app, self.args.bundle_id, sources)

    def test_wrong_sdk_identity_rejects(self):
        with tempfile.TemporaryDirectory() as temporary:
            app, sources = self.privacy_fixture(Path(temporary))
            info = app / "Frameworks/TelegramUIFramework.framework/LottiePrivacy.bundle/Info.plist"
            info.write_bytes(plistlib.dumps({"CFBundlePackageType": "BNDL", "CFBundleIdentifier": "other.app"}))
            with self.assertRaisesRegex(ValueError, "identity/type mismatch"):
                release.verify_privacy_manifests(app, self.args.bundle_id, sources)

    def test_tracking_collection_wrong_reason_and_stale_manifest_reject(self):
        with tempfile.TemporaryDirectory() as temporary:
            for key, value in [("NSPrivacyTracking", True), ("NSPrivacyCollectedDataTypes", [{}]),
                               ("NSPrivacyAccessedAPITypes", "invalid"),
                               ("NSPrivacyAccessedAPITypes", [{"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                                 "NSPrivacyAccessedAPITypeReasons": ["C617.1"]}]),
                               ("NSPrivacyAccessedAPITypes", [])]:
                app, sources = self.privacy_fixture(Path(temporary))
                manifest = app / "PrivacyInfo.xcprivacy"
                data = plistlib.loads(manifest.read_bytes()); data[key] = value
                manifest.write_bytes(plistlib.dumps(data))
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    release.verify_privacy_manifests(app, self.args.bundle_id, sources)

    def delivery_fixture(self, root):
        app = root / "Nexus.app"
        app.mkdir()
        info = {"NSLocationAlwaysAndWhenInUseUsageDescription": "Share a location when you choose to.",
                "UIAppFonts": [], "CFBundleIcons~ipad": {"CFBundleAlternateIcons": {
                    "Blue": {"CFBundleIconFiles": ["BlueIpad", "BlueLargeIpad.png"]},
                    "Dark": {"CFBundleIconFiles": ["Dark-76@2x~ipad.png", "Dark-83.5@2x~ipad"]}}}}

        def png(path, size, cgbi=False):
            def chunk(kind, data):
                return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
            data = b"\x89PNG\r\n\x1a\n"
            if cgbi:
                data += chunk(b"CgBI", b"\x40\x00\x20\x02")
            data += chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            data += chunk(b"IDAT", zlib.compress((b"\x00" + b"\xff" * size * 4) * size))
            path.write_bytes(data + chunk(b"IEND", b""))

        png(app / "BlueIpad@2x.png", 152)
        png(app / "BlueLargeIpad@2x.png", 167, cgbi=True)
        png(app / "Dark-76@2x~ipad.png", 152)
        png(app / "Dark-83.5@2x~ipad.png", 167)
        return app, info

    def test_delivery_resources_accepts_packaged_scale_extension_and_ipad_variants(self):
        with tempfile.TemporaryDirectory() as temporary:
            app, info = self.delivery_fixture(Path(temporary))
            release.verify_delivery_resources(app, info)
            self.assertEqual(release.png_dimensions(app / "BlueLargeIpad@2x.png"), (167, 167))

    def test_delivery_requires_nonempty_always_location_description(self):
        with tempfile.TemporaryDirectory() as temporary:
            app, info = self.delivery_fixture(Path(temporary))
            for value in (None, "", " \n", 42):
                info["NSLocationAlwaysAndWhenInUseUsageDescription"] = value
                with self.subTest(value=value), self.assertRaisesRegex(ValueError, "NSLocationAlwaysAndWhenInUseUsageDescription"):
                    release.verify_delivery_resources(app, info)

    def test_delivery_rejects_every_missing_or_wrong_size_alternate_icon(self):
        for mutation in ("missing", "wrong_size", "iphone_only", "invalid_header"):
            with self.subTest(mutation=mutation), tempfile.TemporaryDirectory() as temporary:
                app, info = self.delivery_fixture(Path(temporary))
                target = app / "Dark-83.5@2x~ipad.png"
                if mutation == "missing":
                    target.unlink()
                elif mutation == "wrong_size":
                    target.write_bytes((app / "Dark-76@2x~ipad.png").read_bytes())
                elif mutation == "iphone_only":
                    target.rename(target.with_name("Dark-83.5@2x~iphone.png"))
                else:
                    target.write_bytes(b"not a png")
                with self.assertRaises(ValueError):
                    release.verify_delivery_resources(app, info)

    def test_delivery_rejects_apple_fonts_even_in_nested_bundles(self):
        for filename in ("AremacFS-Regular.otf", "SFCamera-Semibold.otf"):
            with self.subTest(filename=filename), tempfile.TemporaryDirectory() as temporary:
                app, info = self.delivery_fixture(Path(temporary))
                font = app / "Frameworks/Example.framework/Resources" / filename
                font.parent.mkdir(parents=True)
                font.write_bytes(b"font fixture")
                with self.assertRaisesRegex(ValueError, "Forbidden bundled Apple system font"):
                    release.verify_delivery_resources(app, info)

    def test_delivery_rejects_apple_font_plist_entries_without_file(self):
        with tempfile.TemporaryDirectory() as temporary:
            app, info = self.delivery_fixture(Path(temporary))
            for filename in ("AremacFS-Regular.otf", "SFCamera-Regular.otf", "SF-Pro.ttf"):
                info["UIAppFonts"] = [filename]
                with self.subTest(filename=filename), self.assertRaisesRegex(ValueError, "UIAppFonts"):
                    release.verify_delivery_resources(app, info)


if __name__ == "__main__":
    unittest.main()
