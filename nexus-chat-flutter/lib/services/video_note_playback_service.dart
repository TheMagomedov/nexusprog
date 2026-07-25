import 'dart:async';

/// Coordinates inline video notes so only one message can own audible playback.
///
/// The service deliberately does not own a player. A widget registers itself on
/// activation and provides a pause callback. The opaque [owner] token prevents
/// a stale widget (for example, after a list-cell rebuild) from deactivating a
/// newer instance that happens to use the same message id.
class VideoNotePlaybackService {
  VideoNotePlaybackService();

  static final VideoNotePlaybackService shared = VideoNotePlaybackService();

  _ActiveVideoNote? _active;
  Future<void> _operationTail = Future<void>.value();

  String? get activeMessageId => _active?.messageId;

  bool isActive({required String messageId, required Object owner}) {
    final active = _active;
    return active?.messageId == messageId && identical(active?.owner, owner);
  }

  /// Makes [messageId] the only active video note.
  ///
  /// Calls are serialized so rapid taps cannot leave two AVPlayers running.
  Future<void> activate({
    required String messageId,
    required Object owner,
    required FutureOr<void> Function() pause,
  }) {
    return _serialize(() async {
      final current = _active;
      if (current?.messageId == messageId && identical(current?.owner, owner)) {
        return;
      }

      _active = null;
      if (current != null) {
        try {
          await current.pause();
        } catch (_) {
          // A disposed native player must never prevent the next note from
          // becoming active.
        }
      }

      _active = _ActiveVideoNote(
        messageId: messageId,
        owner: owner,
        pause: pause,
      );
    });
  }

  /// Releases playback only when it is still owned by the same widget.
  Future<void> deactivate({required String messageId, required Object owner}) {
    return _serialize(() {
      final current = _active;
      if (current?.messageId == messageId && identical(current?.owner, owner)) {
        _active = null;
      }
    });
  }

  /// Pauses and releases the currently active inline video note.
  Future<void> pauseActive() {
    return _serialize(() async {
      final current = _active;
      _active = null;
      if (current == null) return;
      try {
        await current.pause();
      } catch (_) {
        // The player can disappear while a scrolling list is being rebuilt.
      }
    });
  }

  Future<void> _serialize(FutureOr<void> Function() operation) {
    final result = _operationTail.then<void>((_) async {
      await operation();
    });
    _operationTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }
}

class _ActiveVideoNote {
  const _ActiveVideoNote({
    required this.messageId,
    required this.owner,
    required this.pause,
  });

  final String messageId;
  final Object owner;
  final FutureOr<void> Function() pause;
}
