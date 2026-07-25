import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../design_system/nexus_glass.dart';
import '../../services/upload_limits.dart';
import '../../utils/safe_file_name.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';
import '../ui/attachment_module_widgets.dart';

class FilePickedAsset {
  const FilePickedAsset({
    required this.path,
    required this.name,
    required this.sizeBytes,
    this.extension,
  });

  final String path;
  final String name;
  final int sizeBytes;
  final String? extension;
}

abstract interface class FileAttachmentPicker {
  Future<List<FilePickedAsset>> pickFiles();
}

class SystemFileAttachmentPicker implements FileAttachmentPicker {
  const SystemFileAttachmentPicker();

  @override
  Future<List<FilePickedAsset>> pickFiles() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      allowMultiple: true,
      withData: false,
    );
    if (result == null) return const <FilePickedAsset>[];
    return result.files
        .where((file) => file.path?.isNotEmpty == true)
        .map(
          (file) => FilePickedAsset(
            path: file.path!,
            name: file.name,
            sizeBytes: file.size,
            extension: file.extension,
          ),
        )
        .toList(growable: false);
  }
}

class FileAttachmentModule extends AttachmentModuleController {
  FileAttachmentModule({
    required super.dependencies,
    FileAttachmentPicker picker = const SystemFileAttachmentPicker(),
    this.maxFileBytes = UploadLimits.maxMediaBytes,
  }) : _picker = picker;

  final FileAttachmentPicker _picker;
  final int maxFileBytes;
  final List<PreparedAttachment> _selection = <PreparedAttachment>[];
  AttachmentError? _error;

  @override
  AttachmentCategory get category => AttachmentCategory.file;

  @override
  String get title => 'Files';

  @override
  IconData get icon => CupertinoIcons.doc;

  @override
  List<PreparedAttachment> get preparedAttachments =>
      List<PreparedAttachment>.unmodifiable(_selection);

  AttachmentError? get error => _error;

  @override
  bool get canSend => _selection.isNotEmpty && !isLoading;

  @override
  Future<void> load() async {}

  Future<void> pickFiles() async {
    if (isLoading) return;
    setLoading(true);
    _error = null;
    try {
      final files = await _picker.pickFiles();
      for (final picked in files) {
        if (picked.sizeBytes > maxFileBytes) {
          _error = AttachmentError(
            'file_too_large',
            '${picked.name} exceeds ${formatAttachmentBytes(maxFileBytes)}',
          );
          continue;
        }
        final ownedPath = await _copyToOwnedTemporaryFile(picked);
        if (ownedPath == null) continue;
        final id = dependencies.createId();
        _selection.add(
          PreparedAttachment(
            id: id,
            category: category,
            preview: AttachmentPreview(
              kind: AttachmentPreviewKind.document,
              title: picked.name,
              subtitle: formatAttachmentBytes(picked.sizeBytes),
            ),
            localResources: <Uri>[Uri.file(ownedPath)],
            metadata: AttachmentMetadata(<String, Object?>{
              'name': picked.name,
              'extension': picked.extension,
              'ownsTemporaryLocalResource': true,
            }),
            estimatedUploadSize: picked.sizeBytes,
            sendPayload: AttachmentSendPayload(
              type: 'file',
              data: <String, Object?>{
                'local_path': ownedPath,
                'name': picked.name,
                'size': picked.sizeBytes,
                if (picked.extension != null) 'extension': picked.extension,
              },
            ),
          ),
        );
      }
      notifyModuleChanged();
    } catch (error) {
      _error = AttachmentError(
        'file_picker_failed',
        'Could not import the selected file',
        cause: error,
      );
    } finally {
      setLoading(false);
    }
  }

  Future<String?> _copyToOwnedTemporaryFile(FilePickedAsset picked) async {
    final source = File(picked.path);
    if (!await source.exists()) {
      _error = AttachmentError(
        'file_unavailable',
        '${picked.name} is no longer available',
      );
      return null;
    }
    final root = await getTemporaryDirectory();
    final directory = Directory('${root.path}/nexus_attachment_drafts');
    await directory.create(recursive: true);
    final extension =
        picked.extension ?? safeFileExtensionFromText(picked.name);
    final safeName = safeDownloadFileName(
      picked.name,
      fallbackStem: dependencies.createId(),
      fallbackExtension: extension.isEmpty ? 'bin' : extension,
    );
    final destination = File(
      '${directory.path}/${dependencies.createId()}_$safeName',
    );
    return (await source.copy(destination.path)).path;
  }

