import 'package:flutter/material.dart';

import '../../nexus_system/tokens.dart';

typedef ThreadRootRenderer<T> = Widget Function(BuildContext context, T root);

class ThreadRootHeader<T> extends StatelessWidget {
  const ThreadRootHeader({
    super.key,
    required this.rootMessageId,
    required this.rootMessage,
    required this.renderer,
    required this.onGoToChat,
  });

  final String rootMessageId;
  final T rootMessage;
  final ThreadRootRenderer<T> renderer;
  final VoidCallback onGoToChat;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 0,
      color: Theme.of(context).colorScheme.surface,
      shape: Border(
        bottom: BorderSide(
          color: Theme.of(
            context,
          ).colorScheme.onSurface.withValues(alpha: 0.10),
          width: 0.5,
        ),
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            NexusSpacingTokens.sm,
            NexusSpacingTokens.xs,
            NexusSpacingTokens.sm,
            NexusSpacingTokens.xs,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  'Исходное сообщение',
                  style: NexusTypographyTokens.metadata.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: NexusSpacingTokens.xs),
              Hero(
                tag: 'nexus-thread-root-$rootMessageId',
                transitionOnUserGestures: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: renderer(context, rootMessage),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: onGoToChat,
                  icon: const Icon(Icons.near_me_outlined, size: 17),
                  label: const Text('Перейти в чат'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
