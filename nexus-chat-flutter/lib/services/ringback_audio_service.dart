// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

class RingbackAudioService {
  RingbackAudioService._();

  static final RingbackAudioService instance = RingbackAudioService._();

  AudioPlayer? _player;
  bool _loaded = false;
  bool _starting = false;

  Future<void> start() async {
    if (_starting) return;
    _starting = true;
    try {
      final player = _player ??= AudioPlayer();
      await player.setVolume(0.55);
      await player.setLoopMode(LoopMode.one);
      if (!_loaded) {
        await player.setAudioSource(_RingbackToneAudioSource());
        _loaded = true;
      }
      await player.seek(Duration.zero);
      await player.play();
    } catch (e) {
      _loaded = false;
      debugPrint('Ringback audio failed: $e');
    } finally {
      _starting = false;
    }
  }

  Future<void> stop() async {
    final player = _player;
    if (player == null) return;
    try {
      await player.stop();
      _loaded = false;
    } catch (e) {
      debugPrint('Ringback stop failed: $e');
    }
  }

  Future<void> dispose() async {
    final player = _player;
    _player = null;
    _loaded = false;
    if (player == null) return;
    await player.dispose();
  }
}

class _RingbackToneAudioSource extends StreamAudioSource {
  static final Uint8List _audioBytes = _buildRingbackWav();

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final safeStart = math.max(0, math.min(start ?? 0, _audioBytes.length));
    final safeEnd = math.max(
      safeStart,
      math.min(end ?? _audioBytes.length, _audioBytes.length),
    );
    final bytes = _audioBytes.sublist(safeStart, safeEnd);
    return StreamAudioResponse(
      rangeRequestsSupported: true,
      sourceLength: _audioBytes.length,
      contentLength: bytes.length,
      offset: safeStart,
      contentType: 'audio/wav',
      stream: Stream<List<int>>.value(bytes),
    );
  }

  static Uint8List _buildRingbackWav() {
    const sampleRate = 44100;
    const channels = 1;
    const bitsPerSample = 16;
    const bytesPerSample = bitsPerSample ~/ 8;
    const durationSeconds = 4.0;
    const toneSeconds = 1.15;
    const fadeSeconds = 0.025;
    const frequency = 425.0;
    const volume = 0.28;

    final sampleCount = (sampleRate * durationSeconds).round();
    final dataLength = sampleCount * channels * bytesPerSample;
    final bytes = ByteData(44 + dataLength);

    void writeString(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bytes.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    writeString(0, 'RIFF');
    bytes.setUint32(4, 36 + dataLength, Endian.little);
    writeString(8, 'WAVE');
    writeString(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little);
    bytes.setUint16(22, channels, Endian.little);
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * channels * bytesPerSample, Endian.little);
    bytes.setUint16(32, channels * bytesPerSample, Endian.little);
    bytes.setUint16(34, bitsPerSample, Endian.little);
    writeString(36, 'data');
    bytes.setUint32(40, dataLength, Endian.little);

    for (var i = 0; i < sampleCount; i++) {
      final t = i / sampleRate;
      var envelope = 0.0;
      if (t < toneSeconds) {
        envelope = 1.0;
        if (t < fadeSeconds) {
          envelope = t / fadeSeconds;
        } else if (toneSeconds - t < fadeSeconds) {
          envelope = (toneSeconds - t) / fadeSeconds;
        }
      }
      final wave = math.sin(2 * math.pi * frequency * t);
      final sample = (wave * volume * envelope * 32767).round();
      bytes.setInt16(44 + i * bytesPerSample, sample, Endian.little);
    }

    return bytes.buffer.asUint8List();
  }
}
