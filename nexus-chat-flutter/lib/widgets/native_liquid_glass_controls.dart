import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _nativeGlassViewType = 'nexus/native_glass_effect';

bool get _supportsNativeLiquidGlass =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

bool _canMountNativeGlassPlatformView(
  BuildContext context, {
  required bool requested,
}) {
  if (!requested || !_supportsNativeLiquidGlass) return false;

  // UiKitView teardown can overlap a PopupRoute's reverse transition. Keep
  // native controls on stable page routes and use the visually equivalent
  // Flutter implementation in dialogs, menus and modal bottom sheets.
  return ModalRoute.of(context) is! PopupRoute<dynamic>;
}

/// A passive Liquid Glass surface that can be placed behind Flutter content.
///
/// iOS uses UIKit's native glass material. Other platforms receive a compact
/// BackdropFilter fallback with a theme-aware translucent material.
class NativeLiquidGlassSurface extends StatelessWidget {
  const NativeLiquidGlassSurface({
    super.key,
    required this.height,
    this.width,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.useNativeIosGlass = true,
  }) : assert(height > 0),
       assert(width == null || width > 0);

  final double height;
  final double? width;

  /// Used by the non-iOS fallback. iOS 26 uses UIKit's capsule geometry.
  final BorderRadius borderRadius;

  /// Set to false for a transient/custom overlay that isn't represented by a
  /// [PopupRoute]. Popup routes are automatically kept platform-view-free.
  final bool useNativeIosGlass;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cornerRadius = borderRadius.topLeft.x;
    final useNative = _canMountNativeGlassPlatformView(
      context,
      requested: useNativeIosGlass,
    );
    final surface = useNative
        ? UiKitView(
            // Platform-view creation parameters are immutable. Recreate the
            // UIKit surface if either its appearance or geometry changes.
            key: ValueKey<(bool, double)>((isDark, cornerRadius)),
            viewType: _nativeGlassViewType,
            layoutDirection: Directionality.of(context),
            creationParams: <String, Object>{
              'mode': 'glassSurface',
              'darkMode': isDark,
              'cornerRadius': cornerRadius,
            },
            creationParamsCodec: const StandardMessageCodec(),
          )
        : ClipRRect(
            borderRadius: borderRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0x4D15171D)
                      : const Color(0x38FFFFFF),
                  borderRadius: borderRadius,
                  border: Border.all(
                    color: isDark
                        ? const Color(0x24FFFFFF)
                        : const Color(0x1F000000),
                  ),
                ),
              ),
            ),
          );

    return IgnorePointer(
      child: SizedBox(width: width, height: height, child: surface),
    );
  }
}

/// An icon button backed by UIKit's Liquid Glass control on iOS.
///
/// Other platforms receive a Material equivalent so callers do not need to
/// branch their layouts by platform.
class NativeLiquidGlassIconButton extends StatefulWidget {
  const NativeLiquidGlassIconButton({
    super.key,
    required this.symbol,
    required this.fallbackIcon,
    required this.tooltip,
    required this.onPressed,
    this.onLongPress,
    this.size = 48,
    this.width,
    this.label,
    this.prominent = false,
    this.tintColor,
    this.badgeText,
    this.heroTag,
    this.useNativeIosGlass = true,
  }) : assert(size > 0),
       assert(width == null || width > 0);

  /// The SF Symbol name used by the native iOS control.
  final String symbol;

  /// The icon shown by the Material fallback.
  final IconData fallbackIcon;

  final String tooltip;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final double size;
  final double? width;

  /// Optional visible title. When supplied, UIKit renders a native glass
  /// capsule instead of a circular icon-only control.
  final String? label;
  final bool prominent;
  final Color? tintColor;
  final String? badgeText;
  final Object? heroTag;

  /// Native UIKit is reserved for stable page routes. Transient [PopupRoute]s
  /// automatically use the Flutter glass fallback to avoid platform-view
  /// teardown racing the route's reverse transition.
  final bool useNativeIosGlass;

  @override
  State<NativeLiquidGlassIconButton> createState() =>
      _NativeLiquidGlassIconButtonState();
}

