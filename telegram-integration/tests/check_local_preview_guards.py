#!/usr/bin/env python3
"""Check native offline-preview boundaries without building or launching the app.

Compiles the actual source predicates in a Foundation-only Swift harness. Only
targetEnvironment(simulator) is substituted with a harness compilation flag so
the simulator/device matrix can run on the host. Also checks the selected source
branches for APIs that must not start in a distribution preview. This does not
replace a signed-device build or runtime verification.
"""
from __future__ import annotations

import argparse
import ast
from pathlib import Path
import re
import subprocess
import tempfile


FILES = {
    "bridge": "NexusBridge/Sources/NexusBridgeRuntime.swift",
    "network": "submodules/TelegramCore/Sources/Network/Network.swift",
    "premium": "submodules/PremiumUI/Sources/PremiumIntroScreen.swift",
    "chats": "submodules/ChatListUI/Sources/ChatListController.swift",
    "settings": "submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift",
    "capabilities": "submodules/AccountContext/Sources/AccountContext.swift",
    "account_data": "submodules/TelegramCore/Sources/TelegramEngine/AccountData/TelegramEngineAccountData.swift",
    "purchases": "submodules/TelegramUI/Sources/AccountContext.swift",
    "app": "submodules/TelegramUI/Sources/AppDelegate.swift",
    "contacts": "submodules/TelegramUI/Sources/ApplicationContext.swift",
    "forward": "submodules/TelegramUI/Sources/NexusFeedLocalForward.swift",
    "fixture": "submodules/TelegramUI/Sources/SharedAccountContext.swift",
    "root": "submodules/TelegramUI/Sources/TelegramRootController.swift",
}
GATE = "#if NEXUS_LOCAL_PREVIEW || (DEBUG && targetEnvironment(simulator))"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def body(source: str, marker: str) -> str:
    """Balanced extraction for the small predicates used by this test."""
    start = source.index("{", source.index(marker)) + 1
    depth = 1
    for index in range(start, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index]
    raise AssertionError(f"Unclosed body: {marker}")


def conditional(source: str, marker: str) -> str:
    """Extract the compilation block immediately preceding a marker."""
    start = source.rfind("#if ", 0, source.index(marker))
    require(start >= 0, f"No compile guard before {marker}")
    depth = 0
    lines = []
    for line in source[start:].splitlines():
        lines.append(line)
        text = line.strip()
        if text.startswith("#if "):
            depth += 1
        elif text == "#endif":
            depth -= 1
            if depth == 0:
                return "\n".join(lines)
    raise AssertionError(f"Unclosed compilation block: {marker}")


def condition_value(expression: str, *, preview: bool, debug: bool, simulator: bool) -> bool:
    values = {"NEXUS_LOCAL_PREVIEW": preview, "DEBUG": debug, "SWIFT_PACKAGE": False, "true": True, "false": False}
    expression = expression.replace("targetEnvironment(simulator)", str(simulator))
    # Include optional AppCenter in the audit; its absence must not be the guard.
    expression = expression.replace("canImport(AppCenter)", "True")
    expression = expression.replace("os(iOS)", "True")
    for name, value in values.items():
        expression = re.sub(r"\b" + name + r"\b", str(value), expression)
    expression = expression.replace("&&", " and ").replace("||", " or ").replace("!", " not ").strip()
    parsed = ast.parse(expression, mode="eval")
    allowed = (ast.Expression, ast.BoolOp, ast.UnaryOp, ast.Constant, ast.And, ast.Or, ast.Not)
    require(all(isinstance(node, allowed) for node in ast.walk(parsed)), f"Unexpected source condition: {expression}")
    return bool(eval(compile(parsed, "<source-condition>", "eval"), {"__builtins__": {}}, {}))


