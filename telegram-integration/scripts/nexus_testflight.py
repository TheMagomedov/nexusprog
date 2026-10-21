#!/usr/bin/env python3
"""Build and archive the explicitly isolated, offline Nexus TestFlight preview.

This helper never uploads, installs, creates signing assets, or rewrites the
simulator configuration. All generated inputs and artifacts stay in .local.
Run `preflight` first, then `build` with the same explicit distribution inputs.
"""

import argparse
from datetime import datetime, timezone
import fcntl
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile

from nexus_telegram import INTEGRATION, TELEGRAM, UPSTREAM_COMMIT, atomic_write, digest


# The reviewed offline preview declarations, not the app's eventual online policy.
# A newly audited API/reason must be added deliberately alongside its manifest.
PRIVACY_REASONS = {
    "NSPrivacyAccessedAPICategoryFileTimestamp": {"C617.1", "3B52.1"},
    "NSPrivacyAccessedAPICategoryUserDefaults": {"CA92.1"},
    "NSPrivacyAccessedAPICategorySystemBootTime": {"35F9.1", "8FFB.1"},
    "NSPrivacyAccessedAPICategoryDiskSpace": {"85F4.1", "E174.1"},
    "NSPrivacyAccessedAPICategoryActiveKeyboards": {"54BD.1"},
}
PREVIEW_FRAMEWORKS = ("MtProtoKitFramework", "SwiftSignalKitFramework", "PostboxFramework",
                      "TelegramCoreFramework", "TelegramUIFramework")
PREVIEW_PRIVACY_SDKS = ("Lottie", "Abseil", "BoringSSL")


def run(command, **kwargs):
    return subprocess.run([str(x) for x in command], check=True, **kwargs)


def capture(command):
    return run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


def require(condition, message):
    if not condition:
        raise ValueError(message)


def utc(value):
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def validate_profile(profile, bundle, team, identity, now=None):
    """Validate public profile metadata without exposing its device/account data."""
    now = now or datetime.now(timezone.utc)
    entitlements = profile.get("Entitlements", {})
    require(profile.get("TeamIdentifier") == [team], "Profile team does not match --team-id.")
    require(entitlements.get("application-identifier") == f"{team}.{bundle}",
            "Profile must authorize the exact application identifier, not a wildcard.")
    require(entitlements.get("com.apple.developer.team-identifier") == team,
            "Profile entitlement team does not match.")
    require(entitlements.get("get-task-allow") is False, "A distribution profile must disable get-task-allow.")
    require(entitlements.get("beta-reports-active") is True, "Profile is not enabled for App Store/TestFlight distribution.")
    require("ProvisionedDevices" not in profile and not profile.get("ProvisionsAllDevices"),
            "Development, ad-hoc and enterprise profiles cannot be used for TestFlight.")
    require(isinstance(profile.get("ExpirationDate"), datetime) and utc(profile["ExpirationDate"]) > now,
            "Provisioning profile is expired or has no expiration date.")
    require(isinstance(profile.get("CreationDate"), datetime) and utc(profile["CreationDate"]) <= now,
            "Provisioning profile is not yet valid.")
    certificates = profile.get("DeveloperCertificates", [])
    require(len(certificates) == 1 and hashlib.sha1(certificates[0]).hexdigest().upper() == identity,
            "Profile must contain exactly one certificate matching --identity, so Bazel can select it unambiguously.")
    require(bool(profile.get("UUID")) and bool(profile.get("Name")), "Profile has no UUID/name.")
    return {"name": profile["Name"], "uuid": profile["UUID"], "team": team,
            "bundle": bundle, "expires": utc(profile["ExpirationDate"]).isoformat(), "identity": identity}


def read_profile(path):
    require(path.is_file(), f"Provisioning profile does not exist: {path}")
    return plistlib.loads(capture(["security", "cms", "-D", "-i", path]))


