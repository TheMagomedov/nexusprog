import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class GlassPressEffect extends StatefulWidget {
  const GlassPressEffect({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(50)),
    this.glassPadding = const EdgeInsets.all(14),
    this.blur = 18,
    this.pressedScale = 1.07,
    this.duration = const Duration(milliseconds: 160),
    this.glassColor = Colors.black,
    this.glassOpacity = 0.24,
    this.useNativeIosGlass = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final BorderRadiusGeometry borderRadius;
  final EdgeInsetsGeometry glassPadding;
  final double blur;
  final double pressedScale;
  final Duration duration;
  final Color glassColor;
  final double glassOpacity;
  final bool useNativeIosGlass;

  @override
  State<GlassPressEffect> createState() => _GlassPressEffectState();
}

class _GlassPressEffectState extends State<GlassPressEffect> {
  bool _isPressed = false;

  void _showGlass() {
    if (!mounted || _isPressed) return;
    HapticFeedback.selectionClick();
    setState(() => _isPressed = true);
  }

  void _hideGlass() {
    if (!mounted || !_isPressed) return;
    setState(() => _isPressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final resolvedPadding = widget.glassPadding.resolve(
      Directionality.of(context),
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTap,
      onTapDown: (_) => _showGlass(),
      onTapUp: (_) => _hideGlass(),
      onTapCancel: _hideGlass,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Positioned(
            left: -resolvedPadding.left,
            top: -resolvedPadding.top,
            right: -resolvedPadding.right,
            bottom: -resolvedPadding.bottom,
            child: IgnorePointer(
              child: _GlassLayer(
                isPressed: _isPressed,
                borderRadius: widget.borderRadius,
                blur: widget.blur,
                pressedScale: widget.pressedScale,
                duration: widget.duration,
                glassColor: widget.glassColor,
                glassOpacity: widget.glassOpacity,
                useNativeIosGlass: widget.useNativeIosGlass,
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}

class _GlassLayer extends StatelessWidget {
  const _GlassLayer({
    required this.isPressed,
    required this.borderRadius,
    required this.blur,
    required this.pressedScale,
    required this.duration,
    required this.glassColor,
    required this.glassOpacity,
    required this.useNativeIosGlass,
  });

  final bool isPressed;
  final BorderRadiusGeometry borderRadius;
  final double blur;
  final double pressedScale;
  final Duration duration;
  final Color glassColor;
  final double glassOpacity;
  final bool useNativeIosGlass;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: isPressed ? 1 : 0,
      duration: duration,
      curve: Curves.easeOutCubic,
      child: AnimatedScale(
        scale: isPressed ? pressedScale : 0.88,
        duration: duration,
        curve: Curves.easeOutBack,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.34),
                blurRadius: 20,
                spreadRadius: -2,
                offset: const Offset(0, 10),
              ),
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.16),
                blurRadius: 10,
                spreadRadius: -7,
                offset: const Offset(0, -5),
              ),
            ],
          ),
          child: _useNativeGlass
              ? _NativeIosGlassLayer(
                  borderRadius: borderRadius,
                  glassColor: glassColor,
                  glassOpacity: glassOpacity,
                )
              : _FlutterGlassLayer(
                  borderRadius: borderRadius,
                  blur: blur,
                  glassColor: glassColor,
                  glassOpacity: glassOpacity,
                ),
        ),
      ),
    );
  }

  bool get _useNativeGlass {
    return useNativeIosGlass &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS;
  }
}

class _NativeIosGlassLayer extends StatelessWidget {
  const _NativeIosGlassLayer({
    required this.borderRadius,
    required this.glassColor,
    required this.glassOpacity,
  });

  final BorderRadiusGeometry borderRadius;
  final Color glassColor;
  final double glassOpacity;

  @override
  Widget build(BuildContext context) {
    final resolved = borderRadius.resolve(Directionality.of(context));
    final cornerRadius = resolved.topLeft.x;

    return ClipRRect(
      borderRadius: borderRadius,
      child: UiKitView(
        viewType: 'nexus/native_glass_effect',
        creationParams: {
          'cornerRadius': cornerRadius,
          'glassColor': glassColor.toARGB32(),
          'glassOpacity': glassOpacity,
          'borderOpacity': 0.30,
        },
        creationParamsCodec: const StandardMessageCodec(),
      ),
    );
  }
}

class _FlutterGlassLayer extends StatelessWidget {
  const _FlutterGlassLayer({
    required this.borderRadius,
    required this.blur,
    required this.glassColor,
    required this.glassOpacity,
  });

  final BorderRadiusGeometry borderRadius;
  final double blur;
  final Color glassColor;
  final double glassOpacity;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          decoration: BoxDecoration(
            color: glassColor.withValues(alpha: glassOpacity),
            borderRadius: borderRadius,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.30),
              width: 1,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.22),
                Colors.white.withValues(alpha: 0.06),
                glassColor.withValues(alpha: glassOpacity),
              ],
              stops: const [0, 0.42, 1],
            ),
          ),
          child: Stack(
            children: [
              Align(
                alignment: const Alignment(-0.42, -0.68),
                child: FractionallySizedBox(
                  widthFactor: 0.52,
                  heightFactor: 0.16,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: Colors.white.withValues(alpha: 0.20),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: const Alignment(0, 0.94),
                child: FractionallySizedBox(
                  widthFactor: 0.84,
                  heightFactor: 0.18,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      gradient: LinearGradient(
                        colors: [
                          Colors.blueAccent.withValues(alpha: 0),
                          Colors.cyanAccent.withValues(alpha: 0.20),
                          Colors.purpleAccent.withValues(alpha: 0.16),
                          Colors.orangeAccent.withValues(alpha: 0.10),
                          Colors.blueAccent.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: borderRadius,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10),
                      width: 1,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
