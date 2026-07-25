import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/chat.dart';
import '../providers/locale_provider.dart';
import '../widgets/chat_tile.dart';
import 'chat_screen.dart';

class ArchiveScreen extends StatefulWidget {
  final List<Chat> archivedChats;
  final Future<void> Function(Chat chat)? onUnarchive;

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

  Future<void> _unarchive(Chat chat) async {
    if (widget.onUnarchive != null) {
      await widget.onUnarchive!(chat);
    }
    if (mounted) {
      setState(() => _chats.removeWhere((c) => c.id == chat.id));
    }
  }

  void _openChat(Chat chat) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final localeProvider = Provider.of<LocaleProvider>(context);
    final isRussian = localeProvider.locale.languageCode == 'ru';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isRussian ? 'Архив' : 'Archive',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        backgroundColor: isDark ? Colors.black.withAlpha(200) : Colors.white,
        elevation: 0,
      ),
      body: _chats.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.archive_outlined,
                    size: 80,
                    color: isDark ? Colors.white38 : Colors.grey.shade400,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    isRussian ? 'Архив пуст' : 'Archive is empty',
                    style: TextStyle(
                      fontSize: 18,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
                ],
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
