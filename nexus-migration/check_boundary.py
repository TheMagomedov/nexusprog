#!/usr/bin/env python3
"""Enforce the independent Rust boundary and exact P17 accessibility and November 9 E2EE security scopes (Python 3.11+).

This does not qualify app behaviour, licensing, cryptography or a release.
The native source-replay workflow separately checks the canonical Telegram
patches. Expected modifications inside the pinned native checkout are allowed;
its gitlink and all existing parent-tracked files remain protected.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tomllib

CHECKPOINT = "d99a1e7282567de49d2fc83d2119232684ead876"
CHECKPOINT_TREE = "4005d895aeb4db0249ab670fd6d229ee7112b7a8"
NATIVE_PIN = "6ad963e5b62d354da79040f388ae2b9132fb17b8"
BASELINE_SHA256 = "e065c94533764b13a0890fdef989b59d400bc65f3806d8a44e8e71be6ff215ac"
DEPENDENCIES_SHA256 = "75bebbdea07676da79c9c012504b4780c30236ebb3a307fdcec1de5fab0622fa"
PHASE4_DEPENDENCIES_SHA256 = "61024a2029a017aa83c201d5ce6372cb47297e3fee9a941bcc81a15aff4e20e5"
REGISTRY = "registry+https://github.com/rust-lang/crates.io-index"
BASELINE_ALLOWED_PREFIXES = ("nexus-core/", "nexus-migration/")
BASELINE_ALLOWED_FILES = (".github/workflows/independent-rust-core-ci.yml",)
ALLOWED_PREFIXES = BASELINE_ALLOWED_PREFIXES + ("nexus-core-ffi/",)
ALLOWED_FILES = BASELINE_ALLOWED_FILES
REVIEWED_DOCUMENTS = ("README.md", "PROJECT_MANIFEST.md")
# Additive Nexus server-auth effect codec. It uses the existing C entry point,
# approved dependencies and the same no-network/no-filesystem FFI rules. This
# does not activate the server in the native app or alter a historical approval.
SERVER_FFI_MODULES = ["src/server_auth.rs", "src/server_durable_auth.rs", "src/server_auth_storage.rs"]
PHASE3_SHA256 = "df9a9262e4529e933b3b21c7681ad325443f987796de843f06301c00b4ecbbf9"
PHASE4_SHA256 = "bf891a6d805f2454c30c6ad05a2fbfbc61232571d72800234852cf92aa59a1de"
PHASE5_PARENT = "c6b247733b1810635bb1e800b8b0eae71b50bdbd"
PHASE5_PARENT_TREE = "78b01e7aa54f4fbae81ea2be71e44221ce078b2a"
PHASE5_SHA256 = "4d0455a23d7f741f61d6e44b18011d8489a0904a852d15d7b19d9d5676c788f6"
PHASE6_PARENT = "29e7d76e574dbffcdb1a3551d4aeee527cd1610b"
PHASE6_PARENT_TREE = "263869f236d749f362308c2cf2bc25b58e7b2884"
PHASE6_SHA256 = "ecc902606bff8d13d1ea8fb597839a4f3898f52cca7c5a80b35c93b252eba05a"
PHASE6_FILES = {".gitattributes", "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
                ".github/workflows/native-source-ci.yml"}
PHASE6_NATIVE_FILES = {"submodules/Postbox/Sources/Postbox.swift",
                       "submodules/Postbox/Sources/NexusMessagingSnapshot.swift",
                       "submodules/TelegramUI/Sources/NexusMessagingExporter.swift",
                       "submodules/TelegramUI/Sources/SharedAccountContext.swift"}

PHASE7_PARENT = "2346bf1164fe62cfbe930d8074df3330e6c87578"
PHASE7_PARENT_TREE = "4083a62c4408ca1551287853332a7ba961112c33"
PHASE7_SHA256 = "1612f53597f1a6214f7aaad9d9a8921eba730ec4c6840ec25ae0c4b2c1366d06"
PHASE7_FILES = {"telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
                ".github/workflows/native-source-ci.yml"}
PHASE7_NATIVE_FILES = {"submodules/Postbox/Sources/Postbox.swift",
                       "submodules/Postbox/Sources/NexusDraftJournal.swift",
                       "submodules/TelegramUI/Sources/SharedAccountContext.swift",
                       "submodules/TelegramUI/Sources/NexusLiveDraftMirror.swift",
                       "submodules/TelegramUI/Sources/NexusLiveDraftTransport.swift",
                       "submodules/TelegramUI/BUILD"}
PHASE7_FFI_MODULES = ["src/native_journal.rs"]
PHASE7_AUTHORITY = "native-authoritative-with-durable-rust-draft-mirror"

PHASE8_PARENT = "0608bcc40a53b832ed41e48017f3f7e04dee2f4e"
PHASE8_PARENT_TREE = "6c95198a6967425ccbc2abd5a0ba07d84df3afde"
PHASE8_SHA256 = "90f4e7da5c650d32d4dca9d93b7438825d77ed404d56212cc2b510ced01f0ab1"
PHASE8_FILES = {"telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
                ".github/workflows/native-source-ci.yml"}
PHASE8_NATIVE_FILES = {"submodules/Postbox/Sources/Postbox.swift",
                       "submodules/Postbox/Sources/PeerChatInterfaceStateTable.swift",
                       "submodules/Postbox/Sources/PeerChatThreadInterfaceStateTable.swift",
                       "submodules/Postbox/Sources/PreferencesTable.swift",
                       "submodules/Postbox/Sources/PreferencesView.swift",
                       "submodules/Postbox/Sources/ViewTracker.swift",
                       "submodules/Postbox/Sources/NexusDraftAuthority.swift",
                       "submodules/TelegramUI/Sources/NexusLiveDraftMirror.swift",
                       "submodules/TelegramUI/Sources/NexusLiveDraftTransport.swift",
                       "submodules/TelegramUI/Sources/SharedAccountContext.swift"}
PHASE8_FFI_MODULES = []
PHASE8_AUTHORITY = "rust-committed-draft-reads-with-native-transactional-ingress"


PHASE9_PARENT = "9b1b1ba3d57f2aff9d3bb0e65915c40317919246"
PHASE9_PARENT_TREE = "9cc576e08049a8c53a955294d15a4321e979072b"
PHASE9_SHA256 = "7e7d88d4ede5a8288748dd539f31008a43ba0b31237fba27cc9d6a7e4f872476"
PHASE9_FILES = {".gitignore", "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
                ".github/workflows/native-source-ci.yml"}
PHASE9_NATIVE_FILES = {"submodules/Postbox/Sources/Postbox.swift",
                       "submodules/Postbox/Sources/SqliteValueBox.swift",
                       "submodules/Postbox/Sources/NexusDraftJournal.swift",
                       "submodules/Postbox/Sources/NexusHistoryJournal.swift",
                       "submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift",
                       "submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift",
                       "submodules/TelegramUI/Sources/SharedAccountContext.swift"}
PHASE9_FFI_MODULES = ["src/native_history.rs"]
PHASE9_AUTHORITY = "native-history-outbox-with-durable-rust-mirror"


PHASE10_PARENT = "39409bbc4d04c991e3d32dbc05bc663d2e53c873"
PHASE10_PARENT_TREE = "047761dceb58a7119df19d0def6d2b75e773496d"
PHASE10_SHA256 = "7d583e1e9ba72ccff4e859aea1ada649f471da8f4cf4e9d90b4e69abdb124c24"
PHASE10_FILES = {'telegram-integration/patches/0001-nexus-telegram-source-integration.patch', 'README.md', '.github/workflows/native-source-ci.yml'}
PHASE10_NATIVE_FILES = {'submodules/Postbox/Sources/Postbox.swift', 'submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift', 'submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift', 'submodules/TelegramUI/Sources/SharedAccountContext.swift', 'submodules/Postbox/Sources/NexusHistoryJournal.swift', 'submodules/Postbox/Sources/ViewTracker.swift', 'submodules/Postbox/Sources/NexusHistoryAuthority.swift'}
PHASE10_FFI_MODULES = []
PHASE10_AUTHORITY = "rust-committed-history-t4-t7-reads-with-native-ingress-and-sender"


PHASE11_PARENT = "7859da4ca08b72a46af5907a623e0928d3b955f3"
PHASE11_PARENT_TREE = "a6333988be8679e95a087795143894c74769a50f"
PHASE11_SHA256 = "3ccc59472a2501caae054d6a31ecd0a0661774307341451096bc7c000fd90dcd"
PHASE11_FILES = {
    "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
    ".github/workflows/native-source-ci.yml",
    "README.md",
}
PHASE11_NATIVE_FILES = {
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/Postbox/Sources/NexusHistoryJournal.swift",
    "submodules/Postbox/Sources/Postbox.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift",
    "submodules/TelegramUI/Sources/NexusLiveOutboxTransport.swift",
    "submodules/TelegramCore/Sources/Account/Account.swift",
}
PHASE11_FFI_MODULES = ["src/native_outbox.rs"]
PHASE11_AUTHORITY = "rust-committed-unsent-reads-with-durable-command-journal-and-native-ingress-sender"


PHASE12_PARENT = "6be731031c329239e2e420a1b40bb7d6c4597a04"
PHASE12_PARENT_TREE = "18f6267be3de8e5931c2c77a8383ecfcda3fb548"
PHASE12_SHA256 = "21ad0913cbfd5f68afb3284fb71072174b31609c740891055035384f637522e8"
PHASE12_FILES = {
    "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
    ".github/workflows/native-source-ci.yml",
    "README.md",
}
PHASE12_NATIVE_FILES = {
    "submodules/TelegramCore/Sources/Account/Account.swift",
    "submodules/TelegramCore/Sources/State/PendingMessageManager.swift",
    "submodules/Postbox/Sources/Postbox.swift",
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift",
    "submodules/TelegramUI/Sources/NexusLiveOutboxTransport.swift",
}
PHASE12_FFI_MODULES = []
PHASE12_AUTHORITY = "rust-initial-dispatch-grants-with-native-executor-for-preview-account"


PHASE13_PARENT = "ec675e3bbf9f4b5936c9f88d83fb894c5b5c0974"
PHASE13_PARENT_TREE = "2e469cef65ebf6edf8d10cd34cd7bc51e755acc8"
PHASE13_SHA256 = "b3a639c9ec40c7346f7f56adc94daaa85a21be8dcd8cd8f3b005c7eafe6afb33"
PHASE13_FILES = {
    "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
    ".github/workflows/native-source-ci.yml",
    "README.md",
}
PHASE13_NATIVE_FILES = {
    "submodules/TelegramCore/Sources/Account/Account.swift",
    "submodules/LocalMediaResources/Sources/MediaResources.swift",
    "submodules/Postbox/Sources/MediaBox.swift",
    "submodules/Postbox/Sources/MediaResource.swift",
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/Postbox/Sources/NexusProducerCommand.swift",
    "submodules/Postbox/Sources/Postbox.swift",
    "submodules/TelegramCore/Sources/PendingMessages/EnqueueMessage.swift",
    "submodules/TelegramCore/Sources/PendingMessages/NexusProducerCommand.swift",
    "submodules/TelegramCore/Sources/PendingMessages/NexusProducerPreparation.swift",
    "submodules/TelegramCore/Sources/SyncCore/SyncCore_CloudFileMediaResource.swift",
    "submodules/TelegramCore/Sources/TelegramEngine/Messages/DeleteMessagesInteractively.swift",
    "submodules/TelegramCore/Sources/TelegramEngine/Messages/OutgoingMessageWithChatContextResult.swift",
    "submodules/TelegramCore/Sources/TelegramEngine/Messages/TelegramEngineMessages.swift",
    "submodules/TelegramCore/Sources/TelegramEngine/Peers/TelegramEnginePeers.swift",
    "submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift",
    "submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift",
    "submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift",
    "submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift",
    "submodules/TelegramUI/Sources/Chat/UpdateChatPresentationInterfaceState.swift",
    "submodules/TelegramUI/Sources/ChatController.swift",
    "submodules/TelegramUI/Sources/ChatControllerContentData.swift",
    "submodules/TelegramUI/Sources/ChatControllerNode.swift",
    "submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift",
    "submodules/TelegramUI/Sources/NexusComposerDraft.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryMirror.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift",
    "submodules/TelegramUI/Sources/NexusLiveOutboxTransport.swift",
    "submodules/TelegramUI/Sources/NexusLiveProducerTransport.swift",
}
PHASE13_FFI_MODULES = ['src/live_commands.rs']
PHASE13_AUTHORITY = "rust-producer-commands-and-composer-consumption-with-native-projection-executor-for-preview-account"


PHASE14_PARENT = "dfe5176c098acf463f42953c79e573712dcb0234"
PHASE14_PARENT_TREE = "34eb43012f2efa263bbaf3aaaa84a42d5a1d15d3"
PHASE14_SHA256 = "d19fd6b1064db1b0fc4ceb75760f0341969521a190669fba9d911b3883bca1e0"
PHASE14_FILES = {
    "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
    ".github/workflows/native-source-ci.yml",
}
PHASE14_NATIVE_FILES = {"submodules/Postbox/Sources/Postbox.swift"}
PHASE14_FFI_MODULES = []
PHASE14_AUTHORITY = "rust-producer-initialized-queue-preserved-during-native-startup"


PHASE15_PARENT = "b5d6d6c3035380a5b24ed9fb398eeb7f18e04e60"
PHASE15_PARENT_TREE = "68be59f96cbddb8b3cee396fd2f111d84ed0dd28"
PHASE15_SHA256 = "04d085331e5379332b55610b759d6d64664bdf1c602fc36c1d5ca2ffa60b483a"
PHASE15_BASELINE_FILES = {
    "nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift",
    "nexus-chat-swift/Sources/NexusAuth/AuthStore.swift",
}
PHASE15_NEW_FILES = {
    "nexus-chat-swift/Sources/NexusAuth/AuthRepositoryProtocol.swift",
    "nexus-chat-swift/Tests/NexusAuthTests/AuthRepositoryInjectionTests.swift",
}
PHASE15_FILES = PHASE15_BASELINE_FILES | PHASE15_NEW_FILES | {
    "telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
    ".github/workflows/native-source-ci.yml",
}
PHASE15_NATIVE_FILES = {"NexusBridge/source-manifest.json"}
PHASE15_FFI_MODULES = []
PHASE15_AUTHORITY = "existing-auth-repository-with-injectable-presentation-protocol-no-runtime-switch"

PHASE16_PARENT = "27e46ff49e420789c91133af220461a40045bd9e"
PHASE16_PARENT_TREE = "7aa39f42fda2ce72a3fea66791a93ae1e6806e68"
PHASE16_SHA256 = "0859b70b812f2acb41439056a118fe411b215e88c0b822ed033fbdf8d225bc6f"
PHASE16_FILES = {"telegram-integration/patches/0001-nexus-telegram-source-integration.patch",
                 ".github/workflows/native-source-ci.yml"}
PHASE16_NATIVE_FILES = {"submodules/CallListUI/Sources/CallListControllerNode.swift",
                       "submodules/TelegramUI/Sources/ChatController.swift",
                       "submodules/MediaPickerUI/Sources/MediaPickerPhotoToolbarView.swift",
                       "submodules/TelegramUI/Components/GlassBarButtonComponent/Sources/GlassBarButtonComponent.swift"}
PHASE16_FFI_MODULES = []
PHASE16_AUTHORITY = "unchanged-runtime-with-accessible-controls-and-preserved-editor-language"

# Separate security update; it does not rewrite a native phase or open a prefix.
SECURITY_20261109_SHA256 = "dd1b64d019b6c25519c9019758c318787e03555291aa25fb7253da042044bbf2"
SECURITY_20261109_PARENT = "8d79b940c6be2ef6276c63832b19ce679ff06ce3"
SECURITY_20261109_TREE = "8d7414523258e45b51506199c9d7b27317bdc22f"
SECURITY_20261109_FILES = {
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.toml",
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.lock",
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/Info.plist",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/ios-arm64/libnexus_e2ee_core.a",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/ios-arm64_x86_64-simulator/libnexus_e2ee_core_simulator.a",
}


def security_20261109_approval() -> dict:
    path = Path(__file__).resolve().with_name("security-20261109-approval.json")
    require(not path.is_symlink() and sha256(path) == SECURITY_20261109_SHA256,
            "Security approval changed; review exact E2EE sources and artifacts")
    approval = json.loads(path.read_text())
    validate_security_20261109_approval(approval)
    return approval


def validate_security_20261109_approval(approval: dict) -> None:
    require(isinstance(approval, dict), "Invalid security approval object")
    expected_fields = {"schemaVersion", "parentCommit", "parentTree", "previousNativeApprovalSHA256",
                       "independentCoreDependencyApprovalSHA256", "nativePatchSHA256", "advisory",
                       "dependency", "fromVersion", "toVersion", "runtimePolicyUnchanged",
                       "serverActivation", "reviewedFiles"}
    require(set(approval) == expected_fields and type(approval["schemaVersion"]) is int and
            approval["schemaVersion"] == 1,
            "Unexpected security approval schema")
    require(approval["parentCommit"] == SECURITY_20261109_PARENT and
            approval["parentTree"] == SECURITY_20261109_TREE and
            approval["previousNativeApprovalSHA256"] == PHASE16_SHA256 and
            approval["independentCoreDependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256 and
            approval["nativePatchSHA256"] == "365b7789b68773bb05c18fd97423b4a058244a9fac7fb0ebe1767f1cfc10ba56",
            "Security update changed its immutable baseline or independent dependencies")
    require(approval["advisory"] == "RUSTSEC-2026-0451" and approval["dependency"] == "vodozemac" and
            approval["fromVersion"] == "0.10.0" and approval["toVersion"] == "0.11.2" and
            approval["runtimePolicyUnchanged"] is True and approval["serverActivation"] is False,
            "Security update cannot activate a protocol or change runtime policy")
    require(isinstance(approval["reviewedFiles"], dict) and
            set(approval["reviewedFiles"]) == SECURITY_20261109_FILES,
            "Security update must contain exactly six reviewed E2EE files")
    for record in approval["reviewedFiles"].values():
        require(isinstance(record, dict) and set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                len(record["approved"]) == 2 and record["approved"][0] == record["origin"] and
                record["approved"][1] != record["origin"], "Invalid exact security transition")
        for value in record["approved"]:
            require(isinstance(value, dict) and set(value) == {"mode", "sha256"} and
                    value["mode"] == "100644" and isinstance(value["sha256"], str) and
                    re.fullmatch(r"[0-9a-f]{64}", value["sha256"]) is not None,
                    "Security update forbids deletion, executable files and symlinks")


PHASE17_PARENT = 'd7be17edb57cf452fb6d9afca6004954b017c8b7'
PHASE17_PARENT_TREE = '72165badaca271f3bda2e526561bbe14453e80b3'
PHASE17_SHA256 = "44f8787ee5831a28cb2b6b8cc483c7529d7295fe78eaa53db6536d273637b4e7"
PHASE17_FILES = {'.github/workflows/native-source-ci.yml', 'telegram-integration/patches/0001-nexus-telegram-source-integration.patch'}
PHASE17_NATIVE_FILES = {'submodules/MediaPickerUI/Sources/MediaPickerPhotoToolbarView.swift', 'submodules/TelegramUI/Components/NavigationBarImpl/Sources/NavigationBarImpl.swift', 'submodules/MediaPickerUI/Sources/MediaPickerScreen.swift', 'submodules/TelegramUI/Components/NavigationBarImpl/Sources/NavigationButtonNode.swift', 'submodules/LegacyComponents/Sources/TGMediaPickerGalleryInterfaceView.m'}
PHASE17_FFI_MODULES = []
PHASE17_AUTHORITY = 'unchanged-runtime-with-accessible-navigation-and-gallery-controls'

PHASE18_PARENT = '63a638f0893e9da430c7ca1c5476422b9607f29e'
PHASE18_PARENT_TREE = '4194d67596fccaccc72b8e5a408310caf639ecb0'
PHASE18_SHA256 = "96616ba2a2d215ca90aa8bae776d40e6a8c338ab6068d8323c68ea8444c812fb"
PHASE18_FILES = {'.github/workflows/native-source-ci.yml', 'telegram-integration/patches/0001-nexus-telegram-source-integration.patch'}
PHASE18_NATIVE_FILES = {'submodules/TelegramUI/Components/NavigationBarImpl/Sources/NavigationBarImpl.swift'}
PHASE18_FFI_MODULES = []
PHASE18_AUTHORITY = 'unchanged-runtime-with-accessible-automatic-close-container'

PHASE19_PARENT = '6df5da6d6e404e9388a1a053eec9daadd95a8be0'
PHASE19_PARENT_TREE = 'bfe2ea8b5b231b3e7c1c23dba5020722d2963888'
PHASE19_SHA256 = "ee425b06c7b481bd67cce9b601d702a9df8afddb0554a303a836881f95631647"
PHASE19_FILES = {'.github/workflows/native-source-ci.yml', 'telegram-integration/patches/0001-nexus-telegram-source-integration.patch'}
PHASE19_NATIVE_FILES = {'submodules/MediaPickerUI/Sources/MediaPickerSelectedListNode.swift', 'submodules/MediaPickerUI/Sources/MediaPickerScreen.swift'}
PHASE19_FFI_MODULES = []
PHASE19_AUTHORITY = 'unchanged-runtime-with-selected-media-accessibility'


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def command(arguments: list[str], cwd: Path) -> bytes:
    result = subprocess.run(arguments, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    require(result.returncode == 0, f"Command failed: {' '.join(arguments[:3])}\n{result.stderr.decode(errors='replace')}")
    return result.stdout


PHASE20_PARENT = "ee297363660ddacbb8137ea1a03dfaa11443df6e"
PHASE20_PARENT_TREE = "e795777260ec521200b92e9b8573463677be3b71"
PHASE20_SHA256 = "a422bbb23e282fae3ff1b1443c8ecebbb2bd5e719e28707537be7b3bcbdf748c"
PHASE20_NATIVE_FILES = {
    "submodules/MediaPickerUI/Sources/MediaPickerSelectedListNode.swift",
    "submodules/Postbox/Sources/MessageHistoryTable.swift",
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift",
}
PHASE20_AUTHORITY = "committed-plain-history-read-with-native-fallback"

PHASE21_PARENT = "0432e7066047005e29e10b28a17237db7c970755"
PHASE21_PARENT_TREE = "4d96d80e288bd021e41cb928f803639d298487cf"
PHASE21_SHA256 = "eda0c915b545a183f55d56851cdff76e9fbe1e03d102d32d0d625f90ffc7eb60"
PHASE21_NATIVE_FILES = {
    "NexusBridge/source-manifest.json",
    "submodules/Postbox/Sources/MessageHistoryTable.swift",
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/TelegramUI/Sources/NexusLiveHistoryTransport.swift",
}
PHASE21_AUTHORITY = "committed-history-envelope-with-native-object-materialization"

PHASE22_PARENT = "b068941a4df7a25693d26b2d7a2b2664bb8175be"
PHASE22_PARENT_TREE = "9179ba97e0c0bcec05f6ea874e6260c5db99b7eb"
PHASE22_SHA256 = "dd05c13695493cdec38f963b9a58d2065565255cc0a8d716367adfc86858d3da"
PHASE22_NATIVE_FILES = {
    "submodules/Postbox/Sources/IntermediateMessage.swift",
    "submodules/Postbox/Sources/MessageHistoryTable.swift",
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/Postbox/Sources/SeedConfiguration.swift",
    "submodules/TelegramCore/Sources/SyncCore/SyncCore_StandaloneAccountTransaction.swift",
}
PHASE22_AUTHORITY = "committed-outgoing-message-attribute-with-native-fallback"

PHASE23_PARENT = "55892a766e28912c1e51a11b1fa45abe54a2c910"
PHASE23_PARENT_TREE = "ac44f79caef8ab9238608e8d7582533a36810ee8"
PHASE23_SHA256 = "5c39c3753c2a30b4d1e47951fecb582e664be4382a34e2769f5d11bf2db8593a"
PHASE23_NATIVE_FILES = {
    "NexusBridge/source-manifest.json",
    "submodules/Postbox/Sources/NexusHistoryAuthority.swift",
    "submodules/TelegramUI/Sources/NexusLiveProducerTransport.swift",
}
PHASE23_AUTHORITY = "existing-native-dispatch-with-rust-projected-text-identity-check"



def git(root: Path, *arguments: str) -> bytes:
    return command(["git", *arguments], root)


def allowed(path: str) -> bool:
    return path in ALLOWED_FILES or path.startswith(ALLOWED_PREFIXES)


def nul_paths(data: bytes) -> list[str]:
    return [value.decode() for value in data.split(b"\0") if value]


def tree(root: Path, revision: str) -> dict[str, tuple[str, str]]:
    result = {}
    for entry in nul_paths(git(root, "ls-tree", "-r", "-z", revision)):
        header, path = entry.split("\t", 1)
        mode, _kind, object_id = header.split()
        result[path] = (mode, object_id)
    return result


def phase3_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase3-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE3_SHA256,
            "P3 approval changed; review and explicitly repin the adapter boundary")
    approval = json.loads(path.read_text())
    require(approval["schemaVersion"] == 1 and approval["addedPrefixes"] == ["nexus-core-ffi/"] and
            tuple(approval["reviewedDocuments"]) == REVIEWED_DOCUMENTS,
            "Unapproved P3 path exception")
    return approval


def phase4_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase4-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE4_SHA256,
            "P4 approval changed; review and explicitly repin Feed integration")
    approval = json.loads(path.read_text())
    require(approval.get("schemaVersion") == 1 and
            approval.get("parentCommit") == "c6572f1e7c7c1b9d0b851f6a6236dfac2a83ce76",
            "Unexpected P4 parent or schema")
    require(isinstance(approval.get("reviewedFiles"), dict), "Missing reviewed P4 files")
    for name, record in approval["reviewedFiles"].items():
        require(not Path(name).is_absolute() and ".." not in Path(name).parts and
                not allowed(name), f"Invalid reviewed P4 path: {name}")
        require("origin" in record, f"Missing P4 origin: {name}")
        require(isinstance(record.get("reason"), str) and record["reason"].strip(),
                f"Missing P4 review reason: {name}")
        require(isinstance(record.get("approved"), list) and record["approved"],
                f"No approved P4 states: {name}")
        require(record.get("origin") in record["approved"], f"P4 must retain original state: {name}")
        for state in [record.get("origin"), *record["approved"]]:
            require(state is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in ("100644", "100755", "120000") and
                    re.fullmatch(r"[a-f0-9]{64}", state["sha256"]), f"Invalid P4 file state: {name}")
            require(state is None or state["mode"] != "120000" or state == record["origin"],
                    f"New/changed symlink not approved: {name}")
    require(set(approval.get("ffiSourceModules", [])) <= {"src/document.rs"},
            "Unreviewed extra FFI modules")
    return approval


def validate_phase5_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "ffiSourceModules",
                             "runtimeAuthority", "serverActivation", "scope"}, "Unexpected P5 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE5_PARENT and
            approval["parentTree"] == PHASE5_PARENT_TREE, "Unexpected P5 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE4_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P5 must preserve the P4 approval and dependency graph")
    require(approval["reviewedFiles"] == {}, "P5 does not authorize app/UI file exceptions")
    require(approval["ffiSourceModules"] == ["src/messaging_draft.rs"], "Unreviewed P5 FFI source module")
    require(approval["runtimeAuthority"] == "unchanged" and approval["serverActivation"] is False,
            "P5 cannot switch active runtime authority or activate server functions")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P5 scope")


def phase5_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase5-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE5_SHA256,
            "P5 approval changed; review and explicitly repin the additive draft scope")
    approval = json.loads(path.read_text())
    validate_phase5_approval(approval)
    return approval


def validate_phase6_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P6 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE6_PARENT and
            approval["parentTree"] == PHASE6_PARENT_TREE, "Unexpected P6 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE5_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P6 must preserve P0-P5 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE6_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE6_NATIVE_FILES,
            "P6 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == ["src/messaging.rs"], "Unreviewed P6 FFI source module")
    require(approval["runtimeAuthority"] == "native-authoritative" and approval["serverActivation"] is False,
            "P6 cannot switch active writers or activate server functions")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P6 scope")
    require(approval["nativeBaselinePatchSHA256"] == "d688f12a2d0ba10f02b49953ec3f6d5f634847c856892acccc3eb3671c884c23",
            "P6 native baseline patch differs from P5")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P6 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P6 state or unapproved deletion")


def phase6_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase6-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE6_SHA256,
            "P6 approval changed; review the exact export/import boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase6_approval(approval)
    return approval


def validate_phase7_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P7 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE7_PARENT and
            approval["parentTree"] == PHASE7_PARENT_TREE, "Unexpected P7 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE6_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P7 must preserve P0-P6 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE7_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE7_NATIVE_FILES,
            "P7 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE7_FFI_MODULES, "Unreviewed P7 FFI source module")
    require(approval["runtimeAuthority"] == PHASE7_AUTHORITY and approval["serverActivation"] is False,
            "P7 cannot widen writer authority or activate server functions")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P7 scope")
    require(approval["nativeBaselinePatchSHA256"] == "211f1be4c0c7c75bc2d63687234d91a988dd81b6387b3a3756062b91d245b1a0",
            "P7 native baseline patch differs from P6")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P7 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P7 state or unapproved deletion")


def phase7_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase7-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE7_SHA256,
            "P7 approval changed; review the exact native draft boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase7_approval(approval)
    return approval


def validate_phase8_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P8 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE8_PARENT and
            approval["parentTree"] == PHASE8_PARENT_TREE, "Unexpected P8 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE7_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P8 must preserve P0-P7 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE8_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE8_NATIVE_FILES,
            "P8 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE8_FFI_MODULES, "Unreviewed P8 FFI source module")
    require(approval["runtimeAuthority"] == PHASE8_AUTHORITY and approval["serverActivation"] is False,
            "P8 cannot widen beyond committed draft reads or activate server functions")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P8 scope")
    require(approval["nativeBaselinePatchSHA256"] == "f84cf941db45c89e3ae8d336abdd3b2f1ae46943cb40c1bec53f5a4893dc9d9c",
            "P8 native baseline patch differs from P7")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P8 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P8 state or unapproved deletion")


def phase8_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase8-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE8_SHA256,
            "P8 approval changed; review the exact native draft boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase8_approval(approval)
    return approval


def check_phase8_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase8_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE8_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P8 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase9_approval()["reviewedFiles"] | phase10_approval()["reviewedFiles"] | phase11_approval()["reviewedFiles"] | phase12_approval()["reviewedFiles"] | phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P8 origin differs from P7: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), working_state(root / name)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P8 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P8 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P8 protected working-tree paths changed: " + ", ".join(changed[:30]))


def validate_phase9_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P9 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE9_PARENT and
            approval["parentTree"] == PHASE9_PARENT_TREE, "Unexpected P9 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE8_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P9 must preserve P0-P8 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE9_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE9_NATIVE_FILES,
            "P9 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE9_FFI_MODULES, "Unreviewed P9 FFI source module")
    require(approval["runtimeAuthority"] == PHASE9_AUTHORITY and approval["serverActivation"] is False,
            "P9 cannot switch history/sender authority or activate server functions")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P9 scope")
    require(approval["nativeBaselinePatchSHA256"] == "005166cac4b8e23c2c232bc6d61cec5971413949a66766edb350ba0186b949e4",
            "P9 native baseline patch differs from P8")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P9 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P9 state or unapproved deletion")


def phase9_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase9-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE9_SHA256,
            "P9 approval changed; review the exact native history mirror boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase9_approval(approval)
    return approval


def check_phase9_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase9_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE9_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P9 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase10_approval()["reviewedFiles"] | phase11_approval()["reviewedFiles"] | phase12_approval()["reviewedFiles"] | phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P9 origin differs from P8: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), working_state(root / name)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P9 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P9 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P9 protected working-tree paths changed: " + ", ".join(changed[:30]))


def validate_phase10_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P10 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE10_PARENT and
            approval["parentTree"] == PHASE10_PARENT_TREE, "Unexpected P10 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE9_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P10 must preserve P0-P9 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE10_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE10_NATIVE_FILES,
            "P10 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE10_FFI_MODULES, "Unreviewed P10 FFI source module")
    require(approval["runtimeAuthority"] == PHASE10_AUTHORITY and approval["serverActivation"] is False,
            "P10 cannot widen beyond t4/t7 reads or activate sender/server functions")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P10 scope")
    require(approval["nativeBaselinePatchSHA256"] == "04eab8a3d26cebd9eee77dda02a53701a68a36f0136c64b734db9c85598b7870",
            "P10 native baseline patch differs from P9")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P10 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P10 state or unapproved deletion")


def phase10_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase10-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE10_SHA256,
            "P10 approval changed; review the exact native history read boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase10_approval(approval)
    return approval


def check_phase10_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str], working_projection=None) -> None:
    approval = phase10_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE10_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P10 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase11_approval()["reviewedFiles"] | phase12_approval()["reviewedFiles"] | phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P10 origin differs from P9: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), historical_working_state(root, name, working_projection)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P10 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P10 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P10 protected working-tree paths changed: " + ", ".join(changed[:30]))


def validate_phase11_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P11 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE11_PARENT and
            approval["parentTree"] == PHASE11_PARENT_TREE, "Unexpected P11 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE10_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P11 must preserve P0-P10 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE11_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE11_NATIVE_FILES,
            "P11 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE11_FFI_MODULES, "Unreviewed P11 FFI source module")
    require(approval["runtimeAuthority"] == PHASE11_AUTHORITY and approval["serverActivation"] is False,
            "P11 cannot widen beyond committed unsent reads and durable command journaling or activate sender/server functions")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P11 scope")
    require(approval["nativeBaselinePatchSHA256"] == "fa206085234be0c68589cc3aaf094936388aa0e51d59c99ba5f473cb8384079b",
            "P11 native baseline patch differs from P10")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P11 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P11 state or unapproved deletion")


def phase11_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase11-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE11_SHA256,
            "P11 approval changed; review the exact unsent read and durable outbox boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase11_approval(approval)
    return approval


def check_phase11_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str], working_projection=None) -> None:
    approval = phase11_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE11_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P11 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase12_approval()["reviewedFiles"] | phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P11 origin differs from P10: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), historical_working_state(root, name, working_projection)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P11 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P11 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P11 protected working-tree paths changed: " + ", ".join(changed[:30]))


def validate_phase12_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P12 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE12_PARENT and
            approval["parentTree"] == PHASE12_PARENT_TREE, "Unexpected P12 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE11_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P12 must preserve P0-P11 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE12_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE12_NATIVE_FILES,
            "P12 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE12_FFI_MODULES, "Unreviewed P12 FFI source module")
    require(approval["runtimeAuthority"] == PHASE12_AUTHORITY and approval["serverActivation"] is False,
            "P12 cannot widen beyond bounded initial dispatch grants with the retained native executor or activate production servers")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P12 scope")
    require(approval["nativeBaselinePatchSHA256"] == "81f0f3482f49944e4632407b1234970bb965af2e70e2277dcd7d301533c3e445",
            "P12 native baseline patch differs from P11")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P12 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P12 state or unapproved deletion")


def phase12_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase12-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE12_SHA256,
            "P12 approval changed; review the exact initial-dispatch grant and retained native executor boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase12_approval(approval)
    return approval


def check_phase12_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str], working_projection=None) -> None:
    approval = phase12_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE12_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P12 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P12 origin differs from P11: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), historical_working_state(root, name, working_projection)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P12 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P12 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P12 protected working-tree paths changed: " + ", ".join(changed[:30]))


def validate_phase13_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P13 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE13_PARENT and
            approval["parentTree"] == PHASE13_PARENT_TREE, "Unexpected P13 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE12_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P13 must preserve P0-P12 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE13_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE13_NATIVE_FILES,
            "P13 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE13_FFI_MODULES, "Unreviewed P13 FFI source module")
    require(approval["runtimeAuthority"] == PHASE13_AUTHORITY and approval["serverActivation"] is False,
            "P13 cannot widen beyond producer commands and exact composer consumption with the retained native projection/executor or activate production servers")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P13 scope")
    require(approval["nativeBaselinePatchSHA256"] == "cbbc11d684ad54c4b0158a1f492ea6e10258a39ac8b7a49a8007df583aaa50a8",
            "P13 native baseline patch differs from P12")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P13 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P13 state or unapproved deletion")


def phase13_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase13-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE13_SHA256,
            "P13 approval changed; review the exact producer command, exact composer consumption and retained native projection boundary and repin")
    approval = json.loads(path.read_text())
    validate_phase13_approval(approval)
    return approval



def validate_phase14_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P14 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE14_PARENT and
            approval["parentTree"] == PHASE14_PARENT_TREE, "Unexpected P14 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE13_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P14 must preserve P0-P13 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE14_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE14_NATIVE_FILES,
            "P14 does not authorize neighbouring app/UI paths")
    require(approval["ffiSourceModules"] == PHASE14_FFI_MODULES, "Unreviewed P14 FFI source module")
    require(approval["runtimeAuthority"] == PHASE14_AUTHORITY and approval["serverActivation"] is False,
            "P14 only protects initialized queues from legacy startup aging; it cannot change UI, auth, dispatch policy or activate servers")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P14 scope")
    require(approval["nativeBaselinePatchSHA256"] == "2d6e2c41b6704de8b5c2fc97d82d9a54306aa5d4fcf90126ba1b58b0a10f60e7",
            "P14 native baseline patch differs from P13")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                1 <= len(record["approved"]) <= 2 and record["approved"][0] == record["origin"],
                "P14 requires exact origin and reviewed replacement states")
        for state in record["approved"]:
            require(state is None and record["origin"] is None or isinstance(state, dict) and
                    set(state) == {"mode", "sha256"} and state["mode"] in {"100644", "100755"} and
                    re.fullmatch(r"[0-9a-f]{64}", state["sha256"]), "Invalid P14 state or unapproved deletion")


def phase14_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase14-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE14_SHA256,
            "P14 approval changed; review the exact startup queue-preservation delta and repin")
    approval = json.loads(path.read_text())
    validate_phase14_approval(approval)
    return approval



def validate_phase15_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P15 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE15_PARENT and
            approval["parentTree"] == PHASE15_PARENT_TREE, "Unexpected P15 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE14_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P15 must preserve P0-P14 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE15_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE15_NATIVE_FILES,
            "P15 only authorizes the six exact root paths and native source manifest")
    require(approval["ffiSourceModules"] == PHASE15_FFI_MODULES, "Unreviewed P15 FFI source module")
    require(approval["runtimeAuthority"] == PHASE15_AUTHORITY and approval["serverActivation"] is False,
            "P15 cannot switch auth/runtime authority, UI or server activation")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P15 scope")
    require(approval["nativeBaselinePatchSHA256"] == "8eb1d3c908350a1ab90ffc79ab66f2d759af90a3b5cfa1862c1f978c784ea3ca",
            "P15 native baseline patch differs from P14")
    for name, record in (approval["reviewedFiles"] | approval["nativeReviewedFiles"]).items():
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                len(record["approved"]) == 2 and record["approved"][0] == record["origin"] and
                record["approved"][1] != record["origin"],
                "P15 requires exact distinct origin and replacement states")
        require((record["origin"] is None) == (name in PHASE15_NEW_FILES),
                "P15 only permits the two reviewed new Swift files")
        for state in record["approved"]:
            require(state is None and name in PHASE15_NEW_FILES and state == record["origin"] or
                    isinstance(state, dict) and set(state) == {"mode", "sha256"} and
                    state["mode"] == "100644" and re.fullmatch(r"[0-9a-f]{64}", state["sha256"]),
                    "Invalid P15 state or unapproved mode/deletion")
        require(record["approved"][-1] is not None, "P15 cannot delete reviewed source")


def phase15_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase15-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE15_SHA256,
            "P15 approval changed; review the exact auth injection source and manifest delta and repin")
    approval = json.loads(path.read_text())
    validate_phase15_approval(approval)
    return approval


def validate_phase16_approval(approval: dict) -> None:
    require(set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P16 approval fields")
    require(approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE16_PARENT and
            approval["parentTree"] == PHASE16_PARENT_TREE, "Unexpected P16 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE15_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P16 must preserve P0-P15 approvals and the dependency graph")
    require(set(approval["reviewedFiles"]) == PHASE16_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE16_NATIVE_FILES,
            "P16 only authorizes two exact root paths and four native UI files")
    require(approval["ffiSourceModules"] == PHASE16_FFI_MODULES, "Unreviewed P16 FFI source module")
    require(approval["runtimeAuthority"] == PHASE16_AUTHORITY and approval["serverActivation"] is False,
            "P16 cannot switch auth, queue or server authority")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P16 scope")
    require(approval["nativeBaselinePatchSHA256"] == "eefc56004f4bb1b60c6f0ece7fda57b183c32dc90fbcc985fe9d1c59e4a11aca",
            "P16 native baseline patch differs from P15")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                len(record["approved"]) == 2 and record["approved"][0] == record["origin"] and
                record["approved"][1] != record["origin"],
                "P16 requires exact distinct origin and replacement states")
        for state in record["approved"]:
            require(isinstance(state, dict) and set(state) == {"mode", "sha256"} and
                    state["mode"] == "100644" and re.fullmatch(r"[0-9a-f]{64}", state["sha256"]),
                    "Invalid P16 state or unapproved mode/deletion")


def phase16_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase16-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE16_SHA256,
            "P16 approval changed; review the exact accessibility and preference delta and repin")
    approval = json.loads(path.read_text())
    validate_phase16_approval(approval)
    return approval


def validate_phase17_approval(approval: dict) -> None:
    require(isinstance(approval, dict) and set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "previousSecurityApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P17 approval fields")
    require(type(approval["schemaVersion"]) is int and approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE17_PARENT and
            approval["parentTree"] == PHASE17_PARENT_TREE, "Unexpected P17 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE16_SHA256 and
            approval["previousSecurityApprovalSHA256"] == SECURITY_20261109_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P17 must preserve P0-P16 and security approvals and the dependency graph")
    require(isinstance(approval["reviewedFiles"], dict) and isinstance(approval["nativeReviewedFiles"], dict) and
            set(approval["reviewedFiles"]) == PHASE17_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE17_NATIVE_FILES,
            "P17 only authorizes two exact root paths and five native UI files")
    require(approval["ffiSourceModules"] == PHASE17_FFI_MODULES, "Unreviewed P17 FFI source module")
    require(approval["runtimeAuthority"] == PHASE17_AUTHORITY and approval["serverActivation"] is False,
            "P17 cannot switch auth, queue or server authority")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P17 scope")
    require(approval["nativeBaselinePatchSHA256"] == "365b7789b68773bb05c18fd97423b4a058244a9fac7fb0ebe1767f1cfc10ba56",
            "P17 native baseline patch differs from P16")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(isinstance(record, dict) and set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                len(record["approved"]) == 2 and record["approved"][0] == record["origin"] and
                record["approved"][1] != record["origin"],
                "P17 requires exact distinct origin and replacement states")
        for state in record["approved"]:
            require(isinstance(state, dict) and set(state) == {"mode", "sha256"} and
                    state["mode"] == "100644" and isinstance(state["sha256"], str) and re.fullmatch(r"[0-9a-f]{64}", state["sha256"]),
                    "Invalid P17 state or unapproved mode/deletion")


def phase17_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase17-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE17_SHA256,
            "P17 approval changed; review the exact accessibility and preference delta and repin")
    approval = json.loads(path.read_text())
    validate_phase17_approval(approval)
    return approval


def validate_phase18_approval(approval: dict) -> None:
    require(isinstance(approval, dict) and set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "previousSecurityApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            "Unexpected P18 approval fields")
    require(type(approval["schemaVersion"]) is int and approval["schemaVersion"] == 1 and approval["parentCommit"] == PHASE18_PARENT and
            approval["parentTree"] == PHASE18_PARENT_TREE, "Unexpected P18 checkpoint")
    require(approval["previousApprovalSHA256"] == PHASE17_SHA256 and
            approval["previousSecurityApprovalSHA256"] == SECURITY_20261109_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            "P18 must preserve P0-P17 and security approvals and the dependency graph")
    require(isinstance(approval["reviewedFiles"], dict) and isinstance(approval["nativeReviewedFiles"], dict) and
            set(approval["reviewedFiles"]) == PHASE18_FILES and
            set(approval["nativeReviewedFiles"]) == PHASE18_NATIVE_FILES,
            "P18 only authorizes two exact root paths and one native navigation file")
    require(approval["ffiSourceModules"] == PHASE18_FFI_MODULES, "Unreviewed P18 FFI source module")
    require(approval["runtimeAuthority"] == PHASE18_AUTHORITY and approval["serverActivation"] is False,
            "P18 cannot switch auth, queue or server authority")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), "Missing P18 scope")
    require(approval["nativeBaselinePatchSHA256"] == "571c2a1345490d1b609db1c50f27b77e0c987b24e7a757ec84d5e00d7a7dd49b",
            "P18 native baseline patch differs from P17")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(isinstance(record, dict) and set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                len(record["approved"]) == 2 and record["approved"][0] == record["origin"] and
                record["approved"][1] != record["origin"],
                "P18 requires exact distinct origin and replacement states")
        for state in record["approved"]:
            require(isinstance(state, dict) and set(state) == {"mode", "sha256"} and
                    state["mode"] == "100644" and isinstance(state["sha256"], str) and re.fullmatch(r"[0-9a-f]{64}", state["sha256"]),
                    "Invalid P18 state or unapproved mode/deletion")


def phase18_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase18-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE18_SHA256,
            "P18 approval changed; review the exact automatic-close container delta and repin")
    approval = json.loads(path.read_text())
    validate_phase18_approval(approval)
    return approval


def validate_native_transition(approval, *, phase, checkpoint, previous_sha, native_files, baseline_patch, authority):
    require(isinstance(approval, dict) and set(approval) == {"schemaVersion", "parentCommit", "parentTree", "previousApprovalSHA256",
                             "dependencyApprovalSHA256", "previousSecurityApprovalSHA256", "reviewedFiles", "nativeBaselinePatchSHA256",
                             "nativeReviewedFiles", "ffiSourceModules", "runtimeAuthority", "serverActivation", "scope"},
            f"Unexpected {phase} approval fields")
    require(type(approval["schemaVersion"]) is int and approval["schemaVersion"] == 1 and approval["parentCommit"] == checkpoint[0] and
            approval["parentTree"] == checkpoint[1], f"Unexpected {phase} checkpoint")
    require(approval["previousApprovalSHA256"] == previous_sha and
            approval["previousSecurityApprovalSHA256"] == SECURITY_20261109_SHA256 and
            approval["dependencyApprovalSHA256"] == PHASE4_DEPENDENCIES_SHA256,
            f"{phase} must preserve prior and security approvals and the dependency graph")
    require(isinstance(approval["reviewedFiles"], dict) and isinstance(approval["nativeReviewedFiles"], dict) and
            set(approval["reviewedFiles"]) == PHASE19_FILES and
            set(approval["nativeReviewedFiles"]) == native_files,
            f"{phase} requires the exact reviewed root and native paths")
    require(approval["ffiSourceModules"] == [], f"Unreviewed {phase} FFI source module")
    require(approval["runtimeAuthority"] == authority and approval["serverActivation"] is False,
            f"{phase} cannot switch auth, queue or server authority")
    require(isinstance(approval["scope"], str) and bool(approval["scope"].strip()), f"Missing {phase} scope")
    require(approval["nativeBaselinePatchSHA256"] == baseline_patch,
            f"{phase} native baseline patch differs from its parent")
    for record in list(approval["reviewedFiles"].values()) + list(approval["nativeReviewedFiles"].values()):
        require(isinstance(record, dict) and set(record) == {"origin", "approved"} and isinstance(record["approved"], list) and
                len(record["approved"]) == 2 and record["approved"][0] == record["origin"] and
                record["approved"][1] != record["origin"],
                f"{phase} requires exact distinct origin and replacement states")
        for state in record["approved"]:
            require(isinstance(state, dict) and set(state) == {"mode", "sha256"} and
                    state["mode"] == "100644" and isinstance(state["sha256"], str) and re.fullmatch(r"[0-9a-f]{64}", state["sha256"]),
                    f"Invalid {phase} state or unapproved mode/deletion")


def validate_phase19_approval(approval: dict) -> None:
    validate_native_transition(approval, phase="P19", checkpoint=(PHASE19_PARENT, PHASE19_PARENT_TREE),
                               previous_sha=PHASE18_SHA256, native_files=PHASE19_NATIVE_FILES,
                               baseline_patch="50b1fdcfc91a5b79667dbd197354aa154aac59aef1b6871556e4cd7720b848d5",
                               authority=PHASE19_AUTHORITY)


def validate_phase20_approval(approval: dict) -> None:
    validate_native_transition(approval, phase="P20", checkpoint=(PHASE20_PARENT, PHASE20_PARENT_TREE),
                               previous_sha=PHASE19_SHA256, native_files=PHASE20_NATIVE_FILES,
                               baseline_patch="890c753ded50c894214ba9cf72082410465b59cc65b6aec6ebc10faa9f867359",
                               authority=PHASE20_AUTHORITY)


def phase19_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase19-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE19_SHA256,
            "P19 approval changed; review the exact selected-media accessibility delta and repin")
    approval = json.loads(path.read_text())
    validate_phase19_approval(approval)
    return approval


def phase20_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase20-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE20_SHA256, "P20 approval changed")
    approval = json.loads(path.read_text())
    validate_phase20_approval(approval)
    return approval


def networking_query_approval() -> dict:
    # The HTTP client and its transport regression must move together. The two
    # states are immutable reviewed bytes for each file at normal source mode.
    paths = {
        "nexus-chat-swift/Sources/NexusNetworking/LiveAPIClient.swift": (
            "6768edecd8fcdb139c60bd495024a25d0e11e976541ed321011cc3372bd3b0c4",
            "3958081731d1b6d1d11ed580f77871d36253ccbb60fe5c027e5cdcf418d2330e"),
        "nexus-chat-swift/Tests/NexusNetworkingTests/NexusNetworkingTests.swift": (
            "8663a46287f9c7e98b79d8b5da956cda82743123b1456497e9ae6821a277d8d4",
            "4c6be3a31de55011fb25b1ea48b4349eb5e10a8ae493e6a065d44c67eff46b2f"),
    }
    records = {}
    for name, hashes in paths.items():
        states = [{"mode": "100644", "sha256": digest} for digest in hashes]
        records[name] = {"origin": states[0], "approved": states}
    return {"parentCommit": "0432e7066047005e29e10b28a17237db7c970755",
            "parentTree": "4d96d80e288bd021e41cb928f803639d298487cf", "reviewedFiles": records}


def app_package_approval() -> dict:
    # Keep the packaging transition independent from the HTTP client generation.
    before = {"mode": "100644", "sha256": "e6caf2ddcc8772da7551ecbdce645632952d8830b0dd2afee4115be0c399def8"}
    after = {"mode": "100644", "sha256": "ed83f2f1ea3d2bcff86183b65b7f468ad80456c0b3a71ad3c300db7f04c92c03"}
    gate_before = {"mode": "100755", "sha256": "f5bbba434916c568ade74c5cdca02dd61f0705a6842f62c351ea4ca79f2bccf1"}
    gate_after = {"mode": "100755", "sha256": "b308b7ac408f0dfb6ad4643278aa613054603a46da625a013d2a30f62644a7ae"}
    return {"parentCommit": "87414b39045e52e451bde3d44c8e4927adbbd01f",
            "parentTree": "71c802a75e63206c6f4ab475da14359e1c51b2d3",
            "reviewedFiles": {"nexus-chat-swift/Package.swift": {"origin": before, "approved": [before, after]},
                              "nexus-chat-swift/scripts/verify_native_release.sh": {"origin": gate_before, "approved": [gate_before, gate_after]}}}


def phase21_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase21-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE21_SHA256, "P21 approval changed")
    approval = json.loads(path.read_text())
    validate_native_transition(approval, phase="P21", checkpoint=(PHASE21_PARENT, PHASE21_PARENT_TREE),
                               previous_sha=PHASE20_SHA256, native_files=PHASE21_NATIVE_FILES,
                               baseline_patch="7230240ed467f0c6207a38f1b692ec2475c26a9f59e1b2ffc79cfaededb99cd2",
                               authority=PHASE21_AUTHORITY)
    return approval


def validate_phase22_approval(approval: dict) -> None:
    validate_native_transition(approval, phase="P22", checkpoint=(PHASE22_PARENT, PHASE22_PARENT_TREE),
                               previous_sha=PHASE21_SHA256, native_files=PHASE22_NATIVE_FILES,
                               baseline_patch="125166b6d0bac4838d5a44e9f7fc87e5e18b1861e8c75e590b7e53488c42d606",
                               authority=PHASE22_AUTHORITY)


def phase22_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase22-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE22_SHA256, "P22 approval changed")
    approval = json.loads(path.read_text())
    validate_phase22_approval(approval)
    return approval


def validate_phase23_approval(approval: dict) -> None:
    validate_native_transition(approval, phase="P23", checkpoint=(PHASE23_PARENT, PHASE23_PARENT_TREE),
                               previous_sha=PHASE22_SHA256, native_files=PHASE23_NATIVE_FILES,
                               baseline_patch="06fc7a5f5bca7f8fd1919f451d784153d0b334b75ec799ecb347c2a6ad1d9529",
                               authority=PHASE23_AUTHORITY)


def phase23_approval() -> dict:
    path = Path(__file__).resolve().with_name("phase23-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE23_SHA256, "P23 approval changed")
    approval = json.loads(path.read_text())
    validate_phase23_approval(approval)
    return approval


PHASE25_PARENT = "7eff593dacf9be8316be4816175be5def2444c29"
PHASE25_PARENT_TREE = "d9ce6f827fac82cb85127e2d4d5b11610081129a"
PHASE25_SHA256 = "22e8104a4de3aa7563d9cef674a88c0998575c934fbbe9aa65eb8ed6012f5163"


def phase25_approval() -> dict:
    path = Path(__file__).with_name("phase25-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE25_SHA256, "P25 approval changed")
    result = json.loads(path.read_text())
    sources = result.get("sourceSHA256")
    require(isinstance(sources, dict) and bool(sources) and all(
        re.fullmatch(r"(?:nexus-chat-swift/(?:Sources|Tests)/[\w/]+\.swift|nexus-core(?:-ffi)?/src/[\w/]+\.rs)", name)
        and isinstance(digest, str) and re.fullmatch(r"[a-f0-9]{64}", digest)
        for name, digest in sources.items()), "Invalid P25 source inventory")
    validate_native_transition({k: v for k, v in result.items() if k != "sourceSHA256"}, phase="P25",
                               checkpoint=(PHASE25_PARENT, PHASE25_PARENT_TREE), previous_sha=PHASE23_SHA256,
                               native_files={"NexusBridge/source-manifest.json"},
                               baseline_patch="a16527d4f9f473bec8d2c567b4167e05ffc8159559af1317f4e7aa0cd46529f9",
                               authority="independent-account-scoped-server-feed-read-only")
    return result


PHASE25_ACCESSIBILITY_PARENT = "c8b2c539bbd116ccd6eb839d39b2193c03ed6623"
PHASE25_ACCESSIBILITY_PARENT_TREE = "d2a3a99c54d96f2b82eaaa35e080e101d5e4005b"
PHASE25_ACCESSIBILITY_SHA256 = "20c9dc9dc87af86764ff0523dd4523f4510ad91e7e8e7a4d69e994440194cef4"
FEED_PICKER = "nexus-chat-swift/Sources/NexusFeed/FeedGlassModePicker.swift"
FEED_DESIGN_TEST = "nexus-chat-swift/NexusUITests/FeedDesignUITests.swift"


def phase25_accessibility_approval() -> dict:
    path = Path(__file__).with_name("phase25-accessibility-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE25_ACCESSIBILITY_SHA256,
            "P25 accessibility approval changed")
    result = json.loads(path.read_text())
    previous = phase25_approval()
    require(isinstance(result.get("sourceSHA256"), dict) and set(result["sourceSHA256"]) == {FEED_PICKER, FEED_DESIGN_TEST}
            and all(isinstance(digest, str) and re.fullmatch(r"[a-f0-9]{64}", digest)
                    for digest in result["sourceSHA256"].values()), "Invalid P25 accessibility source inventory")
    validate_native_transition({k: v for k, v in result.items() if k != "sourceSHA256"}, phase="P25 accessibility",
                               checkpoint=(PHASE25_ACCESSIBILITY_PARENT, PHASE25_ACCESSIBILITY_PARENT_TREE),
                               previous_sha=PHASE25_SHA256, native_files={"NexusBridge/source-manifest.json"},
                               baseline_patch="fdfffc7a79ad17ac410873863ad16d0a93733b412d40b8f9ae9758305ee31e4f",
                               authority=previous["runtimeAuthority"])
    for inventory in ["reviewedFiles", "nativeReviewedFiles"]:
        for name, record in result[inventory].items():
            require(record["origin"] == previous[inventory][name]["approved"][-1],
                    "P25 accessibility predecessor differs: " + name)
    return result


PHASE26_PARENT = "56779aad3679b5ef1bfadd642f4b01b772d0201d"
PHASE26_PARENT_TREE = "6076df2248b7deff60acd4a5b6b3e2669b191415"
PHASE26_SHA256 = "e6beee64e6eaf8ccb66afc2f697461e3b265fbb8d69f78a3133e1f55811cd32e"
PHASE26_MIRROR = {
    "nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
    for name in ("FeedCommentRowView", "FeedModels", "FeedPostCardView", "FeedPostDetailView",
                 "FeedRepository", "NexusFeedStore", "RustFeedTransport")
}


def phase26_approval() -> dict:
    path = Path(__file__).with_name("phase26-approval.json")
    require(not path.is_symlink() and sha256(path) == PHASE26_SHA256, "P26 approval changed")
    result = json.loads(path.read_text())
    previous = phase25_accessibility_approval()
    sources = result.get("sourceSHA256")
    require(isinstance(sources, dict) and len(sources) == 23 and PHASE26_MIRROR <= sources.keys()
            and all(re.fullmatch(r"(?:nexus-chat-swift/(?:Sources|Tests)/[\w/]+\.swift|nexus-core(?:-ffi)?/src/[\w/]+\.rs)", name)
                    and isinstance(digest, str) and re.fullmatch(r"[a-f0-9]{64}", digest)
                    for name, digest in sources.items()), "Invalid P26 Feed command source inventory")
    validate_native_transition({k: v for k, v in result.items() if k != "sourceSHA256"}, phase="P26",
                               checkpoint=(PHASE26_PARENT, PHASE26_PARENT_TREE),
                               previous_sha=PHASE25_ACCESSIBILITY_SHA256, native_files={"NexusBridge/source-manifest.json"},
                               baseline_patch=previous["reviewedFiles"]["telegram-integration/patches/0001-nexus-telegram-source-integration.patch"]["approved"][-1]["sha256"],
                               authority="independent-account-scoped-durable-feed-interactions")
    for inventory in ["reviewedFiles", "nativeReviewedFiles"]:
        for name, record in result[inventory].items():
            require(record["origin"] == previous[inventory][name]["approved"][-1], "P26 predecessor differs: " + name)
    return result


PHASE27_PARENT = "d86e39e7a13657349e24cf872e270565b94c7879"
PHASE27_PARENT_TREE = "7cc9c5de3c0a051f4ac5e8618df808702d32544c"
PHASE27_SHA256 = "0fa087f82354f7dbb11e50cc86252f61cac67780daf2b0b60328edb704674247"
PHASE27_MIRROR = {
    "nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
    for name in ("FeedAuthorView", "FeedLibraryView", "FeedTimelineSupport", "NexusFeedStore")
}


def feed_successor(phase, digest, checkpoint, previous, previous_sha, sources):
    path = Path(__file__).with_name(f"phase{phase}-approval.json")
    label = f"P{phase}"
    require(not path.is_symlink() and sha256(path) == digest, label + " approval changed")
    result = json.loads(path.read_text())
    inventory = result.get("sourceSHA256")
    require(isinstance(inventory, dict) and inventory.keys() == sources and
            all(isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value) for value in inventory.values()),
            "Invalid " + label + " Feed source inventory")
    patch = "telegram-integration/patches/0001-nexus-telegram-source-integration.patch"
    validate_native_transition({k: v for k, v in result.items() if k != "sourceSHA256"}, phase=label,
        checkpoint=checkpoint, previous_sha=previous_sha, native_files={"NexusBridge/source-manifest.json"},
        baseline_patch=previous["reviewedFiles"][patch]["approved"][-1]["sha256"], authority=previous["runtimeAuthority"])
    for inventory_name in ("reviewedFiles", "nativeReviewedFiles"):
        for name, record in result[inventory_name].items():
            require(record["origin"] == previous[inventory_name][name]["approved"][-1], label + " predecessor differs: " + name)
    return result


def phase27_approval() -> dict:
    sources = PHASE27_MIRROR | {
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedRepository.swift",
        "nexus-chat-swift/Tests/NexusAppFeatureTests/ServerFeedRepositoryTests.swift",
        "nexus-chat-swift/Tests/NexusFeedTests/FeedPostWindowTests.swift",
    }
    return feed_successor(27, PHASE27_SHA256, (PHASE27_PARENT, PHASE27_PARENT_TREE),
                          phase26_approval(), PHASE26_SHA256, sources)


PHASE28_PARENT = "58202a3df1920a659651ba95d1f1b0d0b92cbfa1"
PHASE28_PARENT_TREE = "032f5bd4130dd48a1cc4252b7325b14a90fef216"
PHASE28_SHA256 = "342472c68307624eb769a25a1f63df033eb38364c9e59d008ddde26c4da53a06"
PHASE28_MIRROR = {
    "nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
    for name in ("FeedCommentComposerView", "FeedCommentRowView", "FeedCommentStickerUI",
                 "FeedModels", "FeedPostDetailView", "NexusFeedStore")
}


def phase28_approval() -> dict:
    sources = PHASE28_MIRROR | {
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedInteractions.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedPublication.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedRepository.swift",
        "nexus-chat-swift/Sources/NexusPersistence/FeedCommandOutbox.swift",
        "nexus-chat-swift/Sources/NexusPersistence/NexusDatabase.swift",
        "nexus-chat-swift/Sources/NexusPersistence/ServerCommentDraft.swift",
        "nexus-chat-swift/Tests/NexusAppFeatureTests/ServerFeedInteractionsTests.swift",
        "nexus-chat-swift/Tests/NexusPersistenceTests/FeedCommandOutboxTests.swift",
        "nexus-chat-swift/Tests/NexusPersistenceTests/ServerCommentDraftTests.swift",
        "nexus-core-ffi/src/tests.rs",
        "nexus-core/src/server/feed/comments.rs",
        "nexus-core/src/server/feed/interaction.rs",
        "nexus-core/src/server/feed/interaction/publication.rs",
        "nexus-core/src/server/feed/interaction/tests.rs",
        "nexus-core/src/server/feed/interaction/tests/publish.rs",
    }
    return feed_successor(28, PHASE28_SHA256, (PHASE28_PARENT, PHASE28_PARENT_TREE),
                          phase27_approval(), PHASE27_SHA256, sources)


PHASE29_PARENT = "a0556db55bb72ee635a53a2e4aec93222db8eeb1"
PHASE29_PARENT_TREE = "f62b0557c563123f827918f930e187852b9900a5"
PHASE29_SHA256 = "d3d747492f04ce55cd04829c962dd21b2c917ee8f7c079a49cd9430f30d62745"
PHASE29_MIRROR = {
    "nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
    for name in ("FeedComposerView", "FeedEditPostView", "FeedEditorSupport")
}


def phase29_approval() -> dict:
    sources = PHASE29_MIRROR | {"nexus-chat-swift/Tests/NexusFeedTests/FeedFormattingTests.swift"}
    return feed_successor(29, PHASE29_SHA256, (PHASE29_PARENT, PHASE29_PARENT_TREE),
                          phase28_approval(), PHASE28_SHA256, sources)


PHASE30_PARENT = "a575e52ed269179d2a6c43f40621066af96017e0"
PHASE30_PARENT_TREE = "ed5ed69244bc20158e4fe5196ab204607866192c"
PHASE30_SHA256 = "1dcbe0228a08d87ca6106926c5667e059ebf95093c4c2fc728c4ea03d405175a"
PHASE30_MIRROR = {
    "nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
    for name in ("FeedComposerView", "FeedInterfaceCopy", "FeedModels", "FeedRepository", "NexusFeedStore", "NexusFeedView")
}


def phase30_approval() -> dict:
    sources = PHASE30_MIRROR | {
        "nexus-chat-swift/Sources/NexusAppFeature/NexusAppCoordinator.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedInteractions.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedPostPublication.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedRepository.swift",
        "nexus-chat-swift/Sources/NexusPersistence/NexusDatabase.swift",
        "nexus-chat-swift/Sources/NexusPersistence/ServerPostJournalStorage.swift",
        "nexus-chat-swift/Tests/NexusAppFeatureTests/ServerFeedPostPublicationTests.swift",
        "nexus-chat-swift/Tests/NexusPersistenceTests/ServerPostJournalStorageTests.swift",
        "nexus-core-ffi/src/engine.rs",
        "nexus-core-ffi/src/lib.rs",
        "nexus-core-ffi/src/tests.rs",
        "nexus-core/src/server/feed/interaction.rs",
        "nexus-core/src/server/feed/interaction/post_publication.rs",
        "nexus-core/src/server/feed/interaction/publication.rs",
        "nexus-core/src/server/feed/interaction/tests.rs",
        "nexus-core/src/server/feed/interaction/tests/publish_post.rs",
        "nexus-core/src/storage.rs",
        "nexus-core/src/storage/feed_post_journal.rs",
        "nexus-core/src/storage/feed_post_journal/tests.rs",
    }
    return feed_successor(30, PHASE30_SHA256, (PHASE30_PARENT, PHASE30_PARENT_TREE),
                          phase29_approval(), PHASE29_SHA256, sources)


PHASE31_PARENT = "cfbf32f33aa3d08082e7dafa76d757f256c59be7"
PHASE31_PARENT_TREE = "a49c8a87620515dea4304365816c66064b6887ab"
PHASE31_SHA256 = "bc78dd476cf3f8641c64db2080950a38e52b8b2dd8f57120b96c4bce9a7a574f"
PHASE31_NEW_MIRROR = {"nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
                      for name in ("FeedForwardSession", "FeedServerForwarding", "FeedServerForwardSheet")}
PHASE31_MIRROR = PHASE31_NEW_MIRROR | {
    "nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
    for name in ("FeedCommentRowView", "FeedForwardPayload", "FeedModels", "FeedPostCardView",
                 "FeedPostDetailView", "NexusFeedStore", "NexusFeedView")
}


def phase31_approval() -> dict:
    sources = PHASE31_MIRROR | {
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedComments.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedForwardJournal.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedForwarding.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedInteractions.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedPostPublication.swift",
        "nexus-chat-swift/Sources/NexusAppFeature/ServerFeedRepository.swift",
        "nexus-chat-swift/Sources/NexusChatList/ChatListRepository.swift",
        "nexus-chat-swift/Sources/NexusPersistence/NexusDatabase.swift",
        "nexus-chat-swift/Sources/NexusPersistence/ServerPostJournalStorage.swift",
        "nexus-chat-swift/Tests/NexusAppFeatureTests/ServerFeedForwardJournalTests.swift",
        "nexus-chat-swift/Tests/NexusChatListTests/ChatListVerticalSliceTests.swift",
        "nexus-core-ffi/src/engine.rs",
        "nexus-core-ffi/src/tests.rs",
        "nexus-core/src/server/feed/interaction.rs",
        "nexus-core/src/server/feed/interaction/forward.rs",
        "nexus-core/src/server/feed/interaction/tests.rs",
        "nexus-core/src/server/feed/interaction/tests/forward_to_chat.rs",
        "nexus-core/src/storage.rs",
        "nexus-core/src/storage/feed_forward_journal.rs",
        "nexus-core/tests/storage_feed_forward.rs",
    }
    return feed_successor(31, PHASE31_SHA256, (PHASE31_PARENT, PHASE31_PARENT_TREE),
                          phase30_approval(), PHASE30_SHA256, sources)


PHASE32_PARENT = "37628bc3b92d40e3b3a1cae8db52f0cfbce31283"
PHASE32_PARENT_TREE = "7141abd3ec6a030ccd2d420b9e0bb21e08c6b960"
PHASE32_SHA256 = "d7e606629fd3d341225b768f219e65d4cdc18fa59bfe8bdea0298640c0a4c3ce"
PHASE32_MIRROR = {"nexus-chat-swift/Sources/NexusDesignSystem/NexusRecipientPickerComponents.swift"} | {
    "nexus-chat-swift/Sources/NexusFeed/" + name + ".swift"
    for name in ("FeedAuthorView", "FeedCommentRowView", "FeedComposerView", "FeedEditPostView",
                 "FeedEditorSupport", "FeedPostCardView", "FeedPostDetailView", "FeedServerForwardSheet",
                 "FeedUIComponents", "NexusFeedView")
}


def phase32_approval() -> dict:
    return feed_successor(32, PHASE32_SHA256, (PHASE32_PARENT, PHASE32_PARENT_TREE),
                          phase31_approval(), PHASE31_SHA256, PHASE32_MIRROR | {
                              "nexus-chat-swift/Sources/NexusAppFeature/FeedChatShareSheet.swift",
                              "nexus-chat-swift/Tests/NexusFeedTests/FeedAvatarStyleTests.swift"})


# The root guide is independently reviewed; earlier phases still see the P13 guide.
README_PARENT = "10119831fe09cedeabc89fb9e49e03aa509ca243"
README_PARENT_TREE = "298afe9b28584d0963e20e506fc1289db7294bd6"
README_SHA256 = "6b71e173a3811794795977f49218f148f43d7b74304db0b304a59e733df82f3c"


def project_root_readme(root: Path, committed: dict, index: dict) -> dict:
    parent = source_parent(root, README_PARENT, README_PARENT_TREE, "root README")
    verify_source_generation(root, committed, index, parent, {"README.md": README_SHA256}, "root README")
    return {"README.md": blob_state(root, parent["README.md"])}


LOOPBACK_CI_PARENT = "96b4e3a0d16f60de621e5ebada1bc9fe6caa6f36"
LOOPBACK_CI_PARENT_TREE = "a7dd0350f76a24fad2699361ec19c5345e720c80"
SWIFT_CI_WORKFLOW = ".github/workflows/native-swift-ci.yml"


def swift_ci_with_loopbacks(previous: bytes) -> bytes:
    anchor = b"        run: bash nexus-chat-swift/scripts/verify_native_release.sh --scope swift\n"
    require(previous.count(anchor) == 1, "Missing unique verified Swift package step")
    commands = b"".join(f'          python3 nexus-migration/{probe}-loopback/run.py --build-dir "$build_dir"\n'.encode()
                        for probe in ("attachment", "feed", "feed-interaction"))
    addition = (b'\n      - name: Verify attachment and Feed recovery over loopback\n'
                b'        run: |\n          build_dir="nexus-chat-swift/.build/ci-scratch/debug"\n' + commands)
    return previous.replace(anchor, anchor + addition)


def swift_ci_with_post_loopback(previous: bytes) -> bytes:
    anchor = b'          python3 nexus-migration/feed-interaction-loopback/run.py --build-dir "$build_dir"\n'
    require(previous.count(anchor) == 1, "Missing unique verified Feed interaction loopback")
    addition = (b'\n      - name: Verify personal Feed post publication and recovery over loopback\n'
                b'        run: python3 nexus-migration/feed-post-publication-loopback/run.py '
                b'--build-dir "nexus-chat-swift/.build/ci-scratch/debug"\n')
    return previous.replace(anchor, anchor + addition)


def swift_ci_with_forward_loopback(previous: bytes) -> bytes:
    anchor = (b'        run: python3 nexus-migration/feed-post-publication-loopback/run.py '
              b'--build-dir "nexus-chat-swift/.build/ci-scratch/debug"\n')
    require(previous.count(anchor) == 1, "Missing unique verified Feed post publication loopback")
    addition = (b'\n      - name: Verify recipient-scoped Feed forwarding and recovery over loopback\n'
                b'        run: python3 nexus-migration/feed-forward-loopback/run.py '
                b'--build-dir "nexus-chat-swift/.build/ci-scratch/debug"\n')
    return previous.replace(anchor, anchor + addition)


def project_loopback_ci(root, committed, index, p4_records):
    # Older checks receive the exact P4 workflow only after each actual view has passed.
    if SWIFT_CI_WORKFLOW not in p4_records:
        return {}
    record = p4_records[SWIFT_CI_WORKFLOW]
    parent = source_parent(root, LOOPBACK_CI_PARENT, LOOPBACK_CI_PARENT_TREE, "Loopback CI")
    origin = blob_state(root, parent[SWIFT_CI_WORKFLOW])
    require(origin == record["approved"][-1], "Loopback CI must start at the reviewed P4 workflow")
    original = git(root, "cat-file", "blob", parent[SWIFT_CI_WORKFLOW][1])
    predecessor = swift_ci_with_loopbacks(original)
    prior_state = {"mode": "100644", "sha256": hashlib.sha256(predecessor).hexdigest()}
    head = git(root, "rev-parse", "HEAD").decode().strip()
    if head != LOOPBACK_CI_PARENT:
        prior = source_parent(root, PHASE30_PARENT, PHASE30_PARENT_TREE, "P30 publication loopback CI")
        require(blob_state(root, prior[SWIFT_CI_WORKFLOW]) == prior_state,
                "P30 loopback CI must start at the reviewed three-probe workflow")
    post_workflow = swift_ci_with_post_loopback(predecessor)
    post_state = {"mode": "100644", "sha256": hashlib.sha256(post_workflow).hexdigest()}
    if head not in (LOOPBACK_CI_PARENT, PHASE30_PARENT):
        forward_parent = source_parent(root, PHASE31_PARENT, PHASE31_PARENT_TREE, "P31 forward loopback CI")
        require(blob_state(root, forward_parent[SWIFT_CI_WORKFLOW]) == post_state,
                "P31 loopback CI must start at the reviewed four-probe workflow")
    approved = {"mode": "100644", "sha256": hashlib.sha256(swift_ci_with_forward_loopback(post_workflow)).hexdigest()}
    working = {}
    for view, snapshot in (("committed", committed), ("staged", index), ("working-tree", None)):
        actual = (working_state(root / SWIFT_CI_WORKFLOW) if snapshot is None
                  else blob_state(root, snapshot.get(SWIFT_CI_WORKFLOW)))
        if ((head not in (LOOPBACK_CI_PARENT, PHASE30_PARENT) and actual == approved)
                or (head in (PHASE30_PARENT, PHASE31_PARENT) and actual == post_state)
                or (head in (LOOPBACK_CI_PARENT, PHASE30_PARENT) and actual == prior_state)):
            if snapshot is None:
                working[SWIFT_CI_WORKFLOW] = origin
            else:
                project_paths(snapshot, parent, [SWIFT_CI_WORKFLOW])
        else:
            require(head == LOOPBACK_CI_PARENT and actual == origin, "Unreviewed Swift loopback CI in " + view)
    return working


def feed_release_generation(root, parent, approval, label, snapshot=None, *, group="P25 Feed",
                            previous=None, working_projection=None):
    sources = dict(approval["sourceSHA256"])
    for name, record in approval["reviewedFiles"].items():
        require(blob_state(root, parent.get(name)) == record["origin"], group + " artifact origin differs: " + name)
        sources[name] = record["approved"][-1]["sha256"]
    return source_projection(root, parent, sources, group, label, snapshot, previous or {}, working_projection)


def project_feed_history(root, snapshots=()):
    """Check each actual Git view and pass its proven predecessor to the earlier review."""
    feed = phase25_approval()
    accessibility = phase25_accessibility_approval()
    earlier_artifacts = {name: [record["origin"]] for name, record in feed["reviewedFiles"].items()}
    commands = phase26_approval()
    prior_commands = {name: record["approved"] for name, record in feed["reviewedFiles"].items()}
    if commands["parentCommit"] is not None:
        original = source_parent(root, feed["parentCommit"], feed["parentTree"], "P25 Feed")
        for name in commands["sourceSHA256"].keys() & feed["sourceSHA256"].keys():
            prior_commands[name] = [blob_state(root, original.get(name))]
    pages = phase27_approval()
    publication = phase28_approval()
    editor = phase29_approval()
    post_publication = phase30_approval()
    forward = phase31_approval()
    avatars = phase32_approval()

    def predecessors(current, earlier):
        states = {}
        if current["parentCommit"] is None:
            return states
        for previous in earlier:
            parent = source_parent(root, previous["parentCommit"], previous["parentTree"], "Earlier Feed")
            for name in current["sourceSHA256"].keys() & previous["sourceSHA256"].keys():
                states.setdefault(name, []).extend([
                    blob_state(root, parent.get(name)), {"mode": "100644", "sha256": previous["sourceSHA256"][name]}])
            for name, record in previous["reviewedFiles"].items():
                states.setdefault(name, []).extend(record["approved"])
        return states

    working = {}
    for approval, group, earlier in (
        (avatars, "P32 Feed avatars", predecessors(avatars, (feed, accessibility, commands, pages, publication, editor, post_publication, forward))),
        (forward, "P31 Feed forwarding", predecessors(forward, (feed, accessibility, commands, pages, publication, editor, post_publication))),
        (post_publication, "P30 personal Feed posts", predecessors(post_publication, (feed, accessibility, commands, pages, publication, editor))),
        (editor, "P29 Feed editor", predecessors(editor, (feed, accessibility, commands, pages, publication))),
        (publication, "P28 Feed publication", predecessors(publication, (feed, accessibility, commands, pages))),
        (pages, "P27 Feed pages", predecessors(pages, (feed, accessibility, commands))),
        (commands, "P26 Feed commands", prior_commands),
        (accessibility, "P25 accessibility", earlier_artifacts), (feed, "P25 Feed", {}),
    ):
        if approval["parentCommit"] is None:  # Synthetic history fixtures supply an empty phase.
            continue
        parent = source_parent(root, approval["parentCommit"], approval["parentTree"], group)
        working.update(feed_release_generation(root, parent, approval, "working-tree", group=group,
                                               previous=earlier, working_projection=working))
        for view, snapshot in snapshots:
            origins = feed_release_generation(root, parent, approval, view, snapshot, group=group, previous=earlier)
            project_paths(snapshot, parent, origins)
    return working


def latest_native_reviewed_files():
    records = phase19_approval()["reviewedFiles"] | phase20_approval()["reviewedFiles"] | phase21_approval()["reviewedFiles"] | phase22_approval()["reviewedFiles"] | phase23_approval()["reviewedFiles"] | networking_query_approval()["reviewedFiles"] | app_package_approval()["reviewedFiles"] | phase25_approval()["reviewedFiles"]
    # Some earlier guards inspect physical working bytes; others receive the
    # proven predecessor projection. Both must recognize the exact P25 lineage.
    for successor in (phase25_accessibility_approval(), phase26_approval(), phase27_approval(), phase28_approval(), phase29_approval(), phase30_approval(), phase31_approval(), phase32_approval()):
        for name, record in successor["reviewedFiles"].items():
            previous = records[name]
            records[name] = {"origin": previous["origin"], "approved": [*previous["approved"], record["approved"][-1]]}
    return records


# Only these rebuilt December artifacts may supersede their November counterparts.
E2EE_DECEMBER_ARTIFACTS = {
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.lock": "898f546bf9b4003d91b16c35c05da97e6c1c7647e7589fc6c4305fc5ffa3a982",
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/IOS_RELEASE_SHA256.txt": "41a49976d0a22335c86829e19d4c6441fb70e1c647b98a47351af053a9c944c6",
    "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/scripts/build_ios_xcframework.sh": "40a9401b1f8935956b819ca69257265125c38d1f920d52b0cec2f922ea341435",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/ios-arm64/libnexus_e2ee_core.a": "35b38275e94c78302c375c934f0a521c5fcdc27284840a26d4cda965f9fdbf76",
    "nexus-chat-swift/Vendor/NexusE2EECore.xcframework/ios-arm64_x86_64-simulator/libnexus_e2ee_core_simulator.a": "10e189d260379045828ca7eb4768f53bbd97c91b47e7ee7def00e485fe492604",
}
E2EE_DECEMBER_PARENT = "94a9974e4374a845a69c26c0529093e1988c7209"


def project_e2ee_update(root, committed, index):
    """Verify each real view before projecting the complete patch onto older phase checks."""
    files = E2EE_DECEMBER_ARTIFACTS
    accepted = {name: {"mode": "100644", "sha256": digest} for name, digest in files.items()}
    reviewed = security_20261109_approval()["reviewedFiles"]
    past = {name: reviewed[name]["approved"] for name in files if name in reviewed}
    build_script = "nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/scripts/build_ios_xcframework.sh"
    past[build_script] = [{"mode": "100644", "sha256": "17c52b0162fc41959844f7b39c1040787b9de9521cd3a3e5a10888f7c16cfbae"}]
    working = {}
    parent = None
    for view, snapshot in (("committed", committed), ("staged", index), ("working-tree", None)):
        matches = set()
        for name, state in accepted.items():
            value = working_state(root / name) if snapshot is None else blob_state(root, snapshot.get(name))
            if value == state:
                matches.add(name)
            else:
                require(value in past[name], f"Unreviewed December E2EE {view} source or artifact: {name}")
        if not matches:
            continue
        require(matches == set(files), f"Mixed December E2EE source/artifact generation in {view}")
        if parent is None:
            parent = tree(root, E2EE_DECEMBER_PARENT)
            for name in files:
                require(blob_state(root, parent.get(name)) == past[name][-1],
                        "December E2EE parent differs from the reviewed artifact: " + name)
        if snapshot is None:
            working = {name: past[name][-1] for name in files}
        else:
            project_paths(snapshot, parent, files)
    return working


def check_security_20261109_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str], working=None) -> None:
    approval = security_20261109_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic repositories only; real validator pins the parent.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "Security checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))
    generations: dict[str, set[int]] = {"committed": set(), "staged": set(), "working-tree": set()}
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "Security origin differs from checkpoint: " + name)
        for label, value in (("committed", blob_state(root, committed.get(name))),
                             ("staged", blob_state(root, index.get(name))),
                             ("working-tree", working[name] if working and name in working else working_state(root / name))):
            require(value in record["approved"], "Unreviewed security " + label + " state: " + name)
            generations[label].add(record["approved"].index(value))
    for label, versions in generations.items():
        require(len(versions) <= 1, "Mixed security source/artifact generation in " + label)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"Security protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "Security protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase17_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase17_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic repositories only; real validator pins the parent.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P17 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files())
    generations: dict[str, set[int]] = {"committed": set(), "staged": set(), "working-tree": set()}
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P17 origin differs from checkpoint: " + name)
        permitted = record["approved"] + [state for state in next_records.get(name, {}).get("approved", [])
                                           if state not in record["approved"]]
        for label, value in (("committed", blob_state(root, committed.get(name))),
                             ("staged", blob_state(root, index.get(name))),
                             ("working-tree", working_state(root / name))):
            require(value in permitted, "Unreviewed P17 " + label + " state: " + name)
            generations[label].add(permitted.index(value))
    for label, versions in generations.items():
        require(len(versions) <= 1, "Mixed P17 source/artifact generation in " + label)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P17 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P17 protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase18_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase18_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic repositories only; real validator pins the parent.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P18 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = latest_native_reviewed_files()
    generations: dict[str, set[int]] = {"committed": set(), "staged": set(), "working-tree": set()}
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P18 origin differs from checkpoint: " + name)
        permitted = record["approved"] + [state for state in next_records.get(name, {}).get("approved", [])
                                           if state not in record["approved"]]
        for label, value in (("committed", blob_state(root, committed.get(name))),
                             ("staged", blob_state(root, index.get(name))),
                             ("working-tree", working_state(root / name))):
            require(value in permitted, "Unreviewed P18 " + label + " state: " + name)
            generations[label].add(permitted.index(value))
    for label, versions in generations.items():
        require(len(versions) <= 1, "Mixed P18 source/artifact generation in " + label)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P18 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P18 protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_native_transition(root, committed, index, dirty, new, approval, phase, next_records, working_projection=None,
                            rest_generations=None):
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic repositories only; real validator pins the parent.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            f"{phase} checkpoint history missing or tree differs")
    expected = tree(root, parent)
    if parent == PHASE23_PARENT:
        git(root, "merge-base", "--is-ancestor", parent, "HEAD")
        # This first post-shell checkpoint includes the verified independent app.
        # Compare its shell in the same historical view as committed and staged.
        for name, versions in APP_ENTRY_SOURCES.items():
            # This checkpoint predates subsequent distribution build numbers.
            digest = versions if isinstance(versions, str) else versions[0]
            require(blob_state(root, expected.get(name)) == {"mode": "100644", "sha256": digest},
                    "P23 checkpoint app entry differs: " + name)
        project_paths(expected, tree(root, APP_ENTRY_PARENT), APP_ENTRY_SOURCES)
    records = approval["reviewedFiles"]
    generations: dict[str, set[int]] = {"committed": set(), "staged": set(), "working-tree": set()}
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], f"{phase} origin differs from checkpoint: " + name)
        permitted = record["approved"] + [state for state in next_records.get(name, {}).get("approved", [])
                                           if state not in record["approved"]]
        for label, value in (("committed", blob_state(root, committed.get(name))),
                             ("staged", blob_state(root, index.get(name))),
                             ("working-tree", historical_working_state(root, name, working_projection))):
            require(value in permitted, f"Unreviewed {phase} " + label + " state: " + name)
            generations[label].add(permitted.index(value))
    for label, versions in generations.items():
        require(len(versions) <= 1, f"Mixed {phase} source/artifact generation in " + label)
        if rest_generations is not None:
            require(versions == {int(rest_generations[label])},
                    f"Mixed {phase} native manifest and REST text sources in {label}")
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"{phase} protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, f"{phase} protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase16_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase16_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE16_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P16 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files())))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P16 origin differs from P15: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), working_state(root / name)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P16 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P16 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P16 protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase15_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str],
                             working_projection: dict | None = None) -> None:
    approval = phase15_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE15_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P15 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P15 origin differs from P14: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)),
                      historical_working_state(root, name, working_projection)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P15 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P15 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P15 protected working-tree paths changed: " + ", ".join(changed[:30]))



def check_phase14_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase14_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE14_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P14 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P14 origin differs from P13: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), working_state(root / name)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P14 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P14 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P14 protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase13_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str], working_projection=None) -> None:
    approval = phase13_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE13_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P13 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P13 origin differs from P12: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), historical_working_state(root, name, working_projection)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []), "Unreviewed P13 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P13 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P13 protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase7_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase7_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Synthetic tests only; real validation requires PHASE7_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P7 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase8_approval()["reviewedFiles"] | phase9_approval()["reviewedFiles"] | phase10_approval()["reviewedFiles"] | phase11_approval()["reviewedFiles"] | phase12_approval()["reviewedFiles"] | phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P7 origin differs from P6: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), working_state(root / name)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []),
                    "Unreviewed P7 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P7 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P7 protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase6_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase6_approval()
    parent = approval.get("parentCommit")
    if parent is None:  # Only synthetic test fixtures; real validation requires PHASE6_PARENT.
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P6 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    records = approval["reviewedFiles"]
    next_records = phase7_approval()["reviewedFiles"] | phase8_approval()["reviewedFiles"] | phase9_approval()["reviewedFiles"] | phase10_approval()["reviewedFiles"] | phase11_approval()["reviewedFiles"] | phase12_approval()["reviewedFiles"] | phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for name, record in records.items():
        require(blob_state(root, expected.get(name)) == record["origin"], "P6 origin differs from P5: " + name)
        for value in (blob_state(root, committed.get(name)), blob_state(root, index.get(name)), working_state(root / name)):
            require(value in record["approved"] + next_records.get(name, {}).get("approved", []),
                    "Unreviewed P6 path state: " + name)
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in records and name not in next_records and expected.get(name) != actual.get(name)]
        require(not changed, f"P6 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in records and name not in next_records]
    require(not changed, "P6 protected working-tree paths changed: " + ", ".join(changed[:30]))


def check_phase5_protection(root: Path, committed: dict, index: dict, dirty: list[str], new: list[str]) -> None:
    approval = phase5_approval()
    # Synthetic guard tests substitute their own checkpoint or no P5 checkpoint.
    # The real, digest-pinned approval validator never accepts an absent parent.
    parent = approval.get("parentCommit")
    if parent is None:
        return
    require(git(root, "rev-parse", parent + "^{tree}").decode().strip() == approval["parentTree"],
            "P5 checkpoint history missing or tree differs")
    expected = tree(root, parent)
    phase6 = phase6_approval()["reviewedFiles"] | phase7_approval()["reviewedFiles"] | phase8_approval()["reviewedFiles"] | phase9_approval()["reviewedFiles"] | phase10_approval()["reviewedFiles"] | phase11_approval()["reviewedFiles"] | phase12_approval()["reviewedFiles"] | phase13_approval()["reviewedFiles"] | phase14_approval()["reviewedFiles"] | phase15_approval()["reviewedFiles"] | (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for label, actual in (("committed", committed), ("staged", index)):
        changed = [name for name in sorted(expected.keys() | actual.keys())
                   if not allowed(name) and name not in phase6 and expected.get(name) != actual.get(name)]
        require(not changed, f"P5 protected {label} paths changed: " + ", ".join(changed[:30]))
    changed = [name for name in dirty + new if not allowed(name) and name not in phase6]
    require(not changed, "P5 protected working-tree paths changed: " + ", ".join(changed[:30]))


def blob_state(root: Path, item: tuple[str, str] | None) -> dict | None:
    if item is None:
        return None
    mode, object_id = item
    return {"mode": mode, "sha256": hashlib.sha256(git(root, "cat-file", "blob", object_id)).hexdigest()}


def working_state(path: Path) -> dict | None:
    if path.is_symlink():
        return {"mode": "120000", "sha256": hashlib.sha256(str(path.readlink()).encode()).hexdigest()}
    if not path.exists():
        return None
    require(path.is_file(), f"Reviewed path is not a file: {path}")
    return {"mode": "100755" if path.stat().st_mode & 0o111 else "100644", "sha256": sha256(path)}


def check_reviewed_files(root: Path, expected: dict, committed: dict, index: dict, records: dict,
                         working_projection: dict | None = None) -> None:
    # The archive contains hundreds of identical HEAD/index/checkpoint blobs.
    # Hash each immutable object once without weakening any state comparison.
    states: dict[tuple[str, str], dict] = {}
    def state(item: tuple[str, str] | None) -> dict | None:
        if item is None:
            return None
        if item not in states:
            states[item] = blob_state(root, item)
        return states[item]
    phase6 = phase6_approval()["reviewedFiles"]
    phase7 = phase7_approval()["reviewedFiles"]
    phase8 = phase8_approval()["reviewedFiles"]
    phase9 = phase9_approval()["reviewedFiles"]
    phase10 = phase10_approval()["reviewedFiles"]
    phase11 = phase11_approval()["reviewedFiles"]
    phase12 = phase12_approval()["reviewedFiles"]
    phase13 = phase13_approval()["reviewedFiles"]
    phase14 = phase14_approval()["reviewedFiles"]
    phase15 = phase15_approval()["reviewedFiles"]
    phase16 = (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files()))))
    for path, record in records.items():
        require(state(expected.get(path)) == record["origin"],
                f"Reviewed P4 origin differs from immutable checkpoint: {path}")
        for label, value in (("committed", state(committed.get(path))),
                             ("staged", state(index.get(path))),
                             ("working-tree", historical_working_state(root, path, working_projection))):
            permitted = record["approved"] + phase6.get(path, {}).get("approved", []) + phase7.get(path, {}).get("approved", []) + phase8.get(path, {}).get("approved", []) + phase9.get(path, {}).get("approved", []) + phase10.get(path, {}).get("approved", []) + phase11.get(path, {}).get("approved", []) + phase12.get(path, {}).get("approved", []) + phase13.get(path, {}).get("approved", []) + phase14.get(path, {}).get("approved", []) + phase15.get(path, {}).get("approved", []) + phase16.get(path, {}).get("approved", [])
            require(value in permitted, f"Unreviewed P4 {label} state: {path}")


def check_retirement(root: Path, approval: dict) -> int:
    retirement = approval.get("legacyRetirement")
    if retirement is None:
        return 0
    path = retirement["inventory"]
    require(path == "nexus-migration/dart-retirement-inventory.json", "Unexpected retirement inventory path")
    inventory_path = root / path
    require(not inventory_path.is_symlink() and sha256(inventory_path) == retirement["inventorySHA256"],
            "Retirement inventory differs from reviewed archive")
    inventory = json.loads(inventory_path.read_text())
    require(inventory["schemaVersion"] == 1 and inventory["state"] == "retired from active source; retained in archive tag",
            "Retirement inventory is not finalized")
    require(inventory["archiveTag"] == "nexus-pre-feed-rust-20261021" and
            inventory["archiveCommit"] == approval["parentCommit"] and
            git(root, "rev-parse", inventory["archiveTag"]).decode().strip() == approval["parentCommit"],
            "Retirement archive tag does not preserve the reviewed source")
    archived = {p: state for p, state in tree(root, inventory["archiveTag"]).items()
                if p.startswith(("nexus-chat-flutter/", "lib/", "test/"))}
    entries = inventory["paths"]
    require(len(entries) == inventory["trackedFileCount"] == len(archived) and
            {entry["path"] for entry in entries} == set(archived), "Retirement path inventory is incomplete")
    for entry in entries:
        name = entry["path"]
        require(archived[name] == (entry["mode"], entry["gitBlob"]), f"Archived Git object differs: {name}")
        record = approval["reviewedFiles"].get(name)
        require(record is not None and record["origin"] == {"mode": entry["mode"], "sha256": entry["sha256"]} and
                record["approved"] == [record["origin"], None], f"Retirement is not an exact deletion: {name}")
        require(working_state(root / name) is None, f"Retired source reappeared in the active checkout: {name}")
    require(inventory["dartFileCount"] == sum(p.endswith(".dart") for p in archived), "Retired Dart count differs")
    return len(entries)


def reviewed_document(path: str, expected: dict) -> bool:
    return path in REVIEWED_DOCUMENTS and path in expected


def validate_document_bytes(path: str, data: bytes, approval: dict) -> None:
    require(hashlib.sha256(data).hexdigest() in approval["reviewedDocuments"][path],
            f"Unreviewed repository documentation content: {path}")


def compare_snapshot(expected: dict, actual: dict, label: str, reviewed: set[str] | None = None) -> None:
    reviewed = reviewed or set()
    changed = [path for path in sorted(expected.keys() | actual.keys())
               if not allowed(path) and path not in reviewed and not reviewed_document(path, expected) and expected.get(path) != actual.get(path)]
    require(not changed, f"Protected {label} paths changed: " + ", ".join(changed[:30]))


# The independent app entry follows a separate lineage from the retained native
# patches. Verify its complete file generation before comparing older snapshots.
APP_ENTRY_PARENT = "b068941a4df7a25693d26b2d7a2b2664bb8175be"
APP_ENTRY_SOURCES = {
    # Only the app target's two Release/Debug version fields changed for build 260.
    "nexus-chat-swift/Nexus.xcodeproj/project.pbxproj": (
        "338d5484bb575760f615708bc0db9ce702e2d51979ebd8f3df06dc3e9ef50749",
        "6724b073a454f7694bfb6177133c6ea6562234f5749758ba0307ab3c063bd269",
    ),
    "nexus-chat-swift/NexusApp/Info.plist": "14268c534d34a81ad130917ed9dc2972528d4ee6acd1ff796a44282ae0e8028c",
    "nexus-chat-swift/NexusApp/NexusApp.swift": "11dfea8a4aa6434d9aaedef23a6dad21913ca4126b7a520bd68f58b30b4cfa0d",
    "nexus-chat-swift/NexusApp/LocalAccountsView.swift": "0653e4114c94dc66ee519a145faab76182dc89c226933ea6220e925a7dbabeb0",
}


# The previous package and query reviews overlap this generation. Project only
# a fully verified REST generation back to its real parent for those checks.
REST_TEXT_PARENT = "526f8b7522a6f84826636d8c2017dfe3abe6559e"
REST_TEXT_PARENT_TREE = "65c0cc343052ce543ee7e1b960f6004500d3e235"
REST_TEXT_SOURCES = {
    "nexus-chat-swift/Package.swift": "d1c54b135b81f17be90ff749e263048716ed147a1f482559438d97355855fc28",
    "nexus-chat-swift/Sources/NexusMessaging/LiveMessagingRemoteAPI.swift": "5481a5ed0cc95145f465f4aef2834e333d9b67bd7a6f36b7a8b55e3c8611575c",
    "nexus-chat-swift/Sources/NexusMessaging/MessageCommitReconciliation.swift": "72c78c45b39176063242d290bff6c9401827b63be87912a4d1a20189a64be1fb",
    "nexus-chat-swift/Sources/NexusMessaging/MessagingRepository.swift": "0d785046df7ed602735ed16a1f86c890cf2dc83fb96c2874097fb3fdec1068bf",
    "nexus-chat-swift/Sources/NexusNetworking/AccountScopedHTTPClient.swift": "0ec917518d3c701b982f64ba4bf994250a7c3890036f02d6d96c996d291b541c",
    "nexus-chat-swift/Sources/NexusNetworking/HTTPTypes.swift": "704446556f5b4598c2e924938b4c536654d2f9a1a197efc6594f86e19c074578",
    "nexus-chat-swift/Sources/NexusNetworking/LiveAPIClient.swift": "e45a54323b532a663266deeac92c1be340dc9febdeb6b38f3a44fcfdb64de716",
    "nexus-chat-swift/Sources/NexusPersistence/NexusDatabase.swift": "f228d156efc0ba5f73e95296f573b8837440fba19cdcad4723c1260393f0ae8c",
    "nexus-chat-swift/Sources/NexusPersistence/RESTTextDispatch.swift": "d649be264a6e26db4f65d27e77394578ba63f33556d3a255ca08f86247cd8d65",
    "nexus-chat-swift/Tests/NexusMessagingTests/BackendHandoff0061MessageReconciliationTests.swift": "17438dd063ab7f1e394b9739b4bf2af13f0e5d903c40afd66633c24c7baf6faf",
    "nexus-chat-swift/Tests/NexusNetworkingTests/NexusNetworkingTests.swift": "88a4d80826d3e8e979081038500bcd5470620dddba039bd7787d47c583cdcfe8",
}


ATTACHMENT_PARENT = "4247e363c2251940b497b56e98fed79f6df7059d"
ATTACHMENT_PARENT_TREE = "e14727831a514069a626242a76ce62061dec3e0b"
ATTACHMENT_SOURCES = {
    "nexus-chat-swift/Sources/NexusMessaging/LiveMessagingRemoteAPI.swift": "e0d617d7e71b5386ba1ef7ad4a95e8e698c481324e5d4baeab48c56693b9b649",
    "nexus-chat-swift/Sources/NexusMessaging/MessageCommitReconciliation.swift": "56e23c3aa5dea5e74680d4f60c13801f68257fe820fd4962a33e2b4e973d2100",
    "nexus-chat-swift/Sources/NexusMessaging/MessagingAttachments.swift": "33851180e62769292a5966c5304ec6250e8ef588214ac023e20120b27f7d6a95",
    "nexus-chat-swift/Sources/NexusMessaging/MessagingRepository.swift": "07ea58b38365cd15d68f9e5d9267987ea90eacdabbee34480b30e65d95c7e1b3",
    "nexus-chat-swift/Sources/NexusPersistence/NexusDatabase.swift": "c8db60826af4bdfce89eb9f0fc8a31922d5565b2285a4823155883bc5a44ce7a",
    "nexus-chat-swift/Tests/NexusMessagingTests/NexusMessagingTests.swift": "c59de29347f39c8def38c7b7268d636f35fe47f374bac5e82d9c164c0c8eac85",
    "nexus-chat-swift/Tests/NexusMessagingTests/OrdinaryAttachmentOutboxTests.swift": "f71737bb4da2648844dc924c98d535cdb77bd8fd72244fa50da0c9cd9331ad68",
}


def source_parent(root: Path, commit: str, expected_tree: str, label: str) -> dict:
    require(git(root, "rev-parse", commit + "^{tree}").decode().strip() == expected_tree,
            f"{label} checkpoint tree differs")
    git(root, "merge-base", "--is-ancestor", commit, "HEAD")
    return tree(root, commit)


def rest_text_parent(root: Path) -> dict:
    return source_parent(root, REST_TEXT_PARENT, REST_TEXT_PARENT_TREE, "REST text")


def source_projection(root, parent, sources, group, label, snapshot, previous, working_projection=None):
    """Project a verified complete successor back to its checkpoint for older reviews."""
    origins = {}
    successor = set()
    for name, digest in sources.items():
        origin = blob_state(root, parent.get(name))
        after = {"mode": "100644", "sha256": digest}
        require(origin != after, f"Unchanged {group} approval: {name}")
        current = (historical_working_state(root, name, working_projection) if snapshot is None
                   else blob_state(root, snapshot.get(name)))
        if current == after:
            successor.add(name)
        else:
            require(current == origin or current in previous.get(name, []),
                    f"Unreviewed {group} {label} source: {name}")
        origins[name] = origin
    require(not successor or successor == set(origins), f"Mixed {group} generation in {label}")
    return origins if successor else {}


def rest_text_projection(root: Path, parent: dict, label: str, snapshot: dict | None = None,
                         working_projection=None) -> dict:
    historical = networking_query_approval()["reviewedFiles"] | app_package_approval()["reviewedFiles"]
    previous = {name: record["approved"] for name, record in historical.items()}
    return source_projection(root, parent, REST_TEXT_SOURCES, "REST text", label, snapshot, previous,
                             working_projection)


def attachment_checkpoint(root: Path, rest_parent: dict) -> tuple[dict, dict]:
    parent = source_parent(root, ATTACHMENT_PARENT, ATTACHMENT_PARENT_TREE, "Attachment receipts")
    # Overlapping files also have an earlier generation validated by the REST text guard.
    previous = {name: [blob_state(root, rest_parent.get(name))]
                for name in ATTACHMENT_SOURCES.keys() & REST_TEXT_SOURCES.keys()}
    return parent, previous


ATTACHMENT_DISPATCH_PARENT = "dd858051e46b1a2e6dea4e2a65a92fa749f7b0ee"
ATTACHMENT_DISPATCH_TREE = "e05b4f51e1bf3a9967e16c7968189723b41195f5"
ATTACHMENT_DISPATCH_SOURCES = {
    "nexus-chat-swift/Sources/NexusMessaging/LiveMessagingRemoteAPI.swift": "286cd0b7bc69b74fb03a8bf171ab4dfc76de73bcacf7869cffeff37e5253dce0",
    "nexus-chat-swift/Sources/NexusMessaging/MessagingRepository.swift": "546f0ad577e767309569781cb824a23b8c329d2eba6ccb2697aa61b8b75acf84",
    "nexus-chat-swift/Sources/NexusPersistence/NexusDatabase.swift": "a37e341fdeace536635c832381ab5d3fa2da84629eb03c1e6b6bf0db4b604143",
    "nexus-chat-swift/Sources/NexusPersistence/RESTAttachmentDispatch.swift": "c6a8a94c6b04e0198ebc86d977e9914ef663d6ce0c4d5c727fd91028d545cf10",
    "nexus-chat-swift/Tests/NexusMessagingTests/BackendHandoff0061MessageReconciliationTests.swift": "983955b25df2e23ea6450d56edf91f8341e70e443bb3b9eb017316c54bb82679",
    "nexus-chat-swift/Tests/NexusMessagingTests/OrdinaryAttachmentOutboxTests.swift": "df384e386cd9a5e904796db2696ae24f2bc48dbafa31f5987a5675613d6d3983",
    "nexus-chat-swift/Tests/NexusPersistenceTests/RESTAttachmentDispatchTests.swift": "2bf1ea491667b3698b532bedbfac5fd1af5d7a7be2720404b14ea48c6486fdb0",
}


def messaging_source_history(root, rest_parent, view, snapshot=None, working_projection=None):
    """Validate newest-to-oldest for both actual source files and committed Git views."""
    receipt_parent, earlier_receipts = attachment_checkpoint(root, rest_parent)
    working = dict(working_projection or {})
    if ATTACHMENT_DISPATCH_SOURCES:
        dispatch_parent = source_parent(root, ATTACHMENT_DISPATCH_PARENT, ATTACHMENT_DISPATCH_TREE,
                                        "attachment dispatch")
        previous = {}
        for name in ATTACHMENT_DISPATCH_SOURCES:
            if name in REST_TEXT_SOURCES or name in ATTACHMENT_SOURCES:
                previous[name] = [blob_state(root, rest_parent.get(name)), blob_state(root, receipt_parent.get(name))]
        dispatch = source_projection(root, dispatch_parent, ATTACHMENT_DISPATCH_SOURCES, "attachment dispatch",
                                     view, snapshot, previous, working)
        if snapshot is None:
            working.update(dispatch)
        else:
            project_paths(snapshot, dispatch_parent, dispatch)
    receipts = source_projection(root, receipt_parent, ATTACHMENT_SOURCES, "attachment receipts",
                                 view, snapshot, earlier_receipts, working)
    if snapshot is None:
        working.update(receipts)
    else:
        project_paths(snapshot, receipt_parent, receipts)
    rest = rest_text_projection(root, rest_parent, view, snapshot, working)
    if snapshot is not None:
        project_paths(snapshot, rest_parent, rest)
    return rest


def historical_working_state(root: Path, name: str, projection: dict | None):
    if projection is not None and name in projection:
        return projection[name]
    return working_state(root / name)


def project_paths(snapshot: dict, parent: dict, names) -> None:
    for name in names:
        if name in parent:
            snapshot[name] = parent[name]
        else:
            snapshot.pop(name, None)


AUTH_PRESENTATION_TEST_SOURCES = {
    "nexus-chat-swift/Tests/NexusAuthTests/AuthRepositoryInjectionTests.swift": "9617eb4723db5dbac6e3deb0b7877ae371c2f90a7c17bd6ca164712013261170",
}


PREVIEW_SHELL_SOURCES = {
    "nexus-chat-swift/Sources/NexusAppFeature/NexusAppRootView.swift": "3a0d9a79126f4d41f2a2649b711cbbea6ce75a6bdb9cd0acb703dfa9d1bab888",
}


PERSONAL_PEER_PARENT = "84f983c2f89a7a95b249cef0b9dfa576dcc7f294"
PERSONAL_PEER_PARENT_TREE = "2806c72674fa31a105cdf773606722d1e20e3ce0"
PERSONAL_PEER_SOURCES = {
    "nexus-chat-swift/Sources/NexusAppFeature/NexusAppCoordinator.swift": "1e7297921cf23a9acdbf3eec05387d0a6b28b6262457b29223c42b32f43857b1",
    "nexus-chat-swift/Sources/NexusCalls/OutgoingCallTargetResolver.swift": "ae067971a3c432278adf3da3a84cffcf985d523577c7b2305b1493454b46dff5",
    "nexus-chat-swift/Sources/NexusChatList/PersonalChatService.swift": "178dceb2e0833958379aadc9c9dd229914dcd41ed16d6324b72c8f9532f7027f",
    "nexus-chat-swift/Tests/NexusAppFeatureTests/ChatListLocalProjectionTests.swift": "f96786065a4b5d9f17ea60a71e09b30112068db9344e464c3ae34d0bd8001028",
    "nexus-chat-swift/Tests/NexusCallsTests/NexusCallsTests.swift": "074fec50cc23ef554b6dd45528f6b0ef89eec7fbd44aa5087d81e6ad2bdbaea8",
    "nexus-chat-swift/Tests/NexusChatListTests/ChatListVerticalSliceTests.swift": "6947d67c53be700a0359afd325a7ba17200ada48dad86c67e0226dcffd6d578b",
}


def project_personal_peers(root, committed, index, reviewed, working_projection=None):
    parent = source_parent(root, PERSONAL_PEER_PARENT, PERSONAL_PEER_PARENT_TREE, "Personal chat participants")
    previous = {name: reviewed[name]["approved"] for name in PERSONAL_PEER_SOURCES.keys() & reviewed.keys()}
    working = source_projection(root, parent, PERSONAL_PEER_SOURCES, "personal chat participants",
                                "working-tree", None, previous, working_projection)
    for label, snapshot in (("committed", committed), ("staged", index)):
        origins = source_projection(root, parent, PERSONAL_PEER_SOURCES, "personal chat participants",
                                    label, snapshot, previous)
        project_paths(snapshot, parent, origins)
    return working


CHAT_LIST_SOURCES = {
    "nexus-chat-swift/Sources/NexusChatList/ChatListRepository.swift": "29ce7b1343221cfc9790a26d00a1faae4005d781dcb2238c2d92151e2ce025a3",
    "nexus-chat-swift/Tests/NexusChatListTests/ChatCachePrivacyTests.swift": "56d9f18bc2c0d4d461bb64a9f81be8f70e698ba2e36a73585a50b6c2c8a95313",
}

COMPOSER_INPUT_PARENT = "d86e39e7a13657349e24cf872e270565b94c7879"
COMPOSER_INPUT_TREE = "7cc9c5de3c0a051f4ac5e8618df808702d32544c"
COMPOSER_INPUT_SOURCES = {
    "nexus-chat-swift/Sources/NexusMessaging/ComposerTextInput.swift": "5161d49f33d3ddae0b1b078ade5d95a1ab3039ac401bf8973b65b4c13981f92e",
    "nexus-chat-swift/Sources/NexusMessaging/NexusConversationView.swift": "ac54d86a297c0cc9c2069535ed98bba3acdfd4f9b3f794d80f2abd656facdd89",
    "nexus-chat-swift/Tests/NexusMessagingTests/ComposerTextEditingTests.swift": "b044420588c4c763f3648d546256ee3acbb449d69b89a3dbd79fa341c76368c6",
    "nexus-chat-swift/NexusUITests/NexusChatListSmokeUITests.swift": "1d51b7210428cb87bf6eb1e5f0c29869817c74d2bb74db80267d3d1fd24bd7c5",
}


def verify_source_generation(root: Path, committed: dict, index: dict, parent: dict, sources: dict, label: str,
                             working_projection=None) -> None:
    generations = {"committed": set(), "staged": set(), "working-tree": set()}
    for name, digest in sources.items():
        origin = blob_state(root, parent.get(name))
        hashes = (digest,) if isinstance(digest, str) else digest
        approved = [{"mode": "100644", "sha256": value} for value in hashes]
        for view, current in (("committed", blob_state(root, committed.get(name))),
                              ("staged", blob_state(root, index.get(name))),
                              ("working-tree", historical_working_state(root, name, working_projection))):
            require(current == origin or current in approved, f"Unreviewed {label} {view} source: {name}")
            generations[view].add(current in approved)
    for view, values in generations.items():
        require(len(values) == 1, f"Mixed {label} generation in {view}")
    for snapshot in (committed, index):
        project_paths(snapshot, parent, sources)


def verify_app_entry(root: Path, committed: dict, index: dict) -> None:
    verify_source_generation(root, committed, index, tree(root, APP_ENTRY_PARENT), APP_ENTRY_SOURCES, "independent app entry")


def check_tree_boundary(root: Path, checkpoint: str) -> dict:
    expected = tree(root, checkpoint)
    require(not any(allowed(path) for path in expected), "Migration paths already exist at checkpoint; baseline must precede this phase.")
    approval4 = phase4_approval()
    records = approval4["reviewedFiles"]
    retired_count = check_retirement(root, approval4)
    reviewed = set(records) | set(phase6_approval()["reviewedFiles"]) | set(phase7_approval()["reviewedFiles"]) | set(phase8_approval()["reviewedFiles"]) | set(phase9_approval()["reviewedFiles"]) | set(phase10_approval()["reviewedFiles"]) | set(phase11_approval()["reviewedFiles"]) | set(phase12_approval()["reviewedFiles"]) | set(phase13_approval()["reviewedFiles"]) | set(phase14_approval()["reviewedFiles"]) | set(phase15_approval()["reviewedFiles"]) | set((phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files())))))
    committed = tree(root, "HEAD")
    index = {}
    for entry in nul_paths(git(root, "ls-files", "--stage", "-z")):
        header, path = entry.split("\t", 1)
        mode, object_id, stage = header.split()
        require(stage == "0", f"Unmerged index entry: {path}")
        index[path] = (mode, object_id)
    independent_app = APP_ENTRY_SOURCES if checkpoint == CHECKPOINT else {}
    verified_app_paths = set(independent_app)
    rest_working = {}
    peer_working = {}
    feed_working = {}
    auth_test_origins = {}
    rest_generations = {}
    e2ee_working = {}
    ci_working = {}
    readme_working = {}
    if checkpoint == CHECKPOINT:
        if "README.md" in records:
            readme_working = project_root_readme(root, committed, index)
            verified_app_paths.update(readme_working)
        composer_parent = source_parent(root, COMPOSER_INPUT_PARENT, COMPOSER_INPUT_TREE, "chat composer")
        verify_source_generation(root, committed, index, composer_parent, COMPOSER_INPUT_SOURCES, "chat composer")
        verified_app_paths.update(COMPOSER_INPUT_SOURCES)
        ci_working = project_loopback_ci(root, committed, index, records)
        verified_app_paths.update(ci_working)
        feed_working = project_feed_history(root, (("committed", committed), ("staged", index)))
        verified_app_paths.update(feed_working)
        peer_working = project_personal_peers(root, committed, index, records, feed_working)
        verified_app_paths.update(PERSONAL_PEER_SOURCES)
        e2ee_working = project_e2ee_update(root, committed, index)
        verified_app_paths.update(E2EE_DECEMBER_ARTIFACTS)
        if independent_app:
            verify_app_entry(root, committed, index)
        verify_source_generation(root, committed, index, expected, CHAT_LIST_SOURCES, "authenticated chat list", feed_working)
        verified_app_paths.update(CHAT_LIST_SOURCES)
        verify_source_generation(root, committed, index, expected, PREVIEW_SHELL_SOURCES, "preview shell")
        verified_app_paths.update(PREVIEW_SHELL_SOURCES)
        # This test was added in P15. Check its actual committed, indexed and
        # on-disk states before presenting that original generation to P15.
        auth_parent = tree(root, PHASE16_PARENT)
        verify_source_generation(root, committed, index, auth_parent, AUTH_PRESENTATION_TEST_SOURCES,
                                 "auth presentation test")
        auth_test_origins = {name: blob_state(root, auth_parent[name]) for name in AUTH_PRESENTATION_TEST_SOURCES}
        verified_app_paths.update(AUTH_PRESENTATION_TEST_SOURCES)
        parent = rest_text_parent(root)
        rest_working = messaging_source_history(root, parent, "working-tree", working_projection=feed_working)
        rest_generations["working-tree"] = bool(rest_working)
        for label, snapshot in (("committed", committed), ("staged", index)):
            rest_generations[label] = bool(messaging_source_history(root, parent, label, snapshot))
        # Actual files in each of the three views were checked above; their
        # historical group constraints are checked below on the projected views.
        verified_app_paths.update(REST_TEXT_SOURCES)
        verified_app_paths.update(ATTACHMENT_SOURCES)
        verified_app_paths.update(ATTACHMENT_DISPATCH_SOURCES)
    compare_snapshot(expected, committed, "committed", reviewed)
    compare_snapshot(expected, index, "staged", reviewed)
    check_reviewed_files(root, expected, committed, index, records, feed_working | rest_working | peer_working | ci_working | readme_working)
    documents = [path for path in REVIEWED_DOCUMENTS if path in expected and path not in reviewed]
    if documents:
        approval = phase3_approval()
        for path in documents:
            require(expected[path][0] == "100644", f"Unexpected baseline document mode: {path}")
            for label, snapshot in (("committed", committed), ("staged", index)):
                require(path in snapshot and snapshot[path][0] == "100644",
                        f"Reviewed document deleted or mode changed in {label}: {path}")
                validate_document_bytes(path, git(root, "cat-file", "blob", snapshot[path][1]), approval)
            document = root / path
            require(document.is_file() and not document.is_symlink() and document.stat().st_mode & 0o111 == 0,
                    f"Reviewed document missing, symlink or executable: {path}")
            validate_document_bytes(path, document.read_bytes(), approval)
    for entry in nul_paths(git(root, "ls-files", "-v", "-z")):
        flag, path = entry[0], entry[2:]
        require(allowed(path) or (not flag.islower() and flag != "S"),
                f"Protected path is hidden by assume-unchanged/skip-worktree: {path}")
    dirty = nul_paths(git(root, "-c", "core.filemode=true", "diff-files", "--name-only", "-z",
                          "--no-ext-diff", "--ignore-submodules=dirty", "--"))
    dirty = [path for path in dirty if path not in verified_app_paths]
    require(not any(not allowed(path) and path not in reviewed and not reviewed_document(path, expected) for path in dirty),
            "Protected working-tree paths changed: " + ", ".join(path for path in dirty if not allowed(path) and path not in reviewed and not reviewed_document(path, expected)))
    new = nul_paths(git(root, "ls-files", "--others", "--exclude-standard", "-z"))
    new = [path for path in new if path not in verified_app_paths]
    require(not any(not allowed(path) and path not in reviewed for path in new),
            "New paths outside migration boundary: " + ", ".join(path for path in new if not allowed(path) and path not in reviewed))
    check_phase5_protection(root, committed, index, dirty, new)
    check_phase6_protection(root, committed, index, dirty, new)
    check_phase7_protection(root, committed, index, dirty, new)
    check_phase8_protection(root, committed, index, dirty, new)
    check_phase9_protection(root, committed, index, dirty, new)
    check_phase10_protection(root, committed, index, dirty, new, readme_working)
    check_phase11_protection(root, committed, index, dirty, new, readme_working)
    check_phase12_protection(root, committed, index, dirty, new, readme_working)
    check_phase13_protection(root, committed, index, dirty, new, readme_working)
    check_phase14_protection(root, committed, index, dirty, new)
    check_phase15_protection(root, committed, index, dirty, new, auth_test_origins)
    check_phase16_protection(root, committed, index, dirty, new)
    check_security_20261109_protection(root, committed, index, dirty, new, e2ee_working)
    check_phase17_protection(root, committed, index, dirty, new)
    check_phase18_protection(root, committed, index, dirty, new)
    client_review = networking_query_approval()
    package_review = app_package_approval()
    app_changes = client_review["reviewedFiles"] | package_review["reviewedFiles"]
    p23 = phase23_approval()
    p23_files = p23["reviewedFiles"] | app_changes
    latest = phase22_approval()["reviewedFiles"] | p23_files
    later = phase21_approval()["reviewedFiles"] | latest
    check_native_transition(root, committed, index, dirty, new, phase19_approval(), "P19",
                            phase20_approval()["reviewedFiles"] | later, feed_working)
    check_native_transition(root, committed, index, dirty, new, phase20_approval(), "P20", later, feed_working)
    check_native_transition(root, committed, index, dirty, new, phase21_approval(), "P21", latest, feed_working)
    check_native_transition(root, committed, index, dirty, new, phase22_approval(), "P22", p23_files, feed_working)
    check_native_transition(root, committed, index, dirty, new, p23, "P23", app_changes, feed_working,
                            rest_generations=rest_generations or None)
    check_native_transition(root, committed, index, dirty, new, client_review, "Networking query",
                            latest_native_reviewed_files(), feed_working | rest_working)
    check_native_transition(root, committed, index, dirty, new, package_review, "App package",
                            latest_native_reviewed_files(), feed_working | rest_working)
    # A removed, initialized submodule must not be treated like an intentionally
    # uninitialized CI checkout; an existing checkout must remain at its gitlink.
    for path, (mode, object_id) in expected.items():
        if mode != "160000":
            continue
        native = root / path
        require(not native.is_symlink(), f"Submodule path became a symlink: {path}")
        if (native / ".git").exists():
            require(git(native, "rev-parse", "HEAD").decode().strip() == object_id,
                    f"Initialized submodule moved from checkpoint: {path}")
    return {"baselineTrackedPaths": len(expected), "protectedTrackedPaths": len(expected) - len(documents) - len(set(expected).intersection(reviewed)), "reviewedIntegrationPaths": len(reviewed), "archivedRetiredPaths": retired_count, "nativePatchedWorktree": "allowed; canonical patch replay is a separate check"}


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_baseline(root: Path) -> dict:
    baseline_path = root / "nexus-migration/baseline.json"
    require(sha256(baseline_path) == BASELINE_SHA256, "Immutable pre-migration baseline changed")
    baseline = json.loads(baseline_path.read_text())
    require(baseline.get("schemaVersion") == 1, "Unsupported baseline schema")
    checkpoint = baseline["checkpoint"]
    require(checkpoint["commit"] == CHECKPOINT and checkpoint["tree"] == CHECKPOINT_TREE,
            "Checkpoint pin changed")
    require(git(root, "rev-parse", CHECKPOINT + "^{tree}").decode().strip() == CHECKPOINT_TREE,
            "Checkpoint history missing or tree differs; use checkout fetch-depth: 0")
    require(baseline["allowedNewPrefixes"] == list(BASELINE_ALLOWED_PREFIXES) and baseline["allowedNewFiles"] == list(BASELINE_ALLOWED_FILES),
            "Allowed migration paths changed")
    approval = phase3_approval()
    phase4 = phase4_approval()
    for path in REVIEWED_DOCUMENTS:
        original_hash = hashlib.sha256(git(root, "show", CHECKPOINT + ":" + path)).hexdigest()
        require(approval["reviewedDocuments"][path][0] == original_hash,
                f"Reviewed documentation original differs from checkpoint: {path}")
    native = baseline["native"]
    require(native["gitlinkPath"] == "telegram-ios" and native["upstreamCommit"] == NATIVE_PIN, "Native pin changed")
    require(tree(root, CHECKPOINT)["telegram-ios"] == ("160000", NATIVE_PIN), "Checkpoint native gitlink differs")
    protected = native["patches"] | native["sourceManifest"]["files"]
    feed_working = {}
    if protected.keys() & (phase25_approval()["sourceSHA256"].keys() | phase25_accessibility_approval()["sourceSHA256"].keys() | phase26_approval()["sourceSHA256"].keys() | phase27_approval()["sourceSHA256"].keys() | phase28_approval()["sourceSHA256"].keys() | phase29_approval()["sourceSHA256"].keys() | phase30_approval()["sourceSHA256"].keys() | phase31_approval()["sourceSHA256"].keys() | phase32_approval()["sourceSHA256"].keys()):
        feed_working = project_feed_history(root)
    rest_working = {}
    if protected.keys() & REST_TEXT_SOURCES.keys():
        parent = rest_text_parent(root)
        rest_working = messaging_source_history(root, parent, "working-tree", working_projection=feed_working)
    for path, expected_hash in protected.items():
        require(not Path(path).is_absolute() and ".." not in Path(path).parts, "Unsafe baseline path")
        checkpoint_hash = hashlib.sha256(git(root, "show", CHECKPOINT + ":" + path)).hexdigest()
        require(checkpoint_hash == expected_hash, f"Immutable source/patch checkpoint differs: {path}")
        if path in phase4["reviewedFiles"]:
            permitted = phase4["reviewedFiles"][path]["approved"] + phase6_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase7_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase8_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase9_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase10_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase11_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase12_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase13_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase14_approval()["reviewedFiles"].get(path, {}).get("approved", []) + phase15_approval()["reviewedFiles"].get(path, {}).get("approved", []) + (phase16_approval()["reviewedFiles"] | (security_20261109_approval()["reviewedFiles"] | (phase17_approval()["reviewedFiles"] | (phase18_approval()["reviewedFiles"] | latest_native_reviewed_files())))).get(path, {}).get("approved", [])
            require(working_state(root / path) in permitted,
                    f"Unreviewed current source/patch SHA256: {path}")
        elif path in PHASE15_BASELINE_FILES or path in networking_query_approval()["reviewedFiles"]:
            label, latest = (("P15 baseline Auth", phase15_approval()) if path in PHASE15_BASELINE_FILES
                             else ("Networking query", networking_query_approval()))
            record = latest["reviewedFiles"][path]
            require(record["origin"] == {"mode": "100644", "sha256": expected_hash},
                    f"{label} origin differs from immutable source: {path}")
            require(blob_state(root, tree(root, latest["parentCommit"]).get(path)) == record["origin"],
                    f"{label} parent origin differs: {path}")
            require(historical_working_state(root, path, rest_working) in record["approved"], f"Unreviewed {label} source: {path}")
        elif path in rest_working or path in feed_working:
            # REST predates the Feed generations on shared files such as NexusDatabase.
            origin = (feed_working | rest_working)[path]
            require(origin == {"mode": "100644", "sha256": expected_hash}, f"Projected origin differs from immutable source: {path}")
        else:
            require(sha256(root / path) == expected_hash, f"Protected source/patch SHA256 differs: {path}")
    # Receipts are private ignored historical evidence; require only safe paths
    # and digests here. CI must not fetch or print their signing/account metadata.
    receipts = baseline["historicalBuildEvidence"]["receiptSHA256"]
    for path, digest in receipts.items():
        require(path.startswith("telegram-integration/.local/testflight/1.1.0-259/") and
                ".." not in Path(path).parts and re.fullmatch(r"[a-f0-9]{64}", digest), "Invalid historical receipt reference")
    return baseline


def strip_rust_comments_and_strings(source: str) -> str:
    """Conservative lexer for boundary tokens; nested comments are supported."""
    pattern = re.compile(r'//[^\n]*|/\*|r(#+)?"|"')
    output = []
    cursor = 0
    while match := pattern.search(source, cursor):
        output.append(source[cursor:match.start()])
        token = match.group()
        if token.startswith("//"):
            cursor = match.end()
        elif token == "/*":
            depth, cursor = 1, match.end()
            while depth:
                nested = re.search(r"/\*|\*/", source[cursor:])
                require(nested is not None, "Unclosed Rust block comment")
                cursor += nested.end()
                depth += 1 if nested.group() == "/*" else -1
        else:
            delimiter = '"' + (match.group(1) or "") if token.startswith("r") else '"'
            cursor = match.end()
            if token.startswith("r"):
                end = source.find(delimiter, cursor)
                require(end >= 0, "Unclosed Rust raw string")
                cursor = end + len(delimiter)
            else:
                end = re.search(r'(?:\\.|[^"\\])*"', source[cursor:], re.S)
                require(end is not None, "Unclosed Rust string")
                cursor += end.end()
        output.append(" ")
    output.append(source[cursor:])
    return "".join(output)


def approved_dependencies() -> dict:
    path = Path(__file__).resolve().with_name("approved-dependencies.json")
    require(not path.is_symlink() and sha256(path) == DEPENDENCIES_SHA256,
            "Dependency approval record changed; review and explicitly repin the graph")
    previous = json.loads(path.read_text())
    require(previous["schemaVersion"] == 1, "Unsupported dependency approval schema")
    path = path.with_name("phase4-dependencies.json")
    require(not path.is_symlink() and sha256(path) == PHASE4_DEPENDENCIES_SHA256,
            "P4 dependency approval changed; review and explicitly repin the graph")
    approval = json.loads(path.read_text())
    require(approval["schemaVersion"] == 1 and approval["previousApprovalSHA256"] == DEPENDENCIES_SHA256,
            "P4 graph does not retain the immutable P2 approval")
    current = {(p["name"], p["version"]): p for p in approval["packages"]}
    require(all(current.get((p["name"], p["version"])) == p for p in previous["packages"]),
            "P4 changed an existing approved registry package")
    return approval


def check_lock(core: Path, approval: dict) -> None:
    path = core / "Cargo.lock"
    require(sha256(path) == approval["lockSHA256"], "Lockfile differs from the approved P4 graph")
    packages = tomllib.loads(path.read_text())["package"]
    external = [p for p in packages if p.get("source") is not None]
    expected = [{key: p[key] for key in ("name", "version", "source", "checksum")} for p in approval["packages"]]
    actual = [{key: p.get(key) for key in ("name", "version", "source", "checksum")} for p in external]
    require(sorted(actual, key=lambda p: (p["name"], p["version"])) == expected,
            "Lockfile registry packages/checksums differ from approval")
    local = [p for p in packages if p.get("source") is None]
    require(len(local) == 1 and local[0]["name"] == "nexus-core" and local[0]["version"] == "0.1.0",
            "Lockfile includes an unapproved local/legacy package")
    require(all(p["source"] == REGISTRY for p in external), "Only the approved crates.io source is permitted")


def check_rust_effects(source: str, relative: Path) -> None:
    """A conservative source gate, not a Rust compiler or filesystem sandbox."""
    # The ownership guard must distinguish its creating process from a forked
    # child before unlocking. Permit only this fully qualified, argument-free
    # identity read in the shared storage module; process imports, spawning,
    # termination, environment access and domain-level PID reads remain denied.
    if relative == Path("src/storage.rs"):
        source = re.sub(r"\bstd\s*::\s*process\s*::\s*id\s*\(\s*\)",
                        "nexus_current_process_identity()", source)
    parts = relative.parts
    storage = relative == Path("src/storage.rs") or parts[:2] == ("src", "storage")
    storage_test = len(parts) == 2 and parts[0] == "tests" and relative.name.startswith("storage_")
    filesystem = {"fs", "io", "path", "os"}
    ambient = {"env", "process", "thread"}
    forbidden = {"net"} | (set() if storage or storage_test else filesystem) | (set() if storage_test else ambient)
    # Include grouped use trees as well as fully qualified paths. Do not let a
    # root alias/glob hide an effect from this deliberately limited scanner.
    require(not re.search(r"\buse\s+(?:::)?std\s*(?:as\b|;|::\s*\*)", source),
            f"Root std aliases/globs are not permitted: {relative}")
    references = re.findall(r"\bstd\s*::\s*((?:[A-Za-z_]\w*\s*::\s*)*[A-Za-z_]\w*)", source)
    references += re.findall(r"\buse\s+(?:::)?std\s*::\s*\{([^;]*)\}\s*;", source)
    for reference in references:
        words = set(re.findall(r"[A-Za-z_]\w*", reference))
        require(not words.intersection(forbidden), f"Unapproved filesystem/network/process/environment effect: {relative}")
        require(not re.search(r"(?:^|[,{}])\s*(?:self\b|\*)", reference),
                f"Grouped std root alias/glob is not permitted: {relative}")
    # `os` exposes filesystem and socket APIs; allow only its concrete fs branch.
    for reference in references:
        if re.search(r"\bos\b", reference):
            require(re.search(r"\bos\s*::\s*(?:unix|windows)\s*::\s*fs\s*::", reference) is not None,
                    f"Only explicit std::os platform fs imports are permitted: {relative}")
    require(not re.search(r"\b(?:rusqlite|fs2)\b", source) or storage or storage_test,
            f"SQLite/file-lock dependency must remain inside storage or storage integration tests: {relative}")
    # Compiler environment/source expansion and root crate aliases would bypass
    # source isolation; ordinary strings (including SQL/JSON/URLs) are not paths.
    require(not re.search(r"\b(?:env|option_env|concat_idents)\s*!", source),
            f"Ambient compiler environment/source expansion is not permitted: {relative}")


def check_core_sources(core: Path) -> None:
    require(core.is_dir() and not core.is_symlink(), "Missing standalone nexus-core directory")
    for path in core.rglob("*"):
        if path.relative_to(core).parts[0] == "target":
            continue
        require(not path.is_symlink(), f"Core symlink is not permitted: {path.relative_to(core)}")
        require(path.name != "build.rs" and ".cargo" not in path.relative_to(core).parts,
                f"Core build script/configuration override is not permitted: {path.relative_to(core)}")
    manifest = tomllib.loads((core / "Cargo.toml").read_text())
    package = manifest["package"]
    require(package["name"] == "nexus-core" and package["version"] == "0.1.0" and
            package["edition"] == "2024" and package["rust-version"] == "1.85" and package.get("publish") is False,
            "Independent package identity, edition, MSRV or publish boundary changed")
    require(package.get("build", False) is False and "links" not in package and "workspace" not in package,
            "Core must not have a build script, native links or an external workspace")
    require(not any(key in manifest for key in ("patch", "replace")), "Core dependency overrides are not permitted")
    if workspace := manifest.get("workspace"):
        require(set(workspace) <= {"members", "default-members", "resolver"} and
                workspace.get("members") == ["."] and workspace.get("default-members", ["."]) == ["."] and
                workspace.get("resolver", "3") == "3", "Core workspace must contain only the current package")

    approval = approved_dependencies()
    require(manifest.get("dependencies") == approval["directDependencies"],
            "Direct dependencies/versions/features differ from the approved P2 graph")
    require(not manifest.get("features"), "Core feature switches are not approved")

    def no_extra_dependencies(value, root=False):
        if isinstance(value, dict):
            for key, child in value.items():
                if root and key == "dependencies":
                    continue
                require(not key.endswith("dependencies") or not child,
                        "Extra dev/build/target/workspace dependencies are not permitted")
                no_extra_dependencies(child)
        elif isinstance(value, list):
            for child in value:
                no_extra_dependencies(child)

    no_extra_dependencies(manifest, root=True)
    require(set(manifest.get("lib", {}).get("crate-type", [])) == {"rlib", "staticlib"}, "Core library types changed")
    require(manifest.get("lib", {}).get("path", "src/lib.rs") == "src/lib.rs", "Core library source must remain inside src/lib.rs")
    require(not any(key in manifest for key in ("bin", "example", "test", "bench")), "Explicit target source paths are not permitted")
    check_lock(core, approval)
    library = strip_rust_comments_and_strings((core / "src/lib.rs").read_text())
    require(re.search(r"#!\s*\[\s*forbid\s*\(\s*unsafe_code\s*\)\s*\]", library), "Core must forbid unsafe code at crate level")
    for path in sorted(core.rglob("*.rs")):
        if path.relative_to(core).parts[0] == "target":
            continue
        source = strip_rust_comments_and_strings(path.read_text())
        forbidden = re.search(r"\b(?:unsafe|extern|no_mangle)\b|#\s*\[[^]]*\b(?:export_name|link|path)\s*(?:=|\()|\binclude(?:_str|_bytes)?\s*!", source)
        require(forbidden is None, f"Core contains forbidden unsafe/FFI/external-source token in {path.relative_to(core)}")
        check_rust_effects(source, path.relative_to(core))


def validate_cargo_metadata(core: Path, metadata: dict, approval: dict) -> None:
    core = core.resolve()
    require(Path(metadata["workspace_root"]).resolve() == core.resolve(), "Cargo escaped the standalone core workspace")
    packages = metadata["packages"]
    local = [p for p in packages if p["source"] is None]
    require(len(local) == 1 and local[0]["name"] == "nexus-core" and local[0]["version"] == "0.1.0" and
            Path(local[0]["manifest_path"]).resolve() == core / "Cargo.toml",
            "Cargo graph includes a local/legacy package")
    require(metadata["workspace_members"] == [local[0]["id"]], "Unexpected workspace members")
    for target in local[0]["targets"]:
        require((set(target["kind"]) == {"rlib", "staticlib"} and
                 Path(target["src_path"]).resolve().is_relative_to(core / "src")) or
                (target["kind"] == ["test"] and Path(target["src_path"]).resolve().is_relative_to(core / "tests")),
                "Core target source/build script escaped the permitted library/tests")
    validate_registry_metadata(core, packages, approval)


def validate_registry_metadata(core: Path, packages: list[dict], approval: dict) -> None:
    expected = {(p["name"], p["version"]): p for p in approval["packages"]}
    external = [p for p in packages if p["source"] is not None]
    require(len(external) == len(expected) and {(p["name"], p["version"]) for p in external} == set(expected),
            "Cargo registry graph differs from approved packages")
    for package in external:
        approved = expected[(package["name"], package["version"])]
        require(package["source"] == approved["source"] == REGISTRY, "Unapproved Cargo registry/git source")
        manifest = Path(package["manifest_path"])
        require(not manifest.resolve().is_relative_to(core.parent) and sha256(manifest) == approved["manifestSHA256"],
                f"Dependency manifest differs from registry approval: {package['name']}")
        require(package["license"] == approved["license"], f"Declared dependency license changed: {package['name']}")
        targets = []
        for target in package["targets"]:
            if "custom-build" in target["kind"] or "proc-macro" in target["kind"]:
                source = Path(target["src_path"]).resolve()
                require(source.is_relative_to(manifest.parent.resolve()), "Dependency build target escaped its package")
                targets.append({"kind": target["kind"], "name": target["name"],
                                "path": str(source.relative_to(manifest.parent.resolve())), "sha256": sha256(source)})
        require(sorted(targets, key=lambda t: (t["kind"], t["name"])) == approved["buildTargets"],
                f"Unapproved dependency build script/procedural macro: {package['name']}")


def check_cargo_graph(core: Path) -> None:
    metadata = json.loads(command(["cargo", "metadata", "--manifest-path", "Cargo.toml", "--locked", "--offline", "--format-version", "1"], core))
    validate_cargo_metadata(core, metadata, approved_dependencies())


def check_ffi_sources(ffi: Path, approval: dict | None = None) -> None:
    if approval is None:
        approval = dict(phase3_approval())
        phase4 = phase4_approval()
        for key in ("ffiManifestSHA256", "ffiLockSHA256"):
            approval[key] = phase4[key]
    extra_modules = {Path(p) for p in phase4_approval().get("ffiSourceModules", []) +
                     phase5_approval().get("ffiSourceModules", []) + phase6_approval().get("ffiSourceModules", []) +
                     phase7_approval().get("ffiSourceModules", []) + phase8_approval().get("ffiSourceModules", []) + phase9_approval().get("ffiSourceModules", []) + phase10_approval().get("ffiSourceModules", []) + phase11_approval().get("ffiSourceModules", []) + phase12_approval().get("ffiSourceModules", []) + phase13_approval().get("ffiSourceModules", []) + phase14_approval().get("ffiSourceModules", []) + phase15_approval().get("ffiSourceModules", []) + phase16_approval().get("ffiSourceModules", [])}
    extra_modules.update(Path(p) for p in SERVER_FFI_MODULES)
    require(ffi.is_dir() and not ffi.is_symlink(), "Missing independent FFI workspace")
    require(sha256(ffi / "Cargo.toml") == approval["ffiManifestSHA256"],
            "FFI manifest differs from the reviewed boundary")
    require(sha256(ffi / "Cargo.lock") == approval["ffiLockSHA256"],
            "FFI lockfile differs from the reviewed graph")
    manifest = tomllib.loads((ffi / "Cargo.toml").read_text())
    expected_dependencies = {
        "nexus-core": {"path": "../nexus-core"},
        "serde": {"version": "=1.0.228", "features": ["derive"]},
        "serde_json": {"version": "=1.0.150", "features": ["arbitrary_precision"]},
    }
    require(manifest.get("dependencies") == expected_dependencies,
            "FFI may depend only on the new core and its approved JSON dependencies")
    require(manifest.get("profile", {}).get("release", {}).get("panic") == "unwind",
            "FFI panic containment requires unwind in its standalone release profile")
    packages = tomllib.loads((ffi / "Cargo.lock").read_text())["package"]
    core_lock = tomllib.loads((ffi.parent / "nexus-core/Cargo.lock").read_text())["package"]
    external = lambda values: sorted((p for p in values if p.get("source")), key=lambda p: (p["name"], p["version"]))
    require(external(packages) == external(core_lock), "FFI registry graph differs from the approved core graph")
    local = sorted((p["name"], p["version"]) for p in packages if not p.get("source"))
    require(local == [("nexus-core", "0.1.0"), ("nexus-core-ffi", "0.1.0")],
            "FFI lock includes an unapproved local package")
    for path in sorted(ffi.rglob("*")):
        relative = path.relative_to(ffi)
        if relative.parts[0] == "target":
            continue
        require(not path.is_symlink(), f"FFI symlink is not permitted: {relative}")
        require(path.name != "build.rs" and ".cargo" not in relative.parts,
                f"FFI build script/configuration override is not permitted: {relative}")
        if path.suffix != ".rs":
            continue
        source = strip_rust_comments_and_strings(path.read_text())
        require(relative in (Path("src/lib.rs"), Path("src/engine.rs"), Path("src/tests.rs")) or relative in extra_modules or
                (len(relative.parts) == 2 and relative.parts[0] == "tests"),
                f"Unreviewed FFI source module: {relative}")
        forbidden = r"#\s*\[[^]]*\b(?:export_name|link|path)\s*(?:=|\()|\binclude(?:_str|_bytes)?\s*!"
        require(not re.search(forbidden, source), f"FFI external-source/link escape: {relative}")
        if relative != Path("src/lib.rs"):
            require(not re.search(r"\b(?:unsafe|extern|no_mangle)\b", source),
                    f"Unsafe C ABI operations must remain in src/lib.rs: {relative}")
        require(not re.search(r"\b(?:env|option_env|concat_idents)\s*!", source),
                f"FFI compiler environment expansion is forbidden: {relative}")
        require(not re.search(r"\buse\s+(?:::)?std\s*(?:as\b|;|::\s*\*)", source),
                f"FFI root std alias/glob is forbidden: {relative}")
        references = re.findall(r"\bstd\s*::\s*((?:[A-Za-z_]\w*\s*::\s*)*[A-Za-z_]\w*)", source)
        references += re.findall(r"\buse\s+(?:::)?std\s*::\s*\{([^;]*)\}\s*;", source)
        denied = {"net", "os"}
        if relative.parts[0] != "tests" and relative != Path("src/tests.rs"):
            denied |= {"fs", "io", "env", "process", "thread"}
        for reference in references:
            require(not set(re.findall(r"[A-Za-z_]\w*", reference)).intersection(denied),
                    f"Unapproved FFI network/ambient effect: {relative}")
            require(not re.search(r"(?:^|[,{}])\s*(?:self\b|\*)", reference),
                    f"FFI grouped std root alias/glob is forbidden: {relative}")
        require(not re.search(r"\b(?:rusqlite|fs2)\b", source),
                f"FFI must access persistence through the core API: {relative}")
    if (ffi / "src/tests.rs").exists():
        library = strip_rust_comments_and_strings((ffi / "src/lib.rs").read_text())
        require(len(re.findall(r"\bmod\s+tests\s*;", library)) == 1 and
                re.search(r"#\s*\[\s*cfg\s*\(\s*test\s*\)\s*\]\s*mod\s+tests\s*;", library),
                "FFI src/tests.rs must be compiled only by #[cfg(test)] mod tests")
        engine = strip_rust_comments_and_strings((ffi / "src/engine.rs").read_text())
        require(not re.search(r"\bmod\s+tests\s*;", engine), "FFI test module must be owned by the cfg(test) library gate")


def validate_ffi_metadata(ffi: Path, metadata: dict, approval: dict) -> None:
    ffi = ffi.resolve()
    require(Path(metadata["workspace_root"]).resolve() == ffi, "FFI escaped its standalone workspace")
    local = [p for p in metadata["packages"] if p["source"] is None]
    expected = {"nexus-core": ffi.parent / "nexus-core", "nexus-core-ffi": ffi}
    require(len(local) == 2 and {p["name"] for p in local} == set(expected),
            "FFI metadata contains an unapproved local/legacy package")
    for package in local:
        base = expected[package["name"]]
        require(package["version"] == "0.1.0" and Path(package["manifest_path"]).resolve() == base / "Cargo.toml",
                "FFI local dependency identity/path changed")
        for target in package["targets"]:
            require((set(target["kind"]) == {"rlib", "staticlib"} and
                     Path(target["src_path"]).resolve().is_relative_to(base / "src")) or
                    (target["kind"] == ["test"] and Path(target["src_path"]).resolve().is_relative_to(base / "tests")),
                    "FFI build target escaped the approved library/tests")
    ffi_package = next(p for p in local if p["name"] == "nexus-core-ffi")
    require(metadata["workspace_members"] == [ffi_package["id"]], "FFI workspace has additional members")
    validate_registry_metadata(ffi, metadata["packages"], approval)


def check_ffi_graph(ffi: Path) -> None:
    metadata = json.loads(command(["cargo", "metadata", "--manifest-path", "Cargo.toml", "--locked", "--offline", "--format-version", "1"], ffi))
    validate_ffi_metadata(ffi, metadata, approved_dependencies())


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--pre-fetch", action="store_true",
                        help="Validate source/lock approvals before download; does not claim a full metadata-graph PASS")
    args = parser.parse_args()
    root = args.root.resolve()
    baseline = check_baseline(root)
    result = check_tree_boundary(root, CHECKPOINT)
    check_core_sources(root / "nexus-core")
    check_ffi_sources(root / "nexus-core-ffi")
    if not args.pre_fetch:
        check_cargo_graph(root / "nexus-core")
        check_ffi_graph(root / "nexus-core-ffi")
    print(json.dumps({"result": "PREFETCH_VALIDATED" if args.pre_fetch else "PASS", "checkpoint": CHECKPOINT, **result,
                      "independentWorkspacePackages": 2,
                      "reviewedDocumentationPaths": list(REVIEWED_DOCUMENTS),
                      "approvedExternalPackagesInFullLockGraph": len(approved_dependencies()["packages"]),
                      "downloadedMetadataVerified": not args.pre_fetch,
                      "activePhase": "P32 " + phase32_approval()["scope"],
                      "protectedIntegrationCheckpoint": phase32_approval()["parentCommit"],
                      "cryptoLibraryRebuild": {"advisory": "RUSTSEC-2026-0620",
                                               "dependency": "curve25519-dalek 5.0.0 -> 5.1.0",
                                               "reviewedPaths": len(E2EE_DECEMBER_ARTIFACTS)},
                      "securityUpdate": {"advisory": security_20261109_approval()["advisory"],
                                         "dependency": "vodozemac 0.10.0 -> 0.11.2",
                                         "protectedCheckpoint": SECURITY_20261109_PARENT,
                                         "exactReviewedFiles": len(SECURITY_20261109_FILES),
                                         "runtimePolicyChanged": False},
                      "preservedSharedFiles": len(baseline["native"]["sourceManifest"]["files"]),
                      "scope": "source boundary; native journal delta, runtime parity and release qualification are separate checks"}, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, tomllib.TOMLDecodeError) as error:
        print(f"Migration boundary FAILED: {error}", file=sys.stderr)
        raise SystemExit(1)
