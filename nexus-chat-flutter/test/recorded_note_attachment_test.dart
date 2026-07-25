import 'package:flutter_test/flutter_test.dart';
import 'package:nexus_chat/models/message.dart';

void main() {
  test('video-note metadata survives cache and transport round-trip', () {
    final attachment = MessageAttachment.fromJson(<String, Object?>{
      'url': 'https://api.nexus-corp.ru/media/note.mp4',
      'type': 'video_circle',
      'duration': 17,
      'view_once': true,
      'video_circle': true,
    });

    expect(attachment.videoCircle, isTrue);
    expect(attachment.viewOnce, isTrue);
    expect(attachment.duration, 17);

    final restored = MessageAttachment.fromJson(attachment.toJson());
    expect(restored.videoCircle, isTrue);
    expect(restored.viewOnce, isTrue);
    expect(restored.duration, 17);
  });

  test('voice waveform payload is normalized and bounded for persistence', () {
    final raw = List<double>.generate(
      480,
      (index) => index.isEven ? 2.0 : -1.0,
    );
    final attachment = MessageAttachment.fromJson(<String, Object?>{
      'url': 'https://api.nexus-corp.ru/media/voice.m4a',
      'type': 'voice',
      'duration': 9,
      'waveform': raw,
    });

    expect(attachment.waveformSamples, hasLength(120));
    expect(
      attachment.waveformSamples.every((sample) => sample >= 0 && sample <= 1),
      isTrue,
    );
    expect(
      MessageAttachment.fromJson(attachment.toJson()).waveformSamples,
      attachment.waveformSamples,
    );
  });
}
