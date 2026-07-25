import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import '../design_system/nexus_glass.dart';
import '../providers/locale_provider.dart';
import '../services/account_scope.dart';
import '../services/chat_service.dart';
import '../services/contact_events.dart';
import '../services/auth_service.dart';
import '../services/privacy_service.dart';
import '../services/user_search_utils.dart';
import '../services/user_scoped_prefs.dart';
import '../models/chat.dart';
import '../models/user.dart';
import '../widgets/avatar.dart';
import '../widgets/empty_state.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/settings_material.dart';
import 'chat_screen.dart';
import 'user_profile_screen.dart';

enum _ContactMenuAction { message, rename, toggleBlock, delete }

class ContactEntry {
  final String userId;
  final String displayName;
  final String username;
  final String? localName;
  final String? avatarUrl;
  final bool isBlocked;

  const ContactEntry({
    required this.userId,
    required this.displayName,
    required this.username,
    this.localName,
    this.avatarUrl,
    this.isBlocked = false,
  });

  ContactEntry copyWith({
    String? displayName,
    String? username,
    String? localName,
    String? avatarUrl,
    bool? isBlocked,
  }) => ContactEntry(
    userId: userId,
    displayName: displayName ?? this.displayName,
    username: username ?? this.username,
    localName: localName ?? this.localName,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    isBlocked: isBlocked ?? this.isBlocked,
  );

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'displayName': displayName,
    'username': username,
    'localName': localName,
    'avatarUrl': avatarUrl,
    'isBlocked': isBlocked,
  };

  factory ContactEntry.fromJson(Map<String, dynamic> json) => ContactEntry(
    userId: json['userId'] as String,
    displayName: json['displayName'] as String? ?? '',
    username: json['username'] as String? ?? '',
    localName: json['localName'] as String?,
    avatarUrl: json['avatarUrl'] as String?,
    isBlocked: json['isBlocked'] as bool? ?? false,
  );

  factory ContactEntry.fromUser(User user) => ContactEntry(
    userId: user.id,
    displayName: (user.localName?.trim().isNotEmpty == true)
        ? user.localName!.trim()
        : (user.displayName.isNotEmpty ? user.displayName : user.username),
    username: user.username,
    localName: user.localName,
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

class _UserQrScanScreen extends StatefulWidget {
  final bool isRussian;

  const _UserQrScanScreen({required this.isRussian});

  @override
  State<_UserQrScanScreen> createState() => _UserQrScanScreenState();
}

class _UserQrScanScreenState extends State<_UserQrScanScreen> {
  bool _handled = false;

  void _handleDetect(BarcodeCapture capture) {
    if (_handled) return;
    final value = capture.barcodes
        .map((barcode) => barcode.rawValue?.trim() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    if (value.isEmpty) return;
    _handled = true;
    HapticFeedback.selectionClick();
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(onDetect: _handleDetect),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.62),
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.78),
                  ],
                ),
              ),
            ),
          ),
          Center(
            child: SizedBox(
              width: 282,
              height: 282,
              child: CustomPaint(painter: _QrScannerFramePainter()),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
              child: Column(
                children: [
                  Row(
                    children: [
                      _ScannerCircleButton(
                        icon: Icons.close_rounded,
                        onTap: () => Navigator.pop(context),
                      ),
                      const Spacer(),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                            ),
                            child: Text(
                              widget.isRussian ? 'Сканер QR' : 'QR scanner',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(width: 48),
                    ],
                  ),
                  const Spacer(),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.36),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.13),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.qr_code_scanner_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              widget.isRussian
                                  ? 'Наведите камеру на QR пользователя Nexus'
                                  : 'Point the camera at a Nexus user QR',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                height: 1.2,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              widget.isRussian
                                  ? 'После распознавания контакт добавится автоматически.'
                                  : 'After scanning, the contact is added automatically.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.62),
                                fontSize: 14,
                                height: 1.25,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _ScannerCircleButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Material(
          color: Colors.black.withValues(alpha: 0.34),
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(icon, color: Colors.white, size: 28),
            ),
          ),
        ),
      ),
    );
  }
}

