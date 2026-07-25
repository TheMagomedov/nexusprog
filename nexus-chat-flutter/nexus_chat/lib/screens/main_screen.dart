import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:iconsax/iconsax.dart';
import '../services/auth_service.dart';
import '../providers/theme_provider.dart';
import 'chats_screen.dart';
import 'contacts_screen.dart';
import 'calls_screen.dart';
import 'groups_screen.dart';
import 'settings_screen.dart';
import 'app_lock_screen.dart';
import '../widgets/avatar.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _unreadCount = 0;

  late final List<Widget> _pages = [
    const CallsScreen(),
    const ChatsScreen(),
    const ContactsScreen(),
    const GroupsScreen(),
    const SettingsScreen(),
  ];

  void updateUnreadCount(int newCount) {
    if (mounted) setState(() => _unreadCount = newCount);
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthService>().currentUser;
    final themeProvider = context.watch<ThemeProvider>();
    final currentIndex = themeProvider.currentTabIndex;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final scaffold = Scaffold(
      body: IndexedStack(index: currentIndex, children: _pages),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(32),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                height: 68,
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.black.withAlpha(190)
                      : Colors.white.withAlpha(230),
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withAlpha(18)
                        : Colors.black.withAlpha(15),
                    width: 0.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(isDark ? 60 : 20),
                      blurRadius: 20,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildNavItem(
                      icon: Iconsax.call,
                      activeIcon: Iconsax.call5,
                      label: 'Звонки',
                      index: 0,
                      currentIndex: currentIndex,
                      themeProvider: themeProvider,
                      isDark: isDark,
                    ),
                    _buildNavItem(
                      icon: Iconsax.message,
                      activeIcon: Iconsax.message5,
                      label: 'Чаты',
                      index: 1,
                      currentIndex: currentIndex,
                      themeProvider: themeProvider,
                      isDark: isDark,
                      badgeCount: _unreadCount,
                    ),
                    _buildNavItem(
                      icon: Iconsax.people,
                      activeIcon: Iconsax.people5,
                      label: 'Контакты',
                      index: 2,
                      currentIndex: currentIndex,
                      themeProvider: themeProvider,
                      isDark: isDark,
                    ),
                    _buildNavItem(
                      icon: Icons.group_outlined,
                      activeIcon: Icons.group_rounded,
                      label: 'Группы',
                      index: 3,
                      currentIndex: currentIndex,
                      themeProvider: themeProvider,
                      isDark: isDark,
                    ),
                    _buildProfileItem(
                      index: 4,
                      user: user,
                      currentIndex: currentIndex,
                      themeProvider: themeProvider,
                      isDark: isDark,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final userId = user?.id ?? '';
    if (userId.isEmpty) return scaffold;
    return AppLockGate(userId: userId, child: scaffold);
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
    const activeColor = Color(0xFF1E88E5);

    return GestureDetector(
      onTap: () => themeProvider.setTabIndex(index),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withAlpha(35) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Icon(
                    isSelected ? activeIcon : icon,
                    key: ValueKey(isSelected),
                    size: 24,
                    color: isSelected
                        ? activeColor
                        : (isDark ? Colors.white60 : Colors.black45),
                  ),
                ),
                if (badgeCount > 0)
                  Positioned(
                    top: -5,
                    right: -7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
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
                        minWidth: 16,
                        minHeight: 14,
                      ),
                      child: Text(
                        badgeCount > 99 ? '99+' : '$badgeCount',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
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
              style: TextStyle(
                fontSize: 10,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w400,
                color: isSelected
                    ? activeColor
                    : (isDark ? Colors.white54 : Colors.black38),
              ),
            ),
          ],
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
    const activeColor = Color(0xFF1E88E5);

    return GestureDetector(
      onTap: () => themeProvider.setTabIndex(index),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withAlpha(35) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
            const SizedBox(height: 3),
            Text(
              'Профиль',
              style: TextStyle(
                fontSize: 10,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w400,
                color: isSelected
                    ? activeColor
                    : (isDark ? Colors.white54 : Colors.black38),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