  void remove(String id) {
    final removed = _selection
        .where((attachment) => attachment.id == id)
        .toList(growable: false);
    if (removed.isEmpty) return;
    _selection.removeWhere((attachment) => attachment.id == id);
    notifyModuleChanged();
    unawaited(_deleteOwnedResources(removed));
  }

  @override
  Future<void> clearDraft() async {
    if (_selection.isEmpty) return;
    final removed = List<PreparedAttachment>.of(_selection);
    _selection.clear();
    notifyModuleChanged();
    await _deleteOwnedResources(removed);
  }

  @override
  Future<void> consumeSentAttachments(
    List<PreparedAttachment> attachments,
  ) async {
    final sentIds = attachments.map((attachment) => attachment.id).toSet();
    final before = _selection.length;
    // Ownership has moved to the upload transport. It will remove the copied
    // file only after a successful send or explicit cancellation.
    _selection.removeWhere((attachment) => sentIds.contains(attachment.id));
    if (_selection.length != before) notifyModuleChanged();
  }

  Future<void> _deleteOwnedResources(
    Iterable<PreparedAttachment> attachments,
  ) async {
    for (final attachment in attachments) {
      if (attachment.metadata.values['ownsTemporaryLocalResource'] != true) {
        continue;
      }
      for (final uri in attachment.localResources) {
        if (uri.scheme.isNotEmpty && uri.scheme != 'file') continue;
        try {
          final file = File(uri.scheme == 'file' ? uri.toFilePath() : uri.path);
          if (await file.exists()) await file.delete();
        } catch (_) {
          // Temporary cleanup is best-effort; selection state must still clear.
        }
      }
    }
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
    return FileAttachmentModuleView(module: this, viewContext: viewContext);
  }
}

class FileAttachmentModuleView extends StatelessWidget {
  const FileAttachmentModuleView({
    super.key,
    required this.module,
    required this.viewContext,
  });

  final FileAttachmentModule module;
  final AttachmentModuleViewContext viewContext;

  @override
  Widget build(BuildContext context) {
    final isRussian = viewContext.isRussian;
    return AnimatedBuilder(
      animation: module,
      builder: (context, _) {
        final files = module.preparedAttachments;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: AttachmentActionCard(
                icon: CupertinoIcons.folder_open,
                title: isRussian ? 'Выбрать из Файлов' : 'Choose from Files',
                subtitle: isRussian
                    ? 'PDF, документы, архивы, аудио и другие типы'
                    : 'PDF, documents, archives, audio and other types',
                emphasized: true,
                onTap: module.isLoading ? null : module.pickFiles,
                trailing: module.isLoading
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
              ),
            ),
            if (module.error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    error.message,
                    style: const TextStyle(
                      color: NexusGlassTokens.destructive,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: files.isEmpty
                  ? AttachmentEmptyHint(
                      icon: CupertinoIcons.doc,
                      title: isRussian
                          ? 'Нет выбранных файлов'
                          : 'No selected files',
                      message: isRussian
                          ? 'Файл копируется во временное хранилище Nexus и не зависит от provider URL.'
                          : 'Files are copied into Nexus temporary storage and do not retain provider URLs.',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 100),
                      itemCount: files.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final file = files[index];
                        final extension =
                            file.metadata.values['extension']?.toString() ?? '';
                        return AttachmentSourceAnchor(
                          attachmentId: file.id,
                          registry: viewContext.sourceGeometryRegistry,
                          child: AttachmentActionCard(
                            icon: _iconForExtension(extension),
                            title: file.preview.title,
                            subtitle: file.preview.subtitle,
                            onTap: () => viewContext.onPreview(file.id),
                            trailing: IconButton(
                              tooltip: isRussian ? 'Убрать' : 'Remove',
                              onPressed: () => module.remove(file.id),
                              icon: const Icon(
                                CupertinoIcons.xmark_circle_fill,
                              ),
                              color: NexusGlassTokens.secondaryText,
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

IconData _iconForExtension(String extension) =>
    switch (extension.toLowerCase()) {
      'pdf' => CupertinoIcons.doc_richtext,
      'zip' || 'rar' || '7z' => CupertinoIcons.archivebox,
      'mp3' || 'wav' || 'm4a' || 'aac' => CupertinoIcons.music_note_2,
      'jpg' || 'jpeg' || 'png' || 'heic' => CupertinoIcons.photo,
      'mp4' || 'mov' || 'm4v' => CupertinoIcons.video_camera,
      _ => CupertinoIcons.doc,
    };
