#!/usr/bin/env python3
"""Read-only inspection of an independent Nexus iOS distribution archive."""

import argparse
from datetime import datetime, timezone
from fnmatch import fnmatchcase
import hashlib
import json
import mmap
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tomllib

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "telegram-integration/scripts"))
from nexus_testflight import (
    binary_uuids, capture, macho_files, read_profile, require, signing_certificate_sha1, validate_profile,
)
from nexus_telegram import digest

BUNDLE = "com.nexuscorp.chat"
TEAM = "5X26MR9G79"
PRODUCT = ROOT / "nexus-chat-swift"
BACKEND = (
    "https://api.nexus-corp.ru/api", "wss://api.nexus-corp.ru/api/ws",
    "wss://api.nexus-corp.ru/api/calls/signal", "nexus-native-backend-delta/1",
    "X-Nexus-Contract-ID", "X-Nexus-App-Version",
)


def verify_signing(app):
    requirement = (
        'anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.4] exists '
        f'and certificate leaf[subject.OU] = "{TEAM}" and identifier "{BUNDLE}"'
    )
    capture(["codesign", "--verify", "--deep", "--strict", "-R=" + requirement, app])
    signed = plistlib.loads(capture(["codesign", "-d", "--entitlements", ":-", app]))
    expected = plistlib.loads((PRODUCT / "NexusApp/NexusRelease.entitlements").read_bytes())
    expected["keychain-access-groups"] = [
        group.replace("$(AppIdentifierPrefix)", TEAM + ".") for group in expected["keychain-access-groups"]
    ]
    expected.update({
        "application-identifier": f"{TEAM}.{BUNDLE}", "com.apple.developer.team-identifier": TEAM,
        "beta-reports-active": True, "get-task-allow": False,
    })
    require(signed == expected, "Signed entitlements differ from the independent Release target.")

    embedded = app / "embedded.mobileprovision"
    apple_roots = capture([
        "security", "find-certificate", "-a", "-p", "-c", "Apple Root",
        "/System/Library/Keychains/SystemRootCertificates.keychain",
    ])
    subprocess.run(
        ["openssl", "cms", "-verify", "-inform", "DER", "-CAfile", "/dev/stdin", "-in", embedded, "-out", "/dev/null"],
        input=apple_roots, capture_output=True, check=True,
    )
    profile = read_profile(embedded)
    identity = signing_certificate_sha1(app)
    matching = [cert for cert in profile["DeveloperCertificates"] if hashlib.sha1(cert).hexdigest().upper() == identity]
    require(len(matching) == 1, "The signing leaf certificate must belong to the embedded profile.")
    # Xcode can select one of several profile certificates. The Bazel helper assumes one candidate.
    metadata = validate_profile({**profile, "DeveloperCertificates": matching}, BUNDLE, TEAM, identity)
    for key in ("aps-environment", "com.apple.developer.associated-domains", "keychain-access-groups"):
        allowed = profile["Entitlements"][key]
        patterns = allowed if isinstance(allowed, list) else [allowed]
        requested = signed[key] if isinstance(signed[key], list) else [signed[key]]
        require(all(any(fnmatchcase(value, pattern) for pattern in patterns) for value in requested),
                f"Profile does not grant {key}.")

    dates = subprocess.run(
        ["openssl", "x509", "-inform", "DER", "-noout", "-startdate", "-enddate"],
        input=matching[0], capture_output=True, check=True,
    ).stdout.decode()
    validity = [datetime.strptime(date, "%b %d %H:%M:%S %Y GMT").replace(tzinfo=timezone.utc)
                for date in re.findall(r"^not(?:Before|After)=(.+)$", dates, re.MULTILINE)]
    require(len(validity) == 2 and validity[0] <= datetime.now(timezone.utc) < validity[1],
            "Signing certificate is outside its validity period.")
    return {
        "profile": metadata["name"], "profileExpiresUTC": metadata["expires"], "certificateSHA1": identity,
        "certificateExpiresUTC": validity[1].isoformat(), "entitlements": signed,
    }


def verify_icons(app, info):
    catalog = PRODUCT / "NexusApp/Assets.xcassets"
    expected = {path.stem: path for path in catalog.glob("*.appiconset")}
    primary = info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"]
    for family in ("CFBundleIcons", "CFBundleIcons~ipad"):
        declared = info[family]
        require(declared["CFBundlePrimaryIcon"]["CFBundleIconName"] == primary, "Primary icon differs by device.")
        alternates = declared["CFBundleAlternateIcons"]
        require(set(alternates) == set(expected) - {primary} and
                all(entry["CFBundleIconName"] == name for name, entry in alternates.items()),
                "Alternate icon declaration differs from the catalog.")

    assets = json.loads(capture(["xcrun", "assetutil", "--info", app / "Assets.car"]))
    renditions = [item for item in assets if item.get("AssetType") == "Icon Image"]
    require({item["Name"] for item in renditions} == set(expected), "Compiled icon names differ.")
    idioms = {"iphone": "phone", "ipad": "pad", "ios-marketing": "marketing"}
    counts = {}
    for name, directory in sorted(expected.items()):
        required = {("pad", 2, 152, 152), ("pad", 2, 167, 167), ("marketing", 1, 1024, 1024)}
        for image in json.loads((directory / "Contents.json").read_text())["images"]:
            if "filename" in image:
                scale = int(image["scale"].removesuffix("x"))
                width, height = map(float, image["size"].split("x"))
                required.add((idioms[image["idiom"]], scale, int(width * scale), int(height * scale)))
        actual = [item for item in renditions if item["Name"] == name]
        found = {(item["Idiom"], item["Scale"], item["PixelWidth"], item["PixelHeight"]) for item in actual}
        require(required <= found, f"Missing compiled icon rendition for {name}.")
        require(all(item["Opaque"] and item["SizeOnDisk"] > 0 for item in actual), f"Invalid icon rendition for {name}.")
        counts[name] = len(actual)
    return counts


