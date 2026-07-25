import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/quick_forward_service.dart';
import '../domain/forward_models.dart';
import '../domain/quick_forward_models.dart';

class QuickForwardCoordinator extends ChangeNotifier {
  QuickForwardCoordinator({
    required String accountId,
    required QuickForwardService service,
    ForwardPrivacyService? privacyService,
    int maximumRecipients = 20,
    String Function()? operationIdFactory,
  }) : _accountId = accountId,
       _service = service,
       _privacyService = privacyService ?? const LocalForwardPrivacyService(),
       maximumRecipients = maximumRecipients.clamp(1, 100),
       _operationIdFactory = operationIdFactory ?? _defaultOperationId;

  final String _accountId;
  final QuickForwardService _service;
  final ForwardPrivacyService _privacyService;
  final String Function() _operationIdFactory;
  final int maximumRecipients;
  List<QuickForwardDestination> _destinations =
      const <QuickForwardDestination>[];
  QuickForwardState _state = const QuickForwardState();
  String _comment = '';
  bool _sendSilently = false;
  String? _activeOperationId;
  Future<QuickForwardResult>? _sendInFlight;
  int? _inFlightSessionVersion;
  int _sessionVersion = 0;

  QuickForwardState get state => _state;
  String get comment => _comment;
  bool get sendSilently => _sendSilently;
  List<QuickForwardDestination> get destinations =>
      List<QuickForwardDestination>.unmodifiable(_destinations);

  List<QuickForwardDestination> get selectedDestinations => _destinations
      .where((item) => _state.selectedChatIds.contains(item.chatId))
      .toList(growable: false);

  void present({
    required ForwardSourceReference source,
    required List<QuickForwardDestination> destinations,
    Set<String> initialSelection = const <String>{},
    String initialComment = '',
  }) {
    if (!source.canQuickForward) {
      throw const QuickForwardError(
        'source_protected',
        'This publication cannot be forwarded',
        retryable: false,
      );
    }
    _sessionVersion += 1;
    final uniqueDestinations = <String, QuickForwardDestination>{};
    for (final destination in destinations) {
      uniqueDestinations.putIfAbsent(destination.chatId, () => destination);
    }
    _destinations = List<QuickForwardDestination>.unmodifiable(
      uniqueDestinations.values,
    );
    final allowed = initialSelection
        .where(
          (id) =>
              _destinations.any((item) => item.chatId == id && item.selectable),
        )
        .take(maximumRecipients)
        .toSet();
    _comment = initialComment;
    _activeOperationId = null;
    _state = QuickForwardState(
      phase: QuickForwardPhase.selecting,
      source: source,
      selectedChatIds: Set<String>.unmodifiable(allowed),
      progress: 1,
    );
    notifyListeners();
  }

  bool toggleRecipient(String chatId) {
    if (_state.phase == QuickForwardPhase.sending ||
        _state.phase == QuickForwardPhase.validating) {
      return false;
    }
    final target = _destinations.where((item) => item.chatId == chatId);
    if (target.isEmpty || !target.first.selectable) return false;
    final selected = Set<String>.from(_state.selectedChatIds);
    if (!selected.remove(chatId)) {
      if (selected.length >= maximumRecipients) return false;
      selected.add(chatId);
    }
    _activeOperationId = null;
    _state = _state.copyWith(
      phase: _state.query.isEmpty
          ? QuickForwardPhase.selecting
          : QuickForwardPhase.searching,
      selectedChatIds: Set<String>.unmodifiable(selected),
      clearError: true,
    );
    notifyListeners();
    return true;
  }

  void search(String query) {
    if (_isSending) return;
    _state = _state.copyWith(
      phase: query.trim().isEmpty
          ? QuickForwardPhase.selecting
          : QuickForwardPhase.searching,
      query: query,
    );
    notifyListeners();
  }

  void updateComment(String value) {
    if (_isSending || value == _comment) return;
    _comment = value;
    _activeOperationId = null;
    notifyListeners();
  }

  void updateSendSilently(bool value) {
    if (_isSending || value == _sendSilently) return;
    _sendSilently = value;
    _activeOperationId = null;
    notifyListeners();
  }

  ForwardDraft buildFlexibleDraft() {
    final source = _state.source;
    if (source == null) throw StateError('Quick Forward is not presented');
    return ForwardDraft(
      id: _activeOperationId ?? _operationIdFactory(),
      accountId: _accountId,
      sources: <ForwardSourceReference>[source],
      destinationChatIds: _state.selectedChatIds.toList(growable: false),
      comment: _comment.trim().isEmpty ? null : _comment.trim(),
      sendSilently: _sendSilently,
    );
  }

