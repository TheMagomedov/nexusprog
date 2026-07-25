import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/chat.dart';
import '../models/group_member.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/file_service.dart';
import '../widgets/avatar.dart';
import '../widgets/pretty_text_dialog.dart';
import 'channel_admin_screen.dart';

/// Настройки канала в стиле Telegram:
/// шапка с аватаром, секция «Информация» (тип, описание, ссылка),
/// «Обсуждение» (linked group), «Администраторы», «Подписчики»,
/// «Уведомления», «Опасная зона» (выход/удаление).
class ChannelSettingsScreen extends StatefulWidget {
  final Chat chat;
  const ChannelSettingsScreen({super.key, required this.chat});

  @override
  State<ChannelSettingsScreen> createState() => _ChannelSettingsScreenState();
}

class _ChannelSettingsScreenState extends State<ChannelSettingsScreen> {
  late Chat _chat = widget.chat;
  late final AuthService _auth = Provider.of<AuthService>(
    context,
    listen: false,
  );
  late final ChatService _service = ChatService(authService: _auth);

  List<GroupMember> _members = [];
  bool _loading = true;
  bool _uploadingAvatar = false;

  bool get _isOwner => _chat.myRole == 'owner';
  bool get _canManage => _chat.myRole == 'owner' || _chat.myRole == 'admin';

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    setState(() => _loading = true);
    try {
      _members = await _service.getGroupMembers(_chat.id);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  // ── Helpers ───────────────────────────────────────────

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _patch(Map<String, dynamic> data) async {
    final ok = await _service.patchChat(_chat.id, data);
    if (!ok) _toast('Не удалось сохранить');
  }

  // ── Edit avatar ───────────────────────────────────────

  Future<void> _changeAvatar() async {
    if (!_canManage || _uploadingAvatar) return;
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (file == null || !mounted) return;
    setState(() => _uploadingAvatar = true);
    try {
      final url = await FileService().uploadFile(
        File(file.path),
        type: 'image',
        mimeType: 'image/jpeg',
      );
      if (url == null) {
        _toast('Не удалось загрузить аватар');
        return;
      }
      final ok = await _service.patchChat(_chat.id, {'avatar_url': url});
      if (!mounted) return;
      if (ok) {
        setState(() => _chat = _chat.copyWith(avatarUrl: url));
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  // ── Edit name / description ───────────────────────────

  Future<void> _editName() async {
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.title_rounded,
        iconColor: const Color(0xFF1E88E5),
        title: 'Название канала',
        initial: _chat.name,
        maxLength: 64,
        labelText: 'Название',
      ),
    );
    if (v == null || v.isEmpty || v == _chat.name || !mounted) return;
    await _patch({'title': v});
    if (mounted) setState(() => _chat = _chat.copyWith(name: v));
  }

  Future<void> _editDescription() async {
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.description_rounded,
        iconColor: const Color(0xFF7B1FA2),
        title: 'Описание',
        description: 'Расскажите, о чём ваш канал — это увидят подписчики.',
        initial: _chat.description ?? '',
        maxLines: 5,
        maxLength: 300,
        hint: 'Например: новости проекта, инсайты, лайфхаки…',
        allowEmpty: true,
      ),
    );
    if (v == null || v == (_chat.description ?? '') || !mounted) return;
    await _patch({'description': v});
    if (mounted) setState(() => _chat = _chat.copyWith(description: v));
  }

  // ── Privacy toggles ───────────────────────────────────

  Future<void> _setPublic(bool v) async {
    setState(() => _chat = _chat.copyWith(isPublic: v));
    await _patch({'is_public': v});
  }

  Future<void> _setApproval(bool v) async {
    setState(() => _chat = _chat.copyWith(requiresApproval: v));
    await _patch({'requires_approval': v});
  }

  // ── Share / copy link ─────────────────────────────────

  void _shareChannel() {
    final txt =
        'Подпишись на канал «${_chat.name}» в Nexus Chat\nID: ${_chat.id}';
    Clipboard.setData(ClipboardData(text: txt));
    _toast('Ссылка на канал скопирована');
  }

  // ── Discussion group ──────────────────────────────────

