import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/scheduled_message_draft_store.dart';
import '../data/scheduled_message_repository.dart';
import '../data/scheduled_message_service.dart';
import '../domain/occurrence_calculator.dart';
import '../domain/scheduled_message_models.dart';

enum ScheduledSendMenuAction {
  sendSilently,
  scheduleMessage,
  createReminder,
  sendWhenOnline,
}

enum ScheduleComposerPhase {
  idle,
  openingMenu,
  selectingDate,
  selectingTime,
  selectingRecurrence,
  configuringCustomRecurrence,
  validating,
  creating,
  created,
  failed,
}

@immutable
final class ScheduleComposerSnapshot {
  const ScheduleComposerSnapshot({
    required this.phase,
    this.draft,
    this.createdScheduleId,
    this.error,
    this.previewOccurrences = const <DateTime>[],
    this.validationIssues = const <ScheduleValidationIssue>[],
  });

  final ScheduleComposerPhase phase;
  final ScheduledMessageDraft? draft;
  final String? createdScheduleId;
  final ScheduledServiceException? error;
  final List<DateTime> previewOccurrences;
  final List<ScheduleValidationIssue> validationIssues;
}

/// Owns schedule-composer draft state. It never executes occurrences locally.
final class ScheduleComposerCoordinator extends ChangeNotifier {
  ScheduleComposerCoordinator({
    required ScheduledMessageRepository repository,
    required ScheduledMessageService service,
    required ScheduledMessageDraftStore draftStore,
    DateTime Function()? clock,
    String Function()? requestIdFactory,
  }) : _repository = repository,
       _service = service,
       _draftStore = draftStore,
       _clock = clock ?? DateTime.now,
       _requestIdFactory = requestIdFactory ?? _defaultRequestId;

  final ScheduledMessageRepository _repository;
  final ScheduledMessageService _service;
  final ScheduledMessageDraftStore _draftStore;
  final DateTime Function() _clock;
  final String Function() _requestIdFactory;
  var _generation = 0;
  var _disposed = false;
  Future<ScheduledMessage>? _createInFlight;
  ScheduleComposerSnapshot _snapshot = const ScheduleComposerSnapshot(
    phase: ScheduleComposerPhase.idle,
  );

  ScheduleComposerSnapshot get snapshot => _snapshot;
  ScheduledMessagingCapabilities? get capabilities => _repository.capabilities;

  bool get canSubmit {
    final draft = _snapshot.draft;
    final supported = capabilities?.available ?? false;
    if (!supported ||
        draft == null ||
        draft.attachmentsProcessing ||
        _snapshot.phase == ScheduleComposerPhase.creating ||
        _createInFlight != null) {
      return false;
    }
    return ScheduledMessageValidator.validate(
      content: draft.content,
      schedule: draft.schedule,
    ).isValid;
  }

  Future<void> loadCapabilities() async {
    try {
      await _repository.loadCapabilities();
    } on ScheduledServiceException catch (error) {
      _set(_snapshotWith(phase: ScheduleComposerPhase.failed, error: error));
    }
  }

  void openLongPressMenu() =>
      _set(_snapshotWith(phase: ScheduleComposerPhase.openingMenu));

  Future<void> begin({
    required String draftId,
    required String? chatId,
    required ScheduledActionType actionType,
    required ScheduledMessageContent content,
    required MessageSchedule initialSchedule,
  }) async {
    final existing = await _draftStore.load(draftId);
    final draft =
        existing ??
        ScheduledMessageDraft(
          id: draftId,
          chatId: chatId,
          actionType: actionType,
          content: content,
          schedule: initialSchedule,
          updatedAt: _clock().toUtc(),
        );
    _set(
      ScheduleComposerSnapshot(
        phase: ScheduleComposerPhase.selectingDate,
        draft: draft,
      ),
    );
    await _draftStore.save(draft);
    await refreshPreview();
  }

  Future<void> selectDate(LocalScheduleDate date) async {
    final draft = _requireDraft();
    final start = draft.schedule.start.copyWith(
      year: date.year,
      month: date.month,
      day: date.day,
    );
    await _replaceDraft(
      _copyDraft(draft, schedule: draft.schedule.copyWith(start: start)),
      phase: ScheduleComposerPhase.selectingDate,
    );
    await refreshPreview();
  }

  Future<void> selectTime({required int hour, required int minute}) async {
    final draft = _requireDraft();
    final start = draft.schedule.start.copyWith(hour: hour, minute: minute);
    await _replaceDraft(
      _copyDraft(draft, schedule: draft.schedule.copyWith(start: start)),
      phase: ScheduleComposerPhase.selectingTime,
    );
    await refreshPreview();
  }