class _NativeLiquidGlassIconButtonState
    extends State<NativeLiquidGlassIconButton> {
  MethodChannel? _channel;
  bool _isDark = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextIsDark = Theme.of(context).brightness == Brightness.dark;
    if (_isDark == nextIsDark) return;
    _isDark = nextIsDark;
    unawaited(_syncNativeControl());
  }

  @override
  void didUpdateWidget(NativeLiquidGlassIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.symbol != widget.symbol ||
        oldWidget.tooltip != widget.tooltip ||
        oldWidget.onPressed != widget.onPressed ||
        oldWidget.onLongPress != widget.onLongPress ||
        oldWidget.size != widget.size ||
        oldWidget.width != widget.width ||
        oldWidget.label != widget.label ||
        oldWidget.prominent != widget.prominent ||
        oldWidget.tintColor != widget.tintColor ||
        oldWidget.badgeText != widget.badgeText) {
      unawaited(_syncNativeControl());
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  void _onPlatformViewCreated(int viewId) {
    // A platform view can be recreated while this State survives (for
    // example after a route or texture transition). Detach the old handler so
    // a stale UIKit button can never dispatch a duplicate callback.
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('nexus/liquid_glass_button/$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'pressed' && mounted) {
        widget.onPressed?.call();
      } else if (call.method == 'longPressed' && mounted) {
        widget.onLongPress?.call();
      }
    });
    unawaited(_syncNativeControl());
  }

  Future<void> _syncNativeControl() async {
    final channel = _channel;
    if (channel == null) return;

    try {
      await channel.invokeMethod<void>('update', _nativeArguments);
    } on MissingPluginException {
      // The platform view may already have been removed from the hierarchy.
    } on PlatformException {
      // A route transition can dispose the native view before this state.
    }
  }

  Map<String, Object?> get _nativeArguments => <String, Object?>{
    'symbol': widget.symbol,
    'title': widget.label ?? widget.tooltip,
    'tooltip': widget.tooltip,
    'showsTitle': widget.label?.isNotEmpty == true,
    'enabled': widget.onPressed != null || widget.onLongPress != null,
    'longPressEnabled': widget.onLongPress != null,
    'size': widget.size,
    'prominent': widget.prominent,
    'darkMode': _isDark,
    'tintColor': widget.tintColor?.toARGB32(),
    'badge': widget.badgeText ?? '',
    'badgeText': widget.badgeText ?? '',
  };

  @override
  Widget build(BuildContext context) {
    final useNative = _canMountNativeGlassPlatformView(
      context,
      requested: widget.useNativeIosGlass,
    );
    final control = useNative
        ? SizedBox(
            width: widget.width ?? widget.size,
            height: widget.size,
            child: UiKitView(
              viewType: _nativeGlassViewType,
              layoutDirection: Directionality.of(context),
              creationParams: <String, Object?>{
                'mode': 'glassButton',
                ..._nativeArguments,
              },
              creationParamsCodec: const StandardMessageCodec(),
              onPlatformViewCreated: _onPlatformViewCreated,
            ),
          )
        : _MaterialGlassIconButton(widget: widget);

    if (widget.heroTag == null) return control;
    return Hero(tag: widget.heroTag!, child: control);
  }
}

class _MaterialGlassIconButton extends StatelessWidget {
  const _MaterialGlassIconButton({required this.widget});

  final NativeLiquidGlassIconButton widget;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null || widget.onLongPress != null;
    final tint =
        widget.tintColor ??
        (widget.prominent ? colors.primary : colors.onSurface);
    final tintBrightness = ThemeData.estimateBrightnessForColor(tint);
    final foreground = widget.prominent
        ? (tintBrightness == Brightness.dark ? Colors.white : Colors.black)
        : tint;
    final showsLabel = widget.label?.isNotEmpty == true;
    final shape = showsLabel ? const StadiumBorder() : const CircleBorder();
    final background = widget.prominent
        ? tint
        : colors.surface.withValues(
            alpha: Theme.of(context).brightness == Brightness.dark
                ? 0.62
                : 0.72,
          );

