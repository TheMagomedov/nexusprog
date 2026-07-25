import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../nexus_system/chat_scroll_coordinator.dart';
import '../nexus_system/geometry_registry.dart';
import '../nexus_system/interaction_coordinator.dart';
import '../replies/domain/message_reference.dart';
import '../threads/reply_thread_service.dart';

@immutable
class MessageHighlight {
  const MessageHighlight({
    required this.messageId,
    required this.generation,
    this.exactQuoteRange,
  });

  final String messageId;
  final int generation;
  final Utf16TextRange? exactQuoteRange;
}

@immutable
class MessageNavigationResult {
  const MessageNavigationResult({
    required this.messageId,
    required this.loadedContext,
    required this.highlight,
  });

  final String messageId;
  final bool loadedContext;
  final MessageHighlight highlight;
}

typedef MessageContextInserter<T> =
    FutureOr<void> Function(ThreadMessageContextPage<T> page);
typedef MessageReveal = Future<void> Function(String messageId);
typedef ChatRouteHandler = FutureOr<void> Function(String chatId);
typedef AccessibilityAnnouncement = FutureOr<void> Function(String message);

/// Navigates to the immediate source message carried by MessageReference. A
/// thread root is never substituted for sourceMessageId.
class MessageNavigationCoordinator<T> {
  MessageNavigationCoordinator({
    required this.currentChatId,
    required ReplyThreadService<T> service,
    required ChatScrollCoordinator scrollCoordinator,
    required NexusGeometryRegistry geometryRegistry,
    required MessageContextInserter<T> insertContext,
    required MessageReveal revealMessage,
    required ChatRouteHandler routeToChat,
    AccessibilityAnnouncement? announce,
    NexusInteractionCoordinator? interactionCoordinator,
    this.highlightDuration = const Duration(milliseconds: 1600),
  }) : _service = service,
       _scrollCoordinator = scrollCoordinator,
       _geometryRegistry = geometryRegistry,
       _insertContext = insertContext,
       _revealMessage = revealMessage,
       _routeToChat = routeToChat,
       _announce = announce ?? _noAnnouncement,
       _interaction =
           interactionCoordinator ?? NexusInteractionCoordinator.instance;

  final String currentChatId;
  final ReplyThreadService<T> _service;
  final ChatScrollCoordinator _scrollCoordinator;
  final NexusGeometryRegistry _geometryRegistry;
  final MessageContextInserter<T> _insertContext;
  final MessageReveal _revealMessage;
  final ChatRouteHandler _routeToChat;
  final AccessibilityAnnouncement _announce;
  final NexusInteractionCoordinator _interaction;
  final Duration highlightDuration;

  final ValueNotifier<MessageHighlight?> highlight =
      ValueNotifier<MessageHighlight?>(null);
  Timer? _highlightTimer;
  int _generation = 0;

  Future<MessageNavigationResult> navigateToReference(
    MessageReference reference,
  ) async {
    final permit = await _interaction.request(NexusActivity.replyNavigation);
    if (!permit.granted) {
      throw StateError(
        permit.denialReason ?? 'Reply navigation is unavailable',
      );
    }
    try {
      if (reference.sourceChatId != currentChatId) {
        await _routeToChat(reference.sourceChatId);
      }
      var loaded = false;
      final result = await _scrollCoordinator
          .runReplyJump<MessageNavigationResult>(
            messageId: reference.sourceMessageId,
            loadContext: () async {
              final frame = _geometryRegistry.frame(
                NexusGeometryKind.messageBubble,
                reference.sourceMessageId,
              );
              if (frame == null) {
                final page = await _service.fetchMessageContext(
                  chatId: reference.sourceChatId,
                  messageId: reference.sourceMessageId,
                );
                await _insertContext(page);
                loaded = true;
              }
              final nextHighlight = MessageHighlight(
                messageId: reference.sourceMessageId,
                generation: ++_generation,
                exactQuoteRange: reference.quote?.range,
              );
              return MessageNavigationResult(
                messageId: reference.sourceMessageId,
                loadedContext: loaded,
                highlight: nextHighlight,
              );
            },
            scrollToContext: (context) => _revealMessage(context.messageId),
            highlight: (context) async {
              highlight.value = context.highlight;
              _highlightTimer?.cancel();
              _highlightTimer = Timer(highlightDuration, () {
                if (highlight.value?.generation ==
                    context.highlight.generation) {
                  highlight.value = null;
                }
              });
              await _announce('Исходное сообщение');
            },
          );
      return result;
    } finally {
      await permit.release();
    }
  }

  void dispose() {
    _highlightTimer?.cancel();
    highlight.dispose();
  }
}

Future<void> _noAnnouncement(String _) async {}

class MessageNavigationHighlight extends StatelessWidget {
  const MessageNavigationHighlight({
    super.key,
    required this.messageId,
    required this.coordinator,
    required this.child,
    this.highlightColor = const Color(0x333D8BFF),
  });

  final String messageId;
  final ValueListenable<MessageHighlight?> coordinator;
  final Widget child;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MessageHighlight?>(
      valueListenable: coordinator,
      builder: (context, highlight, _) {
        final active = highlight?.messageId == messageId;
        return MessageHighlightScope(
          highlight: active ? highlight : null,
          child: Semantics(
            container: true,
            focused: active,
            liveRegion: active,
            label: active ? 'Исходное сообщение' : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                color: active ? highlightColor : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

class MessageHighlightScope extends InheritedWidget {
  const MessageHighlightScope({
    super.key,
    required this.highlight,
    required super.child,
  });

  final MessageHighlight? highlight;

  static MessageHighlight? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MessageHighlightScope>()
      ?.highlight;

  @override
  bool updateShouldNotify(MessageHighlightScope oldWidget) =>
      oldWidget.highlight != highlight;
}