def selected_source(source: str, **flags: bool) -> str:
    """Small fail-closed projection of Swift #if/#elseif/#else source branches."""
    stack: list[list[bool]] = []
    active = True
    result = []
    for line in source.splitlines():
        text = line.strip()
        if text.startswith("#if "):
            branch = condition_value(text[4:], **flags)
            stack.append([active, branch])
            active = active and branch
        elif text.startswith("#elseif "):
            parent, seen = stack[-1]
            branch = condition_value(text[8:], **flags)
            active = parent and not seen and branch
            stack[-1][1] = seen or branch
        elif text == "#else":
            parent, seen = stack[-1]
            active = parent and not seen
            stack[-1][1] = True
        elif text == "#endif":
            active = stack.pop()[0]
        elif active:
            result.append(line)
    require(not stack, "Unbalanced compilation guards")
    return "\n".join(result)


def check_source(s: dict[str, str]) -> None:
    preview = {key: selected_source(value, preview=True, debug=False, simulator=False) for key, value in s.items()}
    ordinary = {key: selected_source(value, preview=False, debug=False, simulator=False) for key, value in s.items()}
    for api in ("containerURL(forSecurityApplicationGroupIdentifier:", "sharedContainerIdentifier =", "PKPushRegistry(queue:", "registerForRemoteNotifications()", "unregisterForRemoteNotifications()", "AppCenter.start("):
        require(api not in preview["app"], f"Preview still contains active {api}")
        require(api in ordinary["app"], f"Ordinary release lost {api}")
    require(body(preview["bridge"], "private func startRealAuthenticationIfNeeded()") .strip() == "return", "Preview can initialize live auth")
    require("LiveAPIClient(" in ordinary["bridge"], "Live release authentication was removed")
    require(body(preview["app"], "func uploadInBackround(").strip() == "return .single(nil)", "Preview background upload API is active")
    require(not body(preview["app"], "private func maybeCheckForUpdates()").strip(), "Preview updater is active")
    register = preview["app"].split("private func registerForNotifications(replyString:", 1)[1].split("@available(iOS 10.0, *)", 1)[0]
    require("completion(false)" in register and "getNotificationSettings" not in register, "Preview requests notification authorization")
    require("let isNexusFixture = true" in preview["purchases"], "Preview StoreKit init is not disabled for all accounts")
    require(re.search(r"if isNexusFixture\s*\{\s*//[^\n]*\n\s*//[^\n]*\n\s*self.inAppPurchaseManager = nil", preview["purchases"]) is not None, "StoreKit nil branch changed")
    require('let maybeAppGroupUrl = nexusLocalPreviewContainerURL()' in preview["app"], "Preview does not select own container")
    for key in ("app", "bridge"):
        require('.appendingPathComponent("nexus-testflight-preview-v1", isDirectory: true)' in preview[key], f"{key} storage escaped preview namespace")
        require('values.isExcludedFromBackup = true' in preview[key], f"{key} preview storage backup exclusion missing")
    require('let legacyComponentsDocumentsPath = rootPath + "/legacy"' in preview["app"], "Legacy UI storage not isolated")
    require('if !isUITest && !isLocalPreview {\n            performAppGroupUpgrades' in s["app"], "Preview can import live legacy data")
    require('rootPathForBasePath(appGroupUrl.path + "/nexus-telegram-local-preview")' in s["app"], "Existing simulator preview path changed")
    require('directoryURL: root.appendingPathComponent("feed", isDirectory: true)' in s["bridge"], "Feed store does not use scoped root")
    require('accountID: "nexus-bridge-local-preview"' in s["bridge"], "Feed fixture identity changed")
    network = s["network"]
    require(re.search(r"isContextNetworkAccessAllowed:.*?if isLocalOfflinePreview\s*\{\s*return .single\(false\)", network, re.S) is not None, "Network helper can enable preview connections")
    require('|> map { isLocalOfflinePreview ? false : $0 }' in network, "Main transport is not forced off")
    require(re.search(r"shouldKeepConnectionDisposable.*?if value.*?mtProto.resume\(\).*?else.*?mtProto.pause\(\)", network, re.S) is not None, "Main transport no longer pauses on false")
    require(re.search(r"let shouldKeepWorkerConnection:.*?if isLocalOfflinePreview\s*\{\s*return false", network, re.S) is not None, "Worker transports can connect")
    for debug in (False, True):
        for simulator in (False, True):
            normal_build = selected_source(s["fixture"], preview=False, debug=debug, simulator=simulator)
            for marker in ("private var usesNexusLocalFixture:", "let fixtureMedia = nexusLocalPreviewMedia(",
                           "AuthorizedAccountState(isTestingEnvironment: true"):
                require(marker in preview["fixture"], f"Preview lost its fixture branch: {marker}")
                require((marker in normal_build) == (debug and simulator),
                        f"Unexpected fixture visibility for debug={debug}, simulator={simulator}: {marker}")
    require('if usesNexusLocalFixture, account.testingEnvironment, account.peerId == fixtureAccountId' in s["fixture"], "Fixture updates escaped account identity guard")
    require('AuthorizedAccountState(isTestingEnvironment: true' in s["fixture"], "Seed account is not a test identity")
    require('на этом симуляторе' not in s["fixture"], "Device fixture still describes a simulator")
    require("enqueueMessages" not in s["forward"] and 'transaction.addMessages(' in s["forward"], "Forward must remain local Postbox insertion")


