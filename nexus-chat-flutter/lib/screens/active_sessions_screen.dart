import 'dart:async';

import 'package:flutter/material.dart';

import '../services/push_service.dart';
import '../services/session_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/native_liquid_glass_controls.dart';
import '../widgets/settings_material.dart';
import 'add_device_screen.dart';

class ActiveSessionsScreen extends StatefulWidget {
  const ActiveSessionsScreen({super.key});

  @override
  State<ActiveSessionsScreen> createState() => _ActiveSessionsScreenState();
}

class _ActiveSessionsScreenState extends State<ActiveSessionsScreen> {
  final SessionService _service = SessionService();
  late Future<List<ActiveSession>> _future;
  bool _revokeOthersBusy = false;
  bool _bindingPush = false;
  final Set<String> _revoking = {};

  @override
  void initState() {
    super.initState();
    _future = _loadSessions();
  }

  Future<void> _reload() async {
    final next = _loadSessions();
    setState(() => _future = next);
    await next;
  }

  Future<List<ActiveSession>> _loadSessions() async {
    await PushService.instance.registerForCurrentUser();
    return _service.getSessions();
  }

  Future<void> _bindPushToken() async {
    if (_bindingPush) return;
    setState(() => _bindingPush = true);
    final result = await PushService.instance
        .registerForCurrentUserWithResult();
    if (!mounted) return;
    setState(() => _bindingPush = false);
    _showSnack(_pushRegistrationMessage(context, result), error: !result.ok);
    unawaited(_reload());
  }

  String _pushRegistrationMessage(
    BuildContext context,
    PushRegistrationResult result,
  ) {
    return switch (result.status) {
      PushRegistrationStatus.registered => tr(
        context,
        'Уведомления включены для этого устройства',
        'Notifications are enabled for this device',
      ),
      PushRegistrationStatus.permissionDenied => tr(
        context,
        'Уведомления заблокированы в настройках устройства',
        'Notifications are blocked in device settings',
      ),
      PushRegistrationStatus.tokenUnavailable => tr(
        context,
        'Сервис уведомлений пока недоступен. Проверьте Google Play Services и интернет',
        'Notification service is unavailable. Check Google Play Services and connection',
      ),
      PushRegistrationStatus.failed => tr(
        context,
        'Не удалось включить уведомления. Проверьте интернет и попробуйте снова',
        'Could not enable notifications. Check your connection and try again',
      ),
    };
  }

  Future<void> _revoke(ActiveSession session) async {
    if (session.current || _revoking.contains(session.id)) return;
    setState(() => _revoking.add(session.id));
    final ok = await _service.revokeSession(session.id);
    if (!mounted) return;
    setState(() => _revoking.remove(session.id));
    _showSnack(
      ok
          ? tr(context, 'Сеанс завершен', 'Session terminated')
          : tr(
              context,
              'Не удалось завершить сеанс',
              'Could not terminate session',
            ),
      error: !ok,
    );
    if (ok) unawaited(_reload());
  }

  Future<void> _revokeOthers() async {
    if (_revokeOthersBusy) return;
    setState(() => _revokeOthersBusy = true);
    final ok = await _service.revokeOtherSessions();
    if (!mounted) return;
    setState(() => _revokeOthersBusy = false);
    _showSnack(
      ok
          ? tr(context, 'Другие сеансы завершены', 'Other sessions terminated')
          : tr(
              context,
              'Не удалось завершить другие сеансы',
              'Could not terminate other sessions',
            ),
      error: !ok,
    );
    if (ok) unawaited(_reload());
  }

