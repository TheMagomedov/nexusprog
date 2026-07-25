import 'dart:convert';

/// Media kinds supported by the shared composer recorder.
enum ComposerCaptureMode { voice, videoNote }

/// Delivery policy is metadata on the shared segmented draft. Changing it
/// never creates, replaces or truncates a recording segment.
enum RecordedNotePlaybackPolicy { reusable, viewOnce }

enum RecordingDraftStatus {
  recording,
  paused,
  previewing,
  finalizing,
  uploading,
  sent,
  cancelled,
  failed,
}

enum RecorderCameraPosition { front, back }

/// Serializable equivalent of the affine transform attached to a video track.
///
/// Keeping this in the manifest lets the native/video export adapter preserve
/// orientation without coupling the storage layer to AVFoundation types.
class CodableTransform {
  const CodableTransform({
    required this.a,
    required this.b,
    required this.c,
    required this.d,
    required this.tx,
    required this.ty,
  });

  final double a;
  final double b;
  final double c;
  final double d;
  final double tx;
  final double ty;

  Map<String, Object> toJson() => <String, Object>{
    'a': a,
    'b': b,
    'c': c,
    'd': d,
    'tx': tx,
    'ty': ty,
  };

  factory CodableTransform.fromJson(Map<String, dynamic> json) {
    double read(String key) => (json[key] as num?)?.toDouble() ?? 0;
    return CodableTransform(
      a: read('a'),
      b: read('b'),
      c: read('c'),
      d: read('d'),
      tx: read('tx'),
      ty: read('ty'),
    );
  }
}

class RecordingSegment {
  const RecordingSegment({
    required this.id,
    required this.localPath,
    required this.kind,
    required this.duration,
    Duration? sourceDuration,
    required this.createdAt,
    this.videoTransform,
    this.cameraPosition,
  }) : sourceDuration = sourceDuration ?? duration,
       assert(
         sourceDuration == null || sourceDuration >= duration,
         'sourceDuration cannot be shorter than effective duration',
       );

  final String id;
  final String localPath;
  final ComposerCaptureMode kind;

  /// Duration that is allowed into the final composition.
  ///
  /// Native recorder stop/post-processing may close a file a few frames after
  /// the product limit. [sourceDuration] retains that physical duration while
  /// [duration] is clamped to the remaining draft budget, so the valid prefix
  /// of the last segment is not discarded.
  final Duration duration;
  final Duration sourceDuration;
  final DateTime createdAt;
  final CodableTransform? videoTransform;
  final RecorderCameraPosition? cameraPosition;

  bool get isUsable => localPath.trim().isNotEmpty && duration > Duration.zero;
  bool get requiresTrim => sourceDuration > duration;

  RecordingSegment copyWith({Duration? duration, Duration? sourceDuration}) =>
      RecordingSegment(
        id: id,
        localPath: localPath,
        kind: kind,
        duration: duration ?? this.duration,
        sourceDuration: sourceDuration ?? this.sourceDuration,
        createdAt: createdAt,
        videoTransform: videoTransform,
        cameraPosition: cameraPosition,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'local_path': localPath,
    'kind': kind.name,
    'duration_ms': duration.inMilliseconds,
    'source_duration_ms': sourceDuration.inMilliseconds,
    'created_at': createdAt.toUtc().toIso8601String(),
    'video_transform': videoTransform?.toJson(),
    'camera_position': cameraPosition?.name,
  };

  factory RecordingSegment.fromJson(Map<String, dynamic> json) {
    final kind = _enumByName(
      ComposerCaptureMode.values,
      json['kind'],
      fallback: ComposerCaptureMode.voice,
    );
    final transform = json['video_transform'];
    final duration = Duration(
      milliseconds: (json['duration_ms'] as num?)?.round() ?? 0,
    );
    final sourceDuration = Duration(
      milliseconds:
          (json['source_duration_ms'] as num?)?.round() ??
          duration.inMilliseconds,
    );
    return RecordingSegment(
      id: _requiredString(json, 'id'),
      localPath: _requiredString(json, 'local_path'),
      kind: kind,
      duration: duration,
      sourceDuration: sourceDuration < duration ? duration : sourceDuration,
      createdAt: _readDate(json['created_at']),
      videoTransform: transform is Map
          ? CodableTransform.fromJson(Map<String, dynamic>.from(transform))
          : null,
      cameraPosition: _nullableEnumByName(
        RecorderCameraPosition.values,
        json['camera_position'],
      ),
    );
  }
}

