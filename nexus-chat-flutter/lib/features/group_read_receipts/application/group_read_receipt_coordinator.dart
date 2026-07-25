import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../data/group_read_receipt_service.dart';
import '../domain/group_read_receipt_models.dart';
import '../domain/read_receipt_visibility_policy.dart';
import 'group_read_receipt_store.dart';

class GroupReadReceiptCoordinator extends ChangeNotifier {
  GroupReadReceiptCoordinator({
    required GroupReadReceiptService service,
    GroupReadReceiptStore? store,
    this.pageSize = 40,
    this.searchDebounce = const Duration(milliseconds: 250),
    this.unreadPrivacyEnabled = false,
  }) : _service = service,
       _store = store ?? GroupReadReceiptStore.instance;

  final GroupReadReceiptService _service;
  final GroupReadReceiptStore _store;
  final int pageSize;
  final Duration searchDebounce;
  final bool unreadPrivacyEnabled;

  MessageReadDetailsState _state = const MessageReadDetailsState.closed();
  MessageReadDetailsState get state => _state;

  String? _chatId;
  String? _messageId;
  CancelToken? _cancelToken;
  Timer? _searchTimer;
  int _generation = 0;
  bool _readerPageInFlight = false;
  bool _unreadPageInFlight = false;
  bool _disposed = false;
  ReadReceiptSort _sessionSort = ReadReceiptSort.newest;

  Future<void> open({
    required String chatId,
    required String messageId,
    required ReadReceiptVisibilityDecision visibility,
  }) async {
    _cancelActiveRequest('Opening another read-receipt source');
    final generation = ++_generation;
    _chatId = chatId;
    _messageId = messageId;
    _cancelToken = CancelToken();

    if (_store.isSourceDeleted(chatId, messageId)) {
      _setState(MessageReadDetailsState.sourceDeleted(messageId));
      return;
    }
    if (!visibility.canFetchParticipantList) {
      _setState(
        MessageReadDetailsState.unavailable(
          messageId,
          visibility.reason ?? ReadReceiptUnavailableReason.notAuthorized,
        ),
      );
      return;
    }

    _setState(MessageReadDetailsState.loadingSummary(messageId));
    try {
      final cached = _store.summaryFor(chatId, messageId);
      if (cached != null) {
        _setState(_state.copyWith(summary: cached, progress: 0.2));
      }
      final fetched = await _service.fetchSummary(
        chatId: chatId,
        messageId: messageId,
        cancelToken: _cancelToken,
      );
      if (!_isCurrent(generation, messageId)) return;
      _store.applySummary(fetched);
      final summary = _store.summaryFor(chatId, messageId) ?? fetched;
      _setState(
        _state.copyWith(
          phase: MessageReadDetailsPhase.loadingReaders,
          progress: 0.45,
          summary: summary,
          sort: _sessionSort,
        ),
      );
      final page = await _service.fetchReaders(
        chatId: chatId,
        messageId: messageId,
        cursor: null,
        sort: _sessionSort,
        limit: pageSize,
        cancelToken: _cancelToken,
      );
      if (!_isCurrent(generation, messageId)) return;
      // A websocket event can arrive while the first page is in flight. Keep
      // those readers and merge the response instead of replacing fresh data.
      final readers = _sorted(
        _deduplicateReaders(<ParticipantReadReceipt>[
          ..._state.readers,
          ...page.items,
        ]),
        _sessionSort,
      );
      _setState(
        _state.copyWith(
          phase: MessageReadDetailsPhase.ready,
          progress: 1,
          readers: readers,
          visibleReaders: readers,
          nextReadersCursor: page.nextCursor,
          clearNextReadersCursor: page.nextCursor == null,
        ),
      );
    } catch (error) {
      _handleFailure(error, generation, messageId);
    }
  }

