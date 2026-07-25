/// Native, single-player regular-video playback and Picture in Picture.
///
/// Minimal chat integration:
/// ```dart
/// final playback = NexusVideoPlaybackCoordinator(
///   onRestoreRequested: (source) async {
///     // Open source.chatId, reveal source.messageId, then mount
///     // NexusFullscreenVideoSurface with this same coordinator.
///     return restoreVideoSource(source);
///   },
/// );
/// await playback.refreshPiPSupport();
/// await playback.open(
///   sourceContext: NexusVideoSourceContext.chatMessage(
///     chatId: chat.id,
///     messageId: message.id,
///   ),
///   asset: NexusVideoAssetDescriptor(
///     uri: Uri.parse(attachment.url),
///     isLocal: false,
///     allowsPiP: capabilities.canUsePiP,
///     isProtected: chat.protectedContent,
///     isViewOnce: attachment.viewOnce,
///     isEphemeral: message.isEphemeral,
///     isEncrypted: attachment.encrypted,
///   ),
/// );
/// ```
///
/// The coordinator must be retained above the fullscreen route. Closing that
/// route detaches only its platform view; an active native PiP session keeps
/// the same AVPlayer and AVPlayerLayer alive.
library;

export 'video_pip_coordinator.dart';
export 'video_pip_access_validator.dart';
export 'video_pip_models.dart';
export 'video_pip_platform.dart';
export 'video_pip_preferences.dart';
export 'video_pip_restore_coordinator.dart';
export 'video_pip_session_store.dart';
export 'video_pip_widgets.dart';