  Future<void> selectRecurrence(RecurrenceRule? recurrence) async {
    final draft = _requireDraft();
    final custom = recurrence is CustomRecurrence;
    await _replaceDraft(
      _copyDraft(
        draft,
        schedule: draft.schedule.copyWith(
          recurrence: recurrence,
          clearRecurrence: recurrence == null,
        ),
      ),
      phase: custom
          ? ScheduleComposerPhase.configuringCustomRecurrence
          : ScheduleComposerPhase.selectingRecurrence,
    );
    await refreshPreview();
  }

  Future<void> selectEndCondition(RecurrenceEndCondition endCondition) async {
    final draft = _requireDraft();
    await _replaceDraft(
      _copyDraft(
        draft,
        schedule: draft.schedule.copyWith(endCondition: endCondition),
      ),
      phase: _snapshot.phase,
    );
    await refreshPreview();
  }

  Future<void> selectTimeZone({
    required String identifier,
    required bool preserveWallClock,
  }) async {
    final draft = _requireDraft();
    // Changing the instant while preserving an absolute point requires the
    // server tz database. The client only changes zone/policy here; the server
    // returns canonical start/next occurrence on commit.
    final schedule = draft.schedule.copyWith(
      timeZoneIdentifier: identifier,
      timeZonePolicy: preserveWallClock
          ? TimeZonePolicy.fixedToOriginalTimeZone
          : TimeZonePolicy.followCreatorTimeZone,
    );
    await _replaceDraft(
      _copyDraft(draft, schedule: schedule),
      phase: _snapshot.phase,
    );
    await refreshPreview();
  }

  Future<void> updateContent(
    ScheduledMessageContent content, {
    bool attachmentsProcessing = false,
  }) async {
    final draft = _requireDraft();
    await _replaceDraft(
      _copyDraft(
        draft,
        content: content,
        attachmentsProcessing: attachmentsProcessing,
      ),
      phase: _snapshot.phase,
    );
  }

  Future<void> refreshPreview({int count = 3}) async {
    final draft = _snapshot.draft;
    if (draft == null) return;
    final generation = ++_generation;
    final validation = ScheduledMessageValidator.validate(
      content: draft.content,
      schedule: draft.schedule,
    );
    _set(
      _snapshotWith(
        phase: validation.isValid
            ? _snapshot.phase
            : ScheduleComposerPhase.validating,
        validationIssues: validation.issues,
      ),
    );
    if (!validation.isValid || capabilities?.available != true) return;
    try {
      final preview = await _service.previewOccurrences(
        schedule: draft.schedule,
        count: count,
      );
      if (_disposed || generation != _generation) return;
      _set(_snapshotWith(previewOccurrences: preview));
    } on ScheduledServiceException catch (error) {
      if (_disposed || generation != _generation) return;
      _set(_snapshotWith(error: error));
    }
  }

  /// Coalesces repeated confirmation taps into one idempotent create request.
  ///
  /// The transport also carries an idempotency key, but preventing duplicate
  /// optimistic entries here keeps the UI and accessibility announcements
  /// deterministic while a slow request is in flight.
  Future<ScheduledMessage> create() {
    final existing = _createInFlight;
    if (existing != null) return existing;

    late final Future<ScheduledMessage> tracked;
    tracked = _createOnce().whenComplete(() {
      if (identical(_createInFlight, tracked)) _createInFlight = null;
    });
    _createInFlight = tracked;
    return tracked;
  }

  Future<ScheduledMessage> _createOnce() async {
    final draft = _requireDraft();
    final validation = ScheduledMessageValidator.validate(
      content: draft.content,
      schedule: draft.schedule,
    );
    if (!validation.isValid) {
      _set(
        _snapshotWith(
          phase: ScheduleComposerPhase.validating,
          validationIssues: validation.issues,
        ),
      );
      throw const ScheduledServiceException(
        ScheduledServiceErrorCode.validation,
        'Schedule validation failed',
      );
    }
    if (capabilities?.available != true) {
      const error = ScheduledServiceException(
        ScheduledServiceErrorCode.unsupported,
        'Backend scheduling capability is not available',
      );
      _set(_snapshotWith(phase: ScheduleComposerPhase.failed, error: error));
      throw error;
    }
    _set(_snapshotWith(phase: ScheduleComposerPhase.creating, error: null));
    try {
      final created = await _repository.createOptimistically(
        CreateScheduledMessageRequest(
          clientRequestId: _requestIdFactory(),
          actionType: draft.actionType,
          chatId: draft.chatId,
          content: draft.content,
          schedule: draft.schedule,
        ),
      );
      await _draftStore.delete(draft.id);
      _set(
        ScheduleComposerSnapshot(
          phase: ScheduleComposerPhase.created,
          createdScheduleId: created.id,
          previewOccurrences: _snapshot.previewOccurrences,
        ),
      );
      return created;
    } on ScheduledServiceException catch (error) {
      _set(_snapshotWith(phase: ScheduleComposerPhase.failed, error: error));
      rethrow;
    }
  }

