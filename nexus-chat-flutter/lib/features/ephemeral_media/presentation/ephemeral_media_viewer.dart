import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../nexus_system/nexus_dust_snap.dart';
import '../application/ephemeral_media_coordinator.dart';
import '../data/ephemeral_media_storage.dart';
import '../domain/ephemeral_media_models.dart';

typedef ProtectedPhotoRenderer =
    Widget Function(
      BuildContext context,
      ProtectedMediaResource resource,
      VoidCallback onFirstFramePresented,
    );

typedef ProtectedVideoRenderer =
    Widget Function(
      BuildContext context,
      ProtectedMediaResource resource,
      VoidCallback onFirstFramePresented,
    );

/// Security shell only. Actual photo decoding and AVPlayer integration are
/// injected and must render from [ProtectedMediaResource], never a URL/cache.
class EphemeralMediaViewer extends StatefulWidget {
  const EphemeralMediaViewer({
    super.key,
    required this.coordinator,
    required this.senderName,
    required this.photoRenderer,
    required this.videoRenderer,
    required this.onDismissed,
    this.caption,
    this.captionPlacement = EphemeralCaptionPlacement.below,
    this.autoOpen = true,
  });

  final EphemeralMediaCoordinator coordinator;
  final String senderName;
  final ProtectedPhotoRenderer photoRenderer;
  final ProtectedVideoRenderer videoRenderer;
  final VoidCallback onDismissed;
  final EphemeralCaptionDocument? caption;
  final EphemeralCaptionPlacement captionPlacement;
  final bool autoOpen;

  @override
  State<EphemeralMediaViewer> createState() => _EphemeralMediaViewerState();
}

