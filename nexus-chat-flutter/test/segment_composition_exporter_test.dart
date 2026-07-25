import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/services/recording/segment_composition_exporter.dart';
import 'package:nexus_chat/services/recording/unified_recorder_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('nexus.test/recording-composition');
  late Directory temporary;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp(
      'nexus_composition_test_',
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  test('reuses one draft-owned composition and forwards trim ranges', () async {
    final first = await _segment(
      temporary,
      index: 0,
      duration: const Duration(milliseconds: 400),
    );
    final second = await _segment(
      temporary,
      index: 1,
      duration: const Duration(milliseconds: 500),
      sourceDuration: const Duration(milliseconds: 650),
    );
    final draft = _draft(<RecordingSegment>[first, second]);
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls += 1;
          expect(call.method, 'composeRecordingSegments');
          final arguments = Map<String, Object?>.from(call.arguments as Map);
          expect(arguments['durationsMs'], <int>[400, 500]);
          expect(arguments['sourceDurationsMs'], <int>[400, 650]);
          expect(arguments['totalDurationMs'], 900);
          final output = File(arguments['outputPath']! as String);
          await output.writeAsBytes(<int>[calls, 2, 3], flush: true);
          return output.path;
        });
    final exporter = SegmentCompositionExporter(
      channel: channel,
      outputDirectoryProvider: (_) async => temporary,
    );

    final firstExport = await exporter.export(draft);
    final secondExport = await exporter.export(draft);

    expect(firstExport.path, secondExport.path);
    expect(calls, 2);
    final compositions = await temporary
        .list(followLinks: false)
        .where((entity) => entity is File)
        .map((entity) => entity.path)
        .where((path) => path.contains('.nexus_composed_'))
        .toList();
    expect(compositions, <String>[secondExport.path]);
    expect(await secondExport.readAsBytes(), <int>[2, 2, 3]);
  });

  test('deletes a partial composition when native export fails', () async {
    final segment = await _segment(
      temporary,
      index: 0,
      mode: ComposerCaptureMode.videoNote,
      duration: const Duration(seconds: 1),
    );
    final draft = _draft(<RecordingSegment>[
      segment,
    ], mode: ComposerCaptureMode.videoNote);
    String? outputPath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final arguments = Map<String, Object?>.from(call.arguments as Map);
          outputPath = arguments['outputPath']! as String;
          await File(outputPath!).writeAsBytes(<int>[1, 2], flush: true);
          throw PlatformException(code: 'export_failed');
        });
    final exporter = SegmentCompositionExporter(
      channel: channel,
      outputDirectoryProvider: (_) async => temporary,
    );

    await expectLater(
      exporter.export(draft),
      throwsA(isA<PlatformException>()),
    );

    expect(outputPath, isNotNull);
    expect(await File(outputPath!).exists(), isFalse);
  });

  test(
    'single untrimmed voice segment remains a borrowed draft asset',
    () async {
      final segment = await _segment(
        temporary,
        index: 0,
        duration: const Duration(seconds: 1),
      );
      final exporter = SegmentCompositionExporter(
        channel: channel,
        outputDirectoryProvider: (_) async => temporary,
      );

      final exported = await exporter.export(
        _draft(<RecordingSegment>[segment]),
      );

      expect(exported.path, segment.localPath);
      expect(await exported.exists(), isTrue);
    },
  );
}

Future<RecordingSegment> _segment(
  Directory directory, {
  required int index,
  required Duration duration,
  Duration? sourceDuration,
  ComposerCaptureMode mode = ComposerCaptureMode.voice,
}) async {
  final extension = mode == ComposerCaptureMode.voice ? 'm4a' : 'mp4';
  final file = File(
    '${directory.path}${Platform.pathSeparator}segment_$index.$extension',
  );
  await file.writeAsBytes(<int>[index + 1], flush: true);
  return RecordingSegment(
    id: 'segment-$index',
    localPath: file.path,
    kind: mode,
    duration: duration,
    sourceDuration: sourceDuration,
    createdAt: DateTime.utc(2026, 7, 14, 10, 0, index),
  );
}

RecordingDraft _draft(
  List<RecordingSegment> segments, {
  ComposerCaptureMode mode = ComposerCaptureMode.voice,
}) {
  final now = DateTime.utc(2026, 7, 14, 10);
  final duration = segments.fold<Duration>(
    Duration.zero,
    (total, segment) => total + segment.duration,
  );
  return RecordingDraft(
    id: 'draft-1',
    accountId: 'account-1',
    chatId: 'chat-1',
    kind: mode,
    segments: segments,
    accumulatedDuration: duration,
    waveformSamples: const <double>[],
    createdAt: now,
    lastModifiedAt: now,
    status: RecordingDraftStatus.finalizing,
  );
}
