import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../domain/one_time_recorded_note_models.dart';
import 'one_time_progress_effects.dart';

class OneTimeVoiceBubble extends StatelessWidget {
  OneTimeVoiceBubble({
    super.key,
    required this.duration,
    required List<double> waveform,
    required this.state,
    required this.isOutgoing,
    this.onOpen,
    this.width = 246,
  }) : waveform = List<double>.unmodifiable(waveform);

  final Duration duration;
  final List<double> waveform;
  final OneTimeNoteState state;
  final bool isOutgoing;
  final VoidCallback? onOpen;
  final double width;

  bool get _canOpen =>
      !isOutgoing &&
      onOpen != null &&
      (state == OneTimeNoteState.available ||
          state == OneTimeNoteState.delivered);

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final availableWidth = math.max(
      120.0,
      MediaQuery.sizeOf(context).width - NexusSpacingTokens.xxl,
    );
    final resolvedWidth = math.min(width, availableWidth);
    final metadataTextScaler = TextScaler.linear(
      resolvedWidth < 180
          ? 1
          : (MediaQuery.textScalerOf(context).scale(11) / 11).clamp(1.0, 1.5),
    );
    final durationLabel = _durationPhrase(duration);
    final semantics = StringBuffer(
      'Одноразовое голосовое сообщение, $durationLabel',
    );
    if (isOutgoing) semantics.write(', ${_stateLabel(state)}');
    return Semantics(
      label: semantics.toString(),
      hint: _canOpen ? 'Дважды нажмите, чтобы прослушать один раз' : null,
      button: _canOpen,
      enabled: _canOpen,
      onTap: _canOpen ? onOpen : null,
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('one-time-voice-bubble'),
            onTap: _canOpen ? onOpen : null,
            borderRadius: BorderRadius.circular(18),
            overlayColor: WidgetStatePropertyAll(
              Colors.white.withValues(alpha: _canOpen ? 0.07 : 0),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: 72,
                minWidth: math.min(180, resolvedWidth),
              ),
              child: Ink(
                width: resolvedWidth,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isOutgoing
                      ? const Color(0xFF1E2938)
                      : const Color(0xFF202733),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(
                      alpha: environment.increaseContrast ? 0.2 : 0.08,
                    ),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    _OneTimePlayBadge(
                      enabled: _canOpen,
                      icon: isOutgoing
                          ? Icons.graphic_eq_rounded
                          : Icons.play_arrow_rounded,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          OneTimeWaveformDissolve(
                            samples: waveform.isEmpty
                                ? const <double>[
                                    0.22,
                                    0.4,
                                    0.7,
                                    0.35,
                                    0.82,
                                    0.48,
                                    0.62,
                                    0.3,
                                  ]
                                : waveform,
                            progress: state == OneTimeNoteState.deleted ? 1 : 0,
                            height: 30,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: <Widget>[
                              Text(
                                _clockDuration(duration),
                                textScaler: metadataTextScaler,
                                style: NexusTypographyTokens.metadata.copyWith(
                                  color: Colors.white.withValues(alpha: 0.62),
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              if (isOutgoing) ...<Widget>[
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    _stateLabel(state),
                                    textScaler: metadataTextScaler,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.5,
                                      ),
                                      fontSize: NexusTypographyTokens
                                          .metadata
                                          .fontSize,
                                      height:
                                          NexusTypographyTokens.metadata.height,
                                      fontWeight: NexusTypographyTokens
                                          .metadata
                                          .fontWeight,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                              ] else ...<Widget>[
                                const Spacer(),
                                Container(
                                  key: const Key('one-time-unopened-indicator'),
                                  width: 7,
                                  height: 7,
                                  decoration: const BoxDecoration(
                                    color: NexusGlassTokens.accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class OneTimeVideoNoteBubble extends StatelessWidget {
  const OneTimeVideoNoteBubble({
    super.key,
    required this.duration,
    required this.state,
    required this.isOutgoing,
    this.onOpen,
    this.protectedCover,
    this.size = 142,
  });

  final Duration duration;
  final OneTimeNoteState state;
  final bool isOutgoing;
  final VoidCallback? onOpen;

  /// Must be a generic or already blurred cover. Never pass a clear sender
  /// thumbnail through this boundary.
  final Widget? protectedCover;
  final double size;

  bool get _canOpen =>
      !isOutgoing &&
      onOpen != null &&
      (state == OneTimeNoteState.available ||
          state == OneTimeNoteState.delivered);

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final resolvedSize = math.min(
      size.clamp(96, 180).toDouble(),
      math.max(88.0, MediaQuery.sizeOf(context).width - NexusSpacingTokens.xxl),
    );
    final metadataTextScaler = TextScaler.linear(
      (MediaQuery.textScalerOf(context).scale(11) / 11).clamp(1.0, 1.5),
    );
    final durationLabel = _durationPhrase(duration);
    return Semantics(
      label:
          'Одноразовое видеосообщение, $durationLabel'
          '${isOutgoing ? ', ${_stateLabel(state)}' : ''}',
      hint: _canOpen ? 'Дважды нажмите, чтобы посмотреть один раз' : null,
      button: _canOpen,
      enabled: _canOpen,
      onTap: _canOpen ? onOpen : null,
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('one-time-video-note-bubble'),
            onTap: _canOpen ? onOpen : null,
            customBorder: const CircleBorder(),
            overlayColor: WidgetStatePropertyAll(
              Colors.white.withValues(alpha: _canOpen ? 0.08 : 0),
            ),
            child: Ink(
              width: resolvedSize,
              height: resolvedSize,
              decoration: BoxDecoration(
                color: const Color(0xFF222A36),
                border: Border.all(
                  color: Colors.white.withValues(
                    alpha: environment.increaseContrast ? 0.42 : 0.22,
                  ),
                  width: 1,
                ),
                shape: BoxShape.circle,
              ),
              padding: const EdgeInsets.all(1),
              child: ClipOval(
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    if (!isOutgoing && protectedCover != null)
                      Transform.scale(
                        scale: 1.12,
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: protectedCover,
                        ),
                      )
                    else
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            colors: <Color>[
                              Color(0xFF465265),
                              Color(0xFF222A36),
                            ],
                          ),
                        ),
                      ),
                    // A second neutral veil keeps even an already blurred
                    // cover from disclosing recognizable detail before the
                    // lease is committed, while preserving a media-like
                    // silhouette as in the reference behavior.
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          radius: 0.92,
                          colors: <Color>[
                            Colors.transparent,
                            const Color(0xFF10141B).withValues(alpha: 0.38),
                          ],
                        ),
                      ),
                    ),
                    Center(
                      child: _OneTimePlayBadge(
                        enabled: _canOpen,
                        icon: isOutgoing
                            ? Icons.videocam_outlined
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                    if (!isOutgoing)
                      const Positioned(
                        top: 13,
                        right: 20,
                        child: DecoratedBox(
                          key: Key('one-time-video-unopened-indicator'),
                          decoration: BoxDecoration(
                            color: NexusGlassTokens.accent,
                            shape: BoxShape.circle,
                          ),
                          child: SizedBox.square(dimension: 8),
                        ),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 10,
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.36),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            child: Text(
                              isOutgoing
                                  ? '${_clockDuration(duration)} · ${_stateLabel(state)}'
                                  : _clockDuration(duration),
                              // Duration and delivery state are fully exposed
                              // by the parent Semantics node. Bound only this
                              // tiny circular footer to keep the silhouette
                              // intact while still allowing useful scaling.
                              textScaler: metadataTextScaler,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                height: 1.15,
                                fontWeight: FontWeight.w600,
                                fontFeatures: <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OneTimePlayBadge extends StatelessWidget {
  const _OneTimePlayBadge({required this.enabled, required this.icon});

  final bool enabled;
  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 46,
    child: Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: enabled ? 0.14 : 0.08),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white24),
            ),
            child: Icon(
              icon,
              color: Colors.white.withValues(alpha: enabled ? 0.95 : 0.62),
              size: 27,
            ),
          ),
        ),
        Positioned(
          right: -2,
          bottom: -2,
          child: Container(
            width: 19,
            height: 19,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF202733),
              shape: BoxShape.circle,
              border: Border.all(color: NexusGlassTokens.accent),
            ),
            child: const Text(
              '1',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                color: NexusGlassTokens.accent,
                fontSize: 11,
                height: 1,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

String _clockDuration(Duration duration) {
  final seconds = duration.inSeconds.clamp(0, 359999);
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  return '$minutes:${remainder.toString().padLeft(2, '0')}';
}

String _durationPhrase(Duration duration) {
  final seconds = duration.inSeconds.clamp(1, 359999);
  final mod100 = seconds % 100;
  final mod10 = seconds % 10;
  final word = mod100 >= 11 && mod100 <= 14
      ? 'секунд'
      : switch (mod10) {
          1 => 'секунда',
          2 || 3 || 4 => 'секунды',
          _ => 'секунд',
        };
  return '$seconds $word';
}

String _stateLabel(OneTimeNoteState state) => switch (state) {
  OneTimeNoteState.uploading => 'Отправляется',
  OneTimeNoteState.available => 'Не открыто',
  OneTimeNoteState.delivered => 'Доставлено',
  OneTimeNoteState.claiming || OneTimeNoteState.claimed => 'Не открыто',
  OneTimeNoteState.playing || OneTimeNoteState.consumed => 'Просмотрено',
  OneTimeNoteState.deleting ||
  OneTimeNoteState.deleted ||
  OneTimeNoteState.revoked => 'Удалено',
  OneTimeNoteState.failed => 'Ошибка',
};
