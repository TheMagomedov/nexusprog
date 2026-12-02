"""Build only the production Swift modules/routes used by the standalone Simulator host."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import hashlib
import os
import plistlib
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUNDLE = "com.nexus.qa.feedpages.p27"
HOST = "FeedPagesQA"
TEMPLATE = "NexusDiscussionGeometryProbe"
SCHEME = "FeedPagesUITests"


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def logged(cmd, log, **kwargs):
    with log.open("w") as stream:
        subprocess.run(cmd, stdout=stream, stderr=subprocess.STDOUT, check=True, **kwargs)


def build_host(out, rust):
    modules = out / "modules"
    modules.mkdir(exist_ok=True)
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    sdk_version = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True).strip()
    flags = ["xcrun", "--sdk", "iphonesimulator", "swiftc", "-swift-version", "6", "-target", "arm64-apple-ios17.0-simulator",
             "-sdk", sdk, "-module-cache-path", out / "module-cache", "-I", modules, "-I", ROOT / "nexus-migration/swift-bridge/include",
             "-parse-as-library", "-whole-module-optimization", "-Onone", "-enable-testing", "-D", "SWIFT_PACKAGE"]
    if rust is None:
        env = dict(os.environ, IPHONEOS_DEPLOYMENT_TARGET="17.0", CARGO_TARGET_DIR=str(out / "rust"), SDKROOT=sdk)
        logged(["cargo", "build", "--locked", "--offline", "--release", "--manifest-path", ROOT / "nexus-core-ffi/Cargo.toml",
                "--target", "aarch64-apple-ios-sim"], out / "rust.log", env=env)
        rust = out / "rust/aarch64-apple-ios-sim/release/libnexus_core_ffi.a"
    subprocess.run(["lipo", rust, "-verify_arch", "arm64"], check=True)

    def build(module):
        source = ROOT / "nexus-chat-swift/Sources" / module
        files = sorted(source.rglob("*.swift")) if module != "NexusAppFeature" else sorted(source.glob("ServerFeed*.swift"))
        if not files:
            raise ValueError(f"Missing sources for {module}")
        extra = ["-D", "NEXUS_RUST_FEED"] if module == "NexusFeed" else []
        logged(flags + ["-module-name", module, "-emit-module", "-emit-module-path", modules / (module + ".swiftmodule"),
                        "-emit-object", "-o", modules / (module + ".o"), *extra, *files], out / (module + ".log"))
        print(module, len(files), flush=True)

    for level in [["NexusCore"], ["NexusDomain"], ["NexusSecurity"], ["NexusNetworking"], ["NexusDesignSystem", "NexusPersistence"],
                  ["NexusFeed", "NexusMessaging", "NexusChatList"], ["NexusAppFeature"]]:
        with ThreadPoolExecutor(max_workers=2) as pool:
            list(pool.map(build, level))
    app = out / (HOST + ".app")
    app.mkdir(exist_ok=True)
    flags[flags.index("arm64-apple-ios17.0-simulator")] = f"arm64-apple-ios{sdk_version}-simulator"
    logged(flags + ["-module-name", HOST, HERE / "Host.swift", "-o", app / HOST, *sorted(modules.glob("*.o")),
                    rust, "-lsqlite3", "-framework", "Security", "-framework", "SystemConfiguration"], out / "host.log")
    info = dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable=HOST, CFBundleName=HOST, CFBundleVersion="1",
                CFBundleShortVersionString="1.0", CFBundlePackageType="APPL", CFBundleInfoDictionaryVersion="6.0",
                MinimumOSVersion=sdk_version, CFBundleSupportedPlatforms=["iPhoneSimulator"], UIDeviceFamily=[1, 2],
                LSRequiresIPhoneOS=True, UILaunchScreen={}, UISupportedInterfaceOrientations=["UIInterfaceOrientationPortrait"],
                NSAppTransportSecurity={"NSAllowsLocalNetworking": True})
    (app / "Info.plist").write_bytes(plistlib.dumps(info))
    subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", app], check=True)
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    return app, rust


def make_test_project(out):
    template = ROOT / "nexus-migration/visual-probe" / (TEMPLATE + ".xcodeproj")
    proj = out / (SCHEME + ".xcodeproj")
    schemes = proj / "xcshareddata/xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    body = (template / "project.pbxproj").read_text().replace(TEMPLATE, SCHEME)
    (proj / "project.pbxproj").write_text(body.replace("com.nexuscorp.chat.telegram-preview.geometryprobe", BUNDLE + ".uitests"))
    (schemes / (SCHEME + ".xcscheme")).write_text((template / "xcshareddata/xcschemes" / (TEMPLATE + ".xcscheme")).read_text().replace(TEMPLATE, SCHEME))
    src = out / "UITests"
    src.mkdir(exist_ok=True)
    (src / (SCHEME + ".swift")).write_bytes((HERE / "UITests.swift").read_bytes())
    return proj
