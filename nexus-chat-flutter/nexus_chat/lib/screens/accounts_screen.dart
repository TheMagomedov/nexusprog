import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/secure_storage_service.dart';
import '../widgets/avatar.dart';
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Не удалось переключиться')));
    }
  }

  Future<void> _addAccount() async {
    final auth = context.read<AuthService>();
    if (!await auth.canAddAccount()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Можно сохранить не более ${SecureStorageService.kMaxAccounts} аккаунтов. '
            'Удалите один из существующих.',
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
    final name = (account.displayName ?? account.username ?? 'аккаунт').trim();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Удалить аккаунт из устройства?'),
        content: Text(
          isCurrent
              ? 'Это текущий аккаунт. Вы выйдете из него на этом устройстве. '
                    'Сообщения и аккаунт на сервере останутся.'
              : 'Аккаунт «$name» будет удалён только с этого устройства. '
                    'Чтобы войти снова — потребуется код с почты.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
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

    final canAdd = _accounts.length < SecureStorageService.kMaxAccounts;

    return Scaffold(
      appBar: AppBar(title: const Text('Аккаунты'), elevation: 0),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                if (_accounts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      'Нет сохранённых аккаунтов.',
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
                    busy: _busy,
                    onTap: () => _switch(a),
                    onRemove: () => _confirmRemove(a),
                  ),
                ),
                const SizedBox(height: 8),
                _AddAccountTile(
                  enabled: canAdd && !_busy,
                  isDark: isDark,
                  onTap: _addAccount,
                  remaining:
                      SecureStorageService.kMaxAccounts - _accounts.length,
                ),
                const SizedBox(height: 12),
                Text(
                  'Можно сохранить до ${SecureStorageService.kMaxAccounts} аккаунтов '
                  'и быстро переключаться между ними без повторного ввода кода.',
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
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _AccountTile({
    required this.account,
    required this.isCurrent,
    required this.isDark,
    required this.busy,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final card = isDark ? const Color(0xFF1B1B27) : Colors.white;
    final title = (account.displayName?.trim().isNotEmpty == true)
        ? account.displayName!.trim()
        : (account.username?.trim().isNotEmpty == true
              ? account.username!.trim()
              : (account.email ?? 'Аккаунт'));
    final subtitle = account.username != null && account.username!.isNotEmpty
        ? '@${account.username}'
        : (account.email ?? '');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(16),
        border: isCurrent
            ? Border.all(color: const Color(0xFF1E88E5), width: 1.5)
            : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: busy ? null : onTap,
          onLongPress: busy ? null : onRemove,
          child: Padding(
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
                              child: const Text(
                                'активный',
                                style: TextStyle(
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
                IconButton(
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.red.shade400,
                    size: 20,
                  ),
                  tooltip: 'Удалить с устройства',
                  onPressed: busy ? null : onRemove,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddAccountTile extends StatelessWidget {
  final bool enabled;
  final bool isDark;
  final int remaining;
  final VoidCallback onTap;

  const _AddAccountTile({
    required this.enabled,
    required this.isDark,
    required this.remaining,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = const Color(0xFF1E88E5);
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: accent.withValues(alpha: 0.45),
                width: 1.4,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.add_rounded, color: accent, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Добавить аккаунт',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: accent,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        enabled
                            ? 'Можно добавить ещё $remaining'
                            : 'Лимит достигнут',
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
        ),
      ),
    );
  }
}