class RecordingDraft {
  RecordingDraft({
    required this.id,
    required this.accountId,
    required this.chatId,
    required this.kind,
    required List<RecordingSegment> segments,
    required this.accumulatedDuration,
    required List<double> waveformSamples,
    required this.createdAt,
    required this.lastModifiedAt,
    required this.status,
    this.playbackPolicy = RecordedNotePlaybackPolicy.reusable,
    this.lastVideoFramePath,
    this.failureCode,
  }) : segments = List<RecordingSegment>.unmodifiable(segments),
       waveformSamples = List<double>.unmodifiable(
         waveformSamples.map((sample) => sample.clamp(0.0, 1.0).toDouble()),
       );

  final String id;
  final String accountId;
  final String chatId;
  final ComposerCaptureMode kind;
  final List<RecordingSegment> segments;
  final Duration accumulatedDuration;
  final List<double> waveformSamples;
  final DateTime createdAt;
  final DateTime lastModifiedAt;
  final RecordingDraftStatus status;
  final RecordedNotePlaybackPolicy playbackPolicy;
  final String? lastVideoFramePath;
  final String? failureCode;

  bool get hasMedia => segments.any((segment) => segment.isUsable);

  /// Recalculates rather than trusting the manifest total. This prevents a
  /// partial/crashed write from counting wall-clock pause time as media time.
  Duration get calculatedDuration => segments.fold<Duration>(
    Duration.zero,
    (total, segment) => total + segment.duration,
  );