  Future<void> loadMoreReaders() async {
    final chatId = _chatId;
    final messageId = _messageId;
    final cursor = _state.nextReadersCursor;
    if (_disposed ||
        chatId == null ||
        messageId == null ||
        cursor == null ||
        _readerPageInFlight) {
      return;
    }
    final generation = _generation;
    _readerPageInFlight = true;
    final previousPhase = _state.phase;
    _setState(_state.copyWith(phase: MessageReadDetailsPhase.loadingMore));
    try {
      final page = await _service.fetchReaders(
        chatId: chatId,
        messageId: messageId,
        cursor: cursor,
        sort: _state.sort,
        limit: pageSize,
        cancelToken: _cancelToken,
      );
      if (!_isCurrent(generation, messageId)) return;
      final merged = _sorted(
        _deduplicateReaders(<ParticipantReadReceipt>[
          ..._state.readers,
          ...page.items,
        ]),
        _state.sort,
      );
      _setState(
        _state.copyWith(
          phase: _state.query.isEmpty
              ? MessageReadDetailsPhase.ready
              : MessageReadDetailsPhase.searching,
          readers: merged,
          visibleReaders: _filterReaders(merged, _state.query),
          nextReadersCursor: page.nextCursor,
          clearNextReadersCursor: page.nextCursor == null,
        ),
      );
    } catch (error) {
      if (!_isCancellation(error) && _isCurrent(generation, messageId)) {
        _setState(_state.copyWith(phase: previousPhase));
      }
    } finally {
      _readerPageInFlight = false;
    }
  }

  Future<void> setSort(ReadReceiptSort sort) async {
    if (_disposed ||
        sort == _state.sort ||
        _chatId == null ||
        _messageId == null) {
      return;
    }
    _sessionSort = sort;
    _searchTimer?.cancel();
    final chatId = _chatId!;
    final messageId = _messageId!;
    final generation = ++_generation;
    _cancelActiveRequest(
      'Changing read-receipt sort',
      incrementGeneration: false,
    );
    _cancelToken = CancelToken();
    _setState(
      _state.copyWith(
        phase: MessageReadDetailsPhase.loadingReaders,
        sort: sort,
        readers: const <ParticipantReadReceipt>[],
        visibleReaders: const <ParticipantReadReceipt>[],
        clearNextReadersCursor: true,
        query: '',
      ),
    );
    try {
      final page = await _service.fetchReaders(
        chatId: chatId,
        messageId: messageId,
        cursor: null,
        sort: sort,
        limit: pageSize,
        cancelToken: _cancelToken,
      );
      if (!_isCurrent(generation, messageId)) return;
      // Preserve readers inserted by realtime while this sort request was in
      // flight. The requested sort is reapplied to the merged collection.
      final readers = _sorted(
        _deduplicateReaders(<ParticipantReadReceipt>[
          ..._state.readers,
          ...page.items,
        ]),
        sort,
      );
      _setState(
        _state.copyWith(
          phase: MessageReadDetailsPhase.ready,
          readers: readers,
          visibleReaders: readers,
          nextReadersCursor: page.nextCursor,
          clearNextReadersCursor: page.nextCursor == null,
        ),
      );
    } catch (error) {
      _handleFailure(error, generation, messageId);
    }
  }

  void setSearchQuery(String query) {
    if (_disposed) return;
    _searchTimer?.cancel();
    final normalizedQuery = query.trim();
    if (normalizedQuery == _state.query) return;
    if (normalizedQuery.isEmpty) {
      _setState(
        _state.copyWith(
          phase: MessageReadDetailsPhase.ready,
          query: '',
          visibleReaders: _state.readers,
        ),
      );
      return;
    }
    _setState(
      _state.copyWith(
        phase: MessageReadDetailsPhase.searching,
        query: normalizedQuery,
      ),
    );
    final generation = _generation;
    final messageId = _messageId;
    _searchTimer = Timer(searchDebounce, () {
      if (messageId == null ||
          !_isCurrent(generation, messageId) ||
          _state.query != normalizedQuery) {
        return;
      }
      _setState(
        _state.copyWith(
          visibleReaders: _filterReaders(_state.readers, normalizedQuery),
        ),
      );
      unawaited(
        _completeReaderPaginationForSearch(
          generation,
          messageId,
          normalizedQuery,
        ),
      );
    });
  }