  Future<void> _createDiscussion() async {
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.forum_rounded,
        iconColor: const Color(0xFF26A69A),
        title: 'Группа обсуждения',
        description:
            'Создаст группу с подписчиками канала. Они смогут '
            'обсуждать посты в комментариях.',
        initial: '${_chat.name} · обсуждение',
        maxLength: 64,
        labelText: 'Название группы',
        confirmLabel: 'Создать',
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;

    final myId = _auth.currentUser?.id ?? '';
    final ids = _members
        .where((m) => m.userId != myId)
        .map((m) => m.userId)
        .toList();
    try {
      final g = await _service.createGroupChat(name: name, participantIds: ids);
      if (!mounted) return;
      _toast(g != null ? 'Группа «${g.name}» создана' : 'Не удалось создать');
    } catch (e) {
      if (mounted) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  // ── Leave / delete ────────────────────────────────────

  Future<void> _confirmLeave() async {
    final aloneOwner = _isOwner && _members.length <= 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(aloneOwner ? 'Удалить канал?' : 'Покинуть канал?'),
        content: Text(
          aloneOwner
              ? 'Канал будет удалён. Это действие нельзя отменить.'
              : (_isOwner
                    ? 'Вы — владелец. После выхода права получит самый ранний '
                          'участник канала.'
                    : 'Вы перестанете получать новые посты этого канала.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: aloneOwner ? Colors.red : Colors.orange,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(aloneOwner ? 'Удалить' : 'Покинуть'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final success = await _service.deleteChat(_chat.id);
    if (!mounted) return;
    if (!success) {
      _toast('Не удалось');
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить канал?'),
        content: const Text(
          'Канал и все посты будут безвозвратно удалены для всех подписчиков.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final success = await _service.deleteChat(_chat.id);
    if (!mounted) return;
    if (!success) {
      _toast('Не удалось удалить');
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  // ────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F0F13) : const Color(0xFFF2F3F7);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: const Text('Настройки канала'),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(0, 0, 0, 32),
              children: [
                _buildHeader(isDark),
                const SizedBox(height: 18),
                _buildInfoCard(isDark),
                const SizedBox(height: 12),
                _buildDiscussionCard(isDark),
                const SizedBox(height: 12),
                _buildAdminsCard(isDark),
                const SizedBox(height: 12),
                _buildSubscribersCard(isDark),
                const SizedBox(height: 12),
                _buildDangerZone(isDark),
              ],
            ),
    );
  }

  // ── Header ────────────────────────────────────────────
  Widget _buildHeader(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Column(
        children: [
          Stack(
            children: [
              GestureDetector(
                onTap: _canManage ? _changeAvatar : null,
                child: Avatar(
                  url: _chat.avatarUrl,
                  name: _chat.name,
                  radius: 50,
                ),
              ),
              if (_canManage)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(
                      color: Color(0xFF1E88E5),
                      shape: BoxShape.circle,
                    ),
                    child: _uploadingAvatar
                        ? const Padding(
                            padding: EdgeInsets.all(7),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.camera_alt_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _chat.name,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            _members.isEmpty ? 'канал' : '${_members.length} подписчиков',
            style: TextStyle(
              fontSize: 13.5,
              color: isDark ? Colors.white54 : Colors.black54,
            ),
          ),
        ],
      ),
    );
  }

  // ── Info card ─────────────────────────────────────────
  Widget _buildInfoCard(bool isDark) {
    return _card(
      isDark: isDark,
      children: [
        if (_canManage) ...[
          _row(
            icon: Icons.title_rounded,
            color: const Color(0xFF1E88E5),
            title: 'Название',
            subtitle: _chat.name,
            onTap: _editName,
          ),
          _div(isDark),
        ],
        _row(
          icon: Icons.description_outlined,
          color: const Color(0xFF7B1FA2),
          title: 'Описание',
          subtitle: _chat.description?.trim().isNotEmpty == true
              ? _chat.description!
              : (_canManage ? 'Расскажите, о чём канал' : 'Нет описания'),
          onTap: _canManage ? _editDescription : null,
        ),
        _div(isDark),
        // Тип канала
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          secondary: _circleIcon(
            _chat.isPublic ? Icons.public_rounded : Icons.lock_outline_rounded,
            _chat.isPublic ? Colors.green : Colors.orange,
          ),
          title: Text(_chat.isPublic ? 'Публичный канал' : 'Закрытый канал'),
          subtitle: Text(
            _chat.isPublic
                ? 'Виден в поиске. Любой может найти и подписаться.'
                : 'В поиске не виден. Только по приглашению.',
            style: const TextStyle(fontSize: 12),
          ),
          value: _chat.isPublic,
          onChanged: _canManage ? _setPublic : null,
        ),
        _div(isDark),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          secondary: _circleIcon(
            Icons.verified_user_rounded,
            _chat.requiresApproval ? Colors.blue : Colors.grey,
          ),
          title: const Text('Заявки на вступление'),
          subtitle: Text(
            _chat.requiresApproval
                ? 'Новые подписчики попадают через одобрение админом.'
                : 'Подписка происходит мгновенно.',
            style: const TextStyle(fontSize: 12),
          ),
          value: _chat.requiresApproval,
          onChanged: _canManage ? _setApproval : null,
        ),
        _div(isDark),
        _row(
          icon: Icons.share_rounded,
          color: Colors.teal,
          title: 'Поделиться каналом',
          subtitle: 'Скопировать ссылку и переслать',
          onTap: _shareChannel,
        ),
        if (_canManage) ...[
          _div(isDark),
          _row(
            icon: Icons.vpn_key_rounded,
            color: Colors.amber.shade700,
            title: 'Приглашения и заявки',
            subtitle: 'Коды на 24 часа · одобрение запросов',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ChannelAdminScreen(chat: _chat),
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ── Discussion card ───────────────────────────────────
  Widget _buildDiscussionCard(bool isDark) {
    if (!_canManage) return const SizedBox.shrink();
    return _card(
      isDark: isDark,
      children: [
        _row(
          icon: Icons.forum_rounded,
          color: const Color(0xFF26A69A),
          title: 'Группа обсуждения',
          subtitle: 'Дополнительная группа для комментариев',
          onTap: _createDiscussion,
        ),
      ],
    );
  }

  // ── Admins card ───────────────────────────────────────
  Widget _buildAdminsCard(bool isDark) {
    final admins = _members
        .where((m) => m.role == 'owner' || m.role == 'admin')
        .toList();
    return _card(
      isDark: isDark,
      children: [
        _row(
          icon: Icons.admin_panel_settings_rounded,
          color: const Color(0xFFEF6C00),
          title: 'Администраторы',
          subtitle:
              '${admins.length} ${admins.length == 1 ? "человек" : "человека"}',
          onTap:
              () {}, // в group_info_screen есть управление; для канала пока inline
        ),
        for (final a in admins) ...[
          _div(isDark),
          ListTile(
            leading: Avatar(
              url: a.avatarUrl,
              name: a.displayName.isEmpty ? a.username : a.displayName,
              radius: 18,
            ),
            title: Text(a.displayName.isEmpty ? a.username : a.displayName),
            subtitle: Text(
              a.role == 'owner' ? 'Владелец' : 'Администратор',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ],
    );
  }

  // ── Subscribers card ──────────────────────────────────
  Widget _buildSubscribersCard(bool isDark) {
    final subs = _members.where((m) => m.role == 'member').toList();
    return _card(
      isDark: isDark,
      children: [
        _row(
          icon: Icons.people_rounded,
          color: const Color(0xFF1565C0),
          title: 'Подписчики',
          subtitle: '${subs.length}',
          onTap: () {},
        ),
      ],
    );
  }

  // ── Danger zone ───────────────────────────────────────
  Widget _buildDangerZone(bool isDark) {
    final aloneOwner = _isOwner && _members.length <= 1;
    return _card(
      isDark: isDark,
      children: [
        if (!aloneOwner)
          _row(
            icon: Icons.logout_rounded,
            color: Colors.orange,
            title: 'Покинуть канал',
            subtitle: _isOwner
                ? 'Права админа перейдут самому раннему подписчику'
                : 'Вы перестанете получать новые посты',
            danger: true,
            onTap: _confirmLeave,
          ),
        if (_isOwner) ...[
          if (!aloneOwner) _div(isDark),
          _row(
            icon: Icons.delete_forever_rounded,
            color: Colors.red,
            title: 'Удалить канал',
            subtitle: 'Безвозвратно для всех подписчиков',
            danger: true,
            onTap: _confirmDelete,
          ),
        ],
      ],
    );
  }

  // ── Helpers UI ────────────────────────────────────────
  Widget _card({required bool isDark, required List<Widget> children}) =>
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1C1C24) : Colors.white,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(children: children),
      );

  Widget _circleIcon(IconData icon, Color color) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: color.withAlpha(30),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(icon, color: color, size: 20),
  );

  Widget _row({
    required IconData icon,
    required Color color,
    required String title,
    String? subtitle,
    VoidCallback? onTap,
    bool danger = false,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: _circleIcon(icon, color),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: danger ? color : null,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            )
          : null,
      trailing: onTap == null
          ? null
          : Icon(Icons.chevron_right_rounded, color: Colors.grey.shade500),
      onTap: onTap,
    );
  }

  Widget _div(bool isDark) => Divider(
    height: 0,
    thickness: 0.5,
    indent: 62,
    color: isDark ? Colors.white12 : Colors.black12,
  );
}