  RecordingDraft copyWith({
    List<RecordingSegment>? segments,
    Duration? accumulatedDuration,
    List<double>? waveformSamples,
    DateTime? lastModifiedAt,
    RecordingDraftStatus? status,
    RecordedNotePlaybackPolicy? playbackPolicy,
    String? lastVideoFramePath,
    String? failureCode,
    bool clearLastVideoFrame = false,
    bool clearFailure = false,
  }) {
    final nextSegments = segments ?? this.segments;
    return RecordingDraft(
      id: id,
      accountId: accountId,
      chatId: chatId,
      kind: kind,
      segments: nextSegments,
      accumulatedDuration:
          accumulatedDuration ??
          nextSegments.fold<Duration>(
            Duration.zero,
            (total, segment) => total + segment.duration,
          ),
      waveformSamples: waveformSamples ?? this.waveformSamples,
      createdAt: createdAt,
      lastModifiedAt: lastModifiedAt ?? this.lastModifiedAt,
      status: status ?? this.status,
      playbackPolicy: playbackPolicy ?? this.playbackPolicy,
      lastVideoFramePath: clearLastVideoFrame
          ? null
          : (lastVideoFramePath ?? this.lastVideoFramePath),
      failureCode: clearFailure ? null : (failureCode ?? this.failureCode),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': 2,
    'id': id,
    'account_id': accountId,
    'chat_id': chatId,
    'kind': kind.name,
    'segments': segments.map((segment) => segment.toJson()).toList(),
    'accumulated_duration_ms': accumulatedDuration.inMilliseconds,
    'waveform_samples': waveformSamples,
    'created_at': createdAt.toUtc().toIso8601String(),
    'last_modified_at': lastModifiedAt.toUtc().toIso8601String(),
    'status': status.name,
    'playback_policy': playbackPolicy.name,
    'last_video_frame_path': lastVideoFramePath,
    'failure_code': failureCode,
  };

  String encode() => jsonEncode(toJson());

  factory RecordingDraft.decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw const FormatException('Recording draft must be a JSON object');
    }
    return RecordingDraft.fromJson(Map<String, dynamic>.from(decoded));
  }

  factory RecordingDraft.fromJson(Map<String, dynamic> json) {
    final rawSegments = json['segments'];
    final segments = rawSegments is List
        ? rawSegments
              .whereType<Map>()
              .map(
                (value) =>
                    RecordingSegment.fromJson(Map<String, dynamic>.from(value)),
              )
              .toList(growable: false)
        : const <RecordingSegment>[];
    final calculated = segments.fold<Duration>(
      Duration.zero,
      (total, segment) => total + segment.duration,
    );
    final storedMs = (json['accumulated_duration_ms'] as num?)?.round() ?? 0;
    final stored = Duration(milliseconds: storedMs);
    final waveform =
        (json['waveform_samples'] as List?)
            ?.whereType<num>()
            .map((sample) => sample.toDouble())
            .toList(growable: false) ??
        const <double>[];

    return RecordingDraft(
      id: _requiredString(json, 'id'),
      accountId: _requiredString(json, 'account_id'),
      chatId: _requiredString(json, 'chat_id'),
      kind: _enumByName(
        ComposerCaptureMode.values,
        json['kind'],
        fallback: ComposerCaptureMode.voice,
      ),
      segments: segments,
      // Segment durations are authoritative. Legacy/empty manifests may only
      // have the stored total, so retain it until the first segment is added.
      accumulatedDuration: segments.isEmpty ? stored : calculated,
      waveformSamples: waveform,
      createdAt: _readDate(json['created_at']),
      lastModifiedAt: _readDate(json['last_modified_at']),
      status: _enumByName(
        RecordingDraftStatus.values,
        json['status'],
        fallback: RecordingDraftStatus.paused,
      ),
      playbackPolicy: _enumByName(
        RecordedNotePlaybackPolicy.values,
        json['playback_policy'],
        fallback: RecordedNotePlaybackPolicy.reusable,
      ),
      lastVideoFramePath: json['last_video_frame_path']?.toString(),
      failureCode: json['failure_code']?.toString(),
    );
  }
}

/// Public product terminology while retaining source compatibility with the
/// recorder introduced before recorded-note policies were unified.
typedef RecordedNoteDraft = RecordingDraft;
typedef RecordedNoteDraftState = RecordingDraftStatus;
typedef RecordedNoteKind = ComposerCaptureMode;

enum RecorderStatePhase {
  idle,
  requestingPermissions,
  preparing,
  holding,
  locked,
  paused,
  previewing,
  resuming,
  finalizing,
  uploading,
  sent,
  cancelled,
  failed,
}

sealed class RecorderState {
  const RecorderState(this.phase, this.mode);

  final RecorderStatePhase phase;
  final ComposerCaptureMode mode;
}

final class RecorderIdle extends RecorderState {
  const RecorderIdle(ComposerCaptureMode mode)
    : super(RecorderStatePhase.idle, mode);
}

final class RecorderRequestingPermissions extends RecorderState {
  const RecorderRequestingPermissions(ComposerCaptureMode mode)
    : super(RecorderStatePhase.requestingPermissions, mode);
}

final class RecorderPreparing extends RecorderState {
  const RecorderPreparing(ComposerCaptureMode mode, {required this.draftId})
    : super(RecorderStatePhase.preparing, mode);

  final String draftId;
}

final class RecorderHolding extends RecorderState {
  const RecorderHolding(
    ComposerCaptureMode mode, {
    required this.draftId,
    required this.elapsed,
    required this.horizontalDrag,
    required this.verticalDrag,
  }) : super(RecorderStatePhase.holding, mode);

  final String draftId;
  final Duration elapsed;
  final double horizontalDrag;
  final double verticalDrag;
}

final class RecorderLocked extends RecorderState {
  const RecorderLocked(
    ComposerCaptureMode mode, {
    required this.draftId,
    required this.elapsed,
    this.playbackPolicy = RecordedNotePlaybackPolicy.reusable,
  }) : super(RecorderStatePhase.locked, mode);

