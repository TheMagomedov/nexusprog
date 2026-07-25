import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';

class AttachmentSourceAnchor extends StatefulWidget {
  const AttachmentSourceAnchor({
    super.key,
    required this.attachmentId,
    required this.registry,
    required this.child,
  });

  final String attachmentId;
  final AttachmentSourceGeometryRegistry registry;
  final Widget child;

  @override
  State<AttachmentSourceAnchor> createState() => _AttachmentSourceAnchorState();
}

class _AttachmentSourceAnchorState extends State<AttachmentSourceAnchor> {
  final GlobalKey _measureKey = GlobalKey();

  @override
  void didUpdateWidget(AttachmentSourceAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachmentId != widget.attachmentId ||
        oldWidget.registry != widget.registry) {
      oldWidget.registry.remove(oldWidget.attachmentId);
    }
    _scheduleMeasurement();
  }

  @override
  void dispose() {
    widget.registry.remove(widget.attachmentId);
    super.dispose();
  }

  void _scheduleMeasurement() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final renderObject = _measureKey.currentContext?.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) return;
      final origin = renderObject.localToGlobal(Offset.zero);
      widget.registry.update(widget.attachmentId, origin & renderObject.size);
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleMeasurement();
    return KeyedSubtree(key: _measureKey, child: widget.child);
  }
}

class AttachmentActionCard extends StatelessWidget {
  const AttachmentActionCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.trailing,
    this.emphasized = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: NexusGlassTokens.groupedSurface,
      borderRadius: BorderRadius.circular(NexusGlassTokens.smallRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: (emphasized ? NexusGlassTokens.accent : Colors.white)
                      .withValues(alpha: emphasized ? 0.20 : 0.07),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  icon,
                  color: emphasized
                      ? NexusGlassTokens.accent
                      : NexusGlassTokens.primaryText,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: NexusGlassTokens.primaryText,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle case final subtitle?) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: NexusGlassTokens.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              trailing ??
                  const Icon(
                    CupertinoIcons.chevron_forward,
                    color: NexusGlassTokens.secondaryText,
                    size: 17,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class AttachmentEmptyHint extends StatelessWidget {
  const AttachmentEmptyHint({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: NexusGlassTokens.secondaryText),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: NexusGlassTokens.primaryText,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: NexusGlassTokens.secondaryText,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AttachmentSelectionStrip extends StatelessWidget {
  const AttachmentSelectionStrip({
    super.key,
    required this.attachments,
    required this.geometryRegistry,
    required this.onPreview,
    this.onRemove,
    this.leadingTransitionSourceBuilder,
  });

  final List<PreparedAttachment> attachments;
  final AttachmentSourceGeometryRegistry geometryRegistry;
  final ValueChanged<String> onPreview;
  final ValueChanged<String>? onRemove;
  final Widget Function(Widget child)? leadingTransitionSourceBuilder;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 62,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        scrollDirection: Axis.horizontal,
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final attachment = attachments[index];
          final tile = Semantics(
            button: true,
            label: attachment.preview.title,
            child: GestureDetector(
              onTap: () => onPreview(attachment.id),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 54,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: NexusGlassTokens.groupedSurface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: NexusGlassTokens.border),
                    ),
                    alignment: Alignment.center,
                    child: _AttachmentPreviewTile(preview: attachment.preview),
                  ),
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        child: Text(
                          '${index + 1}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (onRemove != null)
                    Positioned(
                      right: -7,
                      top: -7,
                      child: Semantics(
                        button: true,
                        label:
                            '${MaterialLocalizations.of(context).deleteButtonTooltip}: ${attachment.preview.title}',
                        excludeSemantics: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onRemove!(attachment.id),
                          child: const SizedBox.square(
                            dimension: 30,
                            child: Center(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Color(0xE63A3A3C),
                                  shape: BoxShape.circle,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Icon(
                                    CupertinoIcons.xmark,
                                    color: Colors.white,
                                    size: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
          final sourceTile =
              index == 0 && leadingTransitionSourceBuilder != null
              ? leadingTransitionSourceBuilder!(tile)
              : tile;
          return AttachmentSourceAnchor(
            attachmentId: attachment.id,
            registry: geometryRegistry,
            child: sourceTile,
          );
        },
      ),
    );
  }
}

class _AttachmentPreviewTile extends StatelessWidget {
  const _AttachmentPreviewTile({required this.preview});

  final AttachmentPreview preview;

  @override
  Widget build(BuildContext context) {
    final thumbnailPath = preview.localThumbnailPath;
    final isVisual =
        preview.kind == AttachmentPreviewKind.image ||
        preview.kind == AttachmentPreviewKind.video;
    final lowerPath = thumbnailPath?.toLowerCase() ?? '';
    final pointsToVideoFile = const <String>{
      '.mp4',
      '.m4v',
      '.mov',
      '.webm',
      '.avi',
      '.mkv',
    }.any(lowerPath.endsWith);
    final fallback = Center(
      child: Icon(
        _previewIcon(preview.kind),
        color: NexusGlassTokens.primaryText,
      ),
    );
    if (!isVisual ||
        thumbnailPath == null ||
        thumbnailPath.isEmpty ||
        pointsToVideoFile) {
      return fallback;
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Image.file(
          File(thumbnailPath),
          fit: BoxFit.cover,
          cacheWidth: 160,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => fallback,
        ),
        if (preview.kind == AttachmentPreviewKind.video)
          const Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.all(4),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0x99000000),
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: EdgeInsets.all(3),
                  child: Icon(
                    CupertinoIcons.play_fill,
                    color: Colors.white,
                    size: 9,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

IconData _previewIcon(AttachmentPreviewKind kind) => switch (kind) {
  AttachmentPreviewKind.image => CupertinoIcons.photo,
  AttachmentPreviewKind.video => CupertinoIcons.video_camera,
  AttachmentPreviewKind.document => CupertinoIcons.doc,
  AttachmentPreviewKind.map => CupertinoIcons.location,
  AttachmentPreviewKind.poll => CupertinoIcons.chart_bar,
  AttachmentPreviewKind.checklist => CupertinoIcons.checkmark_square,
  AttachmentPreviewKind.contact => CupertinoIcons.person_crop_circle,
};

String formatAttachmentBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
