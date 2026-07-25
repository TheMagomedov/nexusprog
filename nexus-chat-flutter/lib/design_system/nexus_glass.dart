import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/native_liquid_glass_controls.dart';

/// Nexus' system-wide control-layer palette.
///
/// Message bubbles, lists, media, maps and other content surfaces should stay
/// flat. These tokens are intentionally reserved for transient controls,
/// navigation, composer chrome, menus, banners and sheets.
abstract final class NexusGlassTokens {
  static const Color regularTint = Color(0x06FFFFFF);
  static const Color emphasizedTint = Color(0x1F0A84FF);
  static const Color border = Color(0x17FFFFFF);
  static const Color highlightedBorder = Color(0x29FFFFFF);
  static const Color innerHighlight = Color(0x14FFFFFF);
  static const Color shadow = Color(0x47000000);

  static const Color contentBackground = Color(0xFF000000);
  static const Color sheetBackground = Color(0xFF111216);
  static const Color groupedSurface = Color(0xFF1C1C1E);
  static const Color primaryText = Color(0xFFF5F5F7);
  static const Color secondaryText = Color(0xFF8E8E93);
  static const Color accent = Color(0xFF0A84FF);
  static const Color destructive = Color(0xFFFF453A);
  static const Color success = Color(0xFF30D158);

  static const double smallRadius = 14;
  static const double controlRadius = 18;
  static const double panelRadius = 24;
  static const double sheetRadius = 30;
  static const double circularSize = 44;
}

enum NexusGlassEmphasis { regular, emphasized, destructive, success }

@immutable
class NexusGlassConfiguration {
  const NexusGlassConfiguration({
    this.tint = NexusGlassTokens.regularTint,
    this.borderOpacity = 0.09,
    this.innerHighlightOpacity = 0.08,
    this.shadowOpacity = 0.22,
    this.interactive = false,
    this.blurSigma = 20,
  });

  final Color tint;
  final double borderOpacity;
  final double innerHighlightOpacity;
  final double shadowOpacity;
  final bool interactive;
  final double blurSigma;

  NexusGlassConfiguration copyWith({
    Color? tint,
    double? borderOpacity,
    double? innerHighlightOpacity,
    double? shadowOpacity,
    bool? interactive,
    double? blurSigma,
  }) {
    return NexusGlassConfiguration(
      tint: tint ?? this.tint,
      borderOpacity: borderOpacity ?? this.borderOpacity,
      innerHighlightOpacity:
          innerHighlightOpacity ?? this.innerHighlightOpacity,
      shadowOpacity: shadowOpacity ?? this.shadowOpacity,
      interactive: interactive ?? this.interactive,
      blurSigma: blurSigma ?? this.blurSigma,
    );
  }
}

/// Explicit accessibility and energy overrides for values Flutter does not
/// expose consistently on every supported platform (notably Reduce
/// Transparency and Low Power Mode).
class NexusGlassEnvironment extends InheritedWidget {
  const NexusGlassEnvironment({
    super.key,
    required super.child,
    this.reduceTransparency = false,
    this.lowPowerMode = false,
  });

  final bool reduceTransparency;
  final bool lowPowerMode;

  static NexusGlassEnvironmentData of(BuildContext context) {
    final inherited = context
        .dependOnInheritedWidgetOfExactType<NexusGlassEnvironment>();
    final media = MediaQuery.maybeOf(context);
    final platformAccessibility =
        ui.PlatformDispatcher.instance.accessibilityFeatures;
    return NexusGlassEnvironmentData(
      reduceTransparency: inherited?.reduceTransparency ?? false,
      lowPowerMode: inherited?.lowPowerMode ?? false,
      reduceMotion:
          (media?.disableAnimations ?? false) ||
          (media?.accessibleNavigation ?? false) ||
          platformAccessibility.disableAnimations ||
          platformAccessibility.reduceMotion,
      increaseContrast: media?.highContrast ?? false,
    );
  }

  @override
  bool updateShouldNotify(NexusGlassEnvironment oldWidget) {
    return reduceTransparency != oldWidget.reduceTransparency ||
        lowPowerMode != oldWidget.lowPowerMode;
  }
}

@immutable
class NexusGlassEnvironmentData {
  const NexusGlassEnvironmentData({
    required this.reduceTransparency,
    required this.lowPowerMode,
    required this.reduceMotion,
    required this.increaseContrast,
  });

  final bool reduceTransparency;
  final bool lowPowerMode;
  final bool reduceMotion;
  final bool increaseContrast;
}