    final materialButton = Material(
      color: background,
      shape: shape.copyWith(
        side: BorderSide(
          color: colors.outlineVariant.withValues(
            alpha: widget.prominent ? 0.36 : 0.55,
          ),
        ),
      ),
      elevation: widget.prominent ? 3 : 0,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onPressed,
        onLongPress: widget.onLongPress,
        customBorder: shape,
        child: showsLabel
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      widget.fallbackIcon,
                      color: !enabled
                          ? colors.onSurface.withValues(alpha: 0.38)
                          : foreground,
                      size: widget.size * 0.40,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.label!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: !enabled
                              ? colors.onSurface.withValues(alpha: 0.38)
                              : foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : Icon(
                widget.fallbackIcon,
                color: !enabled
                    ? colors.onSurface.withValues(alpha: 0.38)
                    : foreground,
                size: widget.size * 0.46,
              ),
      ),
    );

    final buttonSurface = widget.prominent
        ? materialButton
        : ClipPath(
            clipper: ShapeBorderClipper(shape: shape),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: materialButton,
            ),
          );

    return Tooltip(
      message: widget.tooltip,
      child: SizedBox(
        width: widget.width ?? widget.size,
        height: widget.size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: buttonSurface),
            if (widget.badgeText case final badge? when badge.isNotEmpty)
              Positioned(
                top: -3,
                right: -3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.error,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.surface, width: 1.5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Text(
                      badge,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onError,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A single-selection segmented control backed by UIKit on iOS.
class NativeLiquidGlassSegmentedControl extends StatefulWidget {
  const NativeLiquidGlassSegmentedControl({
    super.key,
    required this.titles,
    required this.fallbackIcons,
    this.symbols,
    required this.selectedIndex,
    required this.onChanged,
    this.height = 48,
    this.useNativeIosGlass = true,
  }) : assert(titles.length > 0),
       assert(titles.length == fallbackIcons.length),
       assert(symbols == null || titles.length == symbols.length),
       assert(selectedIndex >= 0 && selectedIndex < titles.length),
       assert(height > 0);

  final List<String> titles;
  final List<IconData> fallbackIcons;
  final List<String>? symbols;
  final int selectedIndex;
  final ValueChanged<int>? onChanged;
  final double height;
  final bool useNativeIosGlass;

  @override
  State<NativeLiquidGlassSegmentedControl> createState() =>
      _NativeLiquidGlassSegmentedControlState();
}

class _NativeLiquidGlassSegmentedControlState
    extends State<NativeLiquidGlassSegmentedControl> {
  MethodChannel? _channel;
  bool _isDark = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextIsDark = Theme.of(context).brightness == Brightness.dark;
    if (_isDark == nextIsDark) return;
    _isDark = nextIsDark;
    unawaited(_syncNativeControl());
  }

  @override
  void didUpdateWidget(NativeLiquidGlassSegmentedControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.titles, widget.titles) ||
        !listEquals(oldWidget.symbols, widget.symbols) ||
        oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.onChanged != widget.onChanged ||
        oldWidget.height != widget.height) {
      unawaited(_syncNativeControl());
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  void _onPlatformViewCreated(int viewId) {
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('nexus/liquid_glass_segmented/$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method != 'changed' || !mounted) return;
      final arguments = call.arguments;
      final index = arguments is Map
          ? (arguments['index'] as num?)?.toInt()
          : (arguments as num?)?.toInt();
      if (index == null || index < 0 || index >= widget.titles.length) return;
      widget.onChanged?.call(index);
    });
    unawaited(_syncNativeControl());
  }

  Future<void> _syncNativeControl() async {
    final channel = _channel;
    if (channel == null) return;

    try {
      await channel.invokeMethod<void>('update', _nativeArguments);
    } on MissingPluginException {
      // The platform view may already have been removed from the hierarchy.
    } on PlatformException {
      // A route transition can dispose the native view before this state.
    }
  }

  Map<String, Object> get _nativeArguments => <String, Object>{
    'titles': List<String>.of(widget.titles),
    if (widget.symbols != null) 'symbols': List<String>.of(widget.symbols!),
    'selectedIndex': widget.selectedIndex,
    'enabled': widget.onChanged != null,
    'darkMode': _isDark,
    'height': widget.height,
  };

  @override
  Widget build(BuildContext context) {
    if (_canMountNativeGlassPlatformView(
      context,
      requested: widget.useNativeIosGlass,
    )) {
      return SizedBox(
        height: widget.height,
        child: UiKitView(
          viewType: _nativeGlassViewType,
          layoutDirection: Directionality.of(context),
          creationParams: <String, Object>{
            'mode': 'glassSegmented',
            ..._nativeArguments,
          },
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: _onPlatformViewCreated,
        ),
      );
    }

    return SizedBox(
      height: widget.height,
      child: SegmentedButton<int>(
        segments: [
          for (var index = 0; index < widget.titles.length; index++)
            ButtonSegment<int>(
              value: index,
              icon: Icon(widget.fallbackIcons[index]),
              label: Text(widget.titles[index]),
            ),
        ],
        selected: <int>{widget.selectedIndex},
        showSelectedIcon: false,
        onSelectionChanged: widget.onChanged == null
            ? null
            : (selection) => widget.onChanged!(selection.first),
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}
