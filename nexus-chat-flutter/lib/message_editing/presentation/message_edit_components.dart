import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../design_system/nexus_glass.dart';
import '../../features/media_editor/domain/media_editor_models.dart';
import '../../nexus_system/tokens.dart';
import '../domain/message_editing_models.dart';

enum MessageEditContextActionKind { edit }

abstract final class MessageEditContextAction {
  static NexusGlassContextAction<MessageEditContextActionKind>? build({
    required MessageEditCapabilities capabilities,
  }) {
    final enabled =
        capabilities.canEditText ||
        capabilities.canAddMedia ||
        capabilities.canReplaceMedia ||
        capabilities.canRemoveMedia;
    if (!enabled) return null;
    return const NexusGlassContextAction<MessageEditContextActionKind>(
      label: 'Изменить',
      value: MessageEditContextActionKind.edit,
      icon: CupertinoIcons.pencil,
    );
  }

  static Future<MessageEditContextActionKind?> show({
    required BuildContext context,
    required Rect anchor,
    required MessageEditCapabilities capabilities,
  }) {
    final action = build(capabilities: capabilities);
    if (action == null) {
      return Future<MessageEditContextActionKind?>.value();
    }
    return showNexusGlassContextMenu<MessageEditContextActionKind>(
      context: context,
      anchor: anchor,
      actions: <NexusGlassContextAction<MessageEditContextActionKind>>[action],
      menuSize: const Size(236, 58),
    );
  }
}

class MessageEditHeader extends StatelessWidget {
  const MessageEditHeader({
    super.key,
    this.preview,
    required this.onClose,
    this.onTapSource,
    this.embedded = false,
  });

