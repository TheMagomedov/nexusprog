import 'dart:async';

import 'package:flutter/widgets.dart';

import 'attachment_draft_store.dart';
import 'attachment_models.dart';
import 'attachment_module.dart';

class AttachmentCoordinator extends ChangeNotifier {
  AttachmentCoordinator({
    required this.chatId,
    required AttachmentModuleRegistry registry,
    required this.onSend,
    AttachmentDraftStore draftStore =
        const SharedPreferencesAttachmentDraftStore(),
    AttachmentCategory initialCategory = AttachmentCategory.gallery,
    String Function()? createId,
  }) : _registry = registry,
       _draftStore = draftStore,
       _category = initialCategory,
       _detent = initialCategory.preferredDetent,
       _createId = createId ?? _defaultCreateId;

  final String chatId;
  final AttachmentSendCallback? onSend;
  final AttachmentModuleRegistry _registry;
  final AttachmentDraftStore _draftStore;
  final String Function() _createId;

  final Map<AttachmentCategory, AttachmentModule> _modules =
      <AttachmentCategory, AttachmentModule>{};
  final Set<AttachmentCategory> _restoredModules = <AttachmentCategory>{};
  final AttachmentSourceGeometryRegistry sourceGeometryRegistry =
      AttachmentSourceGeometryRegistry();

  AttachmentSheetState _state = const AttachmentSheetClosed();
  AttachmentCategory _category;
  AttachmentDetent _detent;
  AttachmentHubDraft? _restoredDraft;
  Future<void>? _restoreFuture;
  List<AttachmentCategory> _allowedCategories = AttachmentCategory.values;
  Timer? _draftTimer;
  int _activationGeneration = 0;
  bool _disposed = false;
  bool _closeSheetAfterSend = true;

  static int _idCounter = 0;