def verify_binaries(archive, app, executable):
    binaries = list(macho_files(app))
    require(executable in binaries, "Missing application executable.")
    for path in binaries:
        require(capture(["xcrun", "lipo", "-archs", path]).strip() == b"arm64", "Non-arm64 executable.")
        commands = capture(["xcrun", "vtool", "-show-build", path]).decode()
        platforms = re.findall(r"^\s*platform\s+(\S+)", commands, re.MULTILINE)
        require(platforms == ["IOS"] or (not platforms and "LC_VERSION_MIN_IPHONEOS" in commands),
                f"Non-device executable: {path.name}")
    symbols = archive / "dSYMs/Nexus.app.dSYM/Contents/Resources/DWARF/Nexus"
    uuids = binary_uuids(executable)
    require(len(uuids) == 1 and uuids == binary_uuids(symbols), "Application dSYM UUID mismatch.")
    names = set(capture(["xcrun", "nm", "-gUj", symbols]).splitlines())
    entry_points = ["nexus_e2ee_call", "nexus_e2ee_string_free"]
    require(all(("_" + name).encode() in names for name in entry_points), "Missing linked E2EE entry points.")
    executable_bytes = executable.read_bytes()
    require(all(marker.encode() in executable_bytes for marker in BACKEND), "Missing signed backend configuration marker.")
    lock = tomllib.loads((PRODUCT / "Native/E2EE/nexus_e2ee_core_v2/Cargo.lock").read_text())
    curve, = [pkg["version"] for pkg in lock["package"] if pkg["name"] == "curve25519-dalek"]
    require(("curve25519-dalek-" + curve).encode() in executable_bytes, "Reviewed E2EE dependency marker absent.")
    return {
        "deviceBinaries": sorted(str(path.relative_to(app)) for path in binaries), "appDSYMUUID": next(iter(uuids)),
        "appExecutableSHA256": digest(executable), "linkedE2EEEntryPoints": entry_points,
        "curve25519-dalek": curve, "backendMarkers": BACKEND,
    }


def verify(archive, version, build):
    manifest = plistlib.loads((archive / "Info.plist").read_bytes())
    props = manifest["ApplicationProperties"]
    apps_directory = archive / "Products/Applications"
    app = apps_directory / "Nexus.app"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(props["ApplicationPath"] == "Applications/Nexus.app" and list(apps_directory.glob("*.app")) == [app],
            "Unexpected archive application.")
    for key, value in {"CFBundleIdentifier": BUNDLE, "CFBundleShortVersionString": version, "CFBundleVersion": build}.items():
        require(info[key] == props[key] == value, f"Unexpected {key}.")
    require(props["Team"] == TEAM and props["Architectures"] == ["arm64"] and
            info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "Unexpected team, architecture, or device platform.")
    signing = verify_signing(app)
    require(info["NexusAccountCatalogAccessGroup"] in signing["entitlements"]["keychain-access-groups"],
            "Account catalog access group missing.")
    schemes = [scheme for item in info["CFBundleURLTypes"] for scheme in item["CFBundleURLSchemes"]]
    require(len(schemes) == 2 and set(schemes) == {"nexus", "nexuschat"}, "Unexpected application URL schemes.")
    require(not any(app.rglob("*.appex")) and not any(app.rglob("*.app")), "Unexpected embedded extension or application.")
    require(plistlib.loads((app / "GoogleService-Info.plist").read_bytes())["BUNDLE_ID"] == BUNDLE,
            "Firebase bundle ID differs.")

    fonts = [path for path in app.rglob("*") if path.suffix.lower() in {".otf", ".ttf", ".ttc", ".woff", ".woff2"}]
    prefixes = ("aremacfs", "sfcamera", "sfpro", "sfcompact", "sfui", "sfmono", "sfns", "newyork")
    font_names = [path.name for path in fonts] + info.get("UIAppFonts", [])
    require(not any(re.sub(r"[\s_-]", "", Path(name).name).lower().startswith(prefixes) for name in font_names),
            "Forbidden Apple font bundled or declared.")

    private_key = re.compile(rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----\s+[A-Za-z0-9+/=\r\n]{48,}")
    for path in archive.rglob("*"):
        if path.is_file() and path.stat().st_size:
            require(path.suffix.lower() not in {".key", ".p12", ".pfx", ".p8"}, "Unexpected private-key file in archive.")
            with path.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data:
                require(not private_key.search(data), "Found a PEM private key in the archive.")
    return {
        "result": "LOCAL_ARCHIVE_VERIFIED", "bundleID": BUNDLE, "version": version, "build": build,
        "minimumOS": info["MinimumOSVersion"], "deviceFamily": info["UIDeviceFamily"], "sdk": info["DTSDKName"],
        "signing": signing, "urlSchemes": schemes,
        "bundleIDs": sorted({plistlib.loads(path.read_bytes())["CFBundleIdentifier"] for path in app.rglob("Info.plist")}),
        "extensionCount": 0, "iconRenditions": verify_icons(app, info), "bundledFontFiles": len(fonts),
        "assetsSHA256": digest(app / "Assets.car"), "privacyManifests": len(list(app.rglob("PrivacyInfo.xcprivacy"))),
        **verify_binaries(archive, app, app / info["CFBundleExecutable"]),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    args = parser.parse_args()
    print(json.dumps(verify(args.archive.resolve(), args.version, args.build), indent=2, ensure_ascii=False))
