import 'video_pip_models.dart';

import 'video_pip_session_store.dart';

typedef NexusPiPSourceRestoreHandler =
    Future<bool> Function(
      NexusVideoSourceContext source,
      NexusVideoSessionStore store,
    );

/// App-lifetime restore router for the system Picture in Picture window.
///
/// A fullscreen page and its source [State] are intentionally short-lived.
/// Keeping their callback on the native session would make a system restore
/// depend on a disposed widget. The application shell installs the chat
/// handler here, while the account-scoped browser workspace registers its tab
/// handler for as long as that workspace is alive.
///
/// The router contains identifiers and closures only. It never stores an asset
/// URL, an AVPlayer, or a BuildContext.
final class NexusPiPRestoreCoordinator {
  NexusPiPRestoreCoordinator();

  static final NexusPiPRestoreCoordinator instance =
      NexusPiPRestoreCoordinator();

  NexusPiPSourceRestoreHandler? _chatRestorer;
  NexusPiPSourceRestoreHandler? _browserTabRestorer;
  Object? _browserTabOwner;

  bool get hasChatRestorer => _chatRestorer != null;
  bool get hasBrowserTabRestorer => _browserTabRestorer != null;

  /// Installs the application-shell chat router. Calling this again replaces
  /// the previous shell handler, which is useful when the account root changes.
  void installChatRestorer(NexusPiPSourceRestoreHandler restorer) {
    _chatRestorer = restorer;
  }

  void clearChatRestorer(NexusPiPSourceRestoreHandler restorer) {
    if (identical(_chatRestorer, restorer)) _chatRestorer = null;
  }

  /// Registers an account-scoped browser workspace without coupling the PiP
  /// module to the browser implementation. Only the current owner can clear
  /// the hook, preventing a stale workspace from unregistering its successor.
  void registerBrowserTabRestorer({
    required Object owner,
    required NexusPiPSourceRestoreHandler restorer,
  }) {
    _browserTabOwner = owner;
    _browserTabRestorer = restorer;
  }

  void unregisterBrowserTabRestorer(Object owner) {
    if (!identical(_browserTabOwner, owner)) return;
    _browserTabOwner = null;
    _browserTabRestorer = null;
  }

  Future<bool> restore(
    NexusVideoSourceContext source,
    NexusVideoSessionStore store,
  ) async {
    if (!source.isValid || store.activeSession?.sourceContext != source) {
      return false;
    }
    final restorer = switch (source.kind) {
      NexusVideoSourceKind.chatMessage ||
      NexusVideoSourceKind.channelPost => _chatRestorer,
      NexusVideoSourceKind.browserTab => _browserTabRestorer,
    };
    if (restorer == null) return false;
    try {
      return await restorer(source, store);
    } catch (_) {
      // Native always receives an explicit `false`; restore must never hang
      // because an application route or a browser tab failed to load.
      return false;
    }
  }
}