def harness(s: dict[str, str]) -> str:
    core = """import Foundation
    struct PeerId: Equatable {
        struct Id: Equatable {
            let value: Int64
            static func _internalFromInt64Value(_ value: Int64) -> Id { Id(value: value) }
        }
        let namespace: Int32
        let id: Id
    }
    enum EnginePeer { typealias Id = PeerId }
    enum Namespaces { enum Peer { static let CloudUser: Int32 = 0 } }
    struct Account { let testingEnvironment: Bool; let peerId: PeerId }
    enum NexusBridgeMode: Equatable { case live, localPreview }
    enum NexusBridgeConfigurationError: Error { case localPreviewUnavailable, alreadyConfigured }
    final class NexusBridgeRuntime {
        static let shared = NexusBridgeRuntime()
        var feedShareSessionID = UUID()
        var mode: NexusBridgeMode? = .localPreview
    }
    struct Context { let account: Account }
    """
    core += conditional(s["bridge"], '#error("NEXUS_LOCAL_PREVIEW') + "\n"
    for key, marker, name in (
        ("network", "private var isLocalOfflinePreview:", "networkOff"),
        ("premium", "private var isNexusLocalPremiumPreview:", "premiumLocal"),
    ):
        core += f"func {name}() -> Bool {{\n{body(s[key], marker)}\n}}\n"
    core += "func chatTitle() -> String? {\n" + body(s["chats"], "private var nexusLocalPreviewTitle:") + "\n}\n"
    core += "func fixtureEnabled() -> Bool {\n" + GATE + "\n" + body(s["fixture"], "private var usesNexusLocalFixture:") + "\n#else\nreturn false\n#endif\n}\n"
    for variable in ("useNexusLocalShell", "isLocalPreview"):
        core += f"func {variable}Value() -> Bool {{\n{conditional(s['app'], 'let ' + variable + ' =')}\nreturn {variable}\n}}\n"
    for key, name in (("capabilities", "CapabilityContext"), ("account_data", "AccountDataContext")):
        core += f"struct {name} {{ let account: Account\nvar isNexusLocalPreview: Bool {{\n{body(s[key], 'var isNexusLocalPreview:')}\n}}\n}}\n"
    core += "struct Root { let context: Context\nfunc canShare(_ sessionID: UUID) -> Bool {\n" + body(s["root"], "private func isCurrentNexusFeedShare(") + "\n}\n}\n"
    core += "func purchasesOff(_ account: Account) -> Bool {\n" + conditional(s["purchases"], "let isNexusFixture =") + "\nreturn isNexusFixture\n}\n"
    contact_prefix = s["contacts"].split(GATE, 1)[1].split("if isNexusFixture {", 1)[0]
    core += "struct ContactContext { let context: Context\nfunc isLocal() -> Bool {\n" + GATE + contact_prefix + "return isNexusFixture\n#else\nreturn false\n#endif\n}\n}\n"
    settings_prefix = s["settings"].split(GATE, 1)[1].split("if usesNexusLocalMode {", 1)[0]
    core += "func filtersLiveRoutes() -> Bool {\n" + GATE + settings_prefix + "return usesNexusLocalMode\n#else\nreturn false\n#endif\n}\n"
    forward_prefix = s["forward"].split(GATE, 1)[1].split("let mediaBox =", 1)[0].replace("return .single(false)", "return false")
    core += "func canForward(_ account: Account, _ note: String) -> Bool {\n" + GATE + forward_prefix + "return true\n#else\nreturn false\n#endif\n}\n"
    validation = s["bridge"].split("public func configure(mode:", 1)[1].split("{", 1)[1].split("credentialAccessGroup = keychainAccessGroup", 1)[0]
    core += "struct Bridge { var mode: NexusBridgeMode? = nil; var credentialAccessGroup: String? = nil\nfunc configure(mode: NexusBridgeMode, keychainAccessGroup: String? = nil) throws {\n" + validation + "\n}\n}\n"
    core += r'''
    let expectedLocal = ProcessInfo.processInfo.environment["EXPECTED_LOCAL"] == "1"
    let distribution = ProcessInfo.processInfo.environment["EXPECTED_DISTRIBUTION"] == "1"
    func check(_ actual: Bool, _ expected: Bool, _ name: String) {
        precondition(actual == expected, "Failed source predicate: \(name)")
    }
    for (name, actual) in [("network", networkOff()), ("premium", premiumLocal()),
                           ("shell", useNexusLocalShellValue()), ("storage", isLocalPreviewValue()),
                           ("fixture", fixtureEnabled()), ("settings", filtersLiveRoutes()),
                           ("chat title", chatTitle() != nil)] {
        check(actual, expectedLocal, name)
    }
    for testing in [false, true] {
        for id: Int64 in [90000001, 90000002] {
            for namespace: Int32 in [0, 1] {
                let account = Account(testingEnvironment: testing, peerId: PeerId(namespace: namespace, id: ._internalFromInt64Value(id)))
                let eligible = expectedLocal && testing && id == 90000001 && namespace == 0
                check(CapabilityContext(account: account).isNexusLocalPreview, eligible, "account capabilities")
                check(AccountDataContext(account: account).isNexusLocalPreview, eligible, "account data")
                check(purchasesOff(account), distribution || eligible, "StoreKit suppression")
                check(ContactContext(context: Context(account: account)).isLocal(), eligible, "contacts")
                check(canForward(account, "reviewed note"), eligible, "local forwarding")
                check(canForward(account, String(repeating: "a", count: 4097)), false, "forward note bound")
                let root = Root(context: Context(account: account))
                check(root.canShare(NexusBridgeRuntime.shared.feedShareSessionID), eligible, "current share")
                check(root.canShare(UUID()), false, "stale share")
                NexusBridgeRuntime.shared.mode = .live
                check(root.canShare(NexusBridgeRuntime.shared.feedShareSessionID), false, "live share")
                NexusBridgeRuntime.shared.mode = .localPreview
            }
        }
    }
    for mode: NexusBridgeMode in [.live, .localPreview] {
        let allowed = mode == .localPreview ? expectedLocal : !distribution
        var succeeded = false
        do { try Bridge().configure(mode: mode); succeeded = true } catch {}
        check(succeeded, allowed, "bridge mode")
    }
    print("PASS extracted source predicates")
    '''
    return core.replace("targetEnvironment(simulator)", "TEST_SIMULATOR")