  Future<void> _completeReaderPaginationForSearch(
    int generation,
    String messageId,
    String query,
  ) async {
    while (_isCurrent(generation, messageId) &&
        _state.query == query &&
        _state.nextReadersCursor != null) {
      final before = _state.nextReadersCursor;
      await loadMoreReaders();
      if (_state.nextReadersCursor == before) break;
    }
    if (_isCurrent(generation, messageId) && _state.query == query) {
      _setState(
        _state.copyWith(
          phase: MessageReadDetailsPhase.searching,
          visibleReaders: _filterReaders(_state.readers, query),
        ),
      );
    }
  }

  Future<void> setUnreadExpanded(bool expanded) async {
    if (_disposed || !unreadPrivacyEnabled) return;
    _setState(_state.copyWith(unreadExpanded: expanded));
    if (!expanded || _state.unreadMembers.isNotEmpty) return;
    await loadMoreUnreadMembers(firstPage: true);
  }

  Future<void> loadMoreUnreadMembers({bool firstPage = false}) async {
    final chatId = _chatId;
    final messageId = _messageId;
    if (_disposed ||
        !unreadPrivacyEnabled ||
        chatId == null ||
        messageId == null ||
        _unreadPageInFlight ||
        (!firstPage && _state.nextUnreadCursor == null)) {
      return;
    }
    final generation = _generation;
    _unreadPageInFlight = true;
    try {
      final page = await _service.fetchUnreadMembers(
        chatId: chatId,
        messageId: messageId,
        cursor: firstPage ? null : _state.nextUnreadCursor,
        limit: pageSize,
        cancelToken: _cancelToken,
      );
      if (!_isCurrent(generation, messageId)) return;
      final merged = _deduplicateUnread(<UnreadParticipant>[
        if (!firstPage) ..._state.unreadMembers,
        ...page.items,
      ]);
      _setState(
        _state.copyWith(
          unreadMembers: merged,
          nextUnreadCursor: page.nextCursor,
          clearNextUnreadCursor: page.nextCursor == null,
        ),
      );
    } catch (error) {
      if (!_isCancellation(error)) rethrow;
    } finally {
      _unreadPageInFlight = false;
    }
  }

  void applyRealtimeUpdate({
    required MessageReadReceiptSummary summary,
    ParticipantReadReceipt? newReader,
  }) {
    if (_disposed) return;
    final result = _store.applySummary(summary);
    if (result != VersionedReceiptApplyResult.inserted &&
        result != VersionedReceiptApplyResult.updated) {
      return;
    }
    if (_chatId != summary.chatId || _messageId != summary.messageId) return;

    var readers = _state.readers;
    if (newReader != null) {
      readers = _sorted(
        _deduplicateReaders(<ParticipantReadReceipt>[
          newReader,
          ...readers.where((reader) => reader.userId != newReader.userId),
        ]),
        _state.sort,
      );
    }
    _setState(
      _state.copyWith(
        summary: summary,
        readers: readers,
        visibleReaders: _filterReaders(readers, _state.query),
      ),
    );
  }

  void sourceDeleted({required String chatId, required String messageId}) {
    _store.markSourceDeleted(chatId, messageId);
    if (_chatId != chatId || _messageId != messageId || _disposed) return;
    _cancelActiveRequest('Source message deleted');
    _setState(MessageReadDetailsState.sourceDeleted(messageId));
  }

  void close() {
    if (_disposed) return;
    _cancelActiveRequest('Read-receipt details closed');
    _chatId = null;
    _messageId = null;
    _setState(const MessageReadDetailsState.closed());
  }

  void _handleFailure(Object error, int generation, String messageId) {
    if (!_isCurrent(generation, messageId) || _isCancellation(error)) return;
    final receiptError = _asReceiptError(error);
    if (receiptError.code == ReadReceiptErrorCode.notFound) {
      sourceDeleted(chatId: _chatId!, messageId: messageId);
      return;
    }
    _setState(MessageReadDetailsState.failed(messageId, receiptError));
  }

  bool _isCurrent(int generation, String messageId) =>
      !_disposed && _generation == generation && _messageId == messageId;

