import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'unified_recorder_models.dart';

typedef RecordingCompositionDirectoryProvider =
    Future<Directory> Function(RecordingDraft draft);

/// Exports the closed segments of a recorder draft as one uploadable asset.
///
/// iOS uses AVMutableComposition through the app-owned system channel. Voice
/// pauses are therefore not included in the result, while video notes are
/// normalized to a 720x720 H.264/AAC file with their orientation preserved.
class SegmentCompositionExporter {
  SegmentCompositionExporter({
    MethodChannel? channel,
    RecordingCompositionDirectoryProvider? outputDirectoryProvider,
  }) : _channel = channel ?? const MethodChannel(_systemChannelName),
       _outputDirectoryProvider =
           outputDirectoryProvider ?? _draftSegmentDirectory;

  static const String _systemChannelName = 'com.nexus.nexus_chat/system';

  final MethodChannel _channel;
  final RecordingCompositionDirectoryProvider _outputDirectoryProvider;

  Future<File> export(RecordingDraft draft) async {
    final segments = draft.segments
        .where((segment) => segment.isUsable)
        .toList();
    if (segments.isEmpty) {
      throw StateError('Recording draft has no usable segments');
    }
    for (final segment in segments) {
      if (segment.kind != draft.kind) {
        throw StateError('A recording cannot mix voice and video segments');
      }
      if (!await File(segment.localPath).exists()) {
        throw FileSystemException(
          'Recording segment is missing',
          segment.localPath,
        );
      }
    }

    // A single untrimmed voice segment already has the desired AAC/M4A
    // settings. A segment clamped after native stop overshoot must still pass
    // through composition so only its valid prefix reaches the final asset.
    if (draft.kind == ComposerCaptureMode.voice &&
        segments.length == 1 &&
        !segments.single.requiresTrim) {
      return File(segments.single.localPath);
    }

    final extension = draft.kind == ComposerCaptureMode.voice ? 'm4a' : 'mp4';
    final directory = await _outputDirectoryProvider(draft);
    await directory.create(recursive: true);
    final output = File(
      '${directory.path}${Platform.pathSeparator}'
      '.nexus_composed_${draft.kind.name}_${draft.id}.$extension',
    );
    await _deleteIfExists(output);

    var completed = false;
    try {
      await _channel.invokeMethod<String>(
        'composeRecordingSegments',
        <String, Object>{
          'kind': draft.kind.name,
          'paths': segments.map((segment) => segment.localPath).toList(),
          // Effective ranges let native composition trim a final segment that
          // closed a few frames after the product duration limit.
          'durationsMs': segments
              .map((segment) => segment.duration.inMilliseconds)
              .toList(),
          'sourceDurationsMs': segments
              .map((segment) => segment.sourceDuration.inMilliseconds)
              .toList(),
          'totalDurationMs': draft.accumulatedDuration.inMilliseconds,
          'outputPath': output.path,
          'width': 720,
          'height': 720,
          'fps': 30,
        },
      );
      if (!await output.exists() || await output.length() == 0) {
        throw const FileSystemException(
          'Native segment export produced no file',
        );
      }
      completed = true;
      return output;
    } on MissingPluginException {
      if (segments.length == 1 && !segments.single.requiresTrim) {
        return File(segments.single.localPath);
      }
      rethrow;
    } catch (error, stackTrace) {
      debugPrint('Segment composition export failed: $error\n$stackTrace');
      rethrow;
    } finally {
      if (!completed) await _deleteIfExists(output);
    }
  }

  /// The composed preview/final asset lives beside the draft segments. This
  /// keeps one deterministic file per draft and lets normal draft deletion,
  /// cancellation and TTL cleanup remove it recursively.
  static Future<Directory> _draftSegmentDirectory(RecordingDraft draft) async {
    final usable = draft.segments.where((segment) => segment.isUsable).toList();
    if (usable.isEmpty) {
      throw StateError('Recording draft has no segment directory');
    }
    final directory = File(usable.first.localPath).parent.absolute;
    final allCoLocated = usable.every(
      (segment) =>
          File(segment.localPath).parent.absolute.path == directory.path,
    );
    if (!allCoLocated) {
      throw StateError('Recording segments must share one draft directory');
    }
    return directory;
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // A later native export will report the actionable write failure. Draft
      // cleanup still owns the containing directory and retries recursively.
    }
  }
}
