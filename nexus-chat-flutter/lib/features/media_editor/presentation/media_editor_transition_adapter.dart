import 'dart:async';

import 'package:flutter/widgets.dart';

import '../domain/media_editor_models.dart';

@immutable
class MediaEditorSendTransitionDescriptor {
  const MediaEditorSendTransitionDescriptor({
    required this.sourceId,
    required this.clientMessageId,
    required this.sourceBoundaryKey,
    required this.sourceGlobalRect,
    required this.captionPlacement,
    required this.itemCount,
    required this.leadingMediaType,
    required this.reduceMotion,
  });

  final String sourceId;
  final String clientMessageId;

  /// RepaintBoundary owned by the editor's final caption/media composition.
  /// An external transition coordinator may snapshot it without this feature
  /// importing the coordinator's volatile registry API.
  final GlobalKey sourceBoundaryKey;
  final Rect? sourceGlobalRect;
  final MediaCaptionPlacement captionPlacement;
  final int itemCount;
  final MediaDraftType leadingMediaType;
  final bool reduceMotion;
}

typedef MediaEditorTransitionRunner =
    Future<void> Function(
      MediaEditorSendTransitionDescriptor descriptor,
      Future<void> Function() sendOnce,
    );

/// Stable facade for MessageSendTransitionCoordinator integration.
///
/// The adapter guarantees that the send operation executes at most once. A
/// runner may call [sendOnce] at its destination-reservation point; if it does
/// not, the facade invokes it after the visual callback completes.
class MediaEditorSendTransitionFacade {
  const MediaEditorSendTransitionFacade({this.runner});

  final MediaEditorTransitionRunner? runner;

  Future<T> run<T>({
    required MediaEditorSendTransitionDescriptor descriptor,
    required Future<T> Function() send,
  }) async {
    Future<T>? operation;
    Future<T> sendOnce() => operation ??= Future<T>.sync(send);

    final transitionRunner = runner;
    if (transitionRunner != null) {
      await transitionRunner(descriptor, () async {
        await sendOnce();
      });
    }
    return sendOnce();
  }
}

Rect? mediaEditorGlobalRectForKey(GlobalKey key) {
  final renderObject = key.currentContext?.findRenderObject();
  if (renderObject is! RenderBox ||
      !renderObject.attached ||
      !renderObject.hasSize) {
    return null;
  }
  try {
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  } catch (_) {
    return null;
  }
}