/// Shared glass primitive. Dynamic-size panels use the efficient Flutter
/// material fallback; fixed-height stable controls can opt into native iOS 26
/// glass through [height]. Popup routes automatically stay platform-view-free.
class NexusGlassSurface extends StatelessWidget {
  const NexusGlassSurface({
    super.key,
    required this.child,
    this.width,
    this.height,
    this.padding,
    this.margin,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(NexusGlassTokens.controlRadius),
    ),
    this.configuration = const NexusGlassConfiguration(),
    this.emphasis = NexusGlassEmphasis.regular,
    this.selected = false,
    this.disabled = false,
    this.loading = false,
    this.useNativeIosGlass = false,
    this.clipBehavior = Clip.antiAlias,
  });

  final Widget child;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BorderRadius borderRadius;
  final NexusGlassConfiguration configuration;
  final NexusGlassEmphasis emphasis;
  final bool selected;
  final bool disabled;
  final bool loading;
  final bool useNativeIosGlass;
  final Clip clipBehavior;

  Color _tint(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = switch (emphasis) {
      NexusGlassEmphasis.regular => configuration.tint,
      NexusGlassEmphasis.emphasized => NexusGlassTokens.emphasizedTint,
      NexusGlassEmphasis.destructive => NexusGlassTokens.destructive.withValues(
        alpha: 0.13,
      ),
      NexusGlassEmphasis.success => NexusGlassTokens.success.withValues(
        alpha: 0.13,
      ),
    };
    if (selected) {
      return Color.alphaBlend(base, NexusGlassTokens.emphasizedTint);
    }
    if (dark) return base;
    return Color.alphaBlend(base, Colors.white.withValues(alpha: 0.46));
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final solid = environment.reduceTransparency;
    final borderOpacity = environment.increaseContrast
        ? (configuration.borderOpacity * 1.7).clamp(0.0, 1.0)
        : configuration.borderOpacity;
    // Low Power Mode swaps realtime refraction for a stable translucent fill.
    // A half-strength blur still incurs an offscreen pass, so reducing sigma
    // alone does not provide the energy win users asked the system for.
    final effectiveBlur = environment.lowPowerMode
        ? 0.0
        : configuration.blurSigma;
    final simplifiedFill = dark
        ? const Color(0xE617181D)
        : const Color(0xEBF1F1F4);

    Widget fallbackSurface = DecoratedBox(
      decoration: BoxDecoration(
        color: solid
            ? (dark ? NexusGlassTokens.groupedSurface : const Color(0xFFF1F1F4))
            : environment.lowPowerMode
            ? simplifiedFill
            : _tint(context),
        borderRadius: borderRadius,
        border: Border.all(
          color: (dark ? Colors.white : Colors.black).withValues(
            alpha: borderOpacity,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: configuration.shadowOpacity * (dark ? 1 : 0.45),
            ),
            blurRadius: 18,
            spreadRadius: -8,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Padding(padding: padding ?? EdgeInsets.zero, child: child),
          if (!solid && !environment.lowPowerMode)
            Positioned(
              left: 1,
              right: 1,
              top: 1,
              height: 18,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: borderRadius,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white.withValues(
                          alpha: configuration.innerHighlightOpacity,
                        ),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (loading)
            const Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (!solid && effectiveBlur > 0) {
      fallbackSurface = BackdropFilter.grouped(
        filter: ui.ImageFilter.blur(
          sigmaX: effectiveBlur,
          sigmaY: effectiveBlur,
        ),
        child: fallbackSurface,
      );
    }

    final fixedNative =
        height != null &&
        useNativeIosGlass &&
        !solid &&
        !environment.lowPowerMode;
    final surface = fixedNative
        ? Stack(
            fit: StackFit.expand,
            children: [
              NativeLiquidGlassSurface(
                height: height!,
                width: width,
                borderRadius: borderRadius,
                useNativeIosGlass: useNativeIosGlass,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: _tint(context),
                  borderRadius: borderRadius,
                  border: Border.all(
                    color: (dark ? Colors.white : Colors.black).withValues(
                      alpha: borderOpacity,
                    ),
                  ),
                ),
                child: Padding(
                  padding: padding ?? EdgeInsets.zero,
                  child: child,
                ),
              ),
              if (loading)
                const Center(
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  ),
                ),
            ],
          )
        : fallbackSurface;

    return Opacity(
      opacity: disabled ? 0.48 : 1,
      child: Container(
        width: width,
        height: height,
        margin: margin,
        clipBehavior: clipBehavior,
        decoration: BoxDecoration(borderRadius: borderRadius),
        child: surface,
      ),
    );
  }
}

class NexusGlassButton extends StatefulWidget {
  const NexusGlassButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.width,
    this.height = NexusGlassTokens.circularSize,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.emphasis = NexusGlassEmphasis.regular,
    this.selected = false,
    this.loading = false,
    this.haptic = true,
    this.semanticLabel,
    this.loadingSemanticLabel = 'Loading',
    this.expandForDynamicType = true,
    this.useNativeIosGlass = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final double? width;
  final double height;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;
  final NexusGlassEmphasis emphasis;
  final bool selected;
  final bool loading;
  final bool haptic;
  final String? semanticLabel;
  final String loadingSemanticLabel;
  final bool expandForDynamicType;
  final bool useNativeIosGlass;

  @override
  State<NexusGlassButton> createState() => _NexusGlassButtonState();
}

class _NexusGlassButtonState extends State<NexusGlassButton> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || widget.onPressed == null) return;
    setState(() => _pressed = value);
  }

  void _activate() {
    if (widget.onPressed == null || widget.loading) return;
    if (widget.haptic) HapticFeedback.lightImpact();
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final dynamicTypeExtra = widget.expandForDynamicType
        ? ((textScale - 1).clamp(0.0, 1.0) * 14).toDouble()
        : 0.0;
    final effectiveHeight = widget.height + dynamicTypeExtra;
    final enabled = widget.onPressed != null && !widget.loading;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      value: widget.loading ? widget.loadingSemanticLabel : null,
      liveRegion: widget.loading,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: enabled ? () => _setPressed(false) : null,
        onTap: enabled ? _activate : null,
        child: AnimatedScale(
          scale: _pressed && !environment.reduceMotion ? 0.94 : 1,
          duration: Duration(milliseconds: _pressed ? 80 : 150),
          curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
          child: NexusGlassSurface(
            width: widget.width,
            height: effectiveHeight,
            padding: widget.padding,
            borderRadius: widget.borderRadius,
            emphasis: widget.emphasis,
            selected: widget.selected || _pressed,
            disabled: widget.onPressed == null,
            loading: widget.loading,
            useNativeIosGlass: widget.useNativeIosGlass,
            child: Opacity(
              opacity: widget.loading ? 0 : 1,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class NexusGlassIconButton extends StatelessWidget {
  const NexusGlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.size = NexusGlassTokens.circularSize,
    this.iconSize = 21,
    this.emphasis = NexusGlassEmphasis.regular,
    this.selected = false,
    this.loading = false,
    this.color,
    this.useNativeIosGlass = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final double size;
  final double iconSize;
  final NexusGlassEmphasis emphasis;
  final bool selected;
  final bool loading;
  final Color? color;
  final bool useNativeIosGlass;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: NexusGlassButton(
        width: size,
        height: size,
        padding: EdgeInsets.zero,
        onPressed: onPressed,
        emphasis: emphasis,
        selected: selected,
        loading: loading,
        expandForDynamicType: false,
        useNativeIosGlass: useNativeIosGlass,
        semanticLabel: tooltip,
        child: Icon(
          icon,
          size: iconSize,
          color: color ?? Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class NexusGlassCapsule extends StatelessWidget {
  const NexusGlassCapsule({
    super.key,
    required this.child,
    this.height = 44,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.selected = false,
  });

  final Widget child;
  final double height;
  final EdgeInsetsGeometry padding;
  final bool selected;

  @override
  Widget build(BuildContext context) => NexusGlassSurface(
    height: height,
    padding: padding,
    selected: selected,
    borderRadius: const BorderRadius.all(Radius.circular(999)),
    child: child,
  );
}

class NexusGlassNavigationHeader extends StatelessWidget
    implements PreferredSizeWidget {
  const NexusGlassNavigationHeader({
    super.key,
    required this.title,
    this.leading,
    this.trailing = const <Widget>[],
    this.subtitle,
    this.onTitlePressed,
    this.bottom,
    this.height = 64,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> trailing;
  final VoidCallback? onTitlePressed;
  final PreferredSizeWidget? bottom;
  final double height;

  @override
  Size get preferredSize =>
      Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Material(
      color: Colors.transparent,
      child: SizedBox(
        height: preferredSize.height + top,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const NexusGlassScrollEdge(edge: Alignment.topCenter),
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  SizedBox(
                    height: height,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        children: [
                          SizedBox(width: 52, child: leading),
                          Expanded(
                            child: Center(
                              child: NexusGlassTitleControl(
                                title: title,
                                subtitle: subtitle,
                                onPressed: onTitlePressed,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: trailing.isEmpty
                                ? 52
                                : 48.0 * trailing.length,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: trailing,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ?bottom,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NexusGlassTitleControl extends StatelessWidget {
  const NexusGlassTitleControl({
    super.key,
    required this.title,
    this.subtitle,
    this.onPressed,
    this.heroTag,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onPressed;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        if (subtitle != null)
          Text(
            subtitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              height: 1.15,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
    Widget control = onPressed == null
        ? Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: content,
            ),
          )
        : NexusGlassButton(
            height: subtitle == null ? 40 : 48,
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: subtitle == null ? 7 : 5,
            ),
            onPressed: onPressed,
            haptic: false,
            semanticLabel: title,
            child: content,
          );
    if (heroTag != null) control = Hero(tag: heroTag!, child: control);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 228),
      child: control,
    );
  }
}

class NexusGlassAvatarButton extends StatelessWidget {
  const NexusGlassAvatarButton({
    super.key,
    required this.onPressed,
    this.image,
    this.fallback,
    this.heroTag,
    this.size = 44,
    this.semanticLabel = 'Profile',
  });

  final VoidCallback? onPressed;
  final ImageProvider<Object>? image;
  final Widget? fallback;
  final Object? heroTag;
  final double size;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    Widget avatar = ClipOval(
      child: image == null
          ? ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: fallback ?? const Icon(CupertinoIcons.person_crop_circle),
            )
          : Image(image: image!, fit: BoxFit.cover),
    );
    if (heroTag != null) avatar = Hero(tag: heroTag!, child: avatar);
    return NexusGlassButton(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      onPressed: onPressed,
      semanticLabel: semanticLabel,
      child: avatar,
    );
  }
}

class NexusGlassBackButton extends StatelessWidget {
  const NexusGlassBackButton({
    super.key,
    this.onPressed,
    this.badge,
    this.tooltip = 'Back',
  });

  final VoidCallback? onPressed;
  final String? badge;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final effectiveOnPressed = onPressed ?? () => Navigator.maybePop(context);
    final badge = this.badge;
    return NexusGlassButton(
      width: badge == null ? 44 : 64,
      height: 44,
      padding: EdgeInsets.symmetric(horizontal: badge == null ? 0 : 9),
      onPressed: effectiveOnPressed,
      semanticLabel: tooltip,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(CupertinoIcons.chevron_back, size: 19),
          if (badge != null) ...[
            const SizedBox(width: 2),
            Flexible(
              child: Text(
                badge,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class NexusGlassSearchField extends StatefulWidget {
  const NexusGlassSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onClose,
    this.autofocus = false,
    this.loading = false,
    this.height = 46,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClose;
  final bool autofocus;
  final bool loading;
  final double height;

  @override
  State<NexusGlassSearchField> createState() => _NexusGlassSearchFieldState();
}

class _NexusGlassSearchFieldState extends State<NexusGlassSearchField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
  }

  @override
  void didUpdateWidget(NexusGlassSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_refresh);
      widget.controller.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return NexusGlassSurface(
      height: widget.height,
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      child: Row(
        children: [
          const SizedBox(width: 13),
          const Icon(CupertinoIcons.search, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: widget.focusNode,
              autofocus: widget.autofocus,
              textInputAction: TextInputAction.search,
              onChanged: widget.onChanged,
              onSubmitted: widget.onSubmitted,
              decoration: InputDecoration(
                hintText: widget.hintText,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                isDense: true,
              ),
            ),
          ),
          if (widget.loading)
            const Padding(
              padding: EdgeInsets.only(right: 11),
              child: SizedBox.square(
                dimension: 15,
                child: CircularProgressIndicator(strokeWidth: 1.6),
              ),
            )
          else if (widget.controller.text.isNotEmpty)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Clear',
              onPressed: () {
                widget.controller.clear();
                widget.onChanged?.call('');
              },
              icon: const Icon(CupertinoIcons.xmark_circle_fill, size: 18),
            )
          else if (widget.onClose != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Close search',
              onPressed: widget.onClose,
              icon: const Icon(CupertinoIcons.xmark, size: 17),
            ),
        ],
      ),
    );
  }
}

class NexusGlassComposer extends StatelessWidget {
  const NexusGlassComposer({
    super.key,
    required this.child,
    this.replyPanel,
    this.padding = const EdgeInsets.fromLTRB(8, 5, 8, 8),
  });

  final Widget child;
  final Widget? replyPanel;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: padding,
      child: AnimatedSize(
        duration: NexusGlassEnvironment.of(context).reduceMotion
            ? const Duration(milliseconds: 160)
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (replyPanel != null)
              NexusGlassSurface(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(NexusGlassTokens.panelRadius),
                  bottom: Radius.circular(NexusGlassTokens.smallRadius),
                ),
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: replyPanel!,
              ),
            if (replyPanel != null) const SizedBox(height: 3),
            child,
          ],
        ),
      ),
    );
  }
}

class NexusGlassBanner extends StatelessWidget {
  const NexusGlassBanner({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.progress,
    this.onTap,
    this.onClose,
    this.accent = NexusGlassTokens.accent,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final double? progress;
  final VoidCallback? onTap;
  final VoidCallback? onClose;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final body = NexusGlassSurface(
      borderRadius: const BorderRadius.all(
        Radius.circular(NexusGlassTokens.controlRadius),
      ),
      padding: const EdgeInsets.fromLTRB(12, 7, 7, 7),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 20),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (onClose != null)
                Semantics(
                  button: true,
                  label: 'Close',
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: onClose,
                    icon: const Icon(CupertinoIcons.xmark, size: 16),
                  ),
                ),
            ],
          ),
          if (progress != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress!.clamp(0, 1),
                  minHeight: 2,
                  color: accent,
                  backgroundColor: accent.withValues(alpha: 0.16),
                ),
              ),
            ),
        ],
      ),
    );
    if (onTap == null) return body;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(NexusGlassTokens.controlRadius),
        onTap: onTap,
        child: body,
      ),
    );
  }
}

