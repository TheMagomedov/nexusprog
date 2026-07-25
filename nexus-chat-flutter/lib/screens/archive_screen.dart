import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/chat.dart';
import '../providers/locale_provider.dart';
import '../widgets/chat_tile.dart';
import '../widgets/native_liquid_glass_controls.dart';
import 'chat_screen.dart';

class ArchiveScreen extends StatefulWidget {
  final List<Chat> archivedChats;
  final Future<bool> Function(Chat chat)? onUnarchive;

  const ArchiveScreen({
    super.key,
    required this.archivedChats,
    this.onUnarchive,
  });

  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends State<ArchiveScreen> {
  late List<Chat> _chats;

  @override
  void initState() {
    super.initState();
    _chats = List.from(widget.archivedChats);
  }

  @override
  void didUpdateWidget(covariant ArchiveScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.archivedChats, widget.archivedChats)) {
      _chats = List.from(widget.archivedChats);
    }
  }

  Future<void> _unarchive(Chat chat) async {
    var ok = true;
    if (widget.onUnarchive != null) {
      ok = await widget.onUnarchive!(chat);
    }
    if (!ok) {
      if (!mounted) return;
      final isRussian =
          Provider.of<LocaleProvider>(
            context,
            listen: false,
          ).locale.languageCode ==
          'ru';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isRussian
                ? 'Не удалось вернуть чат из архива'
                : 'Could not restore chat from archive',
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    if (mounted) {
      setState(() => _chats.removeWhere((c) => c.id == chat.id));
    }
  }

  void _openChat(Chat chat) {
    // The destination viewport owns read advancement; opening this route does
    // not prove that any message was actually visible.
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);
    final localeProvider = Provider.of<LocaleProvider>(context);
    final isRussian = localeProvider.locale.languageCode == 'ru';

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 64,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: NativeLiquidGlassIconButton(
              symbol: 'chevron.left',
              fallbackIcon: CupertinoIcons.chevron_back,
              tooltip: isRussian ? 'Назад' : 'Back',
              onPressed: () => Navigator.maybePop(context),
              size: 42,
            ),
          ),
        ),
        title: Text(
          isRussian ? 'Архив' : 'Archive',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.25,
            color: theme.colorScheme.onSurface,
          ),
        ),
        centerTitle: true,
        backgroundColor: theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: _chats.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 24, 32, 96),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 76,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const NativeLiquidGlassSurface(
                            width: 76,
                            height: 76,
                            borderRadius: BorderRadius.all(Radius.circular(24)),
                          ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(24),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.white.withValues(
                                    alpha: isDark ? 0.10 : 0.34,
                                  ),
                                  theme.colorScheme.primary.withValues(
                                    alpha: isDark ? 0.09 : 0.06,
                                  ),
                                ],
                              ),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.13)
                                    : Colors.white.withValues(alpha: 0.65),
                              ),
                            ),
                          ),
                          Icon(
                            CupertinoIcons.archivebox,
                            size: 31,
                            color: theme.colorScheme.primary,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      isRussian ? 'Архив пуст' : 'Archive is empty',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.25,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isRussian
                          ? 'Здесь появятся чаты, которые вы отправите в архив'
                          : 'Chats you move to the archive will appear here',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        fontWeight: FontWeight.w400,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.52,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.only(top: 0, bottom: 80),
              itemCount: _chats.length,
              itemBuilder: (context, index) {
                final chat = _chats[index];
                return Dismissible(
                  key: ValueKey(chat.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: const Color(0xFF66BB6A),
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.unarchive_outlined,
                          color: Colors.white,
                          size: 26,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isRussian ? 'Вернуть' : 'Restore',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  confirmDismiss: (_) async {
                    await _unarchive(chat);
                    return false;
                  },
                  child: ChatTile(chat: chat, onTap: () => _openChat(chat)),
                );
              },
            ),
    );
  }
}