  final String draftId;
  final Duration elapsed;
  final RecordedNotePlaybackPolicy playbackPolicy;
}

final class RecorderPaused extends RecorderState {
  const RecorderPaused(
    ComposerCaptureMode mode, {
    required this.draftId,
    required this.duration,
    this.playbackPolicy = RecordedNotePlaybackPolicy.reusable,
  }) : super(RecorderStatePhase.paused, mode);

  final String draftId;
  final Duration duration;
  final RecordedNotePlaybackPolicy playbackPolicy;
}

final class RecorderPreviewing extends RecorderState {
  const RecorderPreviewing(
    ComposerCaptureMode mode, {
    required this.draftId,
    required this.position,
    required this.duration,
    this.playbackPolicy = RecordedNotePlaybackPolicy.reusable,
  }) : super(RecorderStatePhase.previewing, mode);

  final String draftId;
  final Duration position;
  final Duration duration;
  final RecordedNotePlaybackPolicy playbackPolicy;
}

final class RecorderResuming extends RecorderState {
  const RecorderResuming(
    ComposerCaptureMode mode, {
    required this.draftId,
    required this.duration,
    this.playbackPolicy = RecordedNotePlaybackPolicy.reusable,
  }) : super(RecorderStatePhase.resuming, mode);

  final String draftId;
  final Duration duration;
  final RecordedNotePlaybackPolicy playbackPolicy;
}

final class RecorderFinalizing extends RecorderState {
  const RecorderFinalizing(
    ComposerCaptureMode mode, {
    required this.draftId,
    required this.progress,
  }) : super(RecorderStatePhase.finalizing, mode);

  final String draftId;
  final double progress;
}

final class RecorderUploading extends RecorderState {
  const RecorderUploading(
    ComposerCaptureMode mode, {
    required this.draftId,
    required this.messageId,
    required this.progress,
  }) : super(RecorderStatePhase.uploading, mode);

  final String draftId;
  final String messageId;
  final double progress;
}

final class RecorderSent extends RecorderState {
  const RecorderSent(ComposerCaptureMode mode, {required this.messageId})
    : super(RecorderStatePhase.sent, mode);

  final String messageId;
}

final class RecorderCancelled extends RecorderState {
  const RecorderCancelled(ComposerCaptureMode mode)
    : super(RecorderStatePhase.cancelled, mode);
}

enum RecorderFailureCode {
  permissionDenied,
  recorderUnavailable,
  invalidTransition,
  tooShort,
  durationLimitExceeded,
  storage,
  export,
  upload,
  interrupted,
  unknown,
}

class RecorderFailure {
  const RecorderFailure(this.code, this.message, {this.cause});

  final RecorderFailureCode code;
  final String message;
  final Object? cause;
}

final class RecorderFailed extends RecorderState {
  const RecorderFailed(
    ComposerCaptureMode mode, {
    required this.failure,
    this.draftId,
  }) : super(RecorderStatePhase.failed, mode);

  final RecorderFailure failure;
  final String? draftId;
}

class RecorderTransitionException implements Exception {
  const RecorderTransitionException(this.from, this.action);

  final RecorderStatePhase from;
  final String action;

  @override
  String toString() =>
      'RecorderTransitionException: cannot $action from ${from.name}';
}

T _enumByName<T extends Enum>(
  List<T> values,
  Object? name, {
  required T fallback,
}) => _nullableEnumByName(values, name) ?? fallback;

T? _nullableEnumByName<T extends Enum>(List<T> values, Object? name) {
  final target = name?.toString();
  for (final value in values) {
    if (value.name == target) return value;
  }
  return null;
}

String _requiredString(Map<String, dynamic> json, String key) {
  final value = json[key]?.toString().trim() ?? '';
  if (value.isEmpty) throw FormatException('Missing $key');
  return value;
}

DateTime _readDate(Object? value) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  if (parsed == null) throw const FormatException('Invalid draft date');
  return parsed.toUtc();
}