class _QrScannerFramePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = Radius.circular(34);
    final rrect = RRect.fromRectAndRadius(rect, radius);
    final dimPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.12)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, dimPaint);

    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRRect(rrect, borderPaint);

    final cornerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    const corner = 54.0;
    final p = Path()
      ..moveTo(0, corner)
      ..lineTo(0, 24)
      ..quadraticBezierTo(0, 0, 24, 0)
      ..lineTo(corner, 0)
      ..moveTo(size.width - corner, 0)
      ..lineTo(size.width - 24, 0)
      ..quadraticBezierTo(size.width, 0, size.width, 24)
      ..lineTo(size.width, corner)
      ..moveTo(size.width, size.height - corner)
      ..lineTo(size.width, size.height - 24)
      ..quadraticBezierTo(size.width, size.height, size.width - 24, size.height)
      ..lineTo(size.width - corner, size.height)
      ..moveTo(corner, size.height)
      ..lineTo(24, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - 24)
      ..lineTo(0, size.height - corner);
    canvas.drawPath(p, cornerPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _ContactToolbarButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  const _ContactToolbarButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return NexusGlassIconButton(
      icon: icon,
      tooltip: tooltip,
      onPressed: onTap,
      size: 44,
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
    final q = _normalizeContactSearch(_searchController.text);
    setState(() {
      _filtered = q.isEmpty
          ? List.from(_contacts)
          : _contacts.where((c) {
              return _contactSearchFields(
                c,
              ).any((field) => _normalizeContactSearch(field).contains(q));
            }).toList();
    });
  }

  List<String> _contactSearchFields(ContactEntry contact) {
    return [
      contact.displayName,
      contact.username,
      '@${contact.username}',
      contact.userId,
    ];
  }

  String _normalizeContactSearch(String value) {
    return normalizeUserSearchInput(value).replaceAll('ё', 'е');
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

  Future<void> _renameContact(ContactEntry contact) async {
    final controller = TextEditingController(text: contact.displayName);
    final nextName = await showLifecycleSafeDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_isRussian ? 'Переименовать контакт' : 'Rename contact'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 80,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: _isRussian ? 'Локальное имя' : 'Local name',
            hintText: contact.displayName,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_isRussian ? 'Отмена' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(_isRussian ? 'Сохранить' : 'Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || nextName == null) return;
    final clean = nextName.trim();
    if (clean.isEmpty) {
      _showSnackBar(
        _isRussian ? 'Имя не может быть пустым' : 'Name cannot be empty',
        isError: true,
      );
      return;
    }

    final auth = Provider.of<AuthService>(context, listen: false);
    final updated = await ChatService(
      authService: auth,
    ).updateContactLocalName(contact.userId, localName: clean);
    if (!mounted) return;
    if (updated == null) {
      _showSnackBar(
        _isRussian
            ? 'Не удалось переименовать контакт'
            : 'Could not rename contact',
        isError: true,
      );
      return;
    }

    setState(() {
      final idx = _contacts.indexWhere((c) => c.userId == contact.userId);
      if (idx != -1) {
        _contacts[idx] = _contacts[idx].copyWith(
          displayName: clean,
          localName: clean,
          username: updated.username.isNotEmpty
              ? updated.username
              : _contacts[idx].username,
          avatarUrl: updated.avatarUrl ?? _contacts[idx].avatarUrl,
        );
      }
      _filtered = List.from(_contacts)
        ..sort(
          (a, b) => a.displayName.toLowerCase().compareTo(
            b.displayName.toLowerCase(),
          ),
        );
    });
    await _ContactsStorage.save(_contacts);
    ContactEvents.notifyChanged();
    _showSnackBar(_isRussian ? 'Имя сохранено' : 'Name saved');
  }

  // Legacy entry kept only for compatibility with older internal routes. The
  // visible "My QR" action now lives in the profile header.
  // ignore: unused_element
  Future<void> _showMyQr() async {
    final auth = Provider.of<AuthService>(context, listen: false);
    final payload = await ChatService(authService: auth).getMyUserQr();
    if (!mounted) return;
    final fallbackLink = auth.currentUser?.id.trim().isNotEmpty == true
        ? 'nexus://user/${auth.currentUser!.id.trim()}'
        : '';
    final link = payload?.link.trim().isNotEmpty == true
        ? payload!.link.trim()
        : fallbackLink;
    if (link.isEmpty) {
      _showSnackBar(
        _isRussian ? 'Не удалось получить QR' : 'Could not load QR',
        isError: true,
      );
      return;
    }
    Uint8List? qrBytes;
    final rawQr = payload?.qrPngBase64?.trim();
    if (rawQr != null && rawQr.isNotEmpty) {
      try {
        final clean = rawQr.contains(',') ? rawQr.split(',').last : rawQr;
        qrBytes = base64Decode(clean);
      } catch (_) {}
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(36),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 430),
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF171821).withValues(alpha: 0.90)
                          : Colors.white.withValues(alpha: 0.90),
                      borderRadius: BorderRadius.circular(36),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.black.withValues(alpha: 0.07),
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withValues(alpha: isDark ? 0.10 : 0.42),
                          isDark
                              ? const Color(0xFF171821).withValues(alpha: 0.90)
                              : Colors.white.withValues(alpha: 0.90),
                          const Color(0xFF2296F3).withValues(alpha: 0.08),
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.46 : 0.18,
                          ),
                          blurRadius: 34,
                          offset: const Offset(0, 18),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 44,
                          height: 5,
                          margin: const EdgeInsets.only(bottom: 18),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.34)
                                : Colors.black.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        Text(
                          _isRussian ? 'Мой QR-код' : 'My QR code',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF14151C),
                            fontSize: 28,
                            height: 1,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _isRussian
                              ? 'Покажите его, чтобы вас добавили в контакты'
                              : 'Show it to be added to contacts',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: isDark ? Colors.white60 : Colors.black54,
                            fontSize: 15,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Container(
                          width: 268,
                          height: 268,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(34),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.82),
                              width: 2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 26,
                                offset: const Offset(0, 14),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: qrBytes != null
                                ? Image.memory(
                                    qrBytes,
                                    fit: BoxFit.contain,
                                    filterQuality: FilterQuality.none,
                                  )
                                : payload?.qrImageUrl?.trim().isNotEmpty == true
                                ? Image.network(
                                    payload!.qrImageUrl!,
                                    fit: BoxFit.contain,
                                    filterQuality: FilterQuality.none,
                                  )
                                : Center(
                                    child: Icon(
                                      Icons.qr_code_2_rounded,
                                      size: 146,
                                      color: Colors.black.withValues(
                                        alpha: 0.82,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        SelectableText(
                          link,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: isDark ? Colors.white70 : Colors.black54,
                            fontSize: 15,
                            height: 1.25,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          height: 58,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF2296F3),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              Clipboard.setData(ClipboardData(text: link));
                              Navigator.pop(ctx);
                              _showSnackBar(
                                _isRussian
                                    ? 'Ссылка скопирована'
                                    : 'Link copied',
                              );
                            },
                            icon: const Icon(Icons.copy_rounded),
                            label: Text(
                              _isRussian ? 'Скопировать' : 'Copy',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _scanUserQr() async {
    final value = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _UserQrScanScreen(isRussian: _isRussian),
      ),
    );
    if (!mounted || value == null) return;
    final userId = _extractUserIdFromQr(value);
    if (userId.isEmpty) {
      _showSnackBar(
        _isRussian
            ? 'Это не QR пользователя Nexus'
            : 'This is not a Nexus user QR',
        isError: true,
      );
      return;
    }
    final auth = Provider.of<AuthService>(context, listen: false);
    if (auth.currentUser?.id == userId) {
      _showSnackBar(
        _isRussian ? 'Это ваш QR-код' : 'This is your QR code',
        isError: true,
      );
      return;
    }
    final service = ChatService(authService: auth);
    final user =
        await service.addContact(userId) ?? await service.getUserById(userId);
    if (!mounted) return;
    if (user == null) {
      _showSnackBar(
        _isRussian ? 'Не удалось добавить пользователя' : 'Could not add user',
        isError: true,
      );
      return;
    }
    ContactEvents.notifyChanged();
    await _loadContacts();
    if (!mounted) return;
    _showSnackBar(_isRussian ? 'Контакт добавлен' : 'Contact added');
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          userId: user.id,
          userName: user.displayName.isNotEmpty
              ? user.displayName
              : user.username,
          avatarUrl: user.avatarUrl,
        ),
      ),
    );
  }

  String _extractUserIdFromQr(String value) {
    final text = value.trim();
    if (text.isEmpty) return '';
    final uri = Uri.tryParse(text);
    if (uri != null && uri.hasScheme) {
      if (uri.scheme == 'nexus' &&
          (uri.host == 'user' || uri.host == 'profile') &&
          uri.pathSegments.isNotEmpty) {
        return Uri.decodeComponent(uri.pathSegments.first).trim();
      }
      final userId =
          uri.queryParameters['user_id'] ?? uri.queryParameters['id'];
      if (userId != null && userId.trim().isNotEmpty) {
        return userId.trim();
      }
      final userIndex = uri.pathSegments.indexWhere(
        (part) => part == 'user' || part == 'profile',
      );
      if (userIndex >= 0 && userIndex + 1 < uri.pathSegments.length) {
        return Uri.decodeComponent(uri.pathSegments[userIndex + 1]).trim();
      }
    }
    return text.startsWith('nexus_user:') ? text.substring(11).trim() : '';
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

    try {
      final service = PrivacyService();
      final ok = willBlock
          ? await service.blockUser(contact.userId)
          : await service.unblockUser(contact.userId);
      if (!mounted) return;
      if (!ok) {
        _showSnackBar(
          willBlock
              ? (_isRussian
                    ? 'Не удалось заблокировать контакт'
                    : 'Failed to block contact')
              : (_isRussian
                    ? 'Не удалось разблокировать контакт'
                    : 'Failed to unblock contact'),
          isError: true,
        );
        return;
      }
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        willBlock
            ? (_isRussian
                  ? 'Не удалось заблокировать контакт'
                  : 'Failed to block contact')
            : (_isRussian
                  ? 'Не удалось разблокировать контакт'
                  : 'Failed to unblock contact'),
        isError: true,
      );
      return;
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
  Future<void> _showContactMenu(ContactEntry contact) async {
    final action = await showLifecycleSafeModalBottomSheet<_ContactMenuAction>(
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
                onTap: () => Navigator.pop(ctx, _ContactMenuAction.message),
              ),
              const Divider(height: 0),
            ],

            ListTile(
              leading: const Icon(Icons.edit_outlined, color: Colors.blue),
              title: Text(_isRussian ? 'Переименовать' : 'Rename'),
              subtitle: Text(
                _isRussian
                    ? 'Имя изменится только у вас'
                    : 'Only you will see this name',
              ),
              onTap: () => Navigator.pop(ctx, _ContactMenuAction.rename),
            ),
            const Divider(height: 0),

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
              onTap: () => Navigator.pop(ctx, _ContactMenuAction.toggleBlock),
            ),
            const Divider(height: 0),

            // Удалить
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: Text(
                _isRussian ? 'Удалить контакт' : 'Delete contact',
                style: const TextStyle(color: Colors.red),
              ),
              onTap: () => Navigator.pop(ctx, _ContactMenuAction.delete),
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
    if (!mounted || action == null) return;
    switch (action) {
      case _ContactMenuAction.message:
        await _openChat(contact);
      case _ContactMenuAction.rename:
        await _renameContact(contact);
      case _ContactMenuAction.toggleBlock:
        await _toggleBlock(contact);
      case _ContactMenuAction.delete:
        await _deleteContact(contact);
    }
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
      appBar: SettingsPageAppBar(
        title: isRussian ? 'Контакты' : 'Contacts',
        showBack: false,
        centerTitle: !_isSearching,
        titleSpacing: _isSearching ? 12 : NavigationToolbar.kMiddleSpacing,
        titleWidget: _isSearching
            ? Row(
                children: [
                  Expanded(
                    child: NexusGlassSearchField(
                      controller: _searchController,
                      autofocus: true,
                      height: 44,
                      hintText: isRussian
                          ? 'Поиск контактов...'
                          : 'Search contacts...',
                    ),
                  ),
                  const SizedBox(width: 10),
                  NexusGlassIconButton(
                    icon: Icons.close_rounded,
                    tooltip: isRussian ? 'Закрыть поиск' : 'Close search',
                    onPressed: _stopSearch,
                    size: 44,
                  ),
                ],
              )
            : null,
        actions: [
          if (!_isSearching)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ContactToolbarButton(
                    tooltip: isRussian ? 'Сканировать QR' : 'Scan QR',
                    icon: Icons.qr_code_scanner_rounded,
                    onTap: _scanUserQr,
                  ),
                  const SizedBox(width: 6),
                  _ContactToolbarButton(
                    tooltip: isRussian ? 'Поиск' : 'Search',
                    icon: Icons.search_rounded,
                    onTap: _startSearch,
                  ),
                ],
              ),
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