  Future<void> cancel({bool discardDraft = false}) async {
    final draft = _snapshot.draft;
    _generation += 1;
    if (discardDraft && draft != null) await _draftStore.delete(draft.id);
    _set(const ScheduleComposerSnapshot(phase: ScheduleComposerPhase.idle));
  }

  ScheduledMessageDraft _requireDraft() =>
      _snapshot.draft ?? (throw StateError('Schedule composer has no draft'));

  Future<void> _replaceDraft(
    ScheduledMessageDraft draft, {
    required ScheduleComposerPhase phase,
  }) async {
    _set(_snapshotWith(phase: phase, draft: draft, error: null));
    await _draftStore.save(draft);
  }

  ScheduledMessageDraft _copyDraft(
    ScheduledMessageDraft value, {
    ScheduledMessageContent? content,
    MessageSchedule? schedule,
    bool? attachmentsProcessing,
  }) => ScheduledMessageDraft(
    id: value.id,
    chatId: value.chatId,
    actionType: value.actionType,
    content: content ?? value.content,
    schedule: schedule ?? value.schedule,
    updatedAt: _clock().toUtc(),
    attachmentsProcessing: attachmentsProcessing ?? value.attachmentsProcessing,
  );

  ScheduleComposerSnapshot _snapshotWith({
    ScheduleComposerPhase? phase,
    ScheduledMessageDraft? draft,
    String? createdScheduleId,
    ScheduledServiceException? error,
    List<DateTime>? previewOccurrences,
    List<ScheduleValidationIssue>? validationIssues,
  }) => ScheduleComposerSnapshot(
    phase: phase ?? _snapshot.phase,
    draft: draft ?? _snapshot.draft,
    createdScheduleId: createdScheduleId ?? _snapshot.createdScheduleId,
    error: error,
    previewOccurrences: previewOccurrences ?? _snapshot.previewOccurrences,
    validationIssues: validationIssues ?? _snapshot.validationIssues,
  );

  void _set(ScheduleComposerSnapshot value) {
    if (_disposed) return;
    _snapshot = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation += 1;
    super.dispose();
  }

  static var _requestCounter = 0;
  static String _defaultRequestId() =>
      'schedule-${DateTime.now().microsecondsSinceEpoch}-${_requestCounter++}';
}

enum ScheduledMessageScreenPhase {
  loading,
  ready,
  editing,
  performingAction,
  failed,
}

final class ScheduledMessageScreenController extends ChangeNotifier {
  ScheduledMessageScreenController(this.repository) {
    repository.addListener(_repositoryChanged);
  }

  final ScheduledMessageRepository repository;
  ScheduledMessageScreenPhase phase = ScheduledMessageScreenPhase.loading;
  String? editingScheduleId;

  List<ScheduledMessage> get messages => repository.messages;
  ScheduledServiceException? get error => repository.lastError;

  Future<void> load({String? chatId}) async {
    await repository.hydrate();
    await repository.synchronize(chatId: chatId);
    _repositoryChanged();
  }

  void edit(String scheduleId) {
    editingScheduleId = scheduleId;
    phase = ScheduledMessageScreenPhase.editing;
    notifyListeners();
  }

  void _repositoryChanged() {
    phase = switch (repository.state) {
      ScheduledRepositoryState.idle ||
      ScheduledRepositoryState.loading => ScheduledMessageScreenPhase.loading,
      ScheduledRepositoryState.ready => ScheduledMessageScreenPhase.ready,
      ScheduledRepositoryState.performingAction =>
        ScheduledMessageScreenPhase.performingAction,
      ScheduledRepositoryState.failed => ScheduledMessageScreenPhase.failed,
    };
    notifyListeners();
  }

  @override
  void dispose() {
    repository.removeListener(_repositoryChanged);
    super.dispose();
  }
}