  void _showSnack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        backgroundColor: error ? Colors.redAccent : const Color(0xFF1E88E5),
      ),
    );
  }

  String _deviceTitle(ActiveSession session) {
    final raw = session.deviceName.trim();
    final lowerRaw = raw.toLowerCase();
    final deviceType = session.deviceType.trim().toLowerCase();
    final clientLabel = _clientLabel(context, session);
    if (lowerRaw.startsWith('android-')) return 'Android';
    if (lowerRaw.startsWith('ios-')) return 'iPhone';
    if (lowerRaw.startsWith('web-') || deviceType == 'web') {
      return clientLabel == null
          ? tr(context, 'Веб-версия', 'Web')
          : '${tr(context, 'Веб-версия', 'Web')} - $clientLabel';
    }
    if (clientLabel != null &&
        (deviceType == 'android' || deviceType == 'ios')) {
      return clientLabel;
    }
    if (deviceType == 'android') return 'Android';
    if (deviceType == 'ios') return 'iPhone';
    return raw.isEmpty ? tr(context, 'Устройство', 'Device') : raw;
  }

  String? _clientLabel(BuildContext context, ActiveSession session) {
    final ua = session.userAgent.trim();
    final browser = _browserFromUserAgent(ua);
    final os =
        _osFromUserAgent(ua) ?? _platformFromDeviceName(session.deviceName);
    if (browser != null && os != null) {
      return '$browser ${tr(context, 'на', 'on')} $os';
    }
    return browser ?? os;
  }

  String? _platformFromDeviceName(String deviceName) {
    final parts = deviceName.toLowerCase().split('-');
    if (parts.length < 3) return null;
    return switch (parts[1]) {
      'windows' => 'Windows',
      'macos' => 'macOS',
      'linux' => 'Linux',
      'android' => 'Android',
      'ios' => 'iOS',
      'fuchsia' => 'Fuchsia',
      _ => null,
    };
  }

  String? _browserFromUserAgent(String userAgent) {
    final value = userAgent.toLowerCase();
    if (value.isEmpty) return null;
    if (value.contains('edg/') ||
        value.contains('edga/') ||
        value.contains('edgios/')) {
      return 'Edge';
    }
    if (value.contains('opr/') || value.contains('opera')) return 'Opera';
    if (value.contains('firefox/') || value.contains('fxios/')) {
      return 'Firefox';
    }
    if (value.contains('chrome/') ||
        value.contains('crios/') ||
        value.contains('chromium/')) {
      return 'Chrome';
    }
    if (value.contains('safari/')) return 'Safari';
    return null;
  }

  String? _osFromUserAgent(String userAgent) {
    final value = userAgent.toLowerCase();
    if (value.isEmpty) return null;
    if (value.contains('windows nt')) return 'Windows';
    if (value.contains('android')) return 'Android';
    if (value.contains('iphone') || value.contains('ipad')) return 'iOS';
    if (value.contains('mac os x') || value.contains('macintosh')) {
      return 'macOS';
    }
    if (value.contains('linux')) return 'Linux';
    return null;
  }

  String _deviceSubtitle(BuildContext context, ActiveSession session) {
    final parts = <String>[];
    if (session.current) {
      parts.add(tr(context, 'Это устройство', 'This device'));
    }
    final ip = session.ipAddress.trim();
    if (ip.isNotEmpty) {
      parts.add('IP $ip');
    }
    final last = session.lastActiveAt;
    if (last != null) {
      parts.add(
        '${tr(context, 'Активность', 'Active')} ${_formatDate(context, last)}',
      );
    }
    final created = session.createdAt;
    if (created != null) {
      parts.add(
        '${tr(context, 'Вход', 'Signed in')} ${_formatDate(context, created)}',
      );
    }
    parts.add(_notificationStatusText(context, session));
    return parts.join(' • ');
  }

  String _notificationStatusText(BuildContext context, ActiveSession session) {
    switch (session.notificationStatus.trim().toLowerCase()) {
      case 'enabled':
        return tr(
          context,
          session.current ? 'Уведомления включены' : 'Уведомления настроены',
          session.current
              ? 'Notifications enabled'
              : 'Notifications configured',
        );
      case 'browser_not_enabled':
        return tr(
          context,
          session.current
              ? 'Веб-уведомления не включены в браузере'
              : 'Веб-уведомления не включены',
          session.current
              ? 'Web notifications are not enabled in the browser'
              : 'Web notifications are not enabled',
        );
      case 'permission_denied':
      case 'denied':
        return tr(
          context,
          session.current
              ? 'Уведомления заблокированы в настройках устройства'
              : 'Уведомления заблокированы',
          session.current
              ? 'Notifications are blocked in device settings'
              : 'Notifications are blocked',
        );
      case 'token_unavailable':
      case 'unavailable':
        return tr(
          context,
          session.current
              ? 'Сервис уведомлений недоступен на этом устройстве'
              : 'Сервис уведомлений недоступен',
          session.current
              ? 'Notification service is unavailable on this device'
              : 'Notification service is unavailable',
        );
      case 'not_enabled':
      default:
        if (session.current) {
          return tr(
            context,
            'Уведомления не включены. Нажмите на колокольчик, чтобы включить их',
            'Notifications are not enabled. Tap the bell to enable them',
          );
        }
        return tr(
          context,
          'Уведомления не включены для этого устройства',
          'Notifications are not enabled for this device',
        );
    }
  }

  String _formatDate(BuildContext context, DateTime value) {
    final now = DateTime.now();
    final diff = now.difference(value);
    if (diff.inMinutes < 1) return tr(context, 'только что', 'just now');
    if (diff.inHours < 1) {
      return tr(
        context,
        '${diff.inMinutes} мин назад',
        '${diff.inMinutes} min ago',
      );
    }
    if (diff.inDays < 1) {
      return tr(context, '${diff.inHours} ч назад', '${diff.inHours} h ago');
    }
    final d = value.day.toString().padLeft(2, '0');
    final m = value.month.toString().padLeft(2, '0');
    return '$d.$m.${value.year}';
  }

  IconData _deviceIcon(ActiveSession session) {
    final deviceType = session.deviceType.trim().toLowerCase();
    if (deviceType == 'ios') return Icons.phone_iphone_rounded;
    if (deviceType == 'android') return Icons.phone_android_rounded;
    if (deviceType == 'web') return Icons.language_rounded;
    return Icons.devices_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF050506) : const Color(0xFFF2F3F7);
    return Scaffold(
      backgroundColor: bg,
      appBar: SettingsPageAppBar(
        title: tr(context, 'Активные устройства', 'Active devices'),
        backTooltip: tr(context, 'Назад', 'Back'),
      ),
      body: FutureBuilder<List<ActiveSession>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _SessionsErrorState(
              isDark: isDark,
              onRetry: () => unawaited(_reload()),
            );
          }
          final sessions = snapshot.data ?? [];
          return RefreshIndicator(
            onRefresh: _reload,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: NativeLiquidGlassIconButton(
                        symbol: 'qrcode.viewfinder',
                        fallbackIcon: Icons.qr_code_scanner_rounded,
                        tooltip: tr(
                          context,
                          'Добавить устройство',
                          'Add device',
                        ),
                        label: tr(context, 'Добавить устройство', 'Add device'),
                        size: 52,
                        width: double.infinity,
                        prominent: true,
                        tintColor: const Color(0xFF0A84FF),
                        onPressed: () async {
                          final changed = await Navigator.of(context)
                              .push<bool>(
                                MaterialPageRoute(
                                  builder: (_) => const AddDeviceScreen(),
                                ),
                              );
                          if (changed == true) unawaited(_reload());
                        },
                      ),
                    ),
                    if (sessions.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: NativeLiquidGlassIconButton(
                          symbol: 'rectangle.portrait.and.arrow.right',
                          fallbackIcon: Icons.logout_rounded,
                          tooltip: tr(
                            context,
                            'Завершить другие сеансы',
                            'Terminate other sessions',
                          ),
                          label: _revokeOthersBusy
                              ? tr(context, 'Завершаем...', 'Terminating...')
                              : tr(
                                  context,
                                  'Завершить другие сеансы',
                                  'Terminate other sessions',
                                ),
                          size: 50,
                          width: double.infinity,
                          tintColor: Colors.redAccent,
                          onPressed: _revokeOthersBusy ? null : _revokeOthers,
                        ),
                      ),
                    if (sessions.isEmpty)
                      SizedBox(
                        height: MediaQuery.of(context).size.height * 0.55,
                        child: Center(
                          child: Text(
                            tr(
                              context,
                              'Активных устройств нет',
                              'No active devices',
                            ),
                            style: TextStyle(
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                        ),
                      )
                    else
                      for (final session in sessions)
                        _SessionTile(
                          session: session,
                          title: _deviceTitle(session),
                          subtitle: _deviceSubtitle(context, session),
                          icon: _deviceIcon(session),
                          isDark: isDark,
                          busy: _revoking.contains(session.id),
                          bindingPush: _bindingPush,
                          onBindPush: session.current && !session.hasPushToken
                              ? _bindPushToken
                              : null,
                          onRevoke: session.current
                              ? null
                              : () => _revoke(session),
                        ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SessionsErrorState extends StatelessWidget {
  final bool isDark;
  final VoidCallback onRetry;

  const _SessionsErrorState({required this.isDark, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.wifi_off_rounded,
              size: 44,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
            const SizedBox(height: 12),
            Text(
              tr(
                context,
                'Не удалось загрузить устройства',
                'Could not load devices',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              tr(
                context,
                'Проверьте интернет и попробуйте снова',
                'Check your connection and try again',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr(context, 'Повторить', 'Retry')),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  final ActiveSession session;
  final String title;
  final String subtitle;
  final IconData icon;
  final bool isDark;
  final bool busy;
  final bool bindingPush;
  final VoidCallback? onBindPush;
  final VoidCallback? onRevoke;

  const _SessionTile({
    required this.session,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.isDark,
    required this.busy,
    required this.bindingPush,
    required this.onBindPush,
    required this.onRevoke,
  });

  @override
  Widget build(BuildContext context) {
    return DeepSettingsMaterial(
      margin: const EdgeInsets.only(bottom: 10),
      borderRadius: BorderRadius.circular(22),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 10,
        ),
        leading: SettingsIconBadge(
          icon: icon,
          color: session.current
              ? const Color(0xFF0A84FF)
              : const Color(0xFF5E5CE6),
          size: 46,
          iconSize: 23,
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (session.current)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E88E5).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  tr(context, 'сейчас', 'current'),
                  style: const TextStyle(
                    color: Color(0xFF1E88E5),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            subtitle,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
          ),
        ),
        trailing: onBindPush != null
            ? NativeLiquidGlassIconButton(
                symbol: 'bell.badge',
                fallbackIcon: Icons.notifications_active_rounded,
                tooltip: tr(
                  context,
                  'Включить уведомления',
                  'Enable notifications',
                ),
                onPressed: bindingPush ? null : onBindPush,
                size: 44,
                tintColor: const Color(0xFF0A84FF),
              )
            : onRevoke == null
            ? null
            : NativeLiquidGlassIconButton(
                symbol: 'xmark',
                fallbackIcon: Icons.close_rounded,
                tooltip: tr(context, 'Завершить сеанс', 'Terminate session'),
                onPressed: busy ? null : onRevoke,
                size: 44,
                tintColor: Colors.redAccent,
              ),
      ),
    );
  }
}
