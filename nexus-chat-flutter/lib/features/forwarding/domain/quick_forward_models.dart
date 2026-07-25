import 'forward_models.dart';

class QuickForwardDestination {
  const QuickForwardDestination({
    required this.chatId,
    required this.title,
    required this.kind,
    this.avatarUrl,
    this.writable = true,
    this.disabledReason,
    this.muted = false,
    this.protected = false,
  });

  final String chatId;
  final String title;
  final String kind;
  final Uri? avatarUrl;
  final bool writable;
  final String? disabledReason;
  final bool muted;
  final bool protected;

  bool get selectable => writable && !protected;
}

class QuickForwardRequest {
  const QuickForwardRequest({
    required this.sourceChatId,
    required this.sourceMessageId,
    required this.sourceRevision,
    required this.destinationChatIds,
    required this.operationId,
    this.comment,
    this.sendSilently = false,
  });

  final String sourceChatId;
  final String sourceMessageId;
  final int sourceRevision;
  final List<String> destinationChatIds;
  final String? comment;
  final bool sendSilently;
  final String operationId;

  Map<String, Object?> toJson() => <String, Object?>{
    'source_chat_id': sourceChatId,
    'source_message_id': sourceMessageId,
    'source_revision': sourceRevision,
    'destination_chat_ids': destinationChatIds,
    if (comment?.trim().isNotEmpty == true)
      'comment': <String, Object?>{'plain_text': comment!.trim()},
    'send_silently': sendSilently,
    'operation_id': operationId,
  };
}

enum QuickForwardDestinationStatus { sent, failed }

class QuickForwardDestinationResult {
  const QuickForwardDestinationResult({
    required this.chatId,
    required this.status,
    this.messageId,
    this.errorCode,
    this.errorMessage,
  });

  final String chatId;
  final QuickForwardDestinationStatus status;
  final String? messageId;
  final String? errorCode;
  final String? errorMessage;

  bool get succeeded => status == QuickForwardDestinationStatus.sent;

  factory QuickForwardDestinationResult.fromJson(Map<String, Object?> json) =>
      QuickForwardDestinationResult(
        chatId: json['chat_id']?.toString() ?? '',
        status: json['status'] == 'sent'
            ? QuickForwardDestinationStatus.sent
            : QuickForwardDestinationStatus.failed,
        messageId: json['message_id']?.toString(),
        errorCode: json['error_code']?.toString(),
        errorMessage: json['error_message']?.toString(),
      );
}

class QuickForwardResult {
  const QuickForwardResult({required this.operationId, required this.results});

  final String operationId;
  final List<QuickForwardDestinationResult> results;

  List<QuickForwardDestinationResult> get succeeded =>
      results.where((item) => item.succeeded).toList(growable: false);
  List<QuickForwardDestinationResult> get failed =>
      results.where((item) => !item.succeeded).toList(growable: false);
  bool get isPartial => succeeded.isNotEmpty && failed.isNotEmpty;
  bool get isSuccess => succeeded.isNotEmpty && failed.isEmpty;
  bool get isFailure => succeeded.isEmpty && failed.isNotEmpty;
}

class QuickForwardError implements Exception {
  const QuickForwardError(this.code, this.message, {this.retryable = true});

  final String code;
  final String message;
  final bool retryable;

  @override
  String toString() => 'QuickForwardError($code, $message)';
}

enum QuickForwardPhase {
  idle,
  presenting,
  selecting,
  searching,
  validating,
  sending,
  completed,
  partiallyCompleted,
  failed,
}

class QuickForwardState {
  const QuickForwardState({
    this.phase = QuickForwardPhase.idle,
    this.source,
    this.selectedChatIds = const <String>{},
    this.query = '',
    this.progress = 0,
    this.draft,
    this.result,
    this.error,
  });

  final QuickForwardPhase phase;
  final ForwardSourceReference? source;
  final Set<String> selectedChatIds;
  final String query;
  final double progress;
  final ForwardDraft? draft;
  final QuickForwardResult? result;
  final QuickForwardError? error;

  QuickForwardState copyWith({
    QuickForwardPhase? phase,
    ForwardSourceReference? source,
    Set<String>? selectedChatIds,
    String? query,
    double? progress,
    ForwardDraft? draft,
    QuickForwardResult? result,
    QuickForwardError? error,
    bool clearError = false,
  }) => QuickForwardState(
    phase: phase ?? this.phase,
    source: source ?? this.source,
    selectedChatIds: selectedChatIds ?? this.selectedChatIds,
    query: query ?? this.query,
    progress: progress ?? this.progress,
    draft: draft ?? this.draft,
    result: result ?? this.result,
    error: clearError ? null : error ?? this.error,
  );
}
