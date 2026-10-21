#!/usr/bin/env python3
"""Bootstrap, build and run the isolated Nexus client using actual Telegram sources."""

import argparse
import fcntl
import getpass
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
INTEGRATION = ROOT / "telegram-integration"
TELEGRAM = ROOT / "telegram-ios"
LOCAL = INTEGRATION / ".local"
UPSTREAM_COMMIT = "6ad963e5b62d354da79040f388ae2b9132fb17b8"
DEFAULT_BUNDLE = "com.nexuscorp.chat.telegram-preview"


def run(command, **kwargs):
    return subprocess.run([str(part) for part in command], check=True, **kwargs)


def output(command, **kwargs):
    return run(command, stdout=subprocess.PIPE, text=True, **kwargs).stdout.strip()


def require_bundle(value):
    # Never install over the user's working Nexus or Telegram applications.
    if not re.fullmatch(r"com\.nexuscorp\.chat\.telegram-[A-Za-z0-9.-]+", value):
        raise ValueError("Preview bundle must start with com.nexuscorp.chat.telegram-")
    return value


def atomic_write(path, text, private=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and path.read_text() == text:
        if private:
            path.chmod(0o600)
        return
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as temporary:
        temporary.write(text)
        temporary_path = Path(temporary.name)
    temporary_path.chmod(0o600 if private else 0o644)
    temporary_path.replace(path)


def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def apply_patches():
    # Check/reverse-check makes an already bootstrapped working tree safe to
    # reuse. Never reset user edits to force a patch to apply.
    for patch in sorted((INTEGRATION / "patches").glob("*.patch")):
        reverse = subprocess.run(
            ["git", "apply", "--reverse", "--check", str(patch)], cwd=TELEGRAM,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        if reverse.returncode == 0:
            continue
        check = subprocess.run(
            ["git", "apply", "--check", str(patch)], cwd=TELEGRAM,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        if check.returncode:
            raise ValueError(f"Patch {patch.name} conflicts with local edits; no files were reset.")
        run(["git", "apply", str(patch)], cwd=TELEGRAM)


def prepare_modules():
    bridge = TELEGRAM / "NexusBridge"
    sync = bridge / "sync_modules.py"
    if not sync.is_file():
        raise ValueError("NexusBridge is missing; apply the complete integration patch first.")
    if not (bridge / "Modules").is_dir():
        # The bridge bootstrap verifies source bytes against the committed
        # manifest before copying; it never silently repins the snapshot.
        run([sys.executable, sync, "--bootstrap"], cwd=TELEGRAM)
    run([sys.executable, sync, "--check"], cwd=TELEGRAM)


def bootstrap(args):
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise ValueError("This simulator bootstrap currently supports Apple Silicon macOS.")
    if not (TELEGRAM / "MODULE.bazel").is_file():
        run(["git", "submodule", "update", "--init", "telegram-ios"], cwd=ROOT)
    head = output(["git", "rev-parse", "HEAD"], cwd=TELEGRAM)
    if head != UPSTREAM_COMMIT:
        raise ValueError("Telegram must remain at the pinned upstream commit; changes belong in the patch series.")
    if not args.skip_patches:
        apply_patches()
    if not args.skip_submodules:
        run(["git", "submodule", "update", "--init", "--recursive", "--jobs", "4"], cwd=TELEGRAM)
    prepare_modules()

    versions = json.loads((TELEGRAM / "versions.json").read_text())
    version, expected_digest = versions["bazel"].split(":", 1)
    name = f"bazel-{version}-darwin-arm64"
    bazel = TELEGRAM / "build-input" / name
    bazel.parent.mkdir(parents=True, exist_ok=True)
    if bazel.exists() and digest(bazel) != expected_digest:
        raise ValueError("Existing Bazel binary does not match the pinned checksum; replace it explicitly.")
    if not bazel.exists():
        reference = Path(args.bazel_from).expanduser() if args.bazel_from else None
        if reference and reference.is_dir():
            reference = reference / name
        if reference:
            if not reference.is_file() or digest(reference) != expected_digest:
                raise ValueError("--bazel-from does not contain the checksum-verified Bazel binary.")
            shutil.copyfile(reference, bazel)
        else:
            url = f"https://github.com/bazelbuild/bazel/releases/download/{version}/{name}"
            with tempfile.NamedTemporaryFile(dir=bazel.parent, delete=False) as temporary:
                downloaded = Path(temporary.name)
                try:
                    with urllib.request.urlopen(url, timeout=60) as response:
                        shutil.copyfileobj(response, temporary)
                except Exception:
                    downloaded.unlink(missing_ok=True)
                    raise
            if digest(downloaded) != expected_digest:
                downloaded.unlink()
                raise ValueError("Downloaded Bazel checksum does not match versions.json.")
            downloaded.replace(bazel)
    bazel.chmod(0o755)

    config = json.loads((INTEGRATION / "configuration.example.json").read_text())
    for key in ("bundle_id", "api_id", "api_hash", "team_id"):
        config[key] = os.environ.get(f"NEXUS_TG_{key.upper()}", config[key])
    require_bundle(config["bundle_id"])
    if not config["api_id"].isdigit():
        raise ValueError("NEXUS_TG_API_ID must be a nonnegative integer.")
    if config["api_hash"] and not re.fullmatch(r"[a-fA-F0-9]{32}", config["api_hash"]):
        raise ValueError("NEXUS_TG_API_HASH must be empty or 32 hexadecimal characters.")
    if not re.fullmatch(r"[A-Z0-9]{10}", config["team_id"]):
        raise ValueError("NEXUS_TG_TEAM_ID must be a ten-character identifier.")
    config_root = TELEGRAM / "build-input/configuration-repository"
    variables = {
        "telegram_bazel_path": str(bazel),
        "telegram_use_xcode_managed_codesigning": False,
        **{f"telegram_{key}": value for key, value in config.items()},
    }
    serialized = "# Generated by telegram-integration; do not commit credentials.\n"
    for key, value in variables.items():
        literal = str(value) if isinstance(value, bool) else json.dumps(value)
        serialized += f"{key} = {literal}\n"
    atomic_write(config_root / "variables.bzl", serialized, private=True)
    atomic_write(config_root / "MODULE.bazel", 'module(name = "build_configuration")\n')
    atomic_write(config_root / "WORKSPACE", "")
    atomic_write(config_root / "BUILD", 'exports_files(["variables.bzl"])\n')
    atomic_write(config_root / "provisioning/BUILD", "exports_files([])\n")
    atomic_write(TELEGRAM / "build-input/nexus-preview.json", json.dumps({
        "bundle_id": config["bundle_id"], "bazel": str(bazel),
        "upstream_commit": UPSTREAM_COMMIT,
    }, indent=2) + "\n", private=True)
    print(f"Bootstrap ready: {config['bundle_id']}; credentials and build inputs stay ignored.")


def prepared():
    path = TELEGRAM / "build-input/nexus-preview.json"
    if not path.is_file():
        raise ValueError("Run bootstrap before building or launching.")
    config = json.loads(path.read_text())
    require_bundle(config["bundle_id"])
    return config


def build(args):
    config = prepared()
    LOCAL.mkdir(parents=True, exist_ok=True)
    with (LOCAL / "build.lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ValueError("Another Nexus Telegram build is active in this checkout.") from error
        cache_root = Path.home() / "Library/Caches/NexusTelegram"
        workspace_key = hashlib.sha256(str(TELEGRAM).encode()).hexdigest()[:16]
        output_root = Path(os.environ.get("NEXUS_TG_BAZEL_ROOT", str(cache_root / workspace_key)))
        shared_disk = Path.home() / "telegram-bazel-cache"
        disk_cache = os.environ.get("NEXUS_TG_DISK_CACHE", str(shared_disk if shared_disk.is_dir() else cache_root / "disk-cache"))
        prior_downloads = Path("/var/tmp") / f"_bazel_{getpass.getuser()}" / "cache/repos/v1"
        repository_cache = os.environ.get("NEXUS_TG_REPOSITORY_CACHE", str(prior_downloads if prior_downloads.is_dir() else cache_root / "repository-cache"))
        xcode = os.environ.get("NEXUS_TG_XCODE_VERSION")
        if not xcode:
            xcode = output(["xcodebuild", "-version"]).splitlines()[0].split()[1]
        command = [config["bazel"], "--host_jvm_args=-Xmx2048m", f"--output_user_root={output_root}", "build", "//Telegram:Telegram",
            "-c", "dbg", "--ios_multi_cpus=sim_arm64", "--watchos_cpus=arm64_32",
            f"--xcode_version={xcode}", "--//Telegram:disableProvisioningProfiles",
            "--//Telegram:disableExtensions", "--define=buildNumber=10000",
            "--define=apple.experimental.tree_artifact_outputs=1", "--@build_bazel_rules_swift//swift:copt=-DDEBUG",
            # Generated upstream modules use -suppress-warnings, which conflicts
            # with Swift's per-group -Wwarning override. Keep regular diagnostics
            # visible while allowing the older client to target the iOS 17 floor.
            "--@build_bazel_rules_swift//swift:copt=-no-warnings-as-errors",
            # Upstream Objective-C uses APIs deprecated at our iOS 17 floor.
            # Keep these warnings visible without weakening other -Werror checks.
            "--copt=-Wno-error=deprecated-declarations",
            "--jobs=4", "--local_resources=cpu=4", "--local_resources=memory=8192",
            "--worker_max_instances=SwiftCompile=2", f"--disk_cache={disk_cache}",
            f"--repository_cache={repository_cache}"]
        if args.dry_run:
            import shlex
            print(shlex.join(command))
            return
        run([sys.executable, INTEGRATION / "scripts/prepare_rust_feed.py", "--platform", "simulator"], cwd=ROOT)
        print("Building actual Telegram sources with the Nexus bridge (Debug simulator).")
        log_path = LOCAL / "build.log"
        with log_path.open("w") as log:
            log_path.chmod(0o600)
            try:
                run(command, cwd=TELEGRAM, stdout=log, stderr=subprocess.STDOUT)
            except subprocess.CalledProcessError as error:
                raise ValueError(f"Bazel failed; inspect the local log: {log_path}") from error
        source = TELEGRAM / "bazel-bin/Telegram/Telegram.app"
        if not source.is_dir():
            raise ValueError("Bazel succeeded without the expected Telegram.app tree artifact.")
        app = LOCAL / "Nexus.app"
        if app.exists():
            shutil.rmtree(app)
        run(["ditto", source, app])
        # Bazel outputs are immutable. Only the copied install artifact becomes
        # writable, and its original app-group/keychain entitlements are retained.
        run(["chmod", "-R", "u+w", app])
        run(["codesign", "--force", "--deep", "--sign", "-", "--timestamp=none",
             "--preserve-metadata=entitlements,requirements,flags", app], stdout=subprocess.DEVNULL)
        verify_app(app, config["bundle_id"])
        print(f"Built: {app}")


def verify_app(app, bundle):
    with (app / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info.get("CFBundleIdentifier") != require_bundle(bundle):
        raise ValueError("Build artifact bundle does not match the isolated preview configuration.")
    if info.get("CFBundleDisplayName") != "Nexus" or info.get("CFBundleName") != "Nexus":
        raise ValueError("Build artifact is not branded Nexus.")
    for key, value in info.items():
        if key.endswith("UsageDescription") and isinstance(value, str) and "telegram" in value.lower():
            raise ValueError(f"Permission prompt still uses the upstream brand: {key}")
    if "iPhoneSimulator" not in info.get("CFBundleSupportedPlatforms", []):
        raise ValueError("This command only installs simulator artifacts.")
    schemes = [scheme for entry in info.get("CFBundleURLTypes", []) for scheme in entry.get("CFBundleURLSchemes", [])]
    if len(schemes) != 1 or not schemes[0].startswith("nexus-telegram-"):
        raise ValueError("Preview artifact must register only its isolated Nexus URL scheme.")
    run(["codesign", "--verify", "--deep", "--strict", app], stdout=subprocess.DEVNULL)


def launch(args):
    if not args.skip_build:
        build(args)
    config = prepared()
    app = LOCAL / "Nexus.app"
    verify_app(app, config["bundle_id"])
    devices = json.loads(output(["xcrun", "simctl", "list", "devices", "available", "--json"]))["devices"]
    available = [device for group in devices.values() for device in group if device.get("isAvailable")]
    matches = [device for device in available if device["udid"] == args.device] if args.device else [device for device in available if device["name"] == "iPhone 17 Pro"]
    if not matches:
        raise ValueError("No matching available simulator. Pass --device UDID explicitly.")
    device = sorted(matches, key=lambda item: item["state"] != "Booted")[0]
    if device["state"] != "Booted":
        run(["xcrun", "simctl", "boot", device["udid"]])
    run(["xcrun", "simctl", "bootstatus", device["udid"], "-b"])
    run(["xcrun", "simctl", "install", device["udid"], app])
    command = ["xcrun", "simctl", "launch", "--terminate-running-process", device["udid"], config["bundle_id"]]
    if args.auth:
        command.append("--nexus-auth")
    else:
        # Explicitly retain compatibility with older preview binaries as well;
        # the current Debug simulator app also defaults to local mode on its own.
        command.append("--local-demo")
    run(command)
    if args.screenshot:
        run(["xcrun", "simctl", "io", device["udid"], "screenshot", Path(args.screenshot).expanduser()])
    print(f"Launched Nexus on {device['name']} ({device['udid']}).")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    setup = commands.add_parser("bootstrap", help="Apply source patches and generate ignored simulator configuration.")
    setup.add_argument("--bazel-from", help="Existing pinned Bazel binary or containing directory; checksum is verified.")
    setup.add_argument("--skip-submodules", action="store_true")
    setup.add_argument("--skip-patches", action="store_true", help="Only during an active integration checkout with unexported source edits.")
    compile_parser = commands.add_parser("build", help="Build Debug for the Apple Silicon simulator using Bazel.")
    compile_parser.add_argument("--dry-run", action="store_true")
    start = commands.add_parser("run", help="Build, install and launch in an available simulator.")
    start.add_argument("--skip-build", action="store_true")
    start.add_argument("--device", help="Simulator UDID; otherwise an available iPhone 17 Pro is chosen.")
    mode = start.add_mutually_exclusive_group()
    mode.add_argument("--demo", action="store_true", help="Compatibility alias for the default isolated local mode.")
    mode.add_argument("--auth", action="store_true", help="Internal opt-in to the preserved Nexus authentication flow; requires its real backend.")
    start.add_argument("--screenshot", help="Optional output PNG path after launch.")
    start.set_defaults(dry_run=False)
    args = parser.parse_args()
    try:
        {"bootstrap": bootstrap, "build": build, "run": launch}[args.command](args)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Error: {error}\n")


if __name__ == "__main__":
    main()