def check_shared_fixtures(native_root: Path, directory: Path) -> None:
    """Compile the real shared model/fixture files, not a fixture declaration stub."""
    shared = native_root.parent / "nexus-chat-swift" / "Sources"
    feed = shared / "NexusFeed"
    sources = [feed / name for name in ("FeedModels.swift", "FeedCoreModels.swift", "FeedFixtures.swift")]
    caller = directory / "fixture-main.swift"
    caller.write_text("""import Foundation
@main struct FixtureCheck {
    static func main() {
        let posts = FeedFixtures.posts(now: Date(timeIntervalSince1970: 1_700_000_000))
        precondition(posts.count == 24 && posts.allSatisfy { $0.isIllustrative })
        precondition(Set(posts.map { $0.id }).count == posts.count)
    }
}
""")
    for flags in ([], ["-D", "DEBUG"], ["-D", "NEXUS_LOCAL_PREVIEW"]):
        binary = directory / "fixtures"
        result = subprocess.run(["xcrun", "swiftc", *map(str, sources), str(caller), *flags, "-o", str(binary)], capture_output=True, text=True)
        if flags:
            require(result.returncode == 0, f"Shared fixtures unavailable ({flags}):\n{result.stderr}")
            run = subprocess.run([str(binary)], capture_output=True, text=True)
            require(run.returncode == 0, f"Invalid shared fixtures:\n{run.stderr}")
        else:
            require(result.returncode != 0 and "cannot find 'FeedFixtures' in scope" in result.stderr, "Ordinary release exposes fixtures or failed for an unrelated reason")
    auth = (shared / "NexusAuth" / "AuthStore.swift").read_text()
    require("activateDevelopmentPreview" not in selected_source(auth, preview=True, debug=False, simulator=False), "Distribution preview exposes AuthStore auth bypass")
    print("PASS: real shared fixtures in DEBUG/explicit preview; ordinary Release excludes fixtures and preview excludes AuthStore bypass")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native-root", type=Path, default=Path(__file__).resolve().parents[2] / "telegram-ios")
    args = parser.parse_args()
    s = {key: (args.native_root / path).read_text() for key, path in FILES.items()}
    check_source(s)
    import os
    with tempfile.TemporaryDirectory(prefix="nexus-preview-guards-") as directory:
        check_shared_fixtures(args.native_root, Path(directory))
        swift = Path(directory) / "main.swift"
        swift.write_text(harness(s))
        runs = 0
        for preview in (False, True):
            for debug in (False, True):
                for simulator in (False, True):
                    flags = [flag for flag, enabled in (("NEXUS_LOCAL_PREVIEW", preview), ("DEBUG", debug), ("TEST_SIMULATOR", simulator)) if enabled]
                    binary = Path(directory) / "check"
                    command = ["xcrun", "swiftc", str(swift), "-o", str(binary)]
                    for flag in flags:
                        command += ["-D", flag]
                    result = subprocess.run(command, capture_output=True, text=True)
                    if preview and debug:
                        require(result.returncode != 0 and "must not enable DEBUG" in result.stderr, "Preview+DEBUG did not fail compilation")
                        continue
                    require(result.returncode == 0, f"Harness compile failed ({flags}):\n{result.stderr}")
                    for auth in (False, True):
                        environment = dict(os.environ, EXPECTED_LOCAL=str(int(preview or (debug and simulator and not auth))), EXPECTED_DISTRIBUTION=str(int(preview)))
                        run = subprocess.run([str(binary)] + (["--nexus-auth"] if auth else []), env=environment, capture_output=True, text=True)
                        require(run.returncode == 0, f"Guard matrix failed ({flags}, auth={auth}):\n{run.stderr}")
                        runs += 1
        print(f"PASS: {len(FILES)} source files, {runs} compiled predicate runs, 2 rejected DEBUG-preview combinations; offline services and isolated storage checks")


if __name__ == "__main__":
    main()
