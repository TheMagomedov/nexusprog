import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/nexus_glass.dart';

/// Energy-efficient MapKit surface for the active location module.
///
/// The native view is created once. Changing [place] only moves one annotation
/// and its camera through a per-view channel, so map gestures do not rebuild
/// the attachment sheet or allocate a second MKMapView.
class NexusAttachmentMap extends StatefulWidget {
  const NexusAttachmentMap({
    super.key,
    this.latitude,
    this.longitude,
    this.placeName,
    this.isRussian = true,
  });

  final double? latitude;
  final double? longitude;
  final String? placeName;
  final bool isRussian;

  @override
  State<NexusAttachmentMap> createState() => _NexusAttachmentMapState();
}

class _NexusAttachmentMapState extends State<NexusAttachmentMap> {
  MethodChannel? _channel;

  Map<String, Object?> get _placeArguments {
    final latitude = widget.latitude;
    final longitude = widget.longitude;
    if (latitude == null || longitude == null) {
      return const <String, Object?>{};
    }
    return <String, Object?>{
      'latitude': latitude,
      'longitude': longitude,
      if (widget.placeName?.trim().isNotEmpty == true)
        'name': widget.placeName!.trim(),
    };
  }

  @override
  void didUpdateWidget(covariant NexusAttachmentMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.latitude == widget.latitude &&
        oldWidget.longitude == widget.longitude &&
        oldWidget.placeName == widget.placeName) {
      return;
    }
    if (widget.latitude == null || widget.longitude == null) return;
    _channel?.invokeMethod<void>('setPlace', _placeArguments);
  }

  void _attachNativeView(int viewId) {
    _channel = MethodChannel('com.nexus/attachment_map/$viewId');
    if (widget.latitude != null && widget.longitude != null) {
      _channel!.invokeMethod<void>('setPlace', _placeArguments);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.isRussian
        ? 'Карта выбранной геопозиции'
        : 'Selected location map';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return Semantics(
        label: label,
        child: UiKitView(
          viewType: 'nexus/attachment_map',
          creationParams: _placeArguments,
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: _attachNativeView,
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
          },
        ),
      );
    }
    return Semantics(
      label: label,
      child: CustomPaint(
        painter: const _NexusAttachmentMapFallbackPainter(),
        child: Center(
          child: Icon(
            Icons.location_on_rounded,
            color: widget.latitude == null || widget.longitude == null
                ? NexusGlassTokens.secondaryText
                : NexusGlassTokens.accent,
            size: 34,
          ),
        ),
      ),
    );
  }
}

class _NexusAttachmentMapFallbackPainter extends CustomPainter {
  const _NexusAttachmentMapFallbackPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF17191F),
    );
    final road = Paint()
      ..color = Colors.white.withValues(alpha: 0.055)
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(
        Offset(-10, size.height * 0.72),
        Offset(size.width + 15, size.height * 0.28),
        road,
      )
      ..drawLine(
        Offset(size.width * 0.22, -15),
        Offset(size.width * 0.72, size.height + 15),
        road,
      );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
