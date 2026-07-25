import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/locale_provider.dart';
import '../services/account_scope.dart';
import '../services/chat_service.dart';
import '../services/contact_events.dart';
import '../services/auth_service.dart';
import '../services/user_scoped_prefs.dart';
import '../models/chat.dart';
import '../models/user.dart';
import '../widgets/avatar.dart';
import '../widgets/empty_state.dart';
import 'chat_screen.dart';

class ContactEntry {
  final String userId;
  final String displayName;
  final String username;
  final String? avatarUrl;
  final bool isBlocked;

  const ContactEntry({
    required this.userId,
    required this.displayName,
    required this.username,
    this.avatarUrl,
    this.isBlocked = false,
  });

  ContactEntry copyWith({
    String? displayName,
    String? username,
    String? avatarUrl,
    bool? isBlocked,
  }) => ContactEntry(
    userId: userId,
    displayName: displayName ?? this.displayName,
    username: username ?? this.username,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    isBlocked: isBlocked ?? this.isBlocked,
  );

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'displayName': displayName,
    'username': username,
    'avatarUrl': avatarUrl,
    'isBlocked': isBlocked,
  };

  factory ContactEntry.fromJson(Map<String, dynamic> json) => ContactEntry(
    userId: json['userId'] as String,
    displayName: json['displayName'] as String? ?? '',
    username: json['username'] as String? ?? '',
    avatarUrl: json['avatarUrl'] as String?,
    isBlocked: json['isBlocked'] as bool? ?? false,
  );

  factory ContactEntry.fromUser(User user) => ContactEntry(
    userId: user.id,
    displayName: user.displayName.isNotEmpty ? user.displayName : user.username,
    username: user.username,
    avatarUrl: user.avatarUrl,
  );
}

class _ContactsStorage {
  static const _key = 'contacts_list';

