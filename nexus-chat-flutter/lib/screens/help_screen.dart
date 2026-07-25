import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/locale_utils.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/settings_material.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  static const _supportEmail = 'nexuschatcorp@gmail.com';

  Future<void> _contactSupport(BuildContext context) async {
    final uri = Uri(
      scheme: 'mailto',
      path: _supportEmail,
      queryParameters: {'subject': 'Nexus Chat support'},
    );
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (opened || !context.mounted) return;
    await Clipboard.setData(const ClipboardData(text: _supportEmail));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(context, 'Email поддержки скопирован', 'Support email copied'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF050506)
          : const Color(0xFFF2F3F7),
      appBar: SettingsPageAppBar(title: tr(context, 'Помощь', 'Help')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _HelpHeader(isDark: isDark),
          const SizedBox(height: 16),
          _HelpSection(
            icon: Icons.system_update_alt_rounded,
            title: tr(context, 'Обновление приложения', 'App update'),
            body: tr(
              context,
              'Откройте Настройки -> Обновление приложения. Если версия обязательная, Nexus покажет окно обновления при входе.',
              'Open Settings -> App update. If a version is required, Nexus will show the update dialog on sign-in.',
            ),
          ),
          _HelpSection(
            icon: Icons.notifications_active_rounded,
            title: tr(
              context,
              'Уведомления и звонки',
              'Notifications and calls',
            ),
            body: tr(
              context,
              'Проверьте разрешения уведомлений, микрофона и камеры в настройках телефона. Для звонков держите интернет включённым и не отключайте уведомления категории звонков.',
              'Check notification, microphone and camera permissions in phone settings. For calls, keep internet enabled and do not mute the calls notification category.',
            ),
          ),
          _HelpSection(
            icon: Icons.lock_rounded,
            title: tr(context, 'Безопасность', 'Security'),
            body: tr(
              context,
              'PIN-блокировка защищает локальный вход в приложение. Активные устройства можно проверить и завершить в настройках.',
              'PIN lock protects local app access. Active devices can be reviewed and terminated from settings.',
            ),
          ),
          _HelpSection(
            icon: Icons.wifi_off_rounded,
            title: tr(context, 'Нет соединения', 'No connection'),
            body: tr(
              context,
              'Сообщения сохраняются в очереди и отправятся автоматически после восстановления сети. Если домен недоступен, проверьте VPN, DNS и доступ к app.nexus-corp.ru.',
              'Messages stay queued and are sent automatically after the connection returns. If the domain is unavailable, check VPN, DNS and access to app.nexus-corp.ru.',
            ),
          ),
          const SizedBox(height: 8),
          NativeLiquidGlassIconButton(
            symbol: 'envelope',
            fallbackIcon: CupertinoIcons.mail,
            tooltip: tr(context, 'Написать в поддержку', 'Contact support'),
            label: tr(context, 'Написать в поддержку', 'Contact support'),
            onPressed: () => _contactSupport(context),
            size: 48,
            width: double.infinity,
            prominent: true,
            tintColor: const Color(0xFF0A84FF),
          ),
        ],
      ),
    );
  }
}

class _HelpHeader extends StatelessWidget {
  const _HelpHeader({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return DeepSettingsMaterial(
      borderRadius: BorderRadius.circular(22),
      padding: const EdgeInsets.all(15),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFF2294E6).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.help_outline_rounded,
              color: Color(0xFF2294E6),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nexus Chat',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tr(
                    context,
                    'Быстрая помощь по частым вопросам',
                    'Quick help for common questions',
                  ),
                  style: TextStyle(
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HelpSection extends StatelessWidget {
  const _HelpSection({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final color = switch (icon) {
      Icons.notifications_active_rounded => Colors.orange,
      Icons.lock_rounded => Colors.indigoAccent,
      Icons.wifi_off_rounded => Colors.redAccent,
      _ => const Color(0xFF0A84FF),
    };
    return DeepSettingsMaterial(
      margin: const EdgeInsets.only(bottom: 10),
      borderRadius: BorderRadius.circular(20),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
        minVerticalPadding: 0,
        leading: SettingsIconBadge(icon: icon, color: color),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(body),
        ),
      ),
    );
  }
}
