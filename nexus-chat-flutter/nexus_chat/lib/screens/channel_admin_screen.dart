import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/chat.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../widgets/avatar.dart';

class ChannelAdminScreen extends StatefulWidget {
  final Chat chat;
  const ChannelAdminScreen({super.key, required this.chat});

  @override
  State<ChannelAdminScreen> createState() => _ChannelAdminScreenState();
}

class _ChannelAdminScreenState extends State<ChannelAdminScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark
          ? const Color(0xFF0F0F13)
          : const Color(0xFFF2F3F7),
      appBar: AppBar(
        title: const Text('Управление каналом'),
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
        bottom: TabBar(
          controller: _tab,
          indicatorSize: TabBarIndicatorSize.label,
          tabs: const [
            Tab(icon: Icon(Icons.vpn_key_outlined), text: 'Приглашения'),
            Tab(icon: Icon(Icons.how_to_reg_outlined), text: 'Заявки'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tab,
        children: [
          _InvitesTab(chat: widget.chat),
          _RequestsTab(chat: widget.chat),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────
// 🎟  Invites
// ─────────────────────────────────────────────────────────────────

class _InvitesTab extends StatefulWidget {
  final Chat chat;
  const _InvitesTab({required this.chat});

  @override
  State<_InvitesTab> createState() => _InvitesTabState();
}

class _InvitesTabState extends State<_InvitesTab> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _generating = false;
  final Set<String> _revoking = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final items = await service.listInvites(widget.chat.id);
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  Future<void> _generate() async {
    if (_generating) return;
    setState(() => _generating = true);
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    try {
      final inv = await service.createInvite(widget.chat.id);
      if (!mounted || inv == null) return;
      setState(() => _items = [inv, ..._items]);
      _showSnack('Код создан — действует 24 часа');
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        _showSnack(msg.isEmpty ? 'Не удалось создать код' : msg);
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _revoke(Map<String, dynamic> item) async {
    final code = item['code']?.toString() ?? '';
    if (code.isEmpty || _revoking.contains(code)) return;
    setState(() => _revoking.add(code));
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final ok = await service.revokeInvite(widget.chat.id, code);
    if (!mounted) return;
    setState(() {
      _revoking.remove(code);
      if (ok) {
        final updated = Map<String, dynamic>.from(item);
        updated['revoked'] = true;
        _items = _items.map((x) => x['code'] == code ? updated : x).toList();
      }
    });
    _showSnack(ok ? 'Код отозван' : 'Не удалось отозвать');
  }

  void _copy(String code) {
    Clipboard.setData(ClipboardData(text: code));
    _showSnack('Скопировано');
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  String _formatExpiry(String? iso) {
    if (iso == null) return '';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '';
    final now = DateTime.now();
    final diff = dt.toLocal().difference(now);
    if (diff.isNegative) return 'истёк';
    if (diff.inMinutes < 60) return 'ещё ${diff.inMinutes} мин';
    if (diff.inHours < 24) return 'ещё ${diff.inHours} ч';
    return 'до ${dt.toLocal().day.toString().padLeft(2, '0')}.${dt.toLocal().month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Каждый код действует 24 часа с момента создания. По одному коду может зайти неограниченное число людей.',
              style: TextStyle(
                fontSize: 12.5,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _generating ? null : _generate,
              icon: _generating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.add_link_rounded),
              label: const Text('Сгенерировать новый код'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  'Пока нет активных кодов',
                  style: TextStyle(
                    color: isDark ? Colors.white38 : Colors.black45,
                  ),
                ),
              ),
            )
          else
            ..._items.map((it) => _inviteCard(it, isDark)),
        ],
      ),
    );
  }

  Widget _inviteCard(Map<String, dynamic> item, bool isDark) {
    final code = item['code']?.toString() ?? '';
    final url = item['url']?.toString() ?? '';
    final revoked = item['revoked'] == true;
    final expIso = item['expires_at']?.toString();
    final expText = _formatExpiry(expIso);
    final isExpired = expText == 'истёк';
    final isRevoking = _revoking.contains(code);

    final isInactive = revoked || isExpired;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C24) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isInactive
              ? (isDark ? Colors.white12 : Colors.black12)
              : Colors.transparent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.vpn_key_rounded,
                size: 18,
                color: isInactive ? Colors.grey : Colors.blueAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SelectableText(
                  code,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    decoration: isInactive ? TextDecoration.lineThrough : null,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              if (revoked)
                _badge('Отозван', Colors.grey)
              else if (isExpired)
                _badge('Истёк', Colors.grey)
              else
                _badge(expText, Colors.green),
            ],
          ),
          if (url.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              url,
              style: TextStyle(
                fontSize: 11.5,
                color: isDark ? Colors.white38 : Colors.black45,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              if (!isInactive) ...[
                OutlinedButton.icon(
                  onPressed: () => _copy(code),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Код'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                  ),
                ),
                const SizedBox(width: 8),
                if (url.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => _copy(url),
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: const Text('Ссылка'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                    ),
                  ),
                const Spacer(),
                TextButton.icon(
                  onPressed: isRevoking ? null : () => _revoke(item),
                  icon: isRevoking
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.block_rounded, size: 16),
                  label: const Text('Отозвать'),
                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                ),
              ] else
                const Text(
                  'Неактивен',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withAlpha(30),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────
// 📥 Join requests
// ─────────────────────────────────────────────────────────────────

class _RequestsTab extends StatefulWidget {
  final Chat chat;
  const _RequestsTab({required this.chat});

  @override
  State<_RequestsTab> createState() => _RequestsTabState();
}

class _RequestsTabState extends State<_RequestsTab> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  final Set<String> _deciding = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final items = await service.listJoinRequests(widget.chat.id);
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  Future<void> _decide(
    Map<String, dynamic> item, {
    required bool approve,
  }) async {
    final uid = item['user_id']?.toString() ?? '';
    if (uid.isEmpty || _deciding.contains(uid)) return;
    setState(() => _deciding.add(uid));
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final ok = await service.decideJoinRequest(
      widget.chat.id,
      uid,
      approve: approve,
    );
    if (!mounted) return;
    setState(() {
      _deciding.remove(uid);
      if (ok) _items.removeWhere((x) => x['user_id'] == uid);
    });
    if (!ok) {
      _showSnack('Не удалось обработать заявку');
    } else {
      _showSnack(approve ? 'Заявка одобрена' : 'Заявка отклонена');
    }
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 80, 16, 32),
          children: [
            Center(
              child: Column(
                children: [
                  Icon(
                    Icons.inbox_rounded,
                    size: 56,
                    color: isDark ? Colors.white24 : Colors.black12,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Нет ожидающих заявок',
                    style: TextStyle(
                      fontSize: 14,
                      color: isDark ? Colors.white54 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        itemCount: _items.length,
        itemBuilder: (_, i) => _requestCard(_items[i], isDark),
      ),
    );
  }

  Widget _requestCard(Map<String, dynamic> item, bool isDark) {
    final uid = item['user_id']?.toString() ?? '';
    final username = item['username']?.toString() ?? '';
    final display =
        item['display_name']?.toString() ??
        (username.isNotEmpty ? username : 'Пользователь');
    final avatarUrl = item['avatar_url']?.toString();
    final code = item['invite_code']?.toString();
    final isLoading = _deciding.contains(uid);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1C24) : Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Avatar(url: avatarUrl, name: display, radius: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  display,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                if (username.isNotEmpty)
                  Text(
                    '@$username',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
                if (code != null && code.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'по коду $code',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white38 : Colors.black38,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (isLoading)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else ...[
            IconButton(
              icon: const Icon(Icons.close_rounded, color: Colors.red),
              tooltip: 'Отклонить',
              onPressed: () => _decide(item, approve: false),
            ),
            IconButton(
              icon: const Icon(Icons.check_rounded, color: Colors.green),
              tooltip: 'Одобрить',
              onPressed: () => _decide(item, approve: true),
            ),
          ],
        ],
      ),
    );
  }
}
