import 'package:flutter/material.dart';

const emptyStateContentKey = ValueKey<String>('empty-state-content');
const emptyStateIconTileKey = ValueKey<String>('empty-state-icon-tile');
const emptyStateTitleKey = ValueKey<String>('empty-state-title');
const emptyStateSubtitleKey = ValueKey<String>('empty-state-subtitle');

/// Shared visual metrics for tab-level empty states.
///
/// Keeping the geometry in one place prevents individual tabs from drifting
/// vertically or using slightly different icon/title proportions.
abstract final class EmptyStateGeometry {
  static const double iconTileSize = 80;
  static const double iconSize = 38;
  static const double iconRadius = 24;
  static const double iconToTitle = 20;
  static const double titleToSubtitle = 8;
  static const double horizontalPadding = 32;
  static const double regularBottomPadding = 24;
  static const double compactVerticalPadding = 12;
  static const double regularTopScreenFraction = 0.23;
  static const double minimumRegularTopPadding = 120;
  static const double maximumRegularTopPadding = 200;
}

/// Унифицированная заставка пустого экрана — квадратная плашка-градиент с
/// иконкой, заголовком и подсказкой. Используется в чатах, контактах,
/// группах, звонках — единый стиль.
class EmptyStatePlaceholder extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Color> gradient;

  const EmptyStatePlaceholder({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.gradient = const [Color(0xFF1E88E5), Color(0xFF7B1FA2)],
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final boundedHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : 0.0;
        final compact = boundedHeight > 0 && boundedHeight < 360;
        // Anchor every tab to the same fraction of the physical screen rather
        // than centring inside its body. Calls, Contacts and Groups have
        // different AppBar/bottom-tab heights; body-relative centring made the
        // same empty state visibly jump when switching tabs.
        final regularTopPadding =
            (MediaQuery.sizeOf(context).height *
                    EmptyStateGeometry.regularTopScreenFraction)
                .clamp(
                  EmptyStateGeometry.minimumRegularTopPadding,
                  EmptyStateGeometry.maximumRegularTopPadding,
                )
                .toDouble();
        final topPadding = compact
            ? EmptyStateGeometry.compactVerticalPadding
            : regularTopPadding;
        final bottomPadding = compact
            ? EmptyStateGeometry.compactVerticalPadding
            : EmptyStateGeometry.regularBottomPadding;
        final minimumContentHeight = boundedHeight == 0
            ? 0.0
            : (boundedHeight - topPadding - bottomPadding)
                  .clamp(0.0, double.infinity)
                  .toDouble();
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            EmptyStateGeometry.horizontalPadding,
            topPadding,
            EmptyStateGeometry.horizontalPadding,
            bottomPadding,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minimumContentHeight),
            child: Align(
              alignment: Alignment.topCenter,
              child: Column(
                key: emptyStateContentKey,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: emptyStateIconTileKey,
                    width: EmptyStateGeometry.iconTileSize,
                    height: EmptyStateGeometry.iconTileSize,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: gradient,
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(
                        EmptyStateGeometry.iconRadius,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: gradient.last.withValues(alpha: 0.35),
                          blurRadius: 20,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Icon(
                      icon,
                      color: Colors.white,
                      size: EmptyStateGeometry.iconSize,
                    ),
                  ),
                  const SizedBox(height: EmptyStateGeometry.iconToTitle),
                  Text(
                    title,
                    key: emptyStateTitleKey,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF1A1A2E),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: EmptyStateGeometry.titleToSubtitle),
                  Text(
                    subtitle,
                    key: emptyStateSubtitleKey,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: isDark ? Colors.white54 : Colors.black45,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
