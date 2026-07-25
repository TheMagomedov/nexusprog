import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'lifecycle_safe_modal.dart';

Future<bool?> showCallTypePickerSheet({
  required BuildContext context,
  required bool isRussian,
}) {
  HapticFeedback.lightImpact();
  return showLifecycleSafeModalBottomSheet<bool>(
    context: context,
    elevation: 0,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.44),
    showDragHandle: false,
    isScrollControlled: false,
    builder: (sheetContext) => _CallTypePickerSheet(
      isRussian: isRussian,
      onSelected: (video) {
        HapticFeedback.selectionClick();
        Navigator.of(sheetContext).pop(video);
      },
    ),
  );
}

class _CallTypePickerSheet extends StatelessWidget {
  const _CallTypePickerSheet({
    required this.isRussian,
    required this.onSelected,
  });

  final bool isRussian;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? const Color(0xC914171D) : const Color(0xD9F6F7FA);
    final primary = isDark ? Colors.white : const Color(0xFF17181D);
    final secondary = primary.withValues(alpha: isDark ? 0.58 : 0.54);

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(30),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.82),
                width: 0.8,
              ),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: isDark ? 0.11 : 0.48),
                  surface,
                  surface,
                ],
                stops: const [0, 0.24, 1],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 13),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(height: 13),
                  Text(
                    isRussian ? 'Начать звонок' : 'Start a call',
                    style: TextStyle(
                      color: primary,
                      fontSize: 18,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.15,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isRussian ? 'Выберите формат' : 'Choose a format',
                    style: TextStyle(
                      color: secondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 13),
                  _CallTypeOption(
                    icon: CupertinoIcons.phone_fill,
                    title: isRussian ? 'Аудиозвонок' : 'Audio call',
                    subtitle: isRussian
                        ? 'Без включения камеры'
                        : 'Start without the camera',
                    isDark: isDark,
                    primary: primary,
                    secondary: secondary,
                    onTap: () => onSelected(false),
                  ),
                  const SizedBox(height: 7),
                  _CallTypeOption(
                    icon: CupertinoIcons.video_camera_solid,
                    title: isRussian ? 'Видеозвонок' : 'Video call',
                    subtitle: isRussian
                        ? 'Камеру можно выключить позже'
                        : 'You can turn the camera off later',
                    isDark: isDark,
                    primary: primary,
                    secondary: secondary,
                    onTap: () => onSelected(true),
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

class _CallTypeOption extends StatelessWidget {
  const _CallTypeOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isDark,
    required this.primary,
    required this.secondary,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool isDark;
  final Color primary;
  final Color secondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF0A84FF);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          height: 68,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: isDark ? 0.055 : 0.44),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.075 : 0.62),
              width: 0.7,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.20),
                    width: 0.8,
                  ),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: primary,
                        fontSize: 16,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: secondary,
                        fontSize: 12.5,
                        height: 1.15,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                CupertinoIcons.chevron_forward,
                color: secondary.withValues(alpha: 0.70),
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
