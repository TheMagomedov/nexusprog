import 'dart:async';
import 'dart:io' as dart_io;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../models/chat.dart';
import '../models/group_member.dart';
import '../models/user.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../widgets/pretty_text_dialog.dart';
import 'channel_admin_screen.dart';
import '../services/file_service.dart';
import '../widgets/avatar.dart';

// ═══════════════════════════════════════════════════════════════
// 📋 GroupInfoScreen — информация о группе + управление участниками
// ═══════════════════════════════════════════════════════════════
class GroupInfoScreen extends StatefulWidget {
  final Chat chat;
  const GroupInfoScreen({super.key, required this.chat});

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  List<GroupMember> _members = [];
  bool _isLoading = true;
  bool _isUploadingAvatar = false;
  String _myRole = 'member';
  Chat _chat = Chat(id: '', type: 'group', name: '', participantIds: []);

  late final ChatService _chatService;
  late final AuthService _authService;

  @override
  void initState() {
    super.initState();
    _authService = Provider.of<AuthService>(context, listen: false);
    _chatService = ChatService(authService: _authService);
    _chat = widget.chat;
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    setState(() => _isLoading = true);
    try {
      final members = await _chatService.getGroupMembers(widget.chat.id);
      if (!mounted) return;
      final myId = _authService.currentUser?.id ?? '';
      final me = members.firstWhere(
        (m) => m.userId == myId,
        orElse: () => GroupMember(
          userId: myId,
          username: '',
          displayName: '',
          role: 'member',
        ),
      );
      setState(() {
        _members = _sorted(members);
        _myRole = me.role;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<GroupMember> _sorted(List<GroupMember> list) {
    const order = {'owner': 0, 'admin': 1, 'member': 2};
    return [...list]
      ..sort((a, b) => (order[a.role] ?? 2).compareTo(order[b.role] ?? 2));
  }

  bool get _canManage => _myRole == 'owner' || _myRole == 'admin';

  // ─── Действия над участником ──────────────────────────────────
  void _onMemberTap(GroupMember member) {
    final myId = _authService.currentUser?.id ?? '';
    if (member.userId == myId) return;

    final canKick =
        _canManage &&
        member.role != 'owner' &&
        !(_myRole == 'admin' && member.role == 'admin');

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C24) : Colors.white;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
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
                    Avatar(
                      url: member.avatarUrl,
                      name: member.displayName.isNotEmpty
                          ? member.displayName
                          : member.username,
                      radius: 22,
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          member.displayName.isNotEmpty
                              ? member.displayName
                              : member.username,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        if (member.username.isNotEmpty)
                          Text(
                            '@${member.username}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (_myRole == 'owner') ...[
                if (member.role == 'member')
                  ListTile(
                    leading: const Icon(
                      Icons.admin_panel_settings_outlined,
                      color: Colors.amber,
                    ),
                    title: const Text('Назначить администратором'),
                    onTap: () {
                      Navigator.pop(context);
                      _openAdminPermissions(member, isNew: true);
                    },
                  ),
                if (member.role == 'admin') ...[
                  ListTile(
                    leading: const Icon(
                      Icons.manage_accounts_outlined,
                      color: Colors.amber,
                    ),
                    title: const Text('Изменить права'),
                    onTap: () {
                      Navigator.pop(context);
                      _openAdminPermissions(member, isNew: false);
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.person_remove_outlined,
                      color: Colors.orange,
                    ),
                    title: const Text('Снять с должности'),
                    onTap: () {
                      Navigator.pop(context);
                      _demoteAdmin(member);
                    },
                  ),
                ],
              ],
              if (canKick)
                ListTile(
                  leading: Icon(
                    Icons.person_off_outlined,
                    color: Colors.red.shade400,
                  ),
                  title: Text(
                    'Удалить из группы',
                    style: TextStyle(color: Colors.red.shade400),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _kickMember(member);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  void _openAdminPermissions(GroupMember member, {required bool isNew}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _AdminPermissionsScreen(
          member: member,
          isNew: isNew,
          chatId: widget.chat.id,
          onSaved: (_) => _loadMembers(),
        ),
      ),
    );
  }

  Future<void> _demoteAdmin(GroupMember member) async {
    final ok = await _chatService.updateMemberRole(
      widget.chat.id,
      member.userId,
      'member',
    );
    if (!mounted) return;
    if (ok) {
      _loadMembers();
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Не удалось изменить роль')));
    }
  }

  Future<void> _kickMember(GroupMember member) async {
    final name = member.displayName.isNotEmpty
        ? member.displayName
        : member.username;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить участника'),
        content: Text('Удалить $name из группы?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await _chatService.kickMember(widget.chat.id, member.userId);
    if (!mounted) return;
    if (ok) {
      _loadMembers();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось удалить участника')),
      );
    }
  }

  Future<void> _changeAvatar() async {
    if (!_canManage) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1C1C24) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Выбрать из галереи'),
                onTap: () => Navigator.pop(context, 'gallery'),
              ),
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('Сделать фото'),
                onTap: () => Navigator.pop(context, 'camera'),
              ),
              if (_chat.avatarUrl != null)
                ListTile(
                  leading: Icon(
                    Icons.delete_outline,
                    color: Colors.red.shade400,
                  ),
                  title: Text(
                    'Удалить фото',
                    style: TextStyle(color: Colors.red.shade400),
                  ),
                  onTap: () => Navigator.pop(context, 'remove'),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;

    if (action == 'remove') {
      await _updateGroupAvatar(null);
      return;
    }

    final source = action == 'camera'
        ? ImageSource.camera
        : ImageSource.gallery;
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source, imageQuality: 80);
    if (picked == null || !mounted) return;

    setState(() => _isUploadingAvatar = true);
    try {
      final fileService = FileService();
      final url = await fileService.uploadFile(
        dart_io.File(picked.path),
        type: 'image',
        mimeType: 'image/jpeg',
      );
      if (!mounted) return;
      if (url != null) {
        await _updateGroupAvatar(url);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось загрузить изображение')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Ошибка: $e')));
      }
    } finally {
      if (mounted) setState(() => _isUploadingAvatar = false);
    }
  }

  Future<void> _updateGroupAvatar(String? url) async {
    try {
      final response = await _chatService.patchChat(_chat.id, {
        'avatar_url': url,
      });
      if (!mounted) return;
      if (response) {
        setState(() => _chat = _chat.copyWith(avatarUrl: url));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось обновить аватар')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Ошибка: $e')));
      }
    }
  }

  Future<void> _showAddMemberSheet() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddMemberSheet(
        chatId: widget.chat.id,
        existingMemberIds: _members.map((m) => m.userId).toList(),
      ),
    );
    if (added == true && mounted) _loadMembers();
  }

  // ─── Build ────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0F0F13) : const Color(0xFFF2F3F7);

    final owners = _members.where((m) => m.role == 'owner').toList();
    final admins = _members.where((m) => m.role == 'admin').toList();
    final members = _members.where((m) => m.role == 'member').toList();

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        title: const Text('Информация о группе'),
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : Colors.black87,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadMembers,
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  // ── Header ───────────────────────────────────
                  _card(
                    isDark: isDark,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Column(
                        children: [
                          Stack(
                            children: [
                              GestureDetector(
                                onTap: _canManage ? _changeAvatar : null,
                                child: Avatar(
                                  url: _chat.avatarUrl,
                                  name: _chat.name,
                                  radius: 44,
                                ),
                              ),
                              if (_canManage)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF1E88E5),
                                      shape: BoxShape.circle,
                                    ),
                                    child: _isUploadingAvatar
                                        ? const Padding(
                                            padding: EdgeInsets.all(5),
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.camera_alt,
                                            size: 14,
                                            color: Colors.white,
                                          ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _chat.name,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_members.length} ${_chat.type == 'channel' ? 'подписчиков' : 'участников'}',
                            style: TextStyle(
                              fontSize: 14,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          ),
                          if (_chat.description != null &&
                              _chat.description!.trim().isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: Text(
                                _chat.description!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.4,
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.black87,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // ── Информация (название, описание) ───────────
                  if (_canManage) ...[
                    _card(
                      isDark: isDark,
                      child: Column(
                        children: [
                          ListTile(
                            leading: const Icon(
                              Icons.edit_rounded,
                              color: Color(0xFF1E88E5),
                            ),
                            title: const Text('Изменить название'),
                            subtitle: Text(
                              _chat.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _editTitleDialog(),
                          ),
                          const Divider(height: 0, indent: 56),
                          ListTile(
                            leading: const Icon(
                              Icons.description_outlined,
                              color: Color(0xFF7B1FA2),
                            ),
                            title: Text(
                              _chat.description?.trim().isNotEmpty == true
                                  ? 'Изменить описание'
                                  : 'Добавить описание',
                            ),
                            subtitle: Text(
                              _chat.description?.trim().isNotEmpty == true
                                  ? _chat.description!
                                  : 'Расскажите, о чём ${_chat.type == 'channel' ? 'канал' : 'группа'}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _editDescriptionDialog(),
                          ),
                          if (_chat.type == 'channel') ...[
                            const Divider(height: 0, indent: 56),
                            ListTile(
                              leading: const Icon(
                                Icons.forum_rounded,
                                color: Color(0xFF26A69A),
                              ),
                              title: const Text('Группа обсуждения'),
                              subtitle: const Text(
                                'Создать паирную группу для комментариев',
                                style: TextStyle(fontSize: 12),
                              ),
                              onTap: _createDiscussionGroup,
                            ),
                          ],
                          // Управление группой/каналом — приглашения и заявки
                          const Divider(height: 0, indent: 56),
                          ListTile(
                            leading: Icon(
                              Icons.vpn_key_rounded,
                              color: Colors.amber.shade700,
                            ),
                            title: const Text('Приглашения и заявки'),
                            subtitle: const Text(
                              'Коды на 24 часа · одобрение запросов',
                              style: TextStyle(fontSize: 12),
                            ),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ChannelAdminScreen(chat: _chat),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    _card(
                      isDark: isDark,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: const Color(
                            0xFF1E88E5,
                          ).withAlpha(40),
                          child: const Icon(
                            Icons.person_add_rounded,
                            color: Color(0xFF1E88E5),
                          ),
                        ),
                        title: const Text(
                          'Добавить участника',
                          style: TextStyle(
                            color: Color(0xFF1E88E5),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onTap: _showAddMemberSheet,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // ── Администраторы ────────────────────────────
                  if (owners.isNotEmpty || admins.isNotEmpty) ...[
                    _card(
                      isDark: isDark,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _sectionLabel(
                            'АДМИНИСТРАТОРЫ',
                            owners.length + admins.length,
                            isDark,
                          ),
                          ...owners.map((m) => _memberTile(m, isDark)),
                          ...admins.map((m) => _memberTile(m, isDark)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // ── Участники ─────────────────────────────────
                  if (members.isNotEmpty)
                    _card(
                      isDark: isDark,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _sectionLabel('УЧАСТНИКИ', members.length, isDark),
                          ...members.map((m) => _memberTile(m, isDark)),
                        ],
                      ),
                    ),

                  const SizedBox(height: 16),

                  // ── Опасная зона: выход / удаление ────────────
                  _buildDangerZone(isDark),

                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Widget _buildDangerZone(bool isDark) {
    final isChannel = _chat.type == 'channel';
    final isOwner = _myRole == 'owner';
    final aloneOwner = isOwner && _members.length <= 1;

    return _card(
      isDark: isDark,
      child: Column(
        children: [
          // Покинуть группу/канал — для всех, кроме одинокого владельца.
          if (!aloneOwner)
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: Colors.orange),
              title: Text(
                isChannel ? 'Покинуть канал' : 'Покинуть группу',
                style: const TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: isOwner
                  ? const Text(
                      'Права админа перейдут самому раннему участнику',
                      style: TextStyle(fontSize: 12),
                    )
                  : null,
              onTap: () =>
                  _confirmLeaveOrDelete(isChannel: isChannel, isOwner: isOwner),
            ),

          // Удалить полностью — только владелец.
          if (isOwner) ...[
            if (!aloneOwner) const Divider(height: 0, indent: 56),
            ListTile(
              leading: const Icon(
                Icons.delete_forever_rounded,
                color: Colors.red,
              ),
              title: Text(
                isChannel ? 'Удалить канал' : 'Удалить группу',
                style: const TextStyle(
                  color: Colors.red,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: const Text(
                'Безвозвратно для всех участников',
                style: TextStyle(fontSize: 12),
              ),
              onTap: () => _confirmDelete(isChannel: isChannel),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmLeaveOrDelete({
    required bool isChannel,
    required bool isOwner,
  }) async {
    final entity = isChannel ? 'канал' : 'группу';
    String message;
    if (isOwner) {
      message =
          'Вы — администратор. После выхода права получит самый ранний участник '
          '$entity. Точно покинуть?';
    } else {
      message = 'Вы перестанете получать сообщения. Точно покинуть $entity?';
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isChannel ? 'Покинуть канал?' : 'Покинуть группу?'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.orange),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Покинуть'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _performLeaveOrDelete();
  }

  Future<void> _confirmDelete({required bool isChannel}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isChannel ? 'Удалить канал?' : 'Удалить группу?'),
        content: Text(
          isChannel
              ? 'Канал и все сообщения будут удалены для всех подписчиков. Это нельзя отменить.'
              : 'Группа и вся переписка будут удалены для всех участников. Это нельзя отменить.',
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
    if (ok == true && mounted) await _performLeaveOrDelete();
  }

  // ── Редактирование названия / описания ──────────────────────
  Future<void> _editTitleDialog() async {
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.title_rounded,
        iconColor: const Color(0xFF1E88E5),
        title: _chat.type == 'channel' ? 'Название канала' : 'Название группы',
        initial: _chat.name,
        maxLength: 64,
        labelText: 'Название',
      ),
    );
    if (v == null || v.isEmpty || v == _chat.name || !mounted) return;
    final ok = await _chatService.patchChat(_chat.id, {'title': v});
    if (!mounted) return;
    if (ok) {
      setState(() => _chat = _chat.copyWith(name: v));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось изменить название')),
      );
    }
  }

  Future<void> _editDescriptionDialog() async {
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.description_rounded,
        iconColor: const Color(0xFF7B1FA2),
        title: 'Описание',
        description: _chat.type == 'channel'
            ? 'Расскажите, о чём ваш канал — это увидят подписчики.'
            : 'Расскажите, о чём ваша группа — это увидят участники.',
        initial: _chat.description ?? '',
        maxLength: 300,
        maxLines: 5,
        hint: 'Например: новости команды, идеи, мемы…',
        allowEmpty: true,
      ),
    );
    if (v == null || v == (_chat.description ?? '') || !mounted) return;
    final ok = await _chatService.patchChat(_chat.id, {'description': v});
    if (!mounted) return;
    if (ok) {
      setState(() => _chat = _chat.copyWith(description: v));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось изменить описание')),
      );
    }
  }

  // ── Создать связанную группу обсуждения для канала ─────────
  Future<void> _createDiscussionGroup() async {
    if (_chat.type != 'channel') return;
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrettyTextDialog(
        icon: Icons.forum_rounded,
        iconColor: const Color(0xFF26A69A),
        title: 'Группа обсуждения',
        description:
            'Создаст группу с теми же подписчиками. Они смогут '
            'оставлять комментарии к постам канала.',
        initial: '${_chat.name} · обсуждение',
        maxLength: 64,
        labelText: 'Название группы',
        confirmLabel: 'Создать',
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;

    // Берём id всех подписчиков, кроме себя.
    final myId = _authService.currentUser?.id ?? '';
    final ids = _members
        .where((m) => m.userId != myId)
        .map((m) => m.userId)
        .toList();

    try {
      final group = await _chatService.createGroupChat(
        name: name,
        participantIds: ids,
      );
      if (!mounted) return;
      if (group == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось создать группу')),
        );
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Группа «${group.name}» создана')));
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(msg.isEmpty ? 'Ошибка' : msg)));
    }
  }

  Future<void> _performLeaveOrDelete() async {
    final ok = await _chatService.deleteChat(_chat.id);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось выполнить операцию')),
      );
      return;
    }
    // Возвращаемся в список чатов (закрываем info + chat-screen).
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Widget _card({required bool isDark, required Widget child}) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: isDark ? const Color(0xFF1C1C24) : Colors.white,
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );

  Widget _sectionLabel(String title, int count, bool isDark) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Text(
      '$title ($count)',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: isDark ? Colors.white38 : Colors.black38,
        letterSpacing: 0.5,
      ),
    ),
  );

  Widget _memberTile(GroupMember member, bool isDark) {
    final myId = _authService.currentUser?.id ?? '';
    final isMe = member.userId == myId;
    final canTap =
        _canManage &&
        !isMe &&
        member.role != 'owner' &&
        !(_myRole == 'admin' && member.role == 'admin');

    Widget? badge;
    if (member.role == 'owner') {
      badge = Tooltip(
        message: 'Создатель',
        child: Icon(Icons.star_rounded, color: Colors.amber.shade600, size: 20),
      );
    } else if (member.role == 'admin') {
      badge = Tooltip(
        message: member.customTitle ?? 'Администратор',
        child: const Icon(
          Icons.shield_rounded,
          color: Color(0xFF1E88E5),
          size: 20,
        ),
      );
    }

    final displayName = member.displayName.isNotEmpty
        ? member.displayName
        : member.username;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          Avatar(url: member.avatarUrl, name: displayName, radius: 22),
          if (member.isOnline)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: Colors.green,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isDark ? const Color(0xFF1C1C24) : Colors.white,
                    width: 2,
                  ),
                ),
              ),
            ),
        ],
      ),
      title: Text(
        isMe ? '$displayName (вы)' : displayName,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white : Colors.black87,
        ),
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (member.username.isNotEmpty)
            Text(
              '@${member.username}',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
            ),
          if (member.role == 'admin' &&
              member.customTitle != null &&
              member.customTitle!.isNotEmpty)
            Text(
              member.customTitle!,
              style: const TextStyle(fontSize: 11, color: Color(0xFF1E88E5)),
            ),
        ],
      ),
      trailing: badge,
      onTap: canTap ? () => _onMemberTap(member) : null,
    );
  }
}

// ═══════════════════════════════════════════════════════════════
// 🛡️ _AdminPermissionsScreen — настройка прав администратора
// ═══════════════════════════════════════════════════════════════
class _AdminPermissionsScreen extends StatefulWidget {
  final GroupMember member;
  final bool isNew;
  final String chatId;
  final void Function(GroupMember) onSaved;

  const _AdminPermissionsScreen({
    required this.member,
    required this.isNew,
    required this.chatId,
    required this.onSaved,
  });

  @override
  State<_AdminPermissionsScreen> createState() =>
      _AdminPermissionsScreenState();
}

class _AdminPermissionsScreenState extends State<_AdminPermissionsScreen> {
  late final TextEditingController _titleCtrl;
  late Map<String, bool> _perms;
  bool _isSaving = false;

  static const _labels = {
    'can_change_info': 'Изменить информацию группы',
    'can_delete_messages': 'Удалять сообщения',
    'can_ban_members': 'Блокировать участников',
    'can_invite_users': 'Добавлять участников',
    'can_pin_messages': 'Закреплять сообщения',
    'can_promote_members': 'Назначать администраторов',
  };

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.member.customTitle ?? '');
    _perms = widget.isNew || widget.member.permissions.isEmpty
        ? GroupMember.defaultAdminPermissions()
        : Map<String, bool>.from(widget.member.permissions);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    setState(() => _isSaving = true);
    final title = _titleCtrl.text.trim().isEmpty
        ? null
        : _titleCtrl.text.trim();
    final ok = await service.updateMemberRole(
      widget.chatId,
      widget.member.userId,
      'admin',
      customTitle: title,
      permissions: _perms,
    );
    if (!mounted) return;
    setState(() => _isSaving = false);
    if (ok) {
      Navigator.pop(context);
      widget.onSaved(
        widget.member.copyWith(
          role: 'admin',
          customTitle: title,
          permissions: _perms,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить изменения')),
      );
    }
  }

  Future<void> _demote() async {
    final name = widget.member.displayName.isNotEmpty
        ? widget.member.displayName
        : widget.member.username;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Снять с должности'),
        content: Text('Снять $name с должности администратора?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Снять', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    setState(() => _isSaving = true);
    final ok = await service.updateMemberRole(
      widget.chatId,
      widget.member.userId,
      'member',
    );
    if (!mounted) return;
    setState(() => _isSaving = false);
    if (ok) {
      Navigator.pop(context);
      widget.onSaved(widget.member.copyWith(role: 'member'));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось снять с должности')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0F0F13) : const Color(0xFFF2F3F7);
    final cardColor = isDark ? const Color(0xFF1C1C24) : Colors.white;
    final textColor = isDark ? Colors.white : Colors.black87;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        title: Text(
          widget.isNew ? 'Назначить администратора' : 'Права администратора',
        ),
        backgroundColor: Colors.transparent,
        foregroundColor: textColor,
        actions: [
          if (_isSaving)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            TextButton(
              onPressed: _save,
              child: const Text(
                'Сохранить',
                style: TextStyle(color: Color(0xFF1E88E5)),
              ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // Карточка участника
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Avatar(
                  url: widget.member.avatarUrl,
                  name: widget.member.displayName.isNotEmpty
                      ? widget.member.displayName
                      : widget.member.username,
                  radius: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.member.displayName.isNotEmpty
                            ? widget.member.displayName
                            : widget.member.username,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: textColor,
                        ),
                      ),
                      if (widget.member.username.isNotEmpty)
                        Text(
                          '@${widget.member.username}',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Особый заголовок
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(16),
            ),
            child: TextField(
              controller: _titleCtrl,
              maxLength: 50,
              style: TextStyle(color: textColor),
              decoration: InputDecoration(
                labelText: 'Особый заголовок (напр. «Основатель»)',
                labelStyle: TextStyle(
                  color: isDark ? Colors.white38 : Colors.black38,
                  fontSize: 14,
                ),
                border: InputBorder.none,
                counterText: '',
              ),
            ),
          ),

          const SizedBox(height: 8),

          // Права
          Container(
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    'ПРАВА АДМИНИСТРАТОРА',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white38 : Colors.black38,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                ..._labels.entries.map(
                  (e) => SwitchListTile(
                    title: Text(
                      e.value,
                      style: TextStyle(fontSize: 14, color: textColor),
                    ),
                    value: _perms[e.key] ?? false,
                    onChanged: (v) => setState(() => _perms[e.key] = v),
                    activeTrackColor: const Color(0xFF1E88E5),
                  ),
                ),
              ],
            ),
          ),

          // Снять с должности (только при редактировании)
          if (!widget.isNew) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _isSaving ? null : _demote,
              icon: Icon(
                Icons.person_remove_outlined,
                color: Colors.red.shade400,
              ),
              label: Text(
                'Снять с должности администратора',
                style: TextStyle(color: Colors.red.shade400),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: Colors.red.shade400.withAlpha(100)),
                padding: const EdgeInsets.symmetric(vertical: 14),
                minimumSize: const Size(double.infinity, 0),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],

          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════
// ➕ _AddMemberSheet — добавить участника по @username
// ═══════════════════════════════════════════════════════════════
class _AddMemberSheet extends StatefulWidget {
  final String chatId;
  final List<String> existingMemberIds;
  const _AddMemberSheet({
    required this.chatId,
    required this.existingMemberIds,
  });

  @override
  State<_AddMemberSheet> createState() => _AddMemberSheetState();
}

class _AddMemberSheetState extends State<_AddMemberSheet> {
  final _searchCtrl = TextEditingController();
  bool _isSearching = false;
  bool _isAdding = false;
  String _error = '';
  User? _found;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _searchCtrl.text.trim().replaceAll('@', '');
    if (q.isEmpty) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    setState(() {
      _isSearching = true;
      _error = '';
      _found = null;
    });
    try {
      final user = await service.findUserByUsername(q);
      if (!mounted) return;
      if (user == null) {
        setState(() => _error = 'Пользователь не найден');
      } else if (widget.existingMemberIds.contains(user.id)) {
        setState(() => _error = 'Уже в группе');
      } else if (user.id == auth.currentUser?.id) {
        setState(() => _error = 'Нельзя добавить себя');
      } else {
        setState(() => _found = user);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Ошибка поиска');
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _add() async {
    if (_found == null) return;
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    setState(() => _isAdding = true);
    try {
      final ok = await service.addMemberToGroup(widget.chatId, _found!.id);
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context, true);
      } else {
        setState(() {
          _error = 'Не удалось добавить';
          _isAdding = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Ошибка';
          _isAdding = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C24) : Colors.white;

    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.4,
      maxChildSize: 0.85,
      builder: (_, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(100),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Text(
                'Добавить участника',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          decoration: const InputDecoration(
                            labelText: '@username',
                            prefixIcon: Icon(Icons.alternate_email_rounded),
                          ),
                          onSubmitted: (_) => _search(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _isSearching ? null : _search,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 18,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _isSearching
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Найти'),
                      ),
                    ],
                  ),
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        _error,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.red.shade400,
                        ),
                      ),
                    ),
                  if (_found != null) ...[
                    const SizedBox(height: 16),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Avatar(
                        url: _found!.avatarUrl,
                        name: _found!.displayName.isNotEmpty
                            ? _found!.displayName
                            : _found!.username,
                        radius: 22,
                      ),
                      title: Text(
                        _found!.displayName.isNotEmpty
                            ? _found!.displayName
                            : _found!.username,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      subtitle: _found!.username.isNotEmpty
                          ? Text(
                              '@${_found!.username}',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                            )
                          : null,
                      trailing: _isAdding
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : FilledButton(
                              onPressed: _add,
                              child: const Text('Добавить'),
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
