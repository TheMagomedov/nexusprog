import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../design_system/nexus_glass.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';
import '../ui/attachment_module_widgets.dart';

class GalleryPickedAsset {
  const GalleryPickedAsset({
    required this.path,
    required this.name,
    required this.isVideo,
    required this.sizeBytes,
  });

  final String path;
  final String name;
  final bool isVideo;
  final int sizeBytes;
}

abstract interface class GalleryAttachmentPicker {
  Future<List<GalleryPickedAsset>> pickMultiple({int limit = 20});
  Future<GalleryPickedAsset?> capturePhoto();
}

class ImagePickerGalleryAttachmentPicker implements GalleryAttachmentPicker {
  ImagePickerGalleryAttachmentPicker([ImagePicker? picker])
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<List<GalleryPickedAsset>> pickMultiple({int limit = 20}) async {
    final files = await _picker.pickMultipleMedia(limit: limit);
    return Future.wait(files.map(_toAsset));
  }

  @override
  Future<GalleryPickedAsset?> capturePhoto() async {
    final file = await _picker.pickImage(source: ImageSource.camera);
    return file == null ? null : _toAsset(file);
  }

  Future<GalleryPickedAsset> _toAsset(XFile file) async {
    final lower = file.path.toLowerCase();
    final isVideo = const <String>{
      '.mp4',
      '.m4v',
      '.mov',
      '.webm',
      '.avi',
      '.mkv',
    }.any(lower.endsWith);
    int size = 0;
    try {
      size = await file.length();
    } catch (_) {}
    return GalleryPickedAsset(
      path: file.path,
      name: file.name.isEmpty ? _nameFromPath(file.path) : file.name,
      isVideo: isVideo,
      sizeBytes: size,
    );
  }
}

class GalleryAttachmentModule extends AttachmentModuleController {
  GalleryAttachmentModule({
    required super.dependencies,
    GalleryAttachmentPicker? picker,
  }) : _picker = picker ?? ImagePickerGalleryAttachmentPicker();

  final GalleryAttachmentPicker _picker;
  final List<PreparedAttachment> _selection = <PreparedAttachment>[];
  AttachmentError? _error;

  @override
  AttachmentCategory get category => AttachmentCategory.gallery;

  @override
  String get title => 'Gallery';

  @override
  IconData get icon => CupertinoIcons.photo_on_rectangle;

  @override
  List<PreparedAttachment> get preparedAttachments =>
      List<PreparedAttachment>.unmodifiable(_selection);

  AttachmentError? get error => _error;

  @override
  bool get canSend => _selection.isNotEmpty && !isLoading;

  @override
  Future<void> load() async {}

  Future<void> pickFromLibrary() async {
    if (isLoading) return;
    setLoading(true);
    _error = null;
    try {
      final assets = await _picker.pickMultiple(limit: 20);
      _append(assets);
    } catch (error) {
      _error = AttachmentError(
        'gallery_picker_failed',
        'Could not open the photo library',
        cause: error,
      );
    } finally {
      setLoading(false);
    }
  }

  Future<void> capturePhoto() async {
    if (isLoading) return;
    setLoading(true);
    _error = null;
    try {
      final asset = await _picker.capturePhoto();
      if (asset != null) _append(<GalleryPickedAsset>[asset]);
    } catch (error) {
      _error = AttachmentError(
        'camera_failed',
        'Could not capture a photo',
        cause: error,
      );
    } finally {
      setLoading(false);
    }
  }

  void _append(List<GalleryPickedAsset> assets) {
    final existingPaths = _selection
        .expand((item) => item.localResources)
        .map((uri) => uri.toFilePath())
        .toSet();
    for (final asset in assets) {
      if (asset.path.isEmpty || !existingPaths.add(asset.path)) continue;
      final id = dependencies.createId();
      _selection.add(
        PreparedAttachment(
          id: id,
          category: category,
          preview: AttachmentPreview(
            kind: asset.isVideo
                ? AttachmentPreviewKind.video
                : AttachmentPreviewKind.image,
            title: asset.name,
            localThumbnailPath: asset.path,
          ),
          localResources: <Uri>[Uri.file(asset.path)],
          metadata: AttachmentMetadata(<String, Object?>{
            'name': asset.name,
            'isVideo': asset.isVideo,
          }),
          estimatedUploadSize: asset.sizeBytes,
          sendPayload: AttachmentSendPayload(
            type: asset.isVideo ? 'video' : 'image',
            data: <String, Object?>{
              'local_path': asset.path,
              'name': asset.name,
              'size': asset.sizeBytes,
            },
          ),
        ),
      );
    }
    notifyModuleChanged();
  }

  void remove(String id) {
    final before = _selection.length;
    _selection.removeWhere((attachment) => attachment.id == id);
    if (_selection.length != before) notifyModuleChanged();
  }

  @override
  Future<void> clearDraft() async {
    if (_selection.isEmpty) return;
    _selection.clear();
    notifyModuleChanged();
  }

  @override
  Map<String, Object?> exportDraft() => <String, Object?>{
    if (_selection.isNotEmpty)
      'selection': _selection.map((attachment) => attachment.toJson()).toList(),
  };

