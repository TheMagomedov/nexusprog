import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/secure_storage_service.dart';
import '../utils/locale_utils.dart';
import '../widgets/avatar.dart';
import '../widgets/liquid_glass_controls.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/settings_material.dart';
import 'auth_screen.dart';

/// Экран управления сохранёнными аккаунтами:
/// • список (до 3 шт.) с возможностью переключиться на любой;
/// • кнопка «Добавить аккаунт»;
/// • удаление аккаунта длинным нажатием.
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  List<StoredAccount> _accounts = const [];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final auth = context.read<AuthService>();
    final list = await auth.getStoredAccounts();
    if (!mounted) return;
    setState(() {
      _accounts = list;
      _loading = false;
    });
  }

  Future<void> _switch(StoredAccount account) async {
    if (_busy) return;
    final auth = context.read<AuthService>();
    if (auth.currentUser?.id == account.userId) {
      Navigator.pop(context);
      return;
    }
    setState(() => _busy = true);
    final ok = await auth.switchAccount(account.userId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      Navigator.pop(context);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(context, 'Не удалось переключиться', 'Could not switch account'),
          ),
        ),
      );
    }
  }

  Future<void> _addAccount() async {
    final auth = context.read<AuthService>();
    if (!await auth.canAddAccount()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              context,
              'Можно сохранить не более ${SecureStorageService.kMaxAccounts} аккаунтов. Удалите один из существующих.',
              'You can save no more than ${SecureStorageService.kMaxAccounts} accounts. Remove one of the existing accounts.',
            ),
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    // Открываем экран входа поверх — текущий аккаунт остаётся
    // активным, пока юзер не введёт код для нового. После успешного
    // входа AuthService сам сохранит новый и сделает его активным.
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AuthScreen()),
    );
    if (!mounted) return;
    await _load();
  }

  Future<void> _confirmRemove(StoredAccount account) async {
    final auth = context.read<AuthService>();
    final isCurrent = auth.currentUser?.id == account.userId;
    final isRu = isRuLocale(context);
    final name =
        (account.displayName ??
                account.username ??
                (isRu ? 'аккаунт' : 'account'))
            .trim();

    final ok = await showLifecycleSafeDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.52),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: TransientGlassPanel(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SettingsIconBadge(
                icon: CupertinoIcons.person_badge_minus,
                color: Colors.redAccent,
                size: 48,
                iconSize: 24,
              ),
              const SizedBox(height: 14),
              Text(
                isRu
                    ? 'Удалить аккаунт из устройства?'
                    : 'Remove account from this device?',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  height: 1.18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 9),
              Text(
                isCurrent
                    ? (isRu
                          ? 'Это текущий аккаунт. Вы выйдете из него на этом устройстве. Сообщения и аккаунт на сервере останутся.'
                          : 'This is the current account. You will be signed out on this device. Messages and the account on the server will remain.')
                    : (isRu
                          ? 'Аккаунт «$name» будет удалён только с этого устройства. Чтобы войти снова — потребуется код с почты.'
                          : 'Account "$name" will be removed only from this device. To sign in again, you will need an email code.'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(isRu ? 'Отмена' : 'Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: Colors.redAccent,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(isRu ? 'Удалить' : 'Remove'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    if (!mounted) return;

    setState(() => _busy = true);
    await auth.removeStoredAccount(account.userId);
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = context.watch<AuthService>();
    final currentId = auth.currentUser?.id;
    final isRu = isRuLocale(context);

    final canAdd = _accounts.length < SecureStorageService.kMaxAccounts;

    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF050506)
          : const Color(0xFFF2F3F7),
      appBar: SettingsPageAppBar(title: isRu ? 'Аккаунты' : 'Accounts'),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                if (_accounts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      isRu
                          ? 'Нет сохранённых аккаунтов.'
                          : 'No saved accounts.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ),
                ..._accounts.map(
                  (a) => _AccountTile(
                    account: a,
                    isCurrent: a.userId == currentId,
                    isDark: isDark,
                    isRussian: isRu,
                    busy: _busy,
                    onTap: () => _switch(a),
                    onRemove: () => _confirmRemove(a),
                  ),
                ),
                const SizedBox(height: 8),
                _AddAccountTile(
                  enabled: canAdd && !_busy,
                  isDark: isDark,
                  isRussian: isRu,
                  onTap: _addAccount,
                  remaining:
                      SecureStorageService.kMaxAccounts - _accounts.length,
                ),
                const SizedBox(height: 12),
                Text(
                  isRu
                      ? 'Можно сохранить до ${SecureStorageService.kMaxAccounts} аккаунтов и быстро переключаться между ними без повторного ввода кода.'
                      : 'You can save up to ${SecureStorageService.kMaxAccounts} accounts and switch between them without entering a code again.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                ),
              ],
            ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  final StoredAccount account;
  final bool isCurrent;
  final bool isDark;
  final bool isRussian;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _AccountTile({
    required this.account,
    required this.isCurrent,
    required this.isDark,
    required this.isRussian,
    required this.busy,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final title = (account.displayName?.trim().isNotEmpty == true)
        ? account.displayName!.trim()
        : (account.username?.trim().isNotEmpty == true
              ? account.username!.trim()
              : (account.email ?? (isRussian ? 'Аккаунт' : 'Account')));
    final subtitle = account.username != null && account.username!.isNotEmpty
        ? '@${account.username}'
        : (account.email ?? '');

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: DeepSettingsMaterial(
        borderRadius: BorderRadius.circular(22),
        onTap: busy ? null : onTap,
        onLongPress: busy ? null : onRemove,
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(
          children: [
            Avatar(url: account.avatarUrl, name: title, radius: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                      if (isCurrent) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF1E88E5,
                            ).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            isRussian ? 'активный' : 'active',
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF1E88E5),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            LiquidGlassRoundButton(
              icon: CupertinoIcons.trash,
              symbol: 'trash',
              tooltip: isRussian
                  ? 'Удалить с устройства'
                  : 'Remove from device',
              onPressed: busy ? null : onRemove,
              size: 42,
              tintColor: Colors.redAccent,
            ),
          ],
        ),
      ),
    );
  }
}

class _AddAccountTile extends StatelessWidget {
  final bool enabled;
  final bool isDark;
  final bool isRussian;
  final int remaining;
  final VoidCallback onTap;

  const _AddAccountTile({
    required this.enabled,
    required this.isDark,
    required this.isRussian,
    required this.remaining,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = const Color(0xFF1E88E5);
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: DeepSettingsMaterial(
        borderRadius: BorderRadius.circular(20),
        onTap: enabled ? onTap : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            const SettingsIconBadge(
              icon: Icons.add_rounded,
              color: Color(0xFF1E88E5),
              size: 42,
              iconSize: 23,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isRussian ? 'Добавить аккаунт' : 'Add account',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    enabled
                        ? (isRussian
                              ? 'Можно добавить ещё $remaining'
                              : '$remaining slots left')
                        : (isRussian ? 'Лимит достигнут' : 'Limit reached'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
