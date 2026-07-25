import 'package:flutter/material.dart';

import '../../models/story.dart';
import '../../models/user.dart';
import '../avatar.dart';

class StoryStatusTray extends StatelessWidget {
  final User? currentUser;
  final List<StoryGroup> groups;
  final bool loading;
  final bool dense;
  final VoidCallback onCreateStory;
  final ValueChanged<StoryGroup> onOpenStory;

  const StoryStatusTray({
    super.key,
    required this.currentUser,
    required this.groups,
    required this.loading,
    required this.dense,
    required this.onCreateStory,
    required this.onOpenStory,
  });

  @override
  Widget build(BuildContext context) {
    final currentUserId = currentUser?.id ?? '';
    StoryGroup? ownGroup;
    final peerGroups = <StoryGroup>[];
    for (final group in groups) {
      if (!group.isChannel &&
          group.user.id == currentUserId &&
          currentUserId.isNotEmpty) {
        ownGroup = group;
      } else {
        peerGroups.add(group);
      }
    }

    if (!loading && ownGroup == null && peerGroups.isEmpty) {
      return _StoryCreateHint(
        currentUser: currentUser,
        dense: dense,
        onTap: onCreateStory,
      );
    }

    final tileSize = dense ? 70.0 : 78.0;
    return SizedBox(
      height: dense ? 98 : 108,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(dense ? 12 : 16, 8, dense ? 12 : 16, 10),
        itemCount: 1 + peerGroups.length + (loading ? 1 : 0),
        separatorBuilder: (context, index) => SizedBox(width: dense ? 8 : 10),
        itemBuilder: (context, index) {
          if (index == 0) {
            return _StoryTile(
              width: tileSize,
              user: currentUser,
              label: 'Мой статус',
              hasUnviewed: ownGroup?.hasUnviewed ?? false,
              hasStory: ownGroup != null,
              showCreateBadge: true,
              onTap: ownGroup != null
                  ? () => onOpenStory(ownGroup!)
                  : onCreateStory,
              onCreateTap: onCreateStory,
            );
          }
          if (loading && index == 1 + peerGroups.length) {
            return _StoryLoadingTile(width: tileSize);
          }
          final group = peerGroups[index - 1];
          return _StoryTile(
            width: tileSize,
            user: group.user,
            avatarUrl: group.displayAvatarUrl,
            label: group.displayTitle,
            hasUnviewed: group.hasUnviewed,
            hasStory: true,
            showCreateBadge: false,
            onTap: () => onOpenStory(group),
          );
        },
      ),
    );
  }
}

class _StoryCreateHint extends StatelessWidget {
  final User? currentUser;
  final bool dense;
  final VoidCallback onTap;

  const _StoryCreateHint({
    required this.currentUser,
    required this.dense,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.fromLTRB(dense ? 12 : 16, 8, dense ? 12 : 16, 10),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Material(
          color: isDark ? const Color(0xFF121A24) : const Color(0xFFF2F7FC),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: dense ? 12 : 14,
                vertical: dense ? 10 : 12,
              ),
              child: Row(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Avatar(
                        url: currentUser?.avatarUrl,
                        name: _displayName(currentUser),
                        radius: dense ? 21 : 23,
                      ),
                      const Positioned(
                        right: -2,
                        bottom: -2,
                        child: _CreateBadge(size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Мой статус',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: dense ? 13 : 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Добавьте фото, видео или текст',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: dense ? 11 : 12,
                            color: isDark ? Colors.white54 : Colors.black54,
                            fontWeight: FontWeight.w600,
                          ),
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
    );
  }
}

class _StoryTile extends StatelessWidget {
  final double width;
  final User? user;
  final String? avatarUrl;
  final String label;
  final bool hasUnviewed;
  final bool hasStory;
  final bool showCreateBadge;
  final VoidCallback onTap;
  final VoidCallback? onCreateTap;

  const _StoryTile({
    required this.width,
    required this.user,
    this.avatarUrl,
    required this.label,
    required this.hasUnviewed,
    required this.hasStory,
    required this.showCreateBadge,
    required this.onTap,
    this.onCreateTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = hasStory
        ? (hasUnviewed ? const Color(0xFF2296F3) : Colors.white30)
        : Colors.white24;
    return SizedBox(
      width: width,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: hasStory
                            ? LinearGradient(
                                colors: hasUnviewed
                                    ? const [
                                        Color(0xFF27A9FF),
                                        Color(0xFF0F6FD8),
                                      ]
                                    : const [
                                        Color(0xFF6A7787),
                                        Color(0xFF3C4755),
                                      ],
                              )
                            : null,
                        border: hasStory
                            ? null
                            : Border.all(color: color, width: 1.4),
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: Theme.of(context).scaffoldBackgroundColor,
                          shape: BoxShape.circle,
                        ),
                        child: Avatar(
                          url: avatarUrl ?? user?.avatarUrl,
                          name: label,
                          radius: width < 74 ? 22 : 25,
                        ),
                      ),
                    ),
                    if (showCreateBadge)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: GestureDetector(
                          onTap: onCreateTap,
                          child: const _CreateBadge(size: 20),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: width < 74 ? 11 : 12,
                    fontWeight: FontWeight.w700,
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

class _StoryLoadingTile extends StatelessWidget {
  final double width;

  const _StoryLoadingTile({required this.width});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: width < 74 ? 50 : 56,
            height: width < 74 ? 50 : 56,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white10
                  : Colors.black.withValues(alpha: 0.06),
              shape: BoxShape.circle,
            ),
            child: const Padding(
              padding: EdgeInsets.all(14),
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: width - 12,
            height: 10,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white10
                  : Colors.black.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateBadge extends StatelessWidget {
  final double size;

  const _CreateBadge({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF2296F3),
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).scaffoldBackgroundColor,
          width: 2,
        ),
      ),
      child: Icon(Icons.add_rounded, size: size - 8, color: Colors.white),
    );
  }
}

String _displayName(User? user) {
  if (user == null) return 'Вы';
  final displayName = user.displayName.trim();
  if (displayName.isNotEmpty) return displayName;
  final username = user.username.trim();
  if (username.isNotEmpty) return username;
  return 'Пользователь';
}
