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
import '../utils/locale_utils.dart';
import '../widgets/avatar.dart';
import '../widgets/pretty_text_dialog.dart';
import 'channel_admin_screen.dart';
import 'group_info_screen.dart';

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
    if (!mounted) return;
    if (!ok) _toast(tr(context, 'Не удалось сохранить', 'Could not save'));
  }

  // ── Edit avatar ───────────────────────────────────────

  Future<void> _changeAvatar() async {
    if (!_canManage || _uploadingAvatar) return;
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 96,
    );
    if (file == null || !mounted) return;
    setState(() => _uploadingAvatar = true);
    try {
      final url = await FileService().uploadFile(
        File(file.path),
        type: 'image',
        mimeType: 'image/jpeg',
      );
      if (!mounted) return;
      if (url == null) {
        _toast(
          tr(context, 'Не удалось загрузить аватар', 'Could not upload avatar'),
        );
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
        title: tr(context, 'Название канала', 'Channel name'),
        initial: _chat.name,
        maxLength: 64,
        labelText: tr(context, 'Название', 'Name'),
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
        title: tr(context, 'Описание', 'Description'),
        description: tr(
          context,
          'Расскажите, о чём ваш канал — это увидят подписчики.',
          'Tell subscribers what your channel is about.',
        ),
        initial: _chat.description ?? '',
        maxLines: 5,
        maxLength: 300,
        hint: tr(
          context,
          'Например: новости проекта, инсайты, лайфхаки…',
          'Example: project news, insights, tips...',
        ),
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

  Future<void> _shareChannel() async {
    if (!_canManage) {
      _toast(
        tr(
          context,
          'Ссылку приглашения может создать администратор',
          'Only administrators can create invite links',
        ),
      );
      return;
    }
    try {
      final invite = await _service.getOrCreateActiveInvite(_chat.id);
      if (!mounted || invite == null) return;
      final link = ChatService.inviteLink(invite);
      if (link.isEmpty) {
        throw Exception(
          tr(context, 'Ссылка не получена', 'Link was not returned'),
        );
      }
      final code = ChatService.extractInviteCode(link).isNotEmpty
          ? ChatService.extractInviteCode(link)
          : (invite['code'] ?? invite['invite_code'] ?? _chat.id).toString();
      final webLink = 'https://app.nexus-corp.ru/join/$code';
      final appLink = 'nexus://join/$code';
      final txt =
          'Подпишись на канал «${_chat.name}» в Nexus Chat\n'
          '$webLink\n\n'
          'Открыть сразу в приложении:\n'
          '$appLink';
      await Clipboard.setData(ClipboardData(text: txt));
      if (!mounted) return;
      _toast(
        tr(
          context,
          'Ссылка приглашения на 7 дней скопирована',
          '7-day invite link copied',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      _toast(
        msg.isEmpty
            ? tr(context, 'Не удалось создать ссылку', 'Could not create link')
            : msg,
      );
    }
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
        title: tr(context, 'Группа обсуждения', 'Discussion group'),
        description: tr(
          context,
          'Создаст группу с подписчиками канала. Они смогут обсуждать посты в комментариях.',
          'Creates a group with channel subscribers so they can discuss posts in comments.',
        ),
        initial: '${_chat.name} · ${tr(context, 'обсуждение', 'discussion')}',
        maxLength: 64,
        labelText: tr(context, 'Название группы', 'Group name'),
        confirmLabel: tr(context, 'Создать', 'Create'),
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
      _toast(
        g != null
            ? '${tr(context, 'Группа создана', 'Group created')}: ${g.name}'
            : tr(context, 'Не удалось создать', 'Could not create'),
      );
    } catch (e) {
      if (mounted) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  String _memberDisplayName(GroupMember member) {
    final display = member.displayName.trim();
    if (display.isNotEmpty) return display;
    final username = member.username.trim();
    return username.isNotEmpty ? username : tr(context, 'Пользователь', 'User');
  }

  String _memberRoleLabel(GroupMember member) {
    switch (member.role) {
      case 'owner':
        return tr(context, 'Владелец', 'Owner');
      case 'admin':
        return tr(context, 'Администратор', 'Administrator');
      default:
        return tr(context, 'Подписчик', 'Subscriber');
    }
  }

  void _showSubscribersSheet() {
    final members = [..._members];
    const roleOrder = {'owner': 0, 'admin': 1, 'member': 2};
    members.sort(
      (a, b) => (roleOrder[a.role] ?? 2).compareTo(roleOrder[b.role] ?? 2),
    );

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.35,
          maxChildSize: 0.92,
          builder: (_, controller) => Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1C1C24) : Colors.white,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(22),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 8),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.withAlpha(120),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Row(
                      children: [
                        const Icon(Icons.people_rounded),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr(context, 'Подписчики', 'Subscribers'),
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                        Text(
                          '${members.length}',
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: members.isEmpty
                        ? Center(
                            child: Text(
                              tr(
                                context,
                                'Подписчиков пока нет',
                                'No subscribers yet',
                              ),
                              style: TextStyle(
                                color: isDark ? Colors.white54 : Colors.black54,
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: controller,
                            itemCount: members.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              indent: 72,
                              color: isDark ? Colors.white10 : Colors.black12,
                            ),
                            itemBuilder: (_, index) {
                              final member = members[index];
                              final name = _memberDisplayName(member);
                              return ListTile(
                                leading: Avatar(
                                  url: member.avatarUrl,
                                  name: name,
                                  radius: 22,
                                ),
                                title: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  [
                                    if (member.username.trim().isNotEmpty)
                                      '@${member.username.trim()}',
                                    _memberRoleLabel(member),
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Leave / delete ────────────────────────────────────

  Future<void> _confirmLeave() async {
    final aloneOwner = _isOwner && _members.length <= 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          aloneOwner
              ? tr(context, 'Удалить канал?', 'Delete channel?')
              : tr(context, 'Покинуть канал?', 'Leave channel?'),
        ),
        content: Text(
          aloneOwner
              ? tr(
                  context,
                  'Канал будет удалён. Это действие нельзя отменить.',
                  'The channel will be deleted. This action cannot be undone.',
                )
              : (_isOwner
                    ? tr(
                        context,
                        'Вы — владелец. После выхода права получит самый ранний участник канала.',
                        'You are the owner. After leaving, ownership will pass to the earliest channel member.',
                      )
                    : tr(
                        context,
                        'Вы перестанете получать новые посты этого канала.',
                        'You will stop receiving new posts from this channel.',
                      )),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(context, 'Отмена', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: aloneOwner ? Colors.red : Colors.orange,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              aloneOwner
                  ? tr(context, 'Удалить', 'Delete')
                  : tr(context, 'Покинуть', 'Leave'),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final success = await _service.deleteChat(_chat.id);
    if (!mounted) return;
    if (!success) {
      _toast(tr(context, 'Не удалось', 'Failed'));
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, 'Удалить канал?', 'Delete channel?')),
        content: Text(
          tr(
            context,
            'Канал и все посты будут безвозвратно удалены для всех подписчиков.',
            'The channel and all posts will be permanently deleted for all subscribers.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(context, 'Отмена', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(context, 'Удалить', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final success = await _service.deleteChat(_chat.id);
    if (!mounted) return;
    if (!success) {
      _toast(tr(context, 'Не удалось удалить', 'Could not delete'));
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  // ────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF090A0F) : const Color(0xFFF2F6FB);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: Text(tr(context, 'Настройки канала', 'Channel settings')),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(0, 0, 0, 36),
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
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.32 : 0.14,
                        ),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Avatar(
                    url: _chat.avatarUrl,
                    name: _chat.name,
                    radius: 54,
                  ),
                ),
              ),
              if (_canManage)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E88E5),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF090A0F)
                            : const Color(0xFFF2F6FB),
                        width: 3,
                      ),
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
              fontSize: 25,
              fontWeight: FontWeight.w900,
              color: isDark ? Colors.white : Colors.black87,
              letterSpacing: 0,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            _members.isEmpty
                ? tr(context, 'канал', 'channel')
                : tr(
                    context,
                    '${_members.length} подписчиков',
                    '${_members.length} subscribers',
                  ),
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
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
            title: tr(context, 'Название', 'Name'),
            subtitle: _chat.name,
            onTap: _editName,
          ),
          _div(isDark),
        ],
        _row(
          icon: Icons.description_outlined,
          color: const Color(0xFF7B1FA2),
          title: tr(context, 'Описание', 'Description'),
          subtitle: _chat.description?.trim().isNotEmpty == true
              ? _chat.description!
              : (_canManage
                    ? tr(
                        context,
                        'Расскажите, о чём канал',
                        'Tell what the channel is about',
                      )
                    : tr(context, 'Нет описания', 'No description')),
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
          title: Text(
            _chat.isPublic
                ? tr(context, 'Публичный канал', 'Public channel')
                : tr(context, 'Закрытый канал', 'Private channel'),
          ),
          subtitle: Text(
            _chat.isPublic
                ? tr(
                    context,
                    'Виден в поиске. Любой может найти и подписаться.',
                    'Visible in search. Anyone can find and subscribe.',
                  )
                : tr(
                    context,
                    'В поиске не виден. Только по приглашению.',
                    'Hidden from search. Invitation only.',
                  ),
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
          title: Text(tr(context, 'Заявки на вступление', 'Join requests')),
          subtitle: Text(
            _chat.requiresApproval
                ? tr(
                    context,
                    'Новые подписчики попадают через одобрение админом.',
                    'New subscribers join after admin approval.',
                  )
                : tr(
                    context,
                    'Подписка происходит мгновенно.',
                    'Subscription happens instantly.',
                  ),
            style: const TextStyle(fontSize: 12),
          ),
          value: _chat.requiresApproval,
          onChanged: _canManage ? _setApproval : null,
        ),
        _div(isDark),
        _row(
          icon: Icons.share_rounded,
          color: Colors.teal,
          title: tr(context, 'Поделиться каналом', 'Share channel'),
          subtitle: tr(
            context,
            'Создать и скопировать приглашение',
            'Create and copy an invite',
          ),
          onTap: () => _shareChannel(),
        ),
        if (_canManage) ...[
          _div(isDark),
          _row(
            icon: Icons.vpn_key_rounded,
            color: Colors.amber.shade700,
            title: tr(context, 'Приглашения и заявки', 'Invites and requests'),
            subtitle: tr(
              context,
              'Ссылки приглашения · одобрение заявок',
              'Invite links · request approval',
            ),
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
          title: tr(context, 'Группа обсуждения', 'Discussion group'),
          subtitle: tr(
            context,
            'Дополнительная группа для комментариев',
            'Additional group for comments',
          ),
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
          title: tr(context, 'Администраторы', 'Administrators'),
          subtitle: tr(
            context,
            '${admins.length} человек',
            '${admins.length} people',
          ),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => GroupInfoScreen(chat: _chat)),
          ).then((_) => _loadMembers()),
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
              a.role == 'owner'
                  ? tr(context, 'Владелец', 'Owner')
                  : tr(context, 'Администратор', 'Administrator'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ],
    );
  }

  // ── Subscribers card ──────────────────────────────────
  Widget _buildSubscribersCard(bool isDark) {
    return _card(
      isDark: isDark,
      children: [
        _row(
          icon: Icons.people_rounded,
          color: const Color(0xFF1565C0),
          title: tr(context, 'Подписчики', 'Subscribers'),
          subtitle: '${_members.length}',
          onTap: _showSubscribersSheet,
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
            title: tr(context, 'Покинуть канал', 'Leave channel'),
            subtitle: _isOwner
                ? tr(
                    context,
                    'Права админа перейдут самому раннему подписчику',
                    'Admin rights will pass to the earliest subscriber',
                  )
                : tr(
                    context,
                    'Вы перестанете получать новые посты',
                    'You will stop receiving new posts',
                  ),
            danger: true,
            onTap: _confirmLeave,
          ),
        if (_isOwner) ...[
          if (!aloneOwner) _div(isDark),
          _row(
            icon: Icons.delete_forever_rounded,
            color: Colors.red,
            title: tr(context, 'Удалить канал', 'Delete channel'),
            subtitle: tr(
              context,
              'Безвозвратно для всех подписчиков',
              'Permanent for all subscribers',
            ),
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
        margin: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF171821).withValues(alpha: 0.96)
              : Colors.white.withValues(alpha: 0.98),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.black.withValues(alpha: 0.045),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.07),
              blurRadius: 22,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      );

  Widget _circleIcon(IconData icon, Color color) => Container(
    width: 42,
    height: 42,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: color.withValues(alpha: 0.12)),
    ),
    child: Icon(icon, color: color, size: 22),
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      leading: _circleIcon(icon, color),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w800,
          color: danger ? color : null,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, height: 1.25),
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
    indent: 74,
    color: isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.06),
  );
}
