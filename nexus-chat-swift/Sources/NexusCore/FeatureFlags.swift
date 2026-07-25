import Foundation

public enum NexusFeature: String, CaseIterable, Codable, Sendable {
    case nativeAuthV1 = "native_auth_v1"
    case nativeAppShellV1 = "native_app_shell_v1"
    case nativeChatListV1 = "native_chat_list_v1"
    case nativeTextMessagingV1 = "native_text_messaging_v1"
    case nativeTransfersV1 = "native_transfers_v1"
    case nativeMediaV1 = "native_media_v1"
    case nativeAdvancedMessagingV1 = "native_advanced_messaging_v1"
    case nativeStoriesV1 = "native_stories_v1"
    case nativeWorkspaceV1 = "native_workspace_v1"
    case nativeCallsV1 = "native_calls_v1"
    case nativeSettingsV1 = "native_settings_v1"
    /// Backend-gated: identity, Start/commands and signed Mini App descriptors.
    case nativeBotExperiencesV1 = "native_bot_experiences_v1"
    /// Backend-gated: catalog, inventory, ledger, gifting and atomic crafting.
    case nativeGiftsV1 = "native_gifts_v1"
    /// Backend-gated: user-defined folders and multi-device membership sync.
    case nativeChatFoldersV1 = "native_chat_folders_v1"
    /// Backend-gated: GIF/custom emoji catalog and typed message transport.
    case nativeCustomEmojiV1 = "native_custom_emoji_v1"
    case diagnosticsOverlay = "diagnostics_overlay"
}

public enum FeatureRoute: String, Codable, Sendable {
    case disabled
    case shadow
    case canary
    case native
}

public struct FeatureFlagSnapshot: Equatable, Sendable {
    public let values: [NexusFeature: FeatureRoute]

    public init(values: [NexusFeature: FeatureRoute] = [:]) {
        self.values = values
    }

    public subscript(feature: NexusFeature) -> FeatureRoute {
        values[feature] ?? .disabled
    }
}

public actor FeatureFlagStore {
    private var snapshot: FeatureFlagSnapshot
    private var observers: [UUID: AsyncStream<FeatureFlagSnapshot>.Continuation]
        = [:]

    public init(snapshot: FeatureFlagSnapshot = .init()) {
        self.snapshot = snapshot
    }

    public func value(for feature: NexusFeature) -> FeatureRoute {
        snapshot[feature]
    }

    public func current() -> FeatureFlagSnapshot { snapshot }

    public func replace(with next: FeatureFlagSnapshot) {
        snapshot = next
        for continuation in observers.values {
            continuation.yield(next)
        }
    }

    public func updates() -> AsyncStream<FeatureFlagSnapshot> {
        let id = UUID()
        return AsyncStream { continuation in
            observers[id] = continuation
            continuation.yield(snapshot)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeObserver(id) }
            }
        }
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }
}