  @override
  Future<void> restoreDraft(Map<String, Object?>? draft) async {
    _selection.clear();
    final raw = draft?['selection'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final attachment = PreparedAttachment.fromJson(
          item.map<String, Object?>(
            (key, value) => MapEntry(key.toString(), value),
          ),
        );
        if (attachment.category == category) _selection.add(attachment);
      }
    }
    notifyModuleChanged();
  }

  @override
  Widget buildView(
    BuildContext context,
    AttachmentModuleViewContext viewContext,
  ) {
    return GalleryAttachmentModuleView(module: this, viewContext: viewContext);
  }
}

class GalleryAttachmentModuleView extends StatelessWidget {
  const GalleryAttachmentModuleView({
    super.key,
    required this.module,
    required this.viewContext,
  });

  final GalleryAttachmentModule module;
  final AttachmentModuleViewContext viewContext;

  @override
  Widget build(BuildContext context) {
    final isRussian = viewContext.isRussian;
    return AnimatedBuilder(
      animation: module,
      builder: (context, _) {
        final attachments = module.preparedAttachments;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: AttachmentActionCard(
                      icon: CupertinoIcons.camera,
                      title: isRussian ? 'Камера' : 'Camera',
                      subtitle: isRussian ? 'Снять фото' : 'Take a photo',
                      onTap: module.isLoading ? null : module.capturePhoto,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AttachmentActionCard(
                      icon: CupertinoIcons.photo_on_rectangle,
                      title: isRussian ? 'Медиатека' : 'Photo Library',
                      subtitle: isRussian
                          ? 'Фото и видео'
                          : 'Photos and videos',
                      onTap: module.isLoading ? null : module.pickFromLibrary,
                      emphasized: true,
                    ),
                  ),
                ],
              ),
            ),
            if (module.error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  error.message,
                  style: const TextStyle(color: NexusGlassTokens.destructive),
                ),
              ),
            Expanded(
              child: module.isLoading && attachments.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : attachments.isEmpty
                  ? AttachmentEmptyHint(
                      icon: CupertinoIcons.photo,
                      title: isRussian
                          ? 'Выберите фото или видео'
                          : 'Choose photos or videos',
                      message: isRussian
                          ? 'Системная медиатека сохраняет порядок выбора и ограниченный доступ.'
                          : 'The system photo library preserves selection order and limited access.',
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 100),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 7,
                            crossAxisSpacing: 7,
                          ),
                      itemCount: attachments.length,
                      itemBuilder: (context, index) {
                        final attachment = attachments[index];
                        return AttachmentSourceAnchor(
                          attachmentId: attachment.id,
                          registry: viewContext.sourceGeometryRegistry,
                          child: GestureDetector(
                            key: ValueKey<String>(
                              'gallery-attachment-${attachment.id}',
                            ),
                            onTap: () => viewContext.onPreview(attachment.id),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _GalleryThumbnail(attachment: attachment),
                                  Positioned(
                                    top: 7,
                                    right: 7,
                                    child: Container(
                                      width: 24,
                                      height: 24,
                                      alignment: Alignment.center,
                                      decoration: const BoxDecoration(
                                        color: NexusGlassTokens.accent,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Text(
                                        '${index + 1}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    left: 6,
                                    bottom: 6,
                                    child: Icon(
                                      attachment.preview.kind ==
                                              AttachmentPreviewKind.video
                                          ? CupertinoIcons.video_camera_solid
                                          : CupertinoIcons.photo_fill,
                                      color: Colors.white,
                                      size: 16,
                                    ),
                                  ),
                                  Positioned(
                                    right: 4,
                                    bottom: 4,
                                    child: IconButton(
                                      tooltip: isRussian ? 'Убрать' : 'Remove',
                                      onPressed: () =>
                                          module.remove(attachment.id),
                                      visualDensity: VisualDensity.compact,
                                      iconSize: 17,
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.black54,
                                        foregroundColor: Colors.white,
                                      ),
                                      icon: const Icon(CupertinoIcons.xmark),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _GalleryThumbnail extends StatelessWidget {
  const _GalleryThumbnail({required this.attachment});

  final PreparedAttachment attachment;

  @override
  Widget build(BuildContext context) {
    final path = attachment.preview.localThumbnailPath;
    if (path == null || path.isEmpty) {
      return const ColoredBox(
        color: NexusGlassTokens.groupedSurface,
        child: Icon(
          CupertinoIcons.photo,
          color: NexusGlassTokens.secondaryText,
        ),
      );
    }
    if (attachment.preview.kind == AttachmentPreviewKind.video) {
      return ColoredBox(
        color: NexusGlassTokens.groupedSurface,
        child: Center(
          child: Icon(
            CupertinoIcons.play_circle_fill,
            color: Colors.white.withValues(alpha: 0.90),
            size: 36,
          ),
        ),
      );
    }
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: 320,
      errorBuilder: (_, _, _) => const ColoredBox(
        color: NexusGlassTokens.groupedSurface,
        child: Icon(
          CupertinoIcons.photo,
          color: NexusGlassTokens.secondaryText,
        ),
      ),
    );
  }
}

String _nameFromPath(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.isEmpty || parts.last.isEmpty ? 'media' : parts.last;
}