  void _cancelActiveRequest(String reason, {bool incrementGeneration = true}) {
    _searchTimer?.cancel();
    _searchTimer = null;
    _cancelToken?.cancel(reason);
    _cancelToken = null;
    if (incrementGeneration) _generation += 1;
    _readerPageInFlight = false;
    _unreadPageInFlight = false;
  }

  void _setState(MessageReadDetailsState value) {
    if (_disposed || value == _state) return;
    _state = value;
    notifyListeners();
  }

  static List<ParticipantReadReceipt> _deduplicateReaders(
    Iterable<ParticipantReadReceipt> values,
  ) {
    final byUser = <String, ParticipantReadReceipt>{};
    for (final value in values) {
      byUser.putIfAbsent(value.userId, () => value);
    }
    return List<ParticipantReadReceipt>.unmodifiable(byUser.values);
  }

  static List<UnreadParticipant> _deduplicateUnread(
    Iterable<UnreadParticipant> values,
  ) {
    final byUser = <String, UnreadParticipant>{};
    for (final value in values) {
      byUser.putIfAbsent(value.userId, () => value);
    }
    return List<UnreadParticipant>.unmodifiable(byUser.values);
  }

  static List<ParticipantReadReceipt> _sorted(
    Iterable<ParticipantReadReceipt> values,
    ReadReceiptSort sort,
  ) {
    final result = values.toList();
    result.sort(
      (a, b) => switch (sort) {
        ReadReceiptSort.newest => b.readAt.compareTo(a.readAt),
        ReadReceiptSort.earliest => a.readAt.compareTo(b.readAt),
        ReadReceiptSort.name => a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        ),
      },
    );
    return List<ParticipantReadReceipt>.unmodifiable(result);
  }

  static List<ParticipantReadReceipt> _filterReaders(
    Iterable<ParticipantReadReceipt> readers,
    String query,
  ) {
    final needle = _searchKey(query);
    if (needle.isEmpty) {
      return List<ParticipantReadReceipt>.unmodifiable(readers);
    }
    return List<ParticipantReadReceipt>.unmodifiable(
      readers.where((reader) {
        final value = _searchKey(
          '${reader.displayName} ${reader.username ?? ''}',
        );
        return value.contains(needle);
      }),
    );
  }

  static String _searchKey(String value) {
    final lower = value.toLowerCase().replaceAll(
      RegExp(r'[^a-zа-яё0-9]+'),
      ' ',
    );
    final buffer = StringBuffer();
    for (final rune in lower.runes) {
      final character = String.fromCharCode(rune);
      buffer.write(_transliteration[character] ?? character);
    }
    return buffer.toString().trim();
  }

  static const Map<String, String> _transliteration = <String, String>{
    'а': 'a',
    'б': 'b',
    'в': 'v',
    'г': 'g',
    'д': 'd',
    'е': 'e',
    'ё': 'e',
    'ж': 'zh',
    'з': 'z',
    'и': 'i',
    'й': 'i',
    'к': 'k',
    'л': 'l',
    'м': 'm',
    'н': 'n',
    'о': 'o',
    'п': 'p',
    'р': 'r',
    'с': 's',
    'т': 't',
    'у': 'u',
    'ф': 'f',
    'х': 'kh',
    'ц': 'ts',
    'ч': 'ch',
    'ш': 'sh',
    'щ': 'shch',
    'ъ': '',
    'ы': 'y',
    'ь': '',
    'э': 'e',
    'ю': 'yu',
    'я': 'ya',
  };

  static bool _isCancellation(Object error) =>
      error is ReadReceiptException && error.isCancelled;

  static ReadReceiptException _asReceiptError(Object error) =>
      error is ReadReceiptException
      ? error
      : const ReadReceiptException(
          ReadReceiptErrorCode.unknown,
          'Unable to load read-receipt details',
          retryable: true,
        );

  @override
  void dispose() {
    if (_disposed) return;
    _cancelActiveRequest('Read-receipt coordinator disposed');
    _disposed = true;
    super.dispose();
  }
}
