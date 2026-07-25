import 'package:flutter/widgets.dart';

import 'attachment_models.dart';

typedef AttachmentModuleFactory =
    AttachmentModule Function(AttachmentModuleDependencies dependencies);

@immutable
class AttachmentModuleDependencies {
  const AttachmentModuleDependencies({
    required this.chatId,
    required this.createId,
  });

  final String chatId;
  final String Function() createId;
}

@immutable
class AttachmentModuleViewContext {
  const AttachmentModuleViewContext({
    required this.chatId,
    required this.isRussian,
    required this.onSend,
    required this.onPreview,
    required this.onRequestLargeDetent,
    required this.onSearchChanged,
    required this.sourceGeometryRegistry,
  });

  final String chatId;
  final bool isRussian;
  final VoidCallback onSend;
  final ValueChanged<String> onPreview;
  final VoidCallback onRequestLargeDetent;
  final ValueChanged<bool> onSearchChanged;
  final AttachmentSourceGeometryRegistry sourceGeometryRegistry;
}

/// Plugin boundary for an attachment category.
///
/// Modules own their draft and selection state. The hub coordinator only keeps
/// the active module mounted, while inactive module objects remain lightweight
/// and can restore their draft on the next activation.
abstract interface class AttachmentModule implements Listenable {
  AttachmentCategory get category;
  String get title;
  IconData get icon;
  List<PreparedAttachment> get preparedAttachments;
  bool get canSend;
  bool get isLoading;

  Future<void> load();
  Future<void> suspend();
  Future<void> restoreDraft(Map<String, Object?>? draft);
  Future<void> clearDraft();
  Future<void> consumeSentAttachments(List<PreparedAttachment> attachments);
  Map<String, Object?> exportDraft();
  Widget buildView(
    BuildContext context,
    AttachmentModuleViewContext viewContext,
  );
  void dispose();
}

abstract class AttachmentModuleController extends ChangeNotifier
    implements AttachmentModule {
  AttachmentModuleController({required this.dependencies});

  @protected
  final AttachmentModuleDependencies dependencies;

  bool _isLoading = false;
  bool _disposed = false;

  @override
  bool get isLoading => _isLoading;

  @protected
  bool get isDisposed => _disposed;

  @protected
  void setLoading(bool value) {
    if (_isLoading == value || _disposed) return;
    _isLoading = value;
    notifyListeners();
  }

  @protected
  void notifyModuleChanged() {
    if (!_disposed) notifyListeners();
  }

  @override
  Future<void> suspend() async {}

  @override
  Future<void> clearDraft() async {}

  @override
  Future<void> consumeSentAttachments(List<PreparedAttachment> attachments) =>
      clearDraft();

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class AttachmentModuleRegistry {
  AttachmentModuleRegistry([
    Map<AttachmentCategory, AttachmentModuleFactory>? factories,
  ]) : _factories = <AttachmentCategory, AttachmentModuleFactory>{
         ...?factories,
       };

  final Map<AttachmentCategory, AttachmentModuleFactory> _factories;

  void register(AttachmentCategory category, AttachmentModuleFactory factory) {
    _factories[category] = factory;
  }

  bool supports(AttachmentCategory category) =>
      _factories.containsKey(category);

  AttachmentModule create(
    AttachmentCategory category,
    AttachmentModuleDependencies dependencies,
  ) {
    final factory = _factories[category];
    if (factory == null) {
      throw StateError('No attachment module registered for ${category.name}');
    }
    final module = factory(dependencies);
    if (module.category != category) {
      module.dispose();
      throw StateError(
        'Attachment factory for ${category.name} returned ${module.category.name}',
      );
    }
    return module;
  }
}

class AttachmentSourceGeometryRegistry extends ChangeNotifier {
  final Map<String, Rect> _frames = <String, Rect>{};

  void update(String attachmentId, Rect frame) {
    if (attachmentId.isEmpty ||
        frame.isEmpty ||
        _frames[attachmentId] == frame) {
      return;
    }
    _frames[attachmentId] = frame;
    notifyListeners();
  }

  void remove(String attachmentId) {
    if (_frames.remove(attachmentId) != null) notifyListeners();
  }

  Rect? frameFor(String attachmentId) => _frames[attachmentId];

  Rect? firstFrameFor(Iterable<PreparedAttachment> attachments) {
    for (final attachment in attachments) {
      final frame = _frames[attachment.id];
      if (frame != null && !frame.isEmpty) return frame;
    }
    return null;
  }

  void clear() {
    if (_frames.isEmpty) return;
    _frames.clear();
    notifyListeners();
  }
}

extension AttachmentCategoryPresentation on AttachmentCategory {
  String title({required bool isRussian}) => switch (this) {
    AttachmentCategory.gallery => isRussian ? 'Галерея' : 'Gallery',
    AttachmentCategory.file => isRussian ? 'Файлы' : 'Files',
    AttachmentCategory.location => isRussian ? 'Геопозиция' : 'Location',
    AttachmentCategory.poll => isRussian ? 'Опрос' : 'Poll',
    AttachmentCategory.checklist => isRussian ? 'Чек-лист' : 'Checklist',
    AttachmentCategory.contact => isRussian ? 'Контакт' : 'Contact',
  };

  AttachmentDetent get preferredDetent => switch (this) {
    AttachmentCategory.gallery => AttachmentDetent.medium,
    AttachmentCategory.file => AttachmentDetent.medium,
    AttachmentCategory.location => AttachmentDetent.large,
    AttachmentCategory.poll => AttachmentDetent.medium,
    AttachmentCategory.checklist => AttachmentDetent.medium,
    AttachmentCategory.contact => AttachmentDetent.large,
  };
}