  static String _defaultCreateId() {
    _idCounter += 1;
    return 'attachment_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  AttachmentSheetState get state => _state;
  AttachmentCategory get category => _category;
  AttachmentDetent get detent => _detent;
  List<AttachmentCategory> get allowedCategories => _allowedCategories;
  bool get isVisible => _state is! AttachmentSheetClosed;
  bool get isBusy =>
      _state is AttachmentSheetPreparingSend ||
      _state is AttachmentSheetSending;
  bool get closeSheetAfterSend => _closeSheetAfterSend;

  AttachmentModule get activeModule => moduleFor(_category);

  List<PreparedAttachment> get preparedAttachments =>
      activeModule.preparedAttachments;

  bool get canSend => !isBusy && onSend != null && activeModule.canSend;

  AttachmentModule moduleFor(AttachmentCategory category) {
    return _modules.putIfAbsent(category, () {
      final module = _registry.create(
        category,
        AttachmentModuleDependencies(chatId: chatId, createId: _createId),
      );
      module.addListener(_handleModuleChanged);
      return module;
    });
  }

  Future<void> restoreDraft() {
    return _restoreFuture ??= _restoreDraftInternal();
  }

  Future<void> _restoreDraftInternal() async {
    try {
      final draft = await _draftStore.read(chatId);
      if (_disposed || draft == null) return;
      _restoredDraft = draft;
      final restoredCategory = _resolveAllowedCategory(draft.category);
      _category = restoredCategory;
      _detent = restoredCategory == draft.category
          ? draft.detent
          : restoredCategory.preferredDetent;
      _notify();
    } catch (error) {
      _setState(
        AttachmentSheetFailed(
          AttachmentError(
            'draft_read_failed',
            'Could not restore attachment draft',
            cause: error,
          ),
        ),
      );
    }
  }

  Future<void> open({
    required Rect sourceFrame,
    AttachmentCategory? category,
    Iterable<AttachmentCategory>? allowedCategories,
  }) async {
    if (_disposed || isVisible) return;
    _allowedCategories = _normalizeAllowedCategories(allowedCategories);
    await restoreDraft();
    if (_disposed) return;
    if (_state is AttachmentSheetFailed) {
      _state = const AttachmentSheetClosed();
    }
    final resolvedCategory = _resolveAllowedCategory(category ?? _category);
    if (category != null || resolvedCategory != _category) {
      _category = resolvedCategory;
      _detent = resolvedCategory.preferredDetent;
    }
    _setState(AttachmentSheetOpening(sourceFrame: sourceFrame, progress: 0));
    unawaited(_activate(_category));
  }

  void updateOpeningProgress(double progress) {
    final current = _state;
    if (current is! AttachmentSheetOpening) return;
    _setState(current.copyWith(progress: progress.clamp(0.0, 1.0)));
  }

  void completeOpening() {
    if (_state is! AttachmentSheetOpening) return;
    _setState(AttachmentSheetPresented(category: _category, detent: _detent));
  }

  Future<void> switchCategory(AttachmentCategory next) async {
    if (_disposed ||
        isBusy ||
        next == _category ||
        !_allowedCategories.contains(next) ||
        !_registry.supports(next)) {
      return;
    }
    final previous = _category;
    _category = next;
    _detent = next.preferredDetent;
    final generation = ++_activationGeneration;
    _setState(
      AttachmentSheetSwitchingCategory(from: previous, to: next, progress: 0),
    );

    final previousModule = _modules[previous];
    await previousModule?.suspend();
    if (_disposed || generation != _activationGeneration) return;

    await _activate(next, generation: generation);
    if (_disposed || generation != _activationGeneration) return;
    _setState(AttachmentSheetPresented(category: next, detent: _detent));
    _scheduleDraftWrite();
  }

  void updateCategoryTransition(double progress) {
    final current = _state;
    if (current is! AttachmentSheetSwitchingCategory) return;
    _setState(
      AttachmentSheetSwitchingCategory(
        from: current.from,
        to: current.to,
        progress: progress.clamp(0.0, 1.0),
      ),
    );
  }

  Future<void> _activate(AttachmentCategory target, {int? generation}) async {
    final effectiveGeneration = generation ?? ++_activationGeneration;
    try {
      final module = moduleFor(target);
      if (_restoredModules.add(target)) {
        await module.restoreDraft(_restoredDraft?.moduleDrafts[target]);
      }
      if (_disposed || effectiveGeneration != _activationGeneration) return;
      await module.load();
    } catch (error) {
      if (_disposed || effectiveGeneration != _activationGeneration) return;
      _setState(
        AttachmentSheetFailed(
          AttachmentError(
            'module_load_failed',
            'Could not load ${target.name} attachments',
            cause: error,
          ),
        ),
      );
    }
  }

  void setDetent(AttachmentDetent next) {
    if (_disposed || isBusy || _detent == next) return;
    _detent = next;
    _setState(AttachmentSheetPresented(category: _category, detent: next));
    _scheduleDraftWrite();
  }

  void beginSearch() {
    if (_disposed || isBusy) return;
    _detent = AttachmentDetent.large;
    _setState(AttachmentSheetSearching(_category));
  }

  void endSearch() {
    if (_state is! AttachmentSheetSearching) return;
    _setState(AttachmentSheetPresented(category: _category, detent: _detent));
  }

  void preview(String attachmentId) {
    if (_disposed || attachmentId.isEmpty || isBusy) return;
    _setState(AttachmentSheetPreviewing(attachmentId));
  }

  void endPreview() {
    if (_state is! AttachmentSheetPreviewing) return;
    _setState(AttachmentSheetPresented(category: _category, detent: _detent));
  }

  void updateInteractiveDismissal(double progress) {
    if (_disposed || isBusy) return;
    _setState(AttachmentSheetInteractivelyDismissing(progress.clamp(0.0, 1.0)));
  }

  void cancelInteractiveDismissal() {
    if (_state is! AttachmentSheetInteractivelyDismissing) return;
    _setState(AttachmentSheetPresented(category: _category, detent: _detent));
  }

  void requestClose() {
    if (_disposed || _state is AttachmentSheetClosed || isBusy) return;
    _setState(const AttachmentSheetClosing());
    unawaited(persistDraft());
  }

  void completeClose() {
    if (_disposed || _state is! AttachmentSheetClosing) return;
    unawaited(_suspendSilently(_modules[_category]));
    sourceGeometryRegistry.clear();
    _setState(const AttachmentSheetClosed());
  }

  Future<AttachmentSendResult> sendSelection({Rect? sourceFrame}) async {
    final callback = onSend;
    final attachments = List<PreparedAttachment>.of(preparedAttachments);
    if (_disposed || isBusy || callback == null || attachments.isEmpty) {
      return const AttachmentSendResult.rejected(
        AttachmentError('nothing_to_send', 'No prepared attachment to send'),
      );
    }

    _setState(const AttachmentSheetPreparingSend());
    final resolvedSource =
        sourceFrame ?? sourceGeometryRegistry.firstFrameFor(attachments);
    try {
      final result = await callback(
        AttachmentSendRequest(
          chatId: chatId,
          category: _category,
          attachments: attachments,
          sourceFrame: resolvedSource,
        ),
      );
      if (_disposed) return result;
      if (!result.accepted) {
        if (result.error?.code == 'send_cancelled') {
          _setState(
            AttachmentSheetPresented(category: _category, detent: _detent),
          );
          return result;
        }
        _setState(
          AttachmentSheetFailed(
            result.error ??
                const AttachmentError(
                  'send_rejected',
                  'Attachment was not accepted',
                ),
          ),
        );
        return result;
      }

      _closeSheetAfterSend = result.closeSheet;
      _setState(
        AttachmentSheetSending(
          attachmentId: result.clientMessageId!,
          progress: 1,
        ),
      );
      await activeModule.consumeSentAttachments(attachments);
      await persistDraft();
      return result;
    } catch (error) {
      final attachmentError = error is AttachmentError
          ? error
          : AttachmentError(
              'send_failed',
              'Could not prepare attachment send',
              cause: error,
            );
      if (!_disposed) _setState(AttachmentSheetFailed(attachmentError));
      return AttachmentSendResult.rejected(attachmentError);
    }
  }

  void updateSendingProgress(double progress) {
    final current = _state;
    if (current is! AttachmentSheetSending) return;
    _setState(
      AttachmentSheetSending(
        attachmentId: current.attachmentId,
        progress: progress.clamp(0.0, 1.0),
      ),
    );
  }

  void finishSendTransition({bool closeSheet = true}) {
    if (_state is! AttachmentSheetSending) return;
    if (closeSheet) {
      _setState(const AttachmentSheetClosing());
    } else {
      _setState(AttachmentSheetPresented(category: _category, detent: _detent));
    }
  }

  void recoverFromFailure() {
    if (_state is! AttachmentSheetFailed) return;
    _setState(AttachmentSheetPresented(category: _category, detent: _detent));
  }

  Future<void> clearAllDrafts() async {
    _draftTimer?.cancel();
    for (final module in _modules.values) {
      await module.clearDraft();
    }
    _draftTimer?.cancel();
    _restoredDraft = null;
    await _draftStore.clear(chatId);
  }

  Future<void> persistDraft() async {
    _draftTimer?.cancel();
    if (_disposed) return;
    await _writeDraftSnapshot(_draftSnapshot());
  }

  AttachmentHubDraft _draftSnapshot() {
    final moduleDrafts = <AttachmentCategory, Map<String, Object?>>{
      ...?_restoredDraft?.moduleDrafts,
    };
    for (final entry in _modules.entries) {
      final draft = entry.value.exportDraft();
      moduleDrafts.remove(entry.key);
      if (draft.isNotEmpty) moduleDrafts[entry.key] = draft;
    }
    return AttachmentHubDraft(
      category: _category,
      detent: _detent,
      moduleDrafts: moduleDrafts,
    );
  }

  Future<void> _writeDraftSnapshot(AttachmentHubDraft draft) async {
    try {
      await _draftStore.write(chatId, draft);
    } catch (_) {
      // Draft persistence is best-effort during teardown. Never let storage
      // failures escape an animation/lifecycle callback.
    }
  }

  Future<void> _suspendSilently(AttachmentModule? module) async {
    if (module == null) return;
    try {
      await module.suspend();
    } catch (_) {
      // A plugin cannot keep the sheet alive by failing to suspend.
    }
  }

  List<AttachmentCategory> _normalizeAllowedCategories(
    Iterable<AttachmentCategory>? requested,
  ) {
    if (requested == null) return AttachmentCategory.values;
    final requestedSet = requested.toSet();
    if (requestedSet.isEmpty) {
      throw ArgumentError.value(
        requested,
        'allowedCategories',
        'must contain at least one category',
      );
    }
    final available = <AttachmentCategory>[
      for (final category in AttachmentCategory.values)
        if (requestedSet.contains(category) && _registry.supports(category))
          category,
    ];
    if (available.isEmpty) {
      throw ArgumentError.value(
        requested,
        'allowedCategories',
        'does not contain a registered attachment category',
      );
    }
    return List<AttachmentCategory>.unmodifiable(available);
  }

  AttachmentCategory _resolveAllowedCategory(AttachmentCategory preferred) {
    if (_allowedCategories.contains(preferred) &&
        _registry.supports(preferred)) {
      return preferred;
    }
    for (final category in _allowedCategories) {
      if (_registry.supports(category)) return category;
    }
    throw StateError('No allowed attachment module is registered');
  }

  void _handleModuleChanged() {
    if (_disposed) return;
    _scheduleDraftWrite();
    _notify();
  }

  void _scheduleDraftWrite() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 280), () {
      unawaited(persistDraft());
    });
  }

  void _setState(AttachmentSheetState next) {
    if (_disposed || next == _state) return;
    _state = next;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _draftTimer?.cancel();
    final finalDraft = _draftSnapshot();
    unawaited(_writeDraftSnapshot(finalDraft));
    for (final module in _modules.values) {
      module.removeListener(_handleModuleChanged);
      module.dispose();
    }
    _modules.clear();
    sourceGeometryRegistry.dispose();
    _disposed = true;
    super.dispose();
  }
}