  static Future<List<ContactEntry>> load() async {
    try {
      final prefs = await UserScopedPrefs.instance();
      final raw = prefs.getString(_key);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => ContactEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<ContactEntry> contacts) async {
    final prefs = await UserScopedPrefs.instance();
    await prefs.setString(
      _key,
      jsonEncode(contacts.map((c) => c.toJson()).toList()),
    );
  }
}

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  List<ContactEntry> _contacts = [];
  bool _isLoading = true;
  bool _isRussian = true;

  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  List<ContactEntry> _filtered = [];
  StreamSubscription<void>? _contactEventsSub;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _loadContacts();
    // На смену аккаунта — перечитываем контакты под нового юзера.
    AccountScope.I.addListener(_onAccountChanged);
    _contactEventsSub = ContactEvents.changed.listen((_) => _loadContacts());
  }

  void _onAccountChanged() {
    if (!mounted) return;
    setState(() {
      _contacts = const [];
      _filtered = const [];
      _isLoading = true;
    });
    _loadContacts();
  }

  @override
  void dispose() {
    AccountScope.I.removeListener(_onAccountChanged);
    _contactEventsSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lp = Provider.of<LocaleProvider>(context, listen: false);
    _isRussian = lp.locale.languageCode == 'ru';
  }

  Future<void> _loadContacts() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    try {
      final auth = Provider.of<AuthService>(context, listen: false);
      final saved = await _ContactsStorage.load();
      final blockedByUserId = {for (final c in saved) c.userId: c.isBlocked};
      final chatService = ChatService(authService: auth);
      final users = await chatService.getContacts();
      if (!mounted) return;

      final result =
          users
              .map(ContactEntry.fromUser)
              .map(
                (contact) => contact.copyWith(
                  isBlocked: blockedByUserId[contact.userId] ?? false,
                ),
              )
              .toList()
            ..sort(
              (a, b) => a.displayName.toLowerCase().compareTo(
                b.displayName.toLowerCase(),
              ),
            );

      await _ContactsStorage.save(result);

      if (mounted) {
        setState(() {
          _contacts = result;
          _filtered = List.from(result);
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('⚠️ _loadContacts: $e');
      final saved = await _ContactsStorage.load();
      if (mounted) {
        setState(() {
          _contacts = saved;
          _filtered = List.from(saved);
          _isLoading = false;
        });
      }
    }
  }

  void _onSearchChanged() {
    if (!mounted) return;
    final q = _searchController.text.toLowerCase().trim();
    setState(() {
      _filtered = q.isEmpty
          ? List.from(_contacts)
          : _contacts.where((c) {
              return c.displayName.toLowerCase().contains(q) ||
                  c.username.toLowerCase().contains(q);
            }).toList();
    });
  }

  void _startSearch() => setState(() {
    _isSearching = true;
    _filtered = List.from(_contacts);
  });

  void _stopSearch() => setState(() {
    _isSearching = false;
    _searchController.clear();
    _filtered = List.from(_contacts);
  });

  Future<void> _openChat(ContactEntry contact) async {
    if (contact.isBlocked) {
      _showSnackBar(
        _isRussian
            ? '${contact.displayName} заблокирован'
            : '${contact.displayName} is blocked',
        isError: true,
      );
      return;
    }

    final auth = Provider.of<AuthService>(context, listen: false);
    final chatService = ChatService(authService: auth);

    try {
      final chats = await chatService.getChats();
      Chat? existing;
      for (final chat in chats) {
        if (chat.type == 'personal' &&
            chat.participantIds.contains(contact.userId)) {
          existing = chat;
          break;
        }
      }

      if (existing != null) {
        _showSnackBar(
          _isRussian
              ? 'Чат с ${contact.displayName} уже существует'
              : 'Chat with ${contact.displayName} already exists',
        );
        final enriched = existing.copyWith(
          name: contact.displayName,
          avatarUrl: existing.avatarUrl ?? contact.avatarUrl,
        );
        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ChatScreen(chat: enriched)),
          );
        }
      } else {
        final chat = await chatService.createPersonalChat(contact.userId);
        if (chat == null) throw Exception('Не удалось создать чат');
        final enriched = chat.copyWith(
          name: contact.displayName,
          avatarUrl: chat.avatarUrl ?? contact.avatarUrl,
        );
        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ChatScreen(chat: enriched)),
          );
        }
      }
    } catch (e) {
      _showSnackBar(
        e.toString().replaceFirst('Exception: ', ''),
        isError: true,
      );
    }
  }

  Future<void> _deleteContact(ContactEntry contact) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_isRussian ? 'Удалить контакт?' : 'Delete contact?'),
        content: Text(
          _isRussian
              ? 'Контакт будет удалён из списка.\nЧаты с ним сохранятся.'
              : 'Contact will be removed.\nChats will remain.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_isRussian ? 'Отмена' : 'Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              _isRussian ? 'Удалить' : 'Delete',
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final removed = await ChatService(
      authService: auth,
    ).removeContact(contact.userId);
    if (!removed) {
      _showSnackBar(
        _isRussian ? 'Не удалось удалить контакт' : 'Failed to remove contact',
        isError: true,
      );
      return;
    }

    setState(() {
      _contacts.removeWhere((c) => c.userId == contact.userId);
      _filtered = List.from(_contacts);
    });
    await _ContactsStorage.save(_contacts);
    ContactEvents.notifyChanged();
    _showSnackBar(_isRussian ? 'Контакт удалён' : 'Contact removed');
  }

  Future<void> _toggleBlock(ContactEntry contact) async {
    final willBlock = !contact.isBlocked;

    if (willBlock) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(_isRussian ? 'Заблокировать?' : 'Block user?'),
          content: Text(
            _isRussian
                ? '${contact.displayName} не сможет отправлять вам сообщения.'
                : '${contact.displayName} won\'t be able to message you.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_isRussian ? 'Отмена' : 'Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                _isRussian ? 'Заблокировать' : 'Block',
                style: const TextStyle(color: Colors.red),
              ),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }

    setState(() {
      final idx = _contacts.indexWhere((c) => c.userId == contact.userId);
      if (idx != -1) {
        _contacts[idx] = _contacts[idx].copyWith(isBlocked: willBlock);
      }
      _filtered = List.from(_contacts);
    });
    await _ContactsStorage.save(_contacts);

    _showSnackBar(
      willBlock
          ? (_isRussian
                ? '${contact.displayName} заблокирован'
                : '${contact.displayName} blocked')
          : (_isRussian
                ? '${contact.displayName} разблокирован'
                : '${contact.displayName} unblocked'),
    );
  }

  // ── Меню через три точки ─────────────────
  void _showContactMenu(ContactEntry contact) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Шапка с именем и аватаром
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
              child: Row(
                children: [
                  Avatar(
                    url: contact.avatarUrl,
                    name: contact.displayName,
                    radius: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          contact.displayName,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        if (contact.username.isNotEmpty)
                          Text(
                            '@${contact.username}',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey.shade500,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (contact.isBlocked)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _isRussian ? 'Заблокирован' : 'Blocked',
                        style: TextStyle(
                          color: Colors.red.shade700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 0),

            // Написать (если не заблокирован)
            if (!contact.isBlocked) ...[
              ListTile(
                leading: const Icon(Icons.message_outlined, color: Colors.blue),
                title: Text(_isRussian ? 'Написать' : 'Message'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openChat(contact);
                },
              ),
              const Divider(height: 0),
            ],

            // Заблокировать / Разблокировать
            ListTile(
              leading: Icon(
                contact.isBlocked
                    ? Icons.lock_open_outlined
                    : Icons.block_outlined,
                color: contact.isBlocked ? Colors.green : Colors.orange,
              ),
              title: Text(
                contact.isBlocked
                    ? (_isRussian ? 'Разблокировать' : 'Unblock')
                    : (_isRussian ? 'Заблокировать' : 'Block'),
                style: TextStyle(
                  color: contact.isBlocked ? Colors.green : Colors.orange,
                ),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _toggleBlock(contact);
              },
            ),
            const Divider(height: 0),

            // Удалить
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: Text(
                _isRussian ? 'Удалить контакт' : 'Delete contact',
                style: const TextStyle(color: Colors.red),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _deleteContact(contact);
              },
            ),
            const Divider(height: 0),

            // Отмена
            ListTile(
              leading: const Icon(Icons.close),
              title: Text(_isRussian ? 'Отмена' : 'Cancel'),
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(12),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final localeProvider = Provider.of<LocaleProvider>(context);
    _isRussian = localeProvider.locale.languageCode == 'ru';
    final isRussian = _isRussian;
    final display = _isSearching ? _filtered : _contacts;

    return Scaffold(
      appBar: AppBar(
        title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: isRussian
                      ? 'Поиск контактов...'
                      : 'Search contacts...',
                  border: InputBorder.none,
                  hintStyle: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black38,
                  ),
                ),
                style: TextStyle(color: isDark ? Colors.white : Colors.black87),
              )
            : Text(isRussian ? 'Контакты' : 'Contacts'),
        centerTitle: !_isSearching,
        automaticallyImplyLeading: false,
        actions: [
          if (_isSearching)
            IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: _stopSearch,
            )
          else
            IconButton(
              icon: const Icon(Icons.search_rounded),
              onPressed: _startSearch,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadContacts,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : display.isEmpty
            ? EmptyStatePlaceholder(
                icon: _isSearching
                    ? Icons.search_off_rounded
                    : Icons.contacts_rounded,
                title: _isSearching
                    ? (isRussian ? 'Ничего не найдено' : 'Nothing found')
                    : (isRussian ? 'Нет контактов' : 'No contacts'),
                subtitle: _isSearching
                    ? (isRussian
                          ? 'Попробуйте другой запрос'
                          : 'Try a different query')
                    : (isRussian
                          ? 'Откройте профиль пользователя и нажмите «Добавить контакт»'
                          : 'Open a user profile and tap Add contact'),
                gradient: const [Color(0xFF26C6DA), Color(0xFF00838F)],
              )
            : ListView.builder(
                padding: const EdgeInsets.only(top: 8, bottom: 80),
                itemCount: display.length,
                itemBuilder: (context, index) {
                  final contact = display[index];
                  return _buildContactTile(contact, isDark, isRussian);
                },
              ),
      ),
    );
  }

  Widget _buildContactTile(ContactEntry contact, bool isDark, bool isRussian) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openChat(contact),
        splashColor: Colors.blue.withAlpha(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              // ── Аватар ──
              Stack(
                children: [
                  Avatar(
                    url: contact.avatarUrl,
                    name: contact.displayName,
                    radius: 27,
                  ),
                  if (contact.isBlocked)
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: Colors.red,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF0C0C14)
                                : const Color(0xFFF0F2FF),
                            width: 1.5,
                          ),
                        ),
                        child: const Icon(
                          Icons.block_rounded,
                          color: Colors.white,
                          size: 10,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),

              // ── Имя + username ──
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      contact.displayName,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: contact.isBlocked
                            ? (isDark ? Colors.white30 : Colors.black38)
                            : (isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Row(
                      children: [
                        if (contact.username.isNotEmpty)
                          Text(
                            '@${contact.username}',
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          ),
                        if (contact.isBlocked) ...[
                          if (contact.username.isNotEmpty)
                            const Text(
                              '  ·  ',
                              style: TextStyle(color: Colors.grey),
                            ),
                          Text(
                            isRussian ? 'Заблокирован' : 'Blocked',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.red.shade400,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),

              // ── Три точки ──
              SizedBox(
                width: 36,
                height: 36,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _showContactMenu(contact),
                    child: Icon(
                      Icons.more_vert_rounded,
                      size: 20,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
