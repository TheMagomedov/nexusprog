import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:iconsax/iconsax.dart';

import '../providers/theme_provider.dart';
import '../services/auth_service.dart';
import '../widgets/avatar.dart';
import '../widgets/lazy_indexed_stack.dart';
import 'calls_screen.dart';
import 'chats_screen.dart';
import 'contacts_screen.dart';
import 'groups_screen.dart';
import 'settings_screen.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _unreadCount = 0;
  bool _isDockCrystalActive = false;
  double? _dockCrystalX;
  MethodChannel? _nativeLiquidTabBarChannel;
  late final List<WidgetBuilder> _pageBuilders;

  void updateUnreadCount(int newCount) {
    if (!mounted) return;
    setState(() => _unreadCount = newCount);
    unawaited(_syncNativeLiquidTabBar(unreadCount: newCount));
  }

  @override
  void initState() {
    super.initState();
    _pageBuilders = <WidgetBuilder>[
      (_) => const CallsScreen(),
      (_) => ChatsScreen(onUnreadCountChanged: updateUnreadCount),
      (_) => const ContactsScreen(),
      (_) => const GroupsScreen(),
      (_) => const SettingsScreen(),
    ];
  }

  @override
  void dispose() {
    _nativeLiquidTabBarChannel?.setMethodCallHandler(null);
    _nativeLiquidTabBarChannel = null;
    super.dispose();
  }

  void _selectTab(ThemeProvider themeProvider, int index) {
    _hideDockCrystal();
    _setTabIndex(themeProvider, index);
  }

  void _setTabIndex(ThemeProvider themeProvider, int index) {
    themeProvider.setTabIndex(index);
    unawaited(_syncNativeLiquidTabBar(selectedIndex: index));
  }

  bool get _usesNativeLiquidTabBar {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  }

  void _onNativeLiquidTabBarCreated(int viewId) {
    final channel = MethodChannel('nexus/liquid_tab_bar/$viewId');
    _nativeLiquidTabBarChannel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method != 'tabSelected' || !mounted) return;
      final arguments = call.arguments;
      if (arguments is! Map) return;
      final index = (arguments['index'] as num?)?.toInt();
      if (index == null || index < 0 || index > 4) return;
      _setTabIndex(context.read<ThemeProvider>(), index);
    });

    final user = context.read<AuthService>().currentUser;
    unawaited(
      _syncNativeLiquidTabBar(
        selectedIndex: context.read<ThemeProvider>().currentTabIndex,
        unreadCount: _unreadCount,
        avatarUrl: user?.avatarUrl ?? '',
      ),
    );
  }

  Future<void> _syncNativeLiquidTabBar({
    int? selectedIndex,
    int? unreadCount,
    String? avatarUrl,
  }) async {
    final channel = _nativeLiquidTabBarChannel;
    if (channel == null) return;

    final arguments = <String, Object>{};
    if (selectedIndex != null) arguments['selectedIndex'] = selectedIndex;
    if (unreadCount != null) arguments['unreadCount'] = unreadCount;
    if (avatarUrl != null) arguments['avatarUrl'] = avatarUrl;
    if (arguments.isEmpty) return;

    try {
      await channel.invokeMethod<void>('update', arguments);
    } on PlatformException {
      // The platform view can disappear while the route is being popped.
    } on MissingPluginException {
      // Keep the Flutter fallback usable on builds without the native view.
    }
  }

  void _showDockCrystalAt(
    ThemeProvider themeProvider,
    Offset position,
    double width,
  ) {
    const tabCount = 5;
    final safeWidth = width <= 0 ? 1.0 : width;
    final tabWidth = safeWidth / tabCount;
    final double crystalWidth = math.min(104, math.max(96, tabWidth * 1.40));
    final crystalX = position.dx.clamp(
      crystalWidth / 2,
      safeWidth - crystalWidth / 2,
    );
    final rawIndex = (position.dx / tabWidth).floor();
    final index = rawIndex.clamp(0, tabCount - 1);
    final indexChanged = index != themeProvider.currentTabIndex;

    if (indexChanged) {
      HapticFeedback.selectionClick();
      _setTabIndex(themeProvider, index);
    }

    if (!mounted) return;
    setState(() {
      _isDockCrystalActive = true;
      _dockCrystalX = crystalX;
    });
  }

  void _hideDockCrystal() {
    if (!_isDockCrystalActive && _dockCrystalX == null) return;
    if (!mounted) return;
    setState(() {
      _isDockCrystalActive = false;
      _dockCrystalX = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthService>().currentUser;
    final themeProvider = context.watch<ThemeProvider>();
    final currentIndex = themeProvider.currentTabIndex;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final scaffold = Scaffold(
      extendBody: true,
      body: LazyIndexedStack(index: currentIndex, builders: _pageBuilders),
      bottomNavigationBar: _usesNativeLiquidTabBar
          ? _buildNativeLiquidGlassTabBar(
              currentIndex: currentIndex,
              unreadCount: _unreadCount,
              avatarUrl: user?.avatarUrl ?? '',
            )
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const dockHeight = 70.0;
                    const dockRadius = 36.0;
                    const idleCrystalHeight = 60.0;
                    const expandedCrystalHeight = 82.0;
                    final dockWidth = constraints.maxWidth;
                    final tabWidth = dockWidth / 5;
                    final double idleCrystalWidth = math.max(68, tabWidth - 8);
                    final double expandedCrystalWidth = math.min(
                      104,
                      math.max(96, tabWidth * 1.40),
                    );
                    final crystalWidth = _isDockCrystalActive
                        ? expandedCrystalWidth
                        : idleCrystalWidth;
                    final crystalHeight = _isDockCrystalActive
                        ? expandedCrystalHeight
                        : idleCrystalHeight;
                    final crystalX =
                        _dockCrystalX ??
                        dockWidth / (2 * 5) * (2 * currentIndex + 1);

                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPressStart: (details) {
                        HapticFeedback.lightImpact();
                        _showDockCrystalAt(
                          themeProvider,
                          details.localPosition,
                          dockWidth,
                        );
                      },
                      onLongPressMoveUpdate: (details) {
                        _showDockCrystalAt(
                          themeProvider,
                          details.localPosition,
                          dockWidth,
                        );
                      },
                      onLongPressEnd: (_) => _hideDockCrystal(),
                      onLongPressCancel: _hideDockCrystal,
                      child: SizedBox(
                        height: 84,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: dockHeight,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                    dockRadius,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: isDark ? 0.30 : 0.11,
                                      ),
                                      blurRadius: 30,
                                      spreadRadius: -10,
                                      offset: const Offset(0, 13),
                                    ),
                                    BoxShadow(
                                      color: Colors.white.withValues(
                                        alpha: isDark ? 0.055 : 0.28,
                                      ),
                                      blurRadius: 14,
                                      spreadRadius: -9,
                                      offset: const Offset(-2, -5),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    dockRadius,
                                  ),
                                  child: BackdropFilter(
                                    filter: ImageFilter.blur(
                                      sigmaX: 30,
                                      sigmaY: 30,
                                    ),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: _tabBarMaterialColor(isDark),
                                        borderRadius: BorderRadius.circular(
                                          dockRadius,
                                        ),
                                        border: Border.all(
                                          color: _tabBarBorderColor(isDark),
                                          width: 0.7,
                                        ),
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: _tabBarGlassGradient(isDark),
                                          stops: const [0, 0.42, 1],
                                        ),
                                      ),
                                      child: Stack(
                                        children: [
                                          Align(
                                            alignment: Alignment.topCenter,
                                            child: Container(
                                              height: 0.8,
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 24,
                                                  ),
                                              decoration: BoxDecoration(
                                                gradient: LinearGradient(
                                                  colors: [
                                                    Colors.white.withValues(
                                                      alpha: 0,
                                                    ),
                                                    Colors.white.withValues(
                                                      alpha: isDark
                                                          ? 0.34
                                                          : 0.82,
                                                    ),
                                                    Colors.white.withValues(
                                                      alpha: 0,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                          Align(
                                            alignment: Alignment.bottomCenter,
                                            child: FractionallySizedBox(
                                              widthFactor: 0.74,
                                              child: Container(
                                                height: 11,
                                                decoration: BoxDecoration(
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        999,
                                                      ),
                                                  gradient: LinearGradient(
                                                    colors: [
                                                      Colors.transparent,
                                                      const Color(
                                                        0xFF4CB8FF,
                                                      ).withValues(
                                                        alpha: isDark
                                                            ? 0.055
                                                            : 0.035,
                                                      ),
                                                      const Color(
                                                        0xFF9A7BFF,
                                                      ).withValues(
                                                        alpha: isDark
                                                            ? 0.045
                                                            : 0.025,
                                                      ),
                                                      Colors.transparent,
                                                    ],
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
                            AnimatedPositioned(
                              duration: _isDockCrystalActive
                                  ? const Duration(milliseconds: 120)
                                  : const Duration(milliseconds: 280),
                              curve: _isDockCrystalActive
                                  ? Curves.easeOutCubic
                                  : Curves.easeOutBack,
                              left: crystalX - crystalWidth / 2,
                              bottom: _isDockCrystalActive ? -4 : 8,
                              width: crystalWidth,
                              height: crystalHeight,
                              child: _buildDockCrystal(
                                isPressed: _isDockCrystalActive,
                                isDark: isDark,
                                width: crystalWidth,
                                height: crystalHeight,
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 3,
                              height: dockHeight,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: _buildNavItem(
                                      icon: Iconsax.call,
                                      activeIcon: Iconsax.call5,
                                      label: 'Звонки',
                                      index: 0,
                                      currentIndex: currentIndex,
                                      themeProvider: themeProvider,
                                      isDark: isDark,
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildNavItem(
                                      icon: Iconsax.message,
                                      activeIcon: Iconsax.message5,
                                      label: 'Чаты',
                                      index: 1,
                                      currentIndex: currentIndex,
                                      themeProvider: themeProvider,
                                      isDark: isDark,
                                      badgeCount: _unreadCount,
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildNavItem(
                                      icon: Iconsax.people,
                                      activeIcon: Iconsax.people5,
                                      label: 'Контакты',
                                      index: 2,
                                      currentIndex: currentIndex,
                                      themeProvider: themeProvider,
                                      isDark: isDark,
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildNavItem(
                                      icon: Icons.group_outlined,
                                      activeIcon: Icons.group_rounded,
                                      label: 'Группы',
                                      index: 3,
                                      currentIndex: currentIndex,
                                      themeProvider: themeProvider,
                                      isDark: isDark,
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildProfileItem(
                                      index: 4,
                                      user: user,
                                      currentIndex: currentIndex,
                                      themeProvider: themeProvider,
                                      isDark: isDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
    );
    return scaffold;
  }

  Widget _buildNativeLiquidGlassTabBar({
    required int currentIndex,
    required int unreadCount,
    required String avatarUrl,
  }) {
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 78,
        child: UiKitView(
          viewType: 'nexus/native_glass_effect',
          layoutDirection: TextDirection.ltr,
          creationParams: <String, Object>{
            'mode': 'systemTabBar',
            'selectedIndex': currentIndex,
            'unreadCount': unreadCount,
            'avatarUrl': avatarUrl,
          },
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: _onNativeLiquidTabBarCreated,
        ),
      ),
    );
  }

  Color _tabBarMaterialColor(bool isDark) {
    return isDark
        ? const Color(0xFF080B11).withValues(alpha: 0.28)
        : Colors.white.withValues(alpha: 0.40);
  }

  Color _tabBarBorderColor(bool isDark) {
    return isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.72);
  }

  List<Color> _tabBarGlassGradient(bool isDark) {
    if (isDark) {
      return [
        Colors.white.withValues(alpha: 0.115),
        Colors.white.withValues(alpha: 0.035),
        const Color(0xFF07111D).withValues(alpha: 0.15),
      ];
    }
    return [
      Colors.white.withValues(alpha: 0.62),
      Colors.white.withValues(alpha: 0.22),
      const Color(0xFFD8E8FA).withValues(alpha: 0.20),
    ];
  }

  Color _tabAccentColor(bool isDark) {
    return isDark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);
  }

  Widget _buildNavItem({
    required IconData icon,
    required IconData activeIcon,
    required String label,
    required int index,
    required int currentIndex,
    required ThemeProvider themeProvider,
    required bool isDark,
    int badgeCount = 0,
  }) {
    final isSelected = currentIndex == index;
    final activeColor = _tabAccentColor(isDark);
    final foregroundColor = isSelected
        ? activeColor
        : (isDark ? Colors.white60 : Colors.black45);

    return GlassIconButton(
      onTap: () => _selectTab(themeProvider, index),
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        width: double.infinity,
        height: double.infinity,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minWidth: 54, maxWidth: 66),
            padding: EdgeInsets.symmetric(
              horizontal: isSelected ? 8 : 6,
              vertical: isSelected ? 7 : 8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedScale(
                      scale: isSelected ? 1.08 : 1,
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutBack,
                      child: Icon(
                        isSelected ? activeIcon : icon,
                        size: 24,
                        color: foregroundColor,
                      ),
                    ),
                    if (badgeCount > 0)
                      Positioned(
                        top: -5,
                        right: -7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.red,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isDark ? Colors.black : Colors.white,
                              width: 1,
                            ),
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 18,
                            minHeight: 16,
                          ),
                          child: Text(
                            badgeCount > 99 ? '99+' : '$badgeCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: isSelected
                        ? activeColor
                        : (isDark ? Colors.white54 : Colors.black38),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDockCrystal({
    required bool isPressed,
    required bool isDark,
    required double width,
    required double height,
  }) {
    final borderRadius = BorderRadius.circular(height / 2);

    return IgnorePointer(
      child: AnimatedScale(
        scale: isPressed ? 1.015 : 1,
        duration: isPressed
            ? const Duration(milliseconds: 120)
            : const Duration(milliseconds: 240),
        curve: isPressed ? Curves.easeOutCubic : Curves.easeOutBack,
        child: SizedBox(
          width: width,
          height: height,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              boxShadow: isPressed
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.34 : 0.12,
                        ),
                        blurRadius: 26,
                        spreadRadius: -4,
                        offset: const Offset(0, 10),
                      ),
                      BoxShadow(
                        color: Colors.white.withValues(
                          alpha: isDark ? 0.08 : 0.28,
                        ),
                        blurRadius: 12,
                        spreadRadius: -7,
                        offset: const Offset(-3, -4),
                      ),
                    ]
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.20 : 0.08,
                        ),
                        blurRadius: 14,
                        spreadRadius: -6,
                        offset: const Offset(0, 6),
                      ),
                      BoxShadow(
                        color: Colors.white.withValues(
                          alpha: isDark ? 0.035 : 0.20,
                        ),
                        blurRadius: 8,
                        spreadRadius: -6,
                        offset: const Offset(-2, -3),
                      ),
                    ],
            ),
            child: _buildFlutterDockCrystalSurface(
              isPressed: isPressed,
              isDark: isDark,
              borderRadius: borderRadius,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlutterDockCrystalSurface({
    required bool isPressed,
    required bool isDark,
    required BorderRadius borderRadius,
  }) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: isPressed
                ? (isDark
                      ? const Color(0xFF151922).withValues(alpha: 0.40)
                      : Colors.white.withValues(alpha: 0.22))
                : (isDark
                      ? const Color(0xFF4A4B52).withValues(alpha: 0.32)
                      : Colors.white.withValues(alpha: 0.34)),
            borderRadius: borderRadius,
            border: Border.all(
              color: Colors.white.withValues(
                alpha: isPressed
                    ? (isDark ? 0.20 : 0.62)
                    : (isDark ? 0.12 : 0.48),
              ),
              width: isPressed ? 0.8 : 0.65,
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isPressed
                  ? [
                      Colors.white.withValues(alpha: isDark ? 0.11 : 0.34),
                      Colors.white.withValues(alpha: isDark ? 0.025 : 0.12),
                      Colors.black.withValues(alpha: isDark ? 0.15 : 0.025),
                    ]
                  : [
                      Colors.white.withValues(alpha: isDark ? 0.10 : 0.28),
                      Colors.white.withValues(alpha: isDark ? 0.045 : 0.14),
                      Colors.black.withValues(alpha: isDark ? 0.08 : 0.015),
                    ],
              stops: const [0, 0.52, 1],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: isPressed
                    ? CustomPaint(
                        key: const ValueKey('expanded-crystal'),
                        painter: _DockCrystalPainter(isDark: isDark),
                        child: const SizedBox.expand(),
                      )
                    : const SizedBox.expand(key: ValueKey('idle-crystal')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileItem({
    required int index,
    required dynamic user,
    required int currentIndex,
    required ThemeProvider themeProvider,
    required bool isDark,
  }) {
    final isSelected = currentIndex == index;
    final activeColor = _tabAccentColor(isDark);

    return GlassIconButton(
      onTap: () => _selectTab(themeProvider, index),
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        width: double.infinity,
        height: double.infinity,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minWidth: 54, maxWidth: 66),
            padding: EdgeInsets.symmetric(
              horizontal: isSelected ? 8 : 6,
              vertical: isSelected ? 7 : 8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: isSelected ? 1.08 : 1,
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutBack,
                  child:
                      (user != null &&
                          user.avatarUrl != null &&
                          user.avatarUrl!.isNotEmpty)
                      ? Avatar(
                          url: user.avatarUrl,
                          name: user.displayName,
                          radius: 12,
                        )
                      : Icon(
                          isSelected
                              ? Icons.person_rounded
                              : Icons.person_outline_rounded,
                          size: 24,
                          color: isSelected
                              ? activeColor
                              : (isDark ? Colors.white60 : Colors.black45),
                        ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Профиль',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: isSelected
                        ? activeColor
                        : (isDark ? Colors.white54 : Colors.black38),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DockCrystalPainter extends CustomPainter {
  const _DockCrystalPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final insetRect = rect.deflate(0.9);
    final capsule = RRect.fromRectAndRadius(
      insetRect,
      Radius.circular(size.height / 2),
    );

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.34 : 0.72),
          Colors.white.withValues(alpha: isDark ? 0.08 : 0.24),
          Colors.white.withValues(alpha: isDark ? 0.22 : 0.48),
        ],
      ).createShader(rect);
    canvas.drawRRect(capsule, rimPaint);

    final topPath = Path()
      ..moveTo(size.width * 0.12, size.height * 0.36)
      ..cubicTo(
        size.width * 0.22,
        size.height * 0.04,
        size.width * 0.78,
        size.height * 0.04,
        size.width * 0.88,
        size.height * 0.36,
      );
    final topPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.2
      ..color = Colors.white.withValues(alpha: isDark ? 0.40 : 0.68);
    canvas.drawPath(topPath, topPaint);

    final bottomPath = Path()
      ..moveTo(size.width * 0.10, size.height * 0.78)
      ..cubicTo(
        size.width * 0.25,
        size.height * 0.99,
        size.width * 0.75,
        size.height * 0.99,
        size.width * 0.90,
        size.height * 0.78,
      );
    final bottomPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.7
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          Colors.cyanAccent.withValues(alpha: isDark ? 0.42 : 0.30),
          Colors.purpleAccent.withValues(alpha: isDark ? 0.38 : 0.27),
          Colors.orangeAccent.withValues(alpha: isDark ? 0.24 : 0.17),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawPath(bottomPath, bottomPaint);
  }

  @override
  bool shouldRepaint(covariant _DockCrystalPainter oldDelegate) {
    return oldDelegate.isDark != isDark;
  }
}

class GlassIconButton extends StatefulWidget {
  const GlassIconButton({
    super.key,
    required this.child,
    required this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(22)),
    this.duration = const Duration(milliseconds: 520),
  });

  final Widget child;
  final VoidCallback onTap;
  final BorderRadiusGeometry borderRadius;
  final Duration duration;

  @override
  State<GlassIconButton> createState() => _GlassIconButtonState();
}

class _GlassIconButtonState extends State<GlassIconButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Offset? _tapPosition;
  bool _isPressed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
  }

  @override
  void didUpdateWidget(covariant GlassIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _startWave(TapDownDetails details) {
    HapticFeedback.selectionClick();
    setState(() {
      _isPressed = true;
      _tapPosition = details.localPosition;
    });
    _controller.forward(from: 0);
  }

  void _endPress() {
    if (!mounted || !_isPressed) return;
    setState(() => _isPressed = false);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _startWave,
      onTapUp: (_) => _endPress(),
      onTapCancel: _endPress,
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _isPressed ? 0.96 : 1,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOutCubic,
        child: ClipRRect(
          borderRadius: widget.borderRadius,
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) {
                      return CustomPaint(
                        painter: LiquidWavePainter(
                          progress: Curves.easeOutCubic.transform(
                            _controller.value,
                          ),
                          origin: _tapPosition,
                        ),
                      );
                    },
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

class LiquidWavePainter extends CustomPainter {
  const LiquidWavePainter({required this.progress, required this.origin});

  final double progress;
  final Offset? origin;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;

    final position = origin ?? Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width * 0.8;
    final currentRadius = maxRadius * progress;
    final opacity = (1.0 - progress).clamp(0.0, 1.0);

    final paint = Paint()
      ..color = Colors.white.withValues(alpha: opacity * 0.15)
      ..style = PaintingStyle.fill
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0)
      ..blendMode = BlendMode.screen;

    canvas.drawCircle(position, currentRadius, paint);
  }

  @override
  bool shouldRepaint(covariant LiquidWavePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.origin != origin;
  }
}
