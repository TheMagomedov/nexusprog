import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../design_system/nexus_glass.dart';

/// Dense standard material shared by settings, profile and utility pages.
///
/// Apple reserves Liquid Glass for controls and navigation. Grouped settings
/// cards belong to the content layer, so this surface intentionally uses a
/// restrained, highly legible material instead of a bright glass treatment.
class DeepSettingsMaterial extends StatelessWidget {
  const DeepSettingsMaterial({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius = const BorderRadius.all(Radius.circular(22)),
    this.onTap,
    this.onLongPress,
    this.clipBehavior = Clip.antiAlias,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BorderRadius borderRadius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final environment = NexusGlassEnvironment.of(context);
    final reduceTransparency = environment.reduceTransparency;
    final borderAlpha = environment.increaseContrast
        ? (isDark ? 0.18 : 0.14)
        : (isDark ? 0.08 : 0.10);

    Widget material = DecoratedBox(
      decoration: BoxDecoration(
        color: reduceTransparency
            ? (isDark
                  ? NexusGlassTokens.groupedSurface
                  : const Color(0xFFF4F4F7))
            : (isDark ? const Color(0xE61C1C1E) : const Color(0xEDF7F7FA)),
        borderRadius: borderRadius,
        border: Border.all(
          color: (isDark ? Colors.white : Colors.black).withValues(
            alpha: borderAlpha,
          ),
          width: 0.75,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: borderRadius,
          splashColor: theme.colorScheme.primary.withValues(alpha: 0.07),
          highlightColor: (isDark ? Colors.white : Colors.black).withValues(
            alpha: 0.035,
          ),
          child: padding == null
              ? child
              : Padding(padding: padding!, child: child),
        ),
      ),
    );

    if (!reduceTransparency && !environment.lowPowerMode) {
      material = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: material,
      );
    }

    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.07),
            blurRadius: 18,
            spreadRadius: -7,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        clipBehavior: clipBehavior,
        child: material,
      ),
    );
    if (margin == null) return surface;
    return Padding(padding: margin!, child: surface);
  }
}

/// Pure-Flutter glass for dialogs and bottom sheets.
///
/// Keeping transient routes free of platform views avoids racing a UIKit view
/// teardown against the reverse transition of a popup route.
class TransientGlassPanel extends StatelessWidget {
  const TransientGlassPanel({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(30)),
    this.padding,
    this.blur = 28,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final environment = NexusGlassEnvironment.of(context);
    final solid = environment.reduceTransparency;
    Widget panel = DecoratedBox(
      decoration: BoxDecoration(
        color: solid
            ? (isDark
                  ? NexusGlassTokens.groupedSurface
                  : const Color(0xFFF4F4F7))
            : (isDark ? const Color(0xEA1C1D22) : const Color(0xF0F7F7FA)),
        borderRadius: borderRadius,
        border: Border.all(
          color: (isDark ? Colors.white : Colors.black).withValues(
            alpha: environment.increaseContrast ? 0.18 : 0.10,
          ),
          width: 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.12),
            blurRadius: 28,
            spreadRadius: -8,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
    if (!solid && !environment.lowPowerMode) {
      panel = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: panel,
      );
    }
    return ClipRRect(borderRadius: borderRadius, child: panel);
  }
}

class SettingsIconBadge extends StatelessWidget {
  // The public key intentionally identifies the rendered 44 pt surface so
  // geometry/snapshot registries resolve the visual element, not this proxy.
  // ignore: use_key_in_widget_constructors
  const SettingsIconBadge({
    Key? key,
    required this.icon,
    required this.color,
    this.size = 44,
    this.iconSize = 22,
  }) : _rootKey = key;

  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;
  final Key? _rootKey;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      // Geometry and snapshot registries address the rendered badge surface,
      // not this lightweight configuration widget.
      key: _rootKey,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.22 : 0.14),
        borderRadius: BorderRadius.circular(size * 0.31),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.30 : 0.22),
          width: 0.75,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        color: isDark ? Color.lerp(color, Colors.white, 0.26) : color,
        size: iconSize,
      ),
    );
  }
}

/// Shared navigation chrome for profile and settings destinations.
/// The title stays in the content layer while only the back/action controls
/// use Liquid Glass, matching the iOS navigation hierarchy.
class SettingsPageAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const SettingsPageAppBar({
    super.key,
    required this.title,
    this.titleWidget,
    this.showBack = true,
    this.onBack,
    this.backTooltip = 'Back',
    this.actions = const <Widget>[],
    this.centerTitle = true,
    this.titleSpacing,
    this.toolbarHeight = 64,
  });

  final String title;
  final Widget? titleWidget;
  final bool showBack;
  final VoidCallback? onBack;
  final String backTooltip;
  final List<Widget> actions;
  final bool centerTitle;
  final double? titleSpacing;
  final double toolbarHeight;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final foreground = Theme.of(context).brightness == Brightness.dark
        ? NexusGlassTokens.primaryText
        : const Color(0xFF1C1C1E);
    return AppBar(
      toolbarHeight: toolbarHeight,
      automaticallyImplyLeading: false,
      leadingWidth: showBack ? 64 : null,
      leading: showBack
          ? Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 0, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: NexusGlassBackButton(
                  tooltip: backTooltip,
                  onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                ),
              ),
            )
          : null,
      title:
          titleWidget ??
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.25,
              color: foreground,
            ),
          ),
      titleSpacing: titleSpacing,
      centerTitle: centerTitle,
      actions: actions,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: Colors.transparent,
      foregroundColor: foreground,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      flexibleSpace: const NexusGlassScrollEdge(edge: Alignment.topCenter),
    );
  }
}

class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 12, bottom: 10),
    child: Text(
      label.toUpperCase(),
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.05,
        color: Theme.of(context).brightness == Brightness.dark
            ? Colors.white.withValues(alpha: 0.48)
            : Colors.black.withValues(alpha: 0.48),
      ),
    ),
  );
}

class SettingsSectionCard extends StatelessWidget {
  const SettingsSectionCard({
    super.key,
    required this.children,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
  });

  final List<Widget> children;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) => DeepSettingsMaterial(
    borderRadius: borderRadius,
    child: Column(mainAxisSize: MainAxisSize.min, children: children),
  );
}

class SettingsRowDivider extends StatelessWidget {
  const SettingsRowDivider({super.key, this.indent = 74, this.endIndent = 14});

  final double indent;
  final double endIndent;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Divider(
      height: 0,
      thickness: 0.5,
      indent: indent,
      endIndent: endIndent,
      color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.09),
    );
  }
}

class SettingsMenuRow extends StatelessWidget {
  const SettingsMenuRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.titleColor,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.showChevron = true,
    this.semanticLabel,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final Color? titleColor;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 72),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            SettingsIconBadge(icon: icon, color: iconColor),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16.5,
                      height: 1.18,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.12,
                      color:
                          titleColor ??
                          (isDark
                              ? NexusGlassTokens.primaryText
                              : const Color(0xFF1C1C1E)),
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.25,
                        height: 1.26,
                        color: isDark
                            ? NexusGlassTokens.secondaryText
                            : const Color(0xFF6E6E73),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 10),
              trailing!,
            ] else if (showChevron) ...[
              const SizedBox(width: 10),
              Icon(
                CupertinoIcons.chevron_forward,
                size: 17,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          splashColor: iconColor.withValues(alpha: 0.08),
          highlightColor: (isDark ? Colors.white : Colors.black).withValues(
            alpha: 0.035,
          ),
          child: content,
        ),
      ),
    );
  }
}