class _EphemeralMediaViewerState extends State<EphemeralMediaViewer>
    with WidgetsBindingObserver {
  bool _firstFrameReported = false;
  bool _dismissed = false;
  bool _backgroundHandled = false;
  bool _announcedFiveSeconds = false;
  EphemeralViewerState? _previousState;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.coordinator.addListener(_handleCoordinatorChanged);
    if (widget.autoOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(widget.coordinator.open().catchError((Object _) {}));
      });
    }
  }

  @override
  void didUpdateWidget(covariant EphemeralMediaViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator == widget.coordinator) return;
    oldWidget.coordinator.removeListener(_handleCoordinatorChanged);
    widget.coordinator.addListener(_handleCoordinatorChanged);
    _firstFrameReported = false;
    _previousState = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _backgroundHandled = false;
      return;
    }
    if ((state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        !_backgroundHandled) {
      _backgroundHandled = true;
      unawaited(widget.coordinator.handleBackground());
    }
  }

  void _handleCoordinatorChanged() {
    if (!mounted) return;
    final state = widget.coordinator.state;
    if (state case ViewingEphemeralViewerState(:final remaining)) {
      if (!_announcedFiveSeconds &&
          remaining != null &&
          remaining > Duration.zero &&
          remaining <= const Duration(seconds: 5)) {
        _announcedFiveSeconds = true;
        unawaited(
          SemanticsService.sendAnnouncement(
            View.of(context),
            'Осталось 5 секунд',
            TextDirection.ltr,
          ),
        );
      }
    }
    if (state is ConsumedEphemeralViewerState &&
        _previousState is! ConsumedEphemeralViewerState) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          'Медиа исчезло',
          TextDirection.ltr,
        ),
      );
      _dismissOnce();
    } else if (state is ExpiredEphemeralViewerState) {
      _dismissOnce();
    }
    _previousState = state;
    setState(() {});
  }

  void _dismissOnce() {
    if (_dismissed) return;
    _dismissed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onDismissed();
    });
  }

  void _reportFirstFrame() {
    if (_firstFrameReported) return;
    _firstFrameReported = true;
    unawaited(
      widget.coordinator.firstFramePresented().catchError((Object _) {}),
    );
  }

  Future<void> _close() async {
    await widget.coordinator.close();
    _dismissOnce();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.coordinator.state;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return PopScope(
      canPop: false,
      child: ColoredBox(
        color: Colors.black,
        child: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              _buildBody(state, reduceMotion),
              _ViewerHeader(
                senderName: widget.senderName,
                state: state,
                policy: widget.coordinator.activePolicy,
                onClose: _canClose(state) ? () => unawaited(_close()) : null,
              ),
              if (state is CaptureBlockedEphemeralViewerState)
                const _CaptureBlockedOverlay(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(EphemeralViewerState state, bool reduceMotion) {
    final resource = widget.coordinator.protectedResource;
    if (state is PreparingFirstFrameEphemeralViewerState ||
        state is ViewingEphemeralViewerState) {
      if (resource == null) return const _OpaqueLoadingIndicator();
      final renderer = widget.coordinator.mediaType == EphemeralMediaType.photo
          ? widget.photoRenderer(context, resource, _reportFirstFrame)
          : widget.videoRenderer(context, resource, _reportFirstFrame);
      final caption = widget.caption;
      if (caption == null || caption.plainText.isEmpty) {
        return RepaintBoundary(
          key: const Key('ephemeral-protected-renderer'),
          child: renderer,
        );
      }
      final captionWidget = _ProtectedCaption(caption.plainText);
      return Column(
        key: const Key('ephemeral-protected-content'),
        children: <Widget>[
          const SizedBox(height: 64),
          if (widget.captionPlacement == EphemeralCaptionPlacement.above)
            captionWidget,
          Expanded(
            child: RepaintBoundary(
              key: const Key('ephemeral-protected-renderer'),
              child: renderer,
            ),
          ),
          if (widget.captionPlacement == EphemeralCaptionPlacement.below)
            captionWidget,
          const SizedBox(height: 12),
        ],
      );
    }
    if (state is DissolvingEphemeralViewerState) {
      return _ProtectedDissolve(reduceMotion: reduceMotion);
    }
    if (state is FailedEphemeralViewerState) {
      return const _OpaqueMessage(
        icon: Icons.error_outline,
        message: 'Не удалось безопасно открыть медиа',
      );
    }
    if (state is ExpiredEphemeralViewerState ||
        state is ConsumedEphemeralViewerState) {
      return const _OpaqueMessage(
        icon: Icons.timer_off_outlined,
        message: 'Медиа исчезло',
      );
    }
    return const _OpaqueLoadingIndicator();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.coordinator.removeListener(_handleCoordinatorChanged);
    // Route replacement, account switch and parent teardown must not leave a
    // decrypted resource alive merely because the close button was bypassed.
    unawaited(widget.coordinator.close());
    super.dispose();
  }
}

class _ViewerHeader extends StatelessWidget {
  const _ViewerHeader({
    required this.senderName,
    required this.state,
    required this.policy,
    required this.onClose,
  });

  final String senderName;
  final EphemeralViewerState state;
  final EphemeralMediaPolicy? policy;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final remaining = switch (state) {
      ViewingEphemeralViewerState(:final remaining) => remaining,
      _ => null,
    };
    final title = switch (policy) {
      ViewOnceEphemeralPolicy() => 'Один просмотр',
      TimedEphemeralPolicy() when remaining != null =>
        '${(remaining.inMilliseconds / 1000).ceil()} с',
      TimedEphemeralPolicy(:final seconds) => '$seconds с',
      null => 'Защищённое медиа',
    };
    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        height: 62,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              Colors.black.withValues(alpha: 0.84),
              Colors.transparent,
            ],
          ),
        ),
        child: Row(
          children: <Widget>[
            IconButton(
              key: const Key('ephemeral-viewer-close'),
              onPressed: onClose,
              color: Colors.white,
              tooltip: 'Закрыть',
              icon: const Icon(Icons.close),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    title,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            _CountdownRing(policy: policy, remaining: remaining),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }
}

class _CountdownRing extends StatelessWidget {
  const _CountdownRing({required this.policy, required this.remaining});

  final EphemeralMediaPolicy? policy;
  final Duration? remaining;

  @override
  Widget build(BuildContext context) {
    final progress = switch (policy) {
      TimedEphemeralPolicy(:final seconds) when remaining != null =>
        (remaining!.inMilliseconds / (seconds * 1000)).clamp(0.0, 1.0),
      _ => 1.0,
    };
    return Semantics(
      label: remaining == null
          ? 'Один просмотр'
          : 'Осталось ${(remaining!.inMilliseconds / 1000).ceil()} секунд',
      child: SizedBox.square(
        dimension: 31,
        child: CustomPaint(
          painter: _CountdownRingPainter(progress: progress),
          child: const Icon(
            Icons.timer_outlined,
            size: 16,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _CountdownRingPainter extends CustomPainter {
  const _CountdownRingPainter({required this.progress});
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1.5;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white24,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -1.5708,
      6.28318 * progress,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2
        ..color = progress <= 0.2 ? Colors.orangeAccent : Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _CountdownRingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _ProtectedCaption extends StatelessWidget {
  const _ProtectedCaption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white, fontSize: 15),
    ),
  );
}

class _OpaqueLoadingIndicator extends StatelessWidget {
  const _OpaqueLoadingIndicator();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    key: Key('ephemeral-opaque-loading'),
    color: Colors.black,
    child: Center(child: CircularProgressIndicator(color: Colors.white)),
  );
}

class _CaptureBlockedOverlay extends StatelessWidget {
  const _CaptureBlockedOverlay();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    key: Key('ephemeral-capture-overlay'),
    color: Colors.black,
    child: _OpaqueMessage(
      icon: Icons.screen_lock_portrait_outlined,
      message: 'Просмотр недоступен во время записи экрана',
    ),
  );
}

class _OpaqueMessage extends StatelessWidget {
  const _OpaqueMessage({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, color: Colors.white70, size: 42),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ProtectedDissolve extends StatelessWidget {
  const _ProtectedDissolve({required this.reduceMotion});
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    if (reduceMotion) {
      return TweenAnimationBuilder<double>(
        key: const Key('ephemeral-reduced-motion-dissolve'),
        duration: const Duration(milliseconds: 180),
        tween: Tween<double>(begin: 0, end: 1),
        builder: (context, progress, child) => NexusDustSnap(
          progress: progress,
          mode: NexusDustSnapMode.confidential,
          reduceMotion: true,
          backgroundColor: Colors.black,
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      key: const Key('ephemeral-protected-dissolve'),
      duration: const Duration(milliseconds: 450),
      tween: Tween<double>(begin: 0, end: 1),
      builder: (context, progress, _) => NexusDustSnap(
        progress: progress,
        mode: NexusDustSnapMode.confidential,
        backgroundColor: Colors.black,
      ),
    );
  }
}

bool _canClose(EphemeralViewerState state) =>
    state is! ConsumingEphemeralViewerState &&
    state is! DissolvingEphemeralViewerState &&
    state is! ConsumedEphemeralViewerState;