  Future<QuickForwardResult> send() {
    final active = _sendInFlight;
    if (active != null) {
      if (_inFlightSessionVersion == _sessionVersion) return active;
      return Future<QuickForwardResult>.error(
        const QuickForwardError(
          'operation_in_progress',
          'Another forwarding operation is still finishing',
          retryable: false,
        ),
      );
    }
    final sessionVersion = _sessionVersion;
    late final Future<QuickForwardResult> future;
    future = _performSend(sessionVersion).whenComplete(() {
      if (identical(_sendInFlight, future)) {
        _sendInFlight = null;
        _inFlightSessionVersion = null;
      }
    });
    _sendInFlight = future;
    _inFlightSessionVersion = sessionVersion;
    return future;
  }

  Future<QuickForwardResult> _performSend(int sessionVersion) async {
    final source = _state.source;
    if (source == null || !source.canQuickForward) {
      throw const QuickForwardError(
        'source_unavailable',
        'Publication is unavailable',
        retryable: false,
      );
    }
    if (_state.selectedChatIds.isEmpty) {
      throw const QuickForwardError(
        'destinations_empty',
        'Select at least one destination',
        retryable: false,
      );
    }
    final operationId = _activeOperationId ??= _operationIdFactory();
    final draft = buildFlexibleDraft();
    final request = QuickForwardRequest(
      sourceChatId: source.sourceChatId,
      sourceMessageId: source.sourceMessageId,
      sourceRevision: source.sourceRevision,
      destinationChatIds: _state.selectedChatIds.toList(growable: false),
      comment: _comment.trim().isEmpty ? null : _comment.trim(),
      sendSilently: _sendSilently,
      operationId: operationId,
    );
    _state = _state.copyWith(
      phase: QuickForwardPhase.validating,
      draft: draft,
      progress: 0,
      clearError: true,
    );
    notifyListeners();
    try {
      await _privacyService.validate(
        request: request,
        destinations: _destinations,
      );
      _ensureCurrentSession(sessionVersion);
      _state = _state.copyWith(
        phase: QuickForwardPhase.sending,
        progress: 0.35,
      );
      notifyListeners();
      final result = await _service.send(request);
      _ensureCurrentSession(sessionVersion);
      _state = _state.copyWith(
        phase: result.isFailure
            ? QuickForwardPhase.failed
            : result.isPartial
            ? QuickForwardPhase.partiallyCompleted
            : QuickForwardPhase.completed,
        result: result,
        error: result.isFailure
            ? const QuickForwardError(
                'all_destinations_failed',
                'Не удалось переслать публикацию',
              )
            : null,
        clearError: !result.isFailure,
        progress: 1,
      );
      notifyListeners();
      return result;
    } on QuickForwardError catch (error) {
      if (sessionVersion != _sessionVersion) {
        throw _state.error ?? error;
      }
      _state = _state.copyWith(phase: QuickForwardPhase.failed, error: error);
      notifyListeners();
      rethrow;
    } catch (error) {
      final typed = QuickForwardError('forward_failed', '$error');
      _state = _state.copyWith(phase: QuickForwardPhase.failed, error: typed);
      notifyListeners();
      throw typed;
    }
  }

  void invalidateDeletedSource() {
    _sessionVersion += 1;
    final error = const QuickForwardError(
      'source_deleted',
      'Публикация удалена',
      retryable: false,
    );
    _state = _state.copyWith(phase: QuickForwardPhase.failed, error: error);
    notifyListeners();
  }

  void reset() {
    _sessionVersion += 1;
    _destinations = const <QuickForwardDestination>[];
    _comment = '';
    _activeOperationId = null;
    _state = const QuickForwardState();
    notifyListeners();
  }

  Future<QuickForwardResult> retryFailed() {
    final failed = _state.result?.failed ?? const [];
    if (failed.isEmpty) {
      return Future<QuickForwardResult>.error(
        const QuickForwardError(
          'failed_destinations_empty',
          'There are no failed destinations to retry',
          retryable: false,
        ),
      );
    }
    final allowed = failed
        .map((item) => item.chatId)
        .where(
          (id) => _destinations.any(
            (destination) => destination.chatId == id && destination.selectable,
          ),
        )
        .take(maximumRecipients)
        .toSet();
    if (allowed.isEmpty) {
      return Future<QuickForwardResult>.error(
        const QuickForwardError(
          'failed_destinations_unavailable',
          'Failed destinations are no longer available',
          retryable: false,
        ),
      );
    }
    _activeOperationId = null;
    _state = _state.copyWith(
      phase: QuickForwardPhase.selecting,
      selectedChatIds: Set<String>.unmodifiable(allowed),
      clearError: true,
    );
    notifyListeners();
    return send();
  }

  bool get _isSending =>
      _state.phase == QuickForwardPhase.validating ||
      _state.phase == QuickForwardPhase.sending;

  void _ensureCurrentSession(int version) {
    if (version != _sessionVersion) {
      throw const QuickForwardError(
        'source_invalidated',
        'Publication is no longer available',
        retryable: false,
      );
    }
  }

  static String _defaultOperationId() =>
      'qf-${DateTime.now().toUtc().microsecondsSinceEpoch}';
}