class NexusGlassToast extends StatelessWidget {
  const NexusGlassToast({
    super.key,
    required this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return NexusGlassSurface(
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 8)],
          Flexible(child: Text(message, maxLines: 2)),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 8),
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}

@immutable
class NexusGlassSegment {
  const NexusGlassSegment({required this.label, this.icon});

  final String label;
  final IconData? icon;
}

/// A single moving selection surface. Equal-width geometry prevents layout
/// churn and keeps rapid interrupted selections deterministic.
class NexusGlassSegmentedControl extends StatefulWidget {
  const NexusGlassSegmentedControl({
    super.key,
    required this.segments,
    required this.selectedIndex,
    required this.onChanged,
    this.height = 42,
    this.accent = NexusGlassTokens.accent,
    this.haptics = true,
  }) : assert(segments.length > 1),
       assert(selectedIndex >= 0 && selectedIndex < segments.length);

  final List<NexusGlassSegment> segments;
  final int selectedIndex;
  final ValueChanged<int>? onChanged;
  final double height;
  final Color accent;
  final bool haptics;

  @override
  State<NexusGlassSegmentedControl> createState() =>
      _NexusGlassSegmentedControlState();
}

class _NexusGlassSegmentedControlState
    extends State<NexusGlassSegmentedControl> {
  int? _pendingHapticIndex;

  @override
  void didUpdateWidget(NexusGlassSegmentedControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && widget.haptics) {
      _pendingHapticIndex = widget.selectedIndex;
      Future<void>.delayed(const Duration(milliseconds: 130), () {
        if (!mounted || _pendingHapticIndex != widget.selectedIndex) return;
        _pendingHapticIndex = null;
        HapticFeedback.selectionClick();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    final duration = environment.reduceMotion
        ? const Duration(milliseconds: 170)
        : const Duration(milliseconds: 290);
    final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final effectiveHeight =
        widget.height + ((textScale - 1).clamp(0.0, 1.0) * 14).toDouble();
    return NexusGlassSurface(
      height: effectiveHeight,
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      padding: const EdgeInsets.all(3),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final itemWidth = constraints.maxWidth / widget.segments.length;
          Widget selectionBlob({Key? key}) => DecoratedBox(
            key: key,
            decoration: BoxDecoration(
              color: widget.accent.withValues(alpha: 0.17),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
            ),
          );

          final selection = environment.reduceMotion
              ? Positioned(
                  left: itemWidth * widget.selectedIndex,
                  top: 0,
                  bottom: 0,
                  width: itemWidth,
                  child: IgnorePointer(
                    child: AnimatedSwitcher(
                      duration: duration,
                      child: selectionBlob(
                        key: ValueKey<int>(widget.selectedIndex),
                      ),
                    ),
                  ),
                )
              : AnimatedPositioned(
                  duration: duration,
                  curve: Curves.easeOutBack,
                  left: itemWidth * widget.selectedIndex,
                  top: 0,
                  bottom: 0,
                  width: itemWidth,
                  child: IgnorePointer(child: selectionBlob()),
                );
          return Stack(
            children: [
              selection,
              Row(
                children: [
                  for (var index = 0; index < widget.segments.length; index++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: index == widget.selectedIndex,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: widget.onChanged == null
                              ? null
                              : () => widget.onChanged!(index),
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (widget.segments[index].icon != null) ...[
                                  Icon(
                                    widget.segments[index].icon,
                                    size: 16,
                                    color: index == widget.selectedIndex
                                        ? widget.accent
                                        : Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                Flexible(
                                  child: AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 180),
                                    style: TextStyle(
                                      color: index == widget.selectedIndex
                                          ? widget.accent
                                          : Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                      fontSize: 12,
                                      fontWeight: index == widget.selectedIndex
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                    ),
                                    child: Text(
                                      widget.segments[index].label,
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                      softWrap: false,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class NexusGlassFloatingAction extends StatelessWidget {
  const NexusGlassFloatingAction({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.size = 60,
    this.loading = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final double size;
  final bool loading;

  @override
  Widget build(BuildContext context) => NexusGlassIconButton(
    icon: icon,
    onPressed: onPressed,
    tooltip: tooltip,
    size: size,
    iconSize: 26,
    emphasis: NexusGlassEmphasis.emphasized,
    color: Colors.white,
    loading: loading,
  );
}

class NexusGlassProgressControl extends StatelessWidget {
  const NexusGlassProgressControl({
    super.key,
    required this.progress,
    required this.icon,
    this.onCancel,
    this.size = 44,
    this.color = NexusGlassTokens.accent,
    this.semanticLabel = 'Progress',
  });

  final double progress;
  final IconData icon;
  final VoidCallback? onCancel;
  final double size;
  final Color color;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      value: '${(progress.clamp(0, 1) * 100).round()}%',
      button: onCancel != null,
      child: NexusGlassButton(
        width: size,
        height: size,
        padding: const EdgeInsets.all(5),
        onPressed: onCancel,
        haptic: onCancel != null,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CircularProgressIndicator(
              value: progress.clamp(0, 1),
              strokeWidth: 2.4,
              color: color,
              backgroundColor: color.withValues(alpha: 0.15),
            ),
            Icon(onCancel == null ? icon : CupertinoIcons.xmark, size: 17),
          ],
        ),
      ),
    );
  }
}

class NexusGlassBottomSheet extends StatelessWidget {
  const NexusGlassBottomSheet({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = NexusGlassTokens.sheetRadius,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) => NexusGlassSurface(
    padding: padding,
    borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
    configuration: const NexusGlassConfiguration(
      tint: Color(0xD9111216),
      borderOpacity: 0.08,
      shadowOpacity: 0.34,
      blurSigma: 24,
    ),
    child: child,
  );
}

class NexusGlassScrollEdge extends StatelessWidget {
  const NexusGlassScrollEdge({super.key, required this.edge, this.extent = 56});

  final Alignment edge;
  final double extent;

  @override
  Widget build(BuildContext context) {
    final isTop = edge.y < 0;
    final environment = NexusGlassEnvironment.of(context);
    final edgeColor = Theme.of(context).brightness == Brightness.dark
        ? Colors.black
        : Colors.white;
    if (environment.reduceTransparency || environment.lowPowerMode) {
      final opacity = environment.reduceTransparency
          ? (environment.increaseContrast ? 0.94 : 0.86)
          : 0.34;
      return IgnorePointer(
        child: Align(
          alignment: edge,
          child: SizedBox(
            height: extent,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: isTop ? Alignment.topCenter : Alignment.bottomCenter,
                  end: isTop ? Alignment.bottomCenter : Alignment.topCenter,
                  colors: [
                    edgeColor.withValues(alpha: opacity),
                    edgeColor.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return IgnorePointer(
      child: Align(
        alignment: edge,
        child: SizedBox(
          height: extent,
          child: ShaderMask(
            shaderCallback: (bounds) => LinearGradient(
              begin: isTop ? Alignment.topCenter : Alignment.bottomCenter,
              end: isTop ? Alignment.bottomCenter : Alignment.topCenter,
              colors: const [Colors.white, Colors.transparent],
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.18)),
            ),
          ),
        ),
      ),
    );
  }
}

enum NexusGlassActionRole { normal, preferred, destructive, cancel }

@immutable
class NexusGlassAction<T> {
  const NexusGlassAction({
    required this.label,
    required this.value,
    this.role = NexusGlassActionRole.normal,
    this.icon,
  });

  final String label;
  final T value;
  final NexusGlassActionRole role;
  final IconData? icon;
}

class NexusGlassAlert<T> extends StatelessWidget {
  const NexusGlassAlert({
    super.key,
    required this.title,
    required this.message,
    required this.actions,
    this.icon,
  });

  final String title;
  final String message;
  final List<NexusGlassAction<T>> actions;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 330),
      child: NexusGlassSurface(
        borderRadius: const BorderRadius.all(
          Radius.circular(NexusGlassTokens.panelRadius),
        ),
        configuration: const NexusGlassConfiguration(
          tint: Color(0xC41C1C1E),
          borderOpacity: 0.10,
          shadowOpacity: 0.36,
          blurSigma: 28,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
              child: Column(
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 28),
                    const SizedBox(height: 10),
                  ],
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.3,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            for (final action in actions) ...[
              Divider(
                height: 1,
                color: Theme.of(context).dividerColor.withValues(alpha: 0.38),
              ),
              _NexusGlassActionRow<T>(action: action),
            ],
          ],
        ),
      ),
    );
  }
}

class _NexusGlassActionRow<T> extends StatefulWidget {
  const _NexusGlassActionRow({required this.action});

  final NexusGlassAction<T> action;

  @override
  State<_NexusGlassActionRow<T>> createState() =>
      _NexusGlassActionRowState<T>();
}

class _NexusGlassActionRowState<T> extends State<_NexusGlassActionRow<T>> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final role = widget.action.role;
    final color = role == NexusGlassActionRole.destructive
        ? NexusGlassTokens.destructive
        : role == NexusGlassActionRole.preferred
        ? NexusGlassTokens.accent
        : Theme.of(context).colorScheme.onSurface;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap: () {
        HapticFeedback.lightImpact();
        Navigator.of(context).pop(widget.action.value);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        color: _pressed ? color.withValues(alpha: 0.11) : Colors.transparent,
        constraints: const BoxConstraints(minHeight: 49),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.action.icon != null) ...[
              Icon(widget.action.icon, size: 18, color: color),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                widget.action.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: color,
                  fontSize: 15,
                  fontWeight: role == NexusGlassActionRole.preferred
                      ? FontWeight.w700
                      : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<T?> showNexusGlassAlert<T>({
  required BuildContext context,
  required String title,
  required String message,
  required List<NexusGlassAction<T>> actions,
  IconData? icon,
  bool barrierDismissible = true,
}) {
  final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    transitionDuration: Duration(milliseconds: reduceMotion ? 180 : 260),
    pageBuilder: (context, _, _) => SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: NexusGlassAlert<T>(
                title: title,
                message: message,
                actions: actions,
                icon: icon,
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curve = CurvedAnimation(
        parent: animation,
        curve: reduceMotion ? Curves.easeOutCubic : Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(
            begin: reduceMotion ? 0.98 : 0.92,
            end: 1,
          ).animate(curve),
          child: child,
        ),
      );
    },
  );
}

@immutable
class NexusGlassContextAction<T> {
  const NexusGlassContextAction({
    required this.label,
    required this.value,
    required this.icon,
    this.destructive = false,
    this.enabled = true,
  });

  final String label;
  final T value;
  final IconData icon;
  final bool destructive;
  final bool enabled;
}

class NexusGlassContextMenu<T> extends StatelessWidget {
  const NexusGlassContextMenu({
    super.key,
    required this.actions,
    required this.onSelected,
    this.maxHeight = 390,
  });

  final List<NexusGlassContextAction<T>> actions;
  final ValueChanged<T> onSelected;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 260, maxHeight: maxHeight),
      child: NexusGlassSurface(
        borderRadius: const BorderRadius.all(
          Radius.circular(NexusGlassTokens.controlRadius),
        ),
        configuration: const NexusGlassConfiguration(
          tint: Color(0xD21C1C1E),
          borderOpacity: 0.10,
          shadowOpacity: 0.36,
          blurSigma: 26,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var index = 0; index < actions.length; index++) ...[
                _NexusContextActionRow<T>(
                  action: actions[index],
                  onSelected: onSelected,
                ),
                if (index != actions.length - 1)
                  Divider(
                    height: 1,
                    indent: 46,
                    color: Theme.of(
                      context,
                    ).dividerColor.withValues(alpha: 0.35),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

@immutable
class NexusContextMenuPlacement {
  const NexusContextMenuPlacement({
    required this.offset,
    required this.opensAbove,
  });

  final Offset offset;
  final bool opensAbove;

  static NexusContextMenuPlacement calculate({
    required Rect anchor,
    required Size menuSize,
    required Size viewport,
    EdgeInsets safeArea = EdgeInsets.zero,
    double gap = 8,
    double margin = 10,
  }) {
    final minX = safeArea.left + margin;
    final maxX = viewport.width - safeArea.right - margin - menuSize.width;
    final safeMaxX = maxX < minX ? minX : maxX;
    final x = (anchor.right - menuSize.width).clamp(minX, safeMaxX).toDouble();
    final spaceBelow =
        viewport.height - safeArea.bottom - margin - anchor.bottom - gap;
    final spaceAbove = anchor.top - safeArea.top - margin - gap;
    final opensAbove = spaceBelow < menuSize.height && spaceAbove > spaceBelow;
    final rawY = opensAbove
        ? anchor.top - gap - menuSize.height
        : anchor.bottom + gap;
    final minY = safeArea.top + margin;
    final maxY = viewport.height - safeArea.bottom - margin - menuSize.height;
    final safeMaxY = maxY < minY ? minY : maxY;
    return NexusContextMenuPlacement(
      offset: Offset(x, rawY.clamp(minY, safeMaxY).toDouble()),
      opensAbove: opensAbove,
    );
  }
}

Future<T?> showNexusGlassContextMenu<T>({
  required BuildContext context,
  required Rect anchor,
  required List<NexusGlassContextAction<T>> actions,
  Size menuSize = const Size(250, 340),
  double barrierOpacity = 0.28,
}) {
  final media = MediaQuery.of(context);
  final availableWidth = media.size.width - media.padding.horizontal - (2 * 10);
  final availableHeight = media.size.height - media.padding.vertical - (2 * 10);
  final safeMenuSize = Size(
    availableWidth <= 1
        ? 1
        : menuSize.width.clamp(1.0, availableWidth).toDouble(),
    availableHeight <= 1
        ? 1
        : menuSize.height.clamp(1.0, availableHeight).toDouble(),
  );
  final placement = NexusContextMenuPlacement.calculate(
    anchor: anchor,
    menuSize: safeMenuSize,
    viewport: media.size,
    safeArea: media.padding,
  );
  final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: barrierOpacity),
    transitionDuration: Duration(milliseconds: reduceMotion ? 170 : 230),
    pageBuilder: (context, _, _) => Stack(
      children: [
        Positioned(
          left: placement.offset.dx,
          top: placement.offset.dy,
          width: safeMenuSize.width,
          child: Material(
            color: Colors.transparent,
            child: NexusGlassContextMenu<T>(
              actions: actions,
              maxHeight: safeMenuSize.height,
              onSelected: (value) => Navigator.of(context).pop(value),
            ),
          ),
        ),
      ],
    ),
    transitionBuilder: (context, animation, _, child) {
      final curve = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          alignment: placement.opensAbove
              ? Alignment.bottomRight
              : Alignment.topRight,
          scale: Tween<double>(
            begin: reduceMotion ? 0.98 : 0.94,
            end: 1,
          ).animate(curve),
          child: child,
        ),
      );
    },
  );
}

class _NexusContextActionRow<T> extends StatelessWidget {
  const _NexusContextActionRow({
    required this.action,
    required this.onSelected,
  });

  final NexusGlassContextAction<T> action;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final color = action.destructive
        ? NexusGlassTokens.destructive
        : Theme.of(context).colorScheme.onSurface;
    return Semantics(
      button: true,
      enabled: action.enabled,
      child: InkWell(
        onTap: action.enabled
            ? () {
                HapticFeedback.selectionClick();
                onSelected(action.value);
              }
            : null,
        child: Opacity(
          opacity: action.enabled ? 1 : 0.42,
          child: SizedBox(
            height: 47,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Icon(action.icon, size: 19, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      action.label,
                      style: TextStyle(
                        color: color,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Search button -> field morph used by toolbars. The keyboard focus is
/// requested after the first shape phase to avoid fighting route animation.
class NexusGlassSearchExperience extends StatefulWidget {
  const NexusGlassSearchExperience({
    super.key,
    required this.controller,
    required this.hintText,
    this.onChanged,
    this.onOpenChanged,
    this.initiallyOpen = false,
    this.closedTooltip = 'Search',
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<bool>? onOpenChanged;
  final bool initiallyOpen;
  final String closedTooltip;

  @override
  State<NexusGlassSearchExperience> createState() =>
      _NexusGlassSearchExperienceState();
}

class _NexusGlassSearchExperienceState
    extends State<NexusGlassSearchExperience> {
  late bool _open = widget.initiallyOpen;
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _setOpen(bool value) {
    if (_open == value) return;
    setState(() => _open = value);
    widget.onOpenChanged?.call(value);
    if (value) {
      Future<void>.delayed(const Duration(milliseconds: 150), () {
        if (mounted && _open) _focusNode.requestFocus();
      });
    } else {
      _focusNode.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final environment = NexusGlassEnvironment.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 320.0;
        return AnimatedContainer(
          duration: Duration(milliseconds: environment.reduceMotion ? 0 : 300),
          curve: Curves.easeOutCubic,
          width: _open ? maxWidth : 44,
          height: 46,
          child: AnimatedSwitcher(
            duration: Duration(
              milliseconds: environment.reduceMotion ? 180 : 160,
            ),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _open
                ? NexusGlassSearchField(
                    key: const ValueKey('nexus-search-open'),
                    controller: widget.controller,
                    focusNode: _focusNode,
                    hintText: widget.hintText,
                    onChanged: widget.onChanged,
                    onClose: () => _setOpen(false),
                  )
                : NexusGlassIconButton(
                    key: const ValueKey('nexus-search-closed'),
                    icon: CupertinoIcons.search,
                    onPressed: () => _setOpen(true),
                    tooltip: widget.closedTooltip,
                    size: 44,
                  ),
          ),
        );
      },
    );
  }
}