def validate_inputs(args):
    require(re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", args.version), "Version must have one to three numeric components.")
    require(re.fullmatch(r"[1-9][0-9]*", args.build), "Build must be an explicit positive integer.")
    require(re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", args.bundle_id), "Invalid bundle identifier.")
    require(re.fullmatch(r"[A-Z0-9]{10}", args.team_id), "Team ID must contain ten uppercase letters/digits.")
    args.identity = args.identity.replace(":", "").upper()
    require(re.fullmatch(r"[A-F0-9]{40}", args.identity), "Identity must be an explicit certificate SHA1 fingerprint.")
    require(re.fullmatch(r"[1-9][0-9]*", args.app_store_id), "App Store ID must be a positive numeric app ID.")
    require(re.fullmatch(r"nexus(?:-[a-z0-9-]+)?", args.url_scheme), "Use an explicit Nexus URL scheme.")


def preflight(args):
    validate_inputs(args)
    require(sys.platform == "darwin", "Distribution builds require macOS and Xcode.")
    require(capture(["git", "-C", TELEGRAM, "rev-parse", "HEAD"]).decode().strip() == UPSTREAM_COMMIT,
            "Native source must retain the pinned upstream gitlink and reviewed integration patches.")
    versions = json.loads((TELEGRAM / "versions.json").read_text())
    version, expected = versions["bazel"].split(":", 1)
    bazel = TELEGRAM / "build-input" / f"bazel-{version}-darwin-arm64"
    require(bazel.is_file() and digest(bazel) == expected, "Pinned Bazel is missing or its checksum differs; run bootstrap first.")
    profile = read_profile(args.profile)
    metadata = validate_profile(profile, args.bundle_id, args.team_id, args.identity)
    identities = capture(["security", "find-identity", "-v", "-p", "codesigning"]).decode()
    match = re.search(r'\b' + args.identity + r'\s+"([^"]+)"', identities)
    require(match is not None and match.group(1).startswith("Apple Distribution:") and f"({args.team_id})" in match.group(1),
            "The selected valid Apple Distribution identity/private key is not available in the current keychain.")
    selected = next(cert for cert in profile["DeveloperCertificates"] if hashlib.sha1(cert).hexdigest().upper() == args.identity)
    run(["openssl", "x509", "-inform", "DER", "-checkend", "0", "-noout"], input=selected,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    # Read-only verification: this must never refresh the module mirror.
    run([sys.executable, TELEGRAM / "NexusBridge/sync_modules.py", "--check"], cwd=TELEGRAM,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    xcode = args.xcode_version or capture(["xcodebuild", "-version"]).decode().splitlines()[0].split()[1]
    return {"profile": metadata, "signingName": match.group(1), "bazel": str(bazel), "xcode": xcode}


def paths(args):
    work = INTEGRATION / ".local/testflight" / f"{args.version}-{args.build}"
    workspace_key = hashlib.sha256(str(TELEGRAM).encode()).hexdigest()[:16]
    return {"work": work, "config": work / "configuration-repository", "rc": work / "testflight.bazelrc",
            "bazel_root": Path.home() / "Library/Caches/NexusTelegramTestFlight" / workspace_key,
            "prefix": work / "bazel-", "archive": work / "Nexus.xcarchive"}


def write_configuration(args, resolved, locations):
    config = json.loads((INTEGRATION / "configuration.example.json").read_text())
    config.update(bundle_id=args.bundle_id, team_id=args.team_id, api_id="0", api_hash="", app_center_id="",
                  is_internal_build="false", is_appstore_build="true", appstore_id=args.app_store_id,
                  app_specific_url_scheme=args.url_scheme, premium_iap_product_id="", aps_environment="",
                  enable_siri=False, enable_icloud=False, enable_watch=False)
    variables = {"telegram_bazel_path": resolved["bazel"], "telegram_use_xcode_managed_codesigning": False,
                 **{f"telegram_{key}": value for key, value in config.items()}}
    serialized = "# Generated offline TestFlight configuration; never commit.\n"
    for key, value in variables.items():
        serialized += f"{key} = {str(value) if isinstance(value, bool) else json.dumps(value)}\n"
    base = locations["config"]
    atomic_write(base / "variables.bzl", serialized, private=True)
    atomic_write(base / "MODULE.bazel", 'module(name = "build_configuration")\n')
    atomic_write(base / "WORKSPACE", "")
    atomic_write(base / "BUILD", 'exports_files(["variables.bzl"])\n')
    atomic_write(base / "provisioning/BUILD", 'exports_files(["Telegram.mobileprovision"])\n')
    destination = base / "provisioning/Telegram.mobileprovision"
    shutil.copyfile(args.profile, destination)
    destination.chmod(0o600)
    # Keep pinned upstream toolchain settings, excluding all machine/local imports.
    rc = (TELEGRAM / ".bazelrc").read_text().splitlines()
    require(not any("-DDEBUG" in line for line in rc if not line.lstrip().startswith("#")),
            "Tracked Bazel configuration unexpectedly enables DEBUG.")
    rc = [line for line in rc if not re.match(r"\s*(?:try-)?import\s", line)]
    atomic_write(locations["rc"], "\n".join(rc) + "\n", private=True)


def build_command(args, resolved, locations):
    return [resolved["bazel"], "--nosystem_rc", "--nohome_rc", "--noworkspace_rc",
            f"--bazelrc={locations['rc']}", "--host_jvm_args=-Xmx2048m", f"--output_user_root={locations['bazel_root']}",
            "build", "//Telegram:Telegram", "--lockfile_mode=error",
            f"--override_module=build_configuration={locations['config']}",
            f"--symlink_prefix={locations['prefix']}", "-c", "opt", "--ios_multi_cpus=arm64",
            "--watchos_cpus=arm64_32", f"--xcode_version={resolved['xcode']}", "--//Telegram:disableExtensions",
            "--apple_generate_dsym", "--output_groups=+dsyms", "--features=swift.opt_uses_wmo",
            "--features=swift.opt_uses_osize", "--features=dead_strip", "--objc_enable_binary_stripping",
            # The pinned codesigningtool accepts a common name here, not SHA1.
            # Our exact single-certificate profile safely selects the requested
            # fingerprint without ambiguity between same-name certificates.
            "--define=apple.experimental.tree_artifact_outputs=1", "--define=apple.tree_artifact_dsym_files=1",
            "--define=nexusLocalPreview=1",
            f"--define=nexusVersion={args.version}", f"--define=buildNumber={args.build}",
            "--@build_bazel_rules_swift//swift:copt=-DNEXUS_LOCAL_PREVIEW",
            "--@build_bazel_rules_swift//swift:copt=-no-warnings-as-errors", "--copt=-Wno-error=deprecated-declarations",
            "--jobs=4", "--local_resources=cpu=4", "--local_resources=memory=8192", "--worker_max_instances=SwiftCompile=2"]


def validate_app_metadata(info, entitlements, args):
    require(info.get("CFBundleIdentifier") == args.bundle_id, "Artifact bundle ID mismatch.")
    require(info.get("CFBundleShortVersionString") == args.version and info.get("CFBundleVersion") == args.build,
            "Artifact version/build mismatch.")
    require(info.get("NEXUSLocalPreview") is True, "Artifact does not declare the offline local preview mode.")
    require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"], "Artifact is not exclusively an iPhoneOS build.")
    require(info.get("CFBundleName") == "Nexus" and info.get("CFBundleDisplayName") == "Nexus", "Artifact branding mismatch.")
    require(entitlements.get("get-task-allow", False) is False, "Artifact permits debugger attachment.")
    require(entitlements.get("application-identifier") == f"{args.team_id}.{args.bundle_id}", "Signed app identifier mismatch.")
    require(entitlements.get("com.apple.developer.team-identifier") == args.team_id, "Signed team mismatch.")
    require(entitlements.get("beta-reports-active") is True, "Signed artifact is missing the TestFlight beta entitlement.")
    require(entitlements.get("keychain-access-groups") == [f"{args.team_id}.{args.bundle_id}"],
            "Signed artifact must use only its own exact keychain access group.")
    forbidden = ("com.apple.security.application-groups", "aps-environment", "com.apple.developer.siri",
                 "com.apple.developer.icloud-services", "com.apple.developer.icloud-container-identifiers")
    require(not any(key in entitlements for key in forbidden), "Offline preview must not request app groups, push, Siri or iCloud.")
    schemes = [s for entry in info.get("CFBundleURLTypes", []) for s in entry.get("CFBundleURLSchemes", [])]
    require(schemes == [args.url_scheme], "Artifact URL scheme differs from the explicit Nexus scheme.")


def macho_files(app):
    magic = {b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca",
             b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xce"}
    for path in app.rglob("*"):
        if path.is_file() and not path.is_symlink():
            with path.open("rb") as stream:
                if stream.read(4) in magic:
                    yield path


def binary_uuids(path):
    text = capture(["xcrun", "dwarfdump", "--uuid", path]).decode()
    return {value.upper() for value in re.findall(r"UUID: ([A-Fa-f0-9-]+) \(arm64\)", text)}


def requires_dsym(binary, app):
    # Xcode supplies no distributable dSYMs for the Swift compatibility runtime.
    # Application code, native frameworks and other SDK binaries remain strict.
    return not (binary.parent == app / "Frameworks" and re.fullmatch(r"libswift[A-Za-z0-9_]+\.dylib", binary.name))


def signing_certificate_sha1(app):
    with tempfile.TemporaryDirectory(prefix="nexus-signature-") as directory:
        prefix = Path(directory) / "certificate"
        # codesign's optional prefix must be attached with '='; a separate
        # argument is interpreted as another code object to inspect.
        run(["codesign", "-d", f"--extract-certificates={prefix}", app],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        return hashlib.sha1(Path(str(prefix) + "0").read_bytes()).hexdigest().upper()


def validate_privacy_manifest(manifest, label):
    require(isinstance(manifest, dict), f"Privacy manifest is not a dictionary: {label}")
    require(manifest.get("NSPrivacyTracking") is False, f"Offline preview must explicitly disable tracking: {label}")
    require(manifest.get("NSPrivacyTrackingDomains") == [], f"Offline preview has tracking domains or no domain array: {label}")
    require(manifest.get("NSPrivacyCollectedDataTypes") == [], f"Offline preview declares collection or no collection array: {label}")
    apis = manifest.get("NSPrivacyAccessedAPITypes")
    require(isinstance(apis, list), f"Privacy API declarations must be an array: {label}")
    seen = set()
    for entry in apis:
        require(isinstance(entry, dict), f"Privacy API declaration must be a dictionary: {label}")
        category = entry.get("NSPrivacyAccessedAPIType")
        require(isinstance(category, str) and category in PRIVACY_REASONS and category not in seen,
                f"Unknown or duplicate privacy API category: {label}")
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons")
        require(isinstance(reasons, list) and bool(reasons) and all(isinstance(value, str) for value in reasons),
                f"Privacy reason codes must be a nonempty string array: {label}")
        require(len(reasons) == len(set(reasons)) and set(reasons) <= PRIVACY_REASONS[category],
                f"Unreviewed or mismatched privacy reason codes: {label}")
        seen.add(category)
    return seen


def privacy_manifest_locations():
    result = {"PrivacyInfo.xcprivacy": "PrivacyInfo.xcprivacy"}
    for name in PREVIEW_FRAMEWORKS:
        result[f"Frameworks/{name}.framework/PrivacyInfo.xcprivacy"] = f"{name}/PrivacyInfo.xcprivacy"
    for name in PREVIEW_PRIVACY_SDKS:
        result[f"Frameworks/TelegramUIFramework.framework/{name}Privacy.bundle/PrivacyInfo.xcprivacy"] = f"SDKs/{name}/PrivacyInfo.xcprivacy"
    return result


def verify_privacy_manifests(app, bundle_id, source_root=None):
    source_root = source_root or TELEGRAM / "Telegram/NexusPreviewPrivacy"
    receipt = []
    for relative, source_relative in privacy_manifest_locations().items():
        artifact = app / relative
        source = source_root / source_relative
        require(artifact.is_file(), f"Missing privacy manifest at bundle root: {relative}")
        require(source.is_file(), f"Reviewed privacy manifest source is missing: {source_relative}")
        actual = plistlib.loads(artifact.read_bytes())
        expected = plistlib.loads(source.read_bytes())
        categories = validate_privacy_manifest(actual, relative)
        validate_privacy_manifest(expected, source_relative)
        require(actual == expected, f"Packaged privacy declaration differs from reviewed source: {relative}")
        if relative == "PrivacyInfo.xcprivacy":
            require(categories == set(PRIVACY_REASONS), "App privacy manifest is missing reviewed API categories.")
        if source_relative.startswith("SDKs/"):
            name = Path(source_relative).parts[1]
            info_path = artifact.parent / "Info.plist"
            require(info_path.is_file(), f"SDK privacy resource bundle has no Info.plist: {relative}")
            info = plistlib.loads(info_path.read_bytes())
            require(info.get("CFBundlePackageType") == "BNDL" and
                    info.get("CFBundleIdentifier") == f"{bundle_id}.privacy.{name}",
                    f"SDK privacy bundle identity/type mismatch: {relative}")
        receipt.append({"path": relative, "source": source_relative, "sourceSHA256": digest(source),
                        "artifactSHA256": digest(artifact), "categories": sorted(categories)})
    # Validate additional manifests too: a dependency cannot silently reintroduce
    # tracking or collection into this explicitly offline distribution.
    for artifact in app.rglob("*.xcprivacy"):
        validate_privacy_manifest(plistlib.loads(artifact.read_bytes()), str(artifact.relative_to(app)))
    return receipt


def png_dimensions(path):
    """Read IHDR without imaging dependencies, including Xcode's CgBI PNGs."""
    with path.open("rb") as stream:
        require(stream.read(8) == b"\x89PNG\r\n\x1a\n", f"Icon is not a PNG: {path.name}")
        for _ in range(16):
            header = stream.read(8)
            require(len(header) == 8, f"Icon has no valid PNG IHDR: {path.name}")
            length, kind = struct.unpack(">I4s", header)
            if kind == b"IHDR":
                require(length == 13, f"Icon has invalid PNG IHDR length: {path.name}")
                data = stream.read(13)
                require(len(data) == 13 and len(stream.read(4)) == 4, f"Icon has truncated PNG IHDR: {path.name}")
                width, height = struct.unpack(">II", data[:8])
                require(width > 0 and height > 0, f"Icon has invalid PNG dimensions: {path.name}")
                return width, height
            require(kind == b"CgBI" and length <= 1024, f"Icon has no valid PNG IHDR: {path.name}")
            stream.seek(length + 4, 1)
    raise ValueError(f"Icon has no PNG IHDR: {path.name}")


def ipad_icon_resources(app, name):
    require(isinstance(name, str) and bool(name) and Path(name).name == name and name not in (".", ".."),
            "iPad CFBundleIconFiles must contain plain resource names.")
    stem = name[:-4] if name.lower().endswith(".png") else name
    # CFBundleIconFiles may omit the extension and scale/idiom suffix. An
    # explicit suffix remains a constraint; iPhone-only resources never qualify.
    match = re.fullmatch(r"(.+?)(@[123]x)?(~ipad)?", stem)
    require(match is not None and "~iphone" not in stem, f"Invalid iPad icon reference: {name}")
    base, scale, idiom = match.groups()
    pattern = re.compile(re.escape(base) + (re.escape(scale) if scale else r"(?:@[123]x)?") +
                         (re.escape(idiom) if idiom else r"(?:~ipad)?") + r"\.png", re.IGNORECASE)
    return [path for path in app.iterdir() if path.is_file() and pattern.fullmatch(path.name)]


def verify_delivery_resources(app, info):
    description = info.get("NSLocationAlwaysAndWhenInUseUsageDescription")
    require(isinstance(description, str) and bool(description.strip()),
            "Missing nonempty NSLocationAlwaysAndWhenInUseUsageDescription.")
    # AremacFS is the renamed SFCamera family; system fonts must be obtained via
    # UIKit/CoreText, not embedded as distributable application resources.
    apple_font_prefixes = ("aremacfs", "sfcamera", "sfpro", "sfcompact", "sfui", "sfmono", "sfns", "newyork")

    def apple_font(name):
        normalized = re.sub(r"[\s_-]", "", Path(name).name).casefold()
        return normalized.startswith(apple_font_prefixes)

    fonts = info.get("UIAppFonts", [])
    require(isinstance(fonts, list) and all(isinstance(name, str) for name in fonts), "Invalid UIAppFonts declaration.")
    require(not any(apple_font(name) for name in fonts), "UIAppFonts declares a bundled Apple system font.")
    for path in app.rglob("*"):
        if path.is_file() and path.suffix.casefold() in (".otf", ".ttf", ".ttc", ".woff", ".woff2"):
            require(not apple_font(path.name), f"Forbidden bundled Apple system font: {path.relative_to(app)}")
    icons = info.get("CFBundleIcons~ipad")
    require(isinstance(icons, dict), "Missing iPad icon metadata.")
    alternate = icons.get("CFBundleAlternateIcons", {})
    require(isinstance(alternate, dict), "Invalid iPad alternate-icon metadata.")
    for name, record in alternate.items():
        require(isinstance(record, dict), f"Invalid iPad alternate-icon record: {name}")
        files = record.get("CFBundleIconFiles")
        require(isinstance(files, list) and bool(files), f"Missing iPad alternate-icon files: {name}")
        dimensions = set()
        for filename in files:
            resources = ipad_icon_resources(app, filename)
            require(bool(resources), f"Missing packaged iPad alternate-icon resource: {name}/{filename}")
            dimensions.update(png_dimensions(path) for path in resources)
        require({(152, 152), (167, 167)} <= dimensions,
                f"iPad alternate icon {name} must package both 152x152 and 167x167 PNGs; found {sorted(dimensions)}.")


def verify_app(app, args):
    require(app.is_dir() and app.suffix == ".app", "Expected a signed .app directory.")
    require(not any(app.rglob("*.appex")) and not (app / "Watch").exists(), "Preview must not embed extensions or Watch apps.")
    run(["codesign", "--verify", "--deep", "--strict", app], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    entitlements = plistlib.loads(capture(["codesign", "-d", "--entitlements", ":-", app]))
    validate_app_metadata(info, entitlements, args)
    verify_delivery_resources(app, info)
    verify_privacy_manifests(app, args.bundle_id)
    embedded = read_profile(app / "embedded.mobileprovision")
    validate_profile(embedded, args.bundle_id, args.team_id, args.identity)
    require(embedded["UUID"] == read_profile(args.profile)["UUID"], "Artifact embeds a different profile.")
    require(signing_certificate_sha1(app) == args.identity, "Artifact was signed with a different certificate.")
    binaries = list(macho_files(app))
    require(app / info["CFBundleExecutable"] in binaries, "Main executable is missing or not Mach-O.")
    for binary in binaries:
        require(capture(["xcrun", "lipo", "-archs", binary]).decode().strip() == "arm64", f"Non-arm64 binary: {binary.name}")
        load = capture(["xcrun", "otool", "-l", binary]).decode()
        platforms = re.findall(r"^\s*platform\s+(\S+)", load, re.MULTILINE)
        require((bool(platforms) and all(x in ("2", "IOS") for x in platforms)) or
                (not platforms and "LC_VERSION_MIN_IPHONEOS" in load), f"Binary is not built for physical iOS: {binary.name}")
    return info, binaries


def assemble_archive(app, dsym_root, args, resolved, locations):
    info, binaries = verify_app(app, args)
    archive = locations["archive"]
    require(not archive.exists(), f"Archive already exists; it will not be overwritten: {archive}")
    uuid_by_binary = {binary: binary_uuids(binary) for binary in binaries}
    all_uuids = set().union(*uuid_by_binary.values())
    main_uuid = uuid_by_binary[app / info["CFBundleExecutable"]]
    require(bool(main_uuid), "Main executable has no arm64 UUID.")
    symbols = []
    matched = set()
    seen_uuid_sets = set()
    for dsym in sorted(dsym_root.rglob("*.dSYM")):
        uuids = binary_uuids(dsym)
        if uuids & all_uuids:
            require(uuids <= all_uuids, f"dSYM contains a UUID outside this app: {dsym.name}")
            if frozenset(uuids) in seen_uuid_sets:
                continue
            seen_uuid_sets.add(frozenset(uuids))
            symbols.append(dsym)
            matched |= uuids
    require(main_uuid <= matched, "No dSYM matches the main executable UUID.")
    missing = [binary.name for binary, uuids in uuid_by_binary.items()
               if requires_dsym(binary, app) and (not uuids or not uuids <= matched)]
    require(not missing, "Matching dSYMs are missing for: " + ", ".join(missing))
    require(len({p.name for p in symbols}) == len(symbols), "dSYM names collide; inspect the Bazel output before archiving.")
    with tempfile.TemporaryDirectory(prefix="archive-", dir=locations["work"]) as temporary:
        staging = Path(temporary) / "Nexus.xcarchive"
        destination = staging / "Products/Applications/Nexus.app"
        destination.parent.mkdir(parents=True)
        run(["ditto", app, destination])
        # Bazel outputs can be read-only; Xcode must replace the embedded
        # profile while exporting this staging copy. Preserve all other bits.
        run(["chmod", "-R", "u+w", destination])
        for dsym in symbols:
            run(["ditto", dsym, staging / "dSYMs" / dsym.name])
        metadata = {"ArchiveVersion": 2, "CreationDate": datetime.now(timezone.utc).replace(tzinfo=None),
                    "Name": "Nexus", "SchemeName": "Nexus",
                    "ApplicationProperties": {"ApplicationPath": "Applications/Nexus.app", "CFBundleIdentifier": args.bundle_id,
                    "CFBundleShortVersionString": args.version, "CFBundleVersion": args.build,
                    "SigningIdentity": resolved["signingName"], "Team": args.team_id}}
        (staging / "Info.plist").write_bytes(plistlib.dumps(metadata))
        verify_app(destination, args)
        privacy_receipt = verify_privacy_manifests(destination, args.bundle_id)
        staging.rename(archive)
    export = {"method": "app-store-connect", "destination": "export", "signingStyle": "manual",
              "signingCertificate": args.identity, "teamID": args.team_id, "manageAppVersionAndBuildNumber": False,
              "provisioningProfiles": {args.bundle_id: resolved["profile"]["uuid"]}, "stripSwiftSymbols": True,
              "uploadSymbols": True}
    (locations["work"] / "ExportOptions.plist").write_bytes(plistlib.dumps(export))
    atomic_write(locations["work"] / "validation.json", json.dumps({
        "bundleID": args.bundle_id, "version": args.version, "build": args.build,
        "profile": resolved["profile"], "upstreamCommit": UPSTREAM_COMMIT,
        "privacyManifests": privacy_receipt,
        "binaryUUIDs": {str(binary.relative_to(app)): sorted(values) for binary, values in uuid_by_binary.items()},
        "buildCommandSHA256": digest(locations["work"] / "build-command.json")
            if (locations["work"] / "build-command.json").is_file() else None,
    }, indent=2) + "\n", private=True)
    print(f"Verified archive: {archive}")
    print("Export only (does not upload): " + shlex.join(["xcodebuild", "-exportArchive", "-archivePath", str(archive),
          "-exportPath", str(locations["work"] / "export"), "-exportOptionsPlist", str(locations["work"] / "ExportOptions.plist")]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("preflight", "build", "validate", "archive"))
    for name in ("version", "build", "bundle-id", "team-id", "app-store-id", "identity"):
        parser.add_argument(f"--{name}", required=True)
    parser.add_argument("--profile", required=True, type=lambda s: Path(s).expanduser().resolve())
    parser.add_argument("--url-scheme", default="nexus")
    parser.add_argument("--xcode-version")
    parser.add_argument("--app", type=lambda s: Path(s).expanduser().resolve())
    parser.add_argument("--dsym-root", type=lambda s: Path(s).expanduser().resolve())
    parser.add_argument("--dry-run", action="store_true", help="Print the build command after read-only preflight; write nothing.")
    args = parser.parse_args()
    resolved = preflight(args)
    locations = paths(args)
    print(json.dumps({"signing": resolved["profile"], "xcode": resolved["xcode"]}, indent=2))
    if args.command == "preflight":
        return
    if args.command == "validate":
        require(args.app is not None, "validate requires --app.")
        verify_app(args.app, args)
        print("Signed physical-device offline preview validation passed.")
        return
    command = build_command(args, resolved, locations)
    if args.dry_run:
        print(shlex.join(command))
        return
    locations["work"].mkdir(parents=True, exist_ok=True)
    locations["work"].chmod(0o700)
    with (INTEGRATION / ".local/testflight/build.lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ValueError("Another TestFlight helper is active.") from error
        require(not locations["archive"].exists(), "This version/build already has an archive; choose a new build or review it explicitly.")
        if args.command == "build":
            run([sys.executable, INTEGRATION / "scripts/prepare_rust_feed.py", "--platform", "device"], cwd=ROOT)
            write_configuration(args, resolved, locations)
            atomic_write(locations["work"] / "build-command.json", json.dumps(command, indent=2) + "\n", private=True)
            log_path = locations["work"] / "build.log"
            with log_path.open("w") as log:
                log_path.chmod(0o600)
                try:
                    run(command, cwd=TELEGRAM, stdout=log, stderr=subprocess.STDOUT)
                except subprocess.CalledProcessError as error:
                    raise ValueError(f"Device build failed; inspect {log_path}") from error
            app = Path(str(locations["prefix"]) + "bin") / "Telegram/Telegram.app"
            dsym_root = Path(str(locations["prefix"]) + "bin")
        else:
            require(args.app is not None and args.dsym_root is not None, "archive requires --app and --dsym-root.")
            app, dsym_root = args.app, args.dsym_root
        assemble_archive(app, dsym_root, args, resolved, locations)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError, plistlib.InvalidFileException) as error:
        print(f"TestFlight preparation failed: {error}", file=sys.stderr)
        sys.exit(1)