  final String? preview;
  final VoidCallback onClose;
  final VoidCallback? onTapSource;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final content = Row(
      children: [
        Expanded(
          child: Semantics(
            container: true,
            label: 'Изменение сообщения',
            button: onTapSource != null,
            child: InkWell(
              onTap: onTapSource,
              borderRadius: BorderRadius.circular(NexusGlassTokens.smallRadius),
              child: Row(
                children: [
                  const Icon(
                    CupertinoIcons.pencil,
                    color: NexusGlassTokens.accent,
                    size: 19,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Изменение сообщения',
                          maxLines: 1,
                          style: TextStyle(
                            color: NexusGlassTokens.accent,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (preview?.trim().isNotEmpty == true)
                          Text(
                            preview!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Отменить изменение',
          child: ExcludeSemantics(
            child: IconButton(
              tooltip: 'Отменить изменение',
              visualDensity: VisualDensity.compact,
              onPressed: onClose,
              icon: const Icon(CupertinoIcons.xmark, size: 18),
            ),
          ),
        ),
      ],
    );
    if (embedded) return content;
    return NexusGlassSurface(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(NexusGlassTokens.panelRadius),
        bottom: Radius.circular(NexusGlassTokens.smallRadius),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      child: content,
    );
  }
}

class MessageEditAttachmentButton extends StatefulWidget {
  const MessageEditAttachmentButton({
    super.key,
    this.onPressed,
    this.onOpen,
    this.enabled = true,
  }) : assert(onPressed != null || onOpen != null);

  final VoidCallback? onPressed;
  final ValueChanged<Rect>? onOpen;
  final bool enabled;

  @override
  State<MessageEditAttachmentButton> createState() =>
      _MessageEditAttachmentButtonState();
}

class _MessageEditAttachmentButtonState
    extends State<MessageEditAttachmentButton> {
  final GlobalKey _originKey = GlobalKey(
    debugLabel: 'message-edit-attachment-origin',
  );

  void _activate() {
    if (!widget.enabled) return;
    unawaited(HapticFeedback.lightImpact());
    final onOpen = widget.onOpen;
    if (onOpen != null) {
      final renderObject = _originKey.currentContext?.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize) {
        return;
      }
      onOpen(renderObject.localToGlobal(Offset.zero) & renderObject.size);
      return;
    }
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    key: _originKey,
    dimension: 44,
    child: NexusGlassIconButton(
      icon: CupertinoIcons.paperclip,
      onPressed: widget.enabled ? _activate : null,
      tooltip: 'Добавить фото, видео или документ',
      size: 44,
      iconSize: 20,
    ),
  );
}

typedef MessageEditMediaBuilder =
    Widget Function(BuildContext context, MessageMediaItem item);

class MessageEditMediaPreview extends StatelessWidget {
  const MessageEditMediaPreview({
    super.key,
    required this.item,
    this.onRemove,
    this.onReplace,
    this.mediaBuilder,
    this.isNew = false,
    this.size = 72,
  });

  final MessageMediaItem item;
  final VoidCallback? onRemove;
  final VoidCallback? onReplace;
  final MessageEditMediaBuilder? mediaBuilder;
  final bool isNew;
  final double size;

  @override
  Widget build(BuildContext context) {
    final kindLabel = switch (item.kind) {
      MessageMediaKind.photo => 'Фотография',
      MessageMediaKind.video => 'Видео',
      MessageMediaKind.document => 'Документ ${item.fileName ?? ''}',
    };
    return Semantics(
      container: true,
      label: '${isNew ? 'Новое. ' : ''}$kindLabel',
      button: onReplace != null,
      hint: onReplace == null ? null : 'Дважды коснитесь, чтобы заменить',
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: onReplace,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: ColoredBox(
                    color: NexusGlassTokens.groupedSurface,
                    child:
                        mediaBuilder?.call(context, item) ??
                        _MessageEditMediaFallback(item: item),
                  ),
                ),
              ),
            ),
            if (isNew)
              Positioned(
                left: 5,
                bottom: 5,
                child: NexusGlassCapsule(
                  height: 22,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  selected: true,
                  child: const Text(
                    'Новое',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            if (onRemove != null)
              Positioned(
                right: -7,
                top: -7,
                child: NexusGlassIconButton(
                  icon: CupertinoIcons.xmark,
                  onPressed: onRemove,
                  tooltip: 'Удалить вложение',
                  size: 30,
                  iconSize: 13,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MessageEditMediaFallback extends StatelessWidget {
  const _MessageEditMediaFallback({required this.item});
  final MessageMediaItem item;

  @override
  Widget build(BuildContext context) {
    final icon = switch (item.kind) {
      MessageMediaKind.photo => CupertinoIcons.photo,
      MessageMediaKind.video => CupertinoIcons.play_rectangle,
      MessageMediaKind.document => CupertinoIcons.doc,
    };
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 24, color: NexusGlassTokens.secondaryText),
          if (item.fileName case final name?) ...[
            const SizedBox(height: 3),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 9),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class MessageEditAlbumEditor extends StatelessWidget {
  const MessageEditAlbumEditor({
    super.key,
    required this.items,
    required this.onReorder,
    required this.onRemove,
    this.onReplace,
    this.mediaBuilder,
    this.newClientAssetIds = const <String>{},
    this.height = 88,
    this.canRemove = true,
    this.canReorder = true,
  });

  final List<MessageMediaItem> items;
  final ReorderCallback onReorder;
  final ValueChanged<String> onRemove;
  final ValueChanged<String>? onReplace;
  final MessageEditMediaBuilder? mediaBuilder;
  final Set<String> newClientAssetIds;
  final double height;
  final bool canRemove;
  final bool canReorder;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Semantics(
      container: true,
      label: 'Вложения, ${items.length}',
      child: SizedBox(
        height: height,
        child: canReorder
            ? ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                buildDefaultDragHandles: true,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                itemCount: items.length,
                onReorderItem: (oldIndex, newIndex) {
                  if (oldIndex != newIndex) onReorder(oldIndex, newIndex);
                },
                itemBuilder: _buildItem,
              )
            : ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                itemCount: items.length,
                itemBuilder: _buildItem,
              ),
      ),
    );
  }

  Widget _buildItem(BuildContext context, int index) {
    final item = items[index];
    return Padding(
      key: ValueKey<String>(item.clientAssetId),
      padding: const EdgeInsets.only(right: 10),
      child: MessageEditMediaPreview(
        item: item,
        size: height - 16,
        isNew: newClientAssetIds.contains(item.clientAssetId),
        mediaBuilder: mediaBuilder,
        onReplace: onReplace == null
            ? null
            : () => onReplace!(item.clientAssetId),
        onRemove: canRemove ? () => onRemove(item.clientAssetId) : null,
      ),
    );
  }
}

class MessageEditUploadProgress extends StatelessWidget {
  const MessageEditUploadProgress({
    super.key,
    required this.progress,
    this.onCancel,
  });

  final double progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final value = progress.clamp(0.0, 1.0);
    final percent = (value * 100).round();
    return Semantics(
      container: true,
      // Announcing every upload tick overwhelms VoiceOver. The current value
      // remains queryable, while only start/completion become live updates.
      liveRegion: percent == 0 || percent == 100,
      label: 'Загрузка $percent процентов',
      value: '$percent%',
      child: NexusGlassSurface(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        borderRadius: BorderRadius.circular(NexusGlassTokens.controlRadius),
        child: Row(
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                value: value,
                strokeWidth: 2.5,
                color: NexusGlassTokens.accent,
                backgroundColor: NexusGlassTokens.accent.withValues(alpha: .16),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Подготовка вложения · $percent%',
                style: const TextStyle(fontSize: 13),
              ),
            ),
            if (onCancel != null)
              TextButton(onPressed: onCancel, child: const Text('Отмена')),
          ],
        ),
      ),
    );
  }
}

class NexusMessageEditComposer extends StatelessWidget {
  const NexusMessageEditComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.content,
    required this.onChanged,
    required this.onSave,
    required this.onCancel,
    required this.onAttachment,
    required this.onRemoveMedia,
    required this.onReorderMedia,
    this.onReplaceMedia,
    this.onAttachmentOpen,
    this.onTapSource,
    this.onCaptionPlacementChanged,
    this.mediaBuilder,
    this.enabled = true,
    this.canSave = true,
    this.canEditText = true,
    this.canAttachMedia = true,
    this.canRemoveMedia = true,
    this.canReorderMedia = true,
    this.loading = false,
    this.progress,
    this.newClientAssetIds = const <String>{},
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final EditableMessageContent content;
  final ValueChanged<String> onChanged;
  final VoidCallback onSave;
  final VoidCallback onCancel;
  final VoidCallback onAttachment;
  final ValueChanged<Rect>? onAttachmentOpen;
  final ValueChanged<String> onRemoveMedia;
  final ReorderCallback onReorderMedia;
  final ValueChanged<String>? onReplaceMedia;
  final VoidCallback? onTapSource;
  final ValueChanged<MediaCaptionPlacement>? onCaptionPlacementChanged;
  final MessageEditMediaBuilder? mediaBuilder;
  final bool enabled;
  final bool canSave;
  final bool canEditText;
  final bool canAttachMedia;
  final bool canRemoveMedia;
  final bool canReorderMedia;
  final bool loading;
  final double? progress;
  final Set<String> newClientAssetIds;

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final preview = content.text?.plainText.trim();
    final media = content.media?.items ?? const <MessageMediaItem>[];
    final file = content.file;
    final previewItems = <MessageMediaItem>[
      ...media,
      if (file != null)
        MessageMediaItem(
          clientAssetId: file.clientAssetId,
          kind: MessageMediaKind.document,
          assetVersion: file.assetVersion,
          fileName: file.fileName,
          mimeType: file.mimeType,
          byteSize: file.byteSize,
          remoteReference: file.remoteReference,
          localPreviewUri: file.localPreviewUri,
          encrypted: file.encrypted,
          protected: file.protected,
        ),
    ];
    return NexusGlassComposer(
      padding: EdgeInsets.zero,
      replyPanel: MessageEditHeader(
        preview: preview,
        onClose: onCancel,
        onTapSource: onTapSource,
        embedded: true,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: NexusMotionTokens.resolved(
              NexusMotionTokens.control,
              reduceMotion: environment.reduceMotion,
            ),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: .985, end: 1).animate(animation),
                child: child,
              ),
            ),
            child: previewItems.isEmpty
                ? const SizedBox.shrink()
                : MessageEditAlbumEditor(
                    key: const ValueKey<String>('message-edit-media-preview'),
                    items: previewItems,
                    onReorder: onReorderMedia,
                    onRemove: onRemoveMedia,
                    onReplace: canAttachMedia ? onReplaceMedia : null,
                    mediaBuilder: mediaBuilder,
                    newClientAssetIds: newClientAssetIds,
                    canRemove: canRemoveMedia,
                    canReorder: canReorderMedia,
                  ),
          ),
          if (progress != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
              child: MessageEditUploadProgress(progress: progress!),
            ),
          NexusGlassSurface(
            borderRadius: BorderRadius.circular(24),
            padding: const EdgeInsets.fromLTRB(4, 3, 4, 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (canAttachMedia)
                  MessageEditAttachmentButton(
                    onPressed: onAttachment,
                    onOpen: onAttachmentOpen,
                    enabled: enabled && !loading,
                  ),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 132),
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      enabled: enabled && canEditText && !loading,
                      minLines: 1,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: canEditText ? onChanged : null,
                      decoration: const InputDecoration(
                        hintText: 'Сообщение…',
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 11,
                        ),
                      ),
                    ),
                  ),
                ),
                if (content.media != null && onCaptionPlacementChanged != null)
                  IconButton(
                    tooltip:
                        content.captionPlacement == MediaCaptionPlacement.above
                        ? 'Переместить подпись вниз'
                        : 'Переместить подпись вверх',
                    onPressed: loading
                        ? null
                        : () => onCaptionPlacementChanged!(
                            content.captionPlacement ==
                                    MediaCaptionPlacement.above
                                ? MediaCaptionPlacement.below
                                : MediaCaptionPlacement.above,
                          ),
                    icon: Icon(
                      content.captionPlacement == MediaCaptionPlacement.above
                          ? CupertinoIcons.arrow_down_to_line
                          : CupertinoIcons.arrow_up_to_line,
                      size: 19,
                    ),
                  ),
                NexusGlassIconButton(
                  icon: CupertinoIcons.check_mark,
                  onPressed: enabled && canSave && !loading ? onSave : null,
                  tooltip: 'Сохранить изменения',
                  emphasis: NexusGlassEmphasis.emphasized,
                  loading: loading,
                  color: Colors.white,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Lightweight shared-element overlay for attachment preview -> existing
/// bubble. The child is captured once by its caller and remains inside a
/// repaint boundary; only geometry, radius and opacity change.
class MessageEditTransitionOverlay extends StatelessWidget {
  const MessageEditTransitionOverlay({
    super.key,
    required this.source,
    required this.destination,
    required this.snapshot,
    required this.progress,
    this.sourceRadius = 14,
    this.destinationRadius = 18,
  });

  final Rect source;
  final Rect destination;
  final Widget snapshot;
  final double progress;
  final double sourceRadius;
  final double destinationRadius;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    final t = progress.clamp(0.0, 1.0);
    final effective = reduceMotion ? 1.0 : Curves.easeOutCubic.transform(t);
    final rect = Rect.lerp(source, destination, effective)!;
    final radius =
        sourceRadius + ((destinationRadius - sourceRadius) * effective);
    final opacity = reduceMotion
        ? (1 - t).clamp(0.0, 1.0)
        : (t < .72 ? 1.0 : (1 - t) / .28).clamp(0.0, 1.0);
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Opacity(
            opacity: opacity,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: RepaintBoundary(
                child: FittedBox(fit: BoxFit.cover, child: snapshot),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> announceMessageEdited(BuildContext context) async {
  await NexusHapticTokens.perform(NexusHaptic.success);
  if (!context.mounted) return;
  SemanticsService.sendAnnouncement(
    View.of(context),
    'Сообщение изменено',
    Directionality.of(context),
  );
}
