import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/locale_provider.dart';
import '../services/auth_service.dart';
import '../services/api_config.dart';
import '../services/chat_service.dart';
import '../models/chat.dart';
import '../models/user.dart';
import '../widgets/avatar.dart';
import 'call_screen.dart';

// ─────────────────────────────────────────────
// 📞 История звонков
// ─────────────────────────────────────────────
class CallHistoryItem {
  final String callId;
  final String name;
  final String time;
  final String type; // 'audio' | 'video'
  final bool isIncoming;
  final String status;
  final int? durationSeconds;
  final String chatId;
  final String peerId;
  final String? avatarUrl;
  final String callerName;
  final String? callerAvatarUrl;
  final String calleeName;
  final String? calleeAvatarUrl;

  const CallHistoryItem({
    required this.callId,
    required this.name,
    required this.time,
    required this.type,
    required this.isIncoming,
    required this.status,
    this.durationSeconds,
    required this.chatId,
    required this.peerId,
    this.avatarUrl,
    required this.callerName,
    this.callerAvatarUrl,
    required this.calleeName,
    this.calleeAvatarUrl,
  });
}

// ─────────────────────────────────────────────
// 📱 CallsScreen
// ─────────────────────────────────────────────
class CallsScreen extends StatefulWidget {
  const CallsScreen({super.key});

  @override
  State<CallsScreen> createState() => _CallsScreenState();
}

class _CallsScreenState extends State<CallsScreen> {
  List<CallHistoryItem> _calls = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadCalls();
  }

  Future<void> _loadCalls() async {
    final isRu =
        Provider.of<LocaleProvider>(
          context,
          listen: false,
        ).locale.languageCode ==
        'ru';
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    final raw = await service.getCallHistory();
    if (!mounted) return;
    setState(() {
      _calls = raw
          .map((item) => _parseCall(item, isRu, auth.currentUser))
          .toList();
      _isLoading = false;
    });
  }

  CallHistoryItem _parseCall(
    Map<String, dynamic> item,
    bool isRu,
    User? currentUser,
  ) {
    final startedAt = DateTime.tryParse(
      item['started_at']?.toString() ?? '',
    )?.toLocal();
    final incoming = item['direction']?.toString() == 'incoming';
    final fallbackName = isRu ? 'Пользователь' : 'User';
    final currentName = currentUser?.displayName.trim().isNotEmpty == true
        ? currentUser!.displayName.trim()
        : (isRu ? 'Вы' : 'You');

    final peerName = _firstText([
      item['peer_display_name'],
      item['peer_name'],
      incoming ? item['from_display_name'] : item['to_display_name'],
    ]);
    final callerName = _firstText([
      item['from_display_name'],
      item['caller_display_name'],
      item['caller_name'],
      incoming ? peerName : currentName,
    ]);
    final calleeName = _firstText([
      item['to_display_name'],
      item['callee_display_name'],
      item['callee_name'],
      incoming ? currentName : peerName,
    ]);
    final peerAvatar = _firstUrl([
      item['peer_avatar_url'],
      incoming ? item['from_avatar_url'] : item['to_avatar_url'],
    ]);

    return CallHistoryItem(
      callId: item['call_id']?.toString() ?? '',
      name: peerName.isNotEmpty ? peerName : fallbackName,
      time: _formatCallTime(startedAt, isRu),
      type: item['call_type']?.toString() == 'video' ? 'video' : 'audio',
      isIncoming: incoming,
      status: item['status']?.toString() ?? 'initiated',
      durationSeconds: _toInt(item['duration_seconds']),
      chatId: 'call_${item['call_id'] ?? item['peer_id'] ?? ''}',
      peerId: item['peer_id']?.toString() ?? '',
      avatarUrl: peerAvatar,
      callerName: callerName.isNotEmpty ? callerName : fallbackName,
      callerAvatarUrl: _firstUrl([
        item['from_avatar_url'],
        item['caller_avatar_url'],
        incoming ? peerAvatar : currentUser?.avatarUrl,
      ]),
      calleeName: calleeName.isNotEmpty ? calleeName : fallbackName,
      calleeAvatarUrl: _firstUrl([
        item['to_avatar_url'],
        item['callee_avatar_url'],
        incoming ? currentUser?.avatarUrl : peerAvatar,
      ]),
    );
  }

  String _firstText(List<dynamic> values) {
    for (final value in values) {
      final text = value?.toString().trim() ?? '';
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  String? _firstUrl(List<dynamic> values) {
    for (final value in values) {
      final raw = value?.toString().trim() ?? '';
      if (raw.isEmpty) continue;
      final url =
          raw.startsWith('http://') ||
              raw.startsWith('https://') ||
              raw.contains(':\\') ||
              (raw.startsWith('/') &&
                  !raw.startsWith('/static') &&
                  !raw.startsWith('/uploads'))
          ? raw
          : ApiConfig.absoluteUrl(raw);
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  int? _toInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  String _formatCallTime(DateTime? date, bool isRu) {
    if (date == null) return '';
    final now = DateTime.now();
    final diff = now.difference(date);
    if (diff.inMinutes < 1) return isRu ? 'только что' : 'just now';
    if (diff.inHours < 1) {
      return isRu ? '${diff.inMinutes} мин назад' : '${diff.inMinutes}m ago';
    }
    if (diff.inDays < 1) {
      return isRu ? '${diff.inHours} ч назад' : '${diff.inHours}h ago';
    }
    return '${date.day.toString().padLeft(2, '0')}.'
        '${date.month.toString().padLeft(2, '0')}.'
        '${date.year}';
  }

  Future<void> _startCall(CallHistoryItem item, bool isVideo) async {
    if (item.peerId.isEmpty) {
      _showSnackBar('Нет данных собеседника', isError: true);
      return;
    }
    final auth = Provider.of<AuthService>(context, listen: false);
    final service = ChatService(authService: auth);
    // Уведомляем сервер — он шлёт incoming_call получателю.
    String? callId;
    try {
      final start = await service.startCall(
        toUserId: item.peerId,
        callType: isVideo ? 'video' : 'audio',
      );
      if (start == null) {
        if (mounted) _showSnackBar('Не удалось начать звонок', isError: true);
        return;
      }
      callId = start['call_id']?.toString();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CallScreen(
          chat: Chat(
            id: item.chatId,
            type: 'personal',
            name: item.name,
            avatarUrl: item.avatarUrl,
            participantIds: [item.peerId],
          ),
          peerId: item.peerId,
          isVideo: isVideo,
          callId: callId,
        ),
      ),
    ).then((_) => _loadCalls());
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        backgroundColor: isError ? Colors.red.shade700 : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final localeProvider = Provider.of<LocaleProvider>(context);
    final isRu = localeProvider.locale.languageCode == 'ru';

    return Scaffold(
      appBar: AppBar(
        title: Text(isRu ? 'Звонки' : 'Calls'),
        centerTitle: true,
        automaticallyImplyLeading: false,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _calls.isEmpty
          ? _buildEmpty(isRu, isDark)
          : RefreshIndicator(
              onRefresh: _loadCalls,
              child: _buildList(isRu, isDark),
            ),
    );
  }

  // ─────────────────────────────────────────────
  // 📭 Пустой экран
  // ─────────────────────────────────────────────
  Widget _buildEmpty(bool isRu, bool isDark) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isDark
                    ? [const Color(0xFF1E88E5), const Color(0xFF7B1FA2)]
                    : [const Color(0xFF1565C0), const Color(0xFF6A1B9A)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF1E88E5).withAlpha(60),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Icon(
              Icons.call_rounded,
              color: Colors.white,
              size: 38,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            isRu ? 'Нет звонков' : 'No calls yet',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : const Color(0xFF1A1A2E),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isRu
                ? 'История звонков появится здесь'
                : 'Call history will appear here',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // 📋 Список звонков
  // ─────────────────────────────────────────────
  Widget _buildList(bool isRu, bool isDark) {
    return ListView.builder(
      padding: const EdgeInsets.only(top: 16),
      itemCount: _calls.length,
      itemBuilder: (context, index) {
        final call = _calls[index];
        return _buildCallTile(call, isRu, isDark);
      },
    );
  }

  Widget _buildCallTile(CallHistoryItem call, bool isRu, bool isDark) {
    final isVideo = call.type == 'video';
    final directionIcon = call.isIncoming
        ? Icons.call_received_rounded
        : Icons.call_made_rounded;
    final missed = call.status == 'missed' || call.status == 'canceled';
    final directionColor = missed
        ? Colors.red
        : (call.isIncoming ? Colors.green : Colors.blue);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: isDark ? const Color(0xFF161622) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _startCall(call, isVideo),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                _buildParticipantAvatars(call, isVideo, directionColor),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        call.name,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(directionIcon, size: 13, color: directionColor),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${_statusText(call, isRu)} · '
                              '${_routeText(call, isRu)} · ${call.time}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.green.withAlpha(25),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                    color: Colors.green,
                    size: 18,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildParticipantAvatars(
    CallHistoryItem call,
    bool isVideo,
    Color directionColor,
  ) {
    final firstName = call.isIncoming ? call.callerName : call.calleeName;
    final firstAvatar = call.isIncoming
        ? call.callerAvatarUrl
        : call.calleeAvatarUrl;
    final secondName = call.isIncoming ? call.calleeName : call.callerName;
    final secondAvatar = call.isIncoming
        ? call.calleeAvatarUrl
        : call.callerAvatarUrl;

    return SizedBox(
      width: 66,
      height: 52,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 2,
            child: Avatar(url: firstAvatar, name: firstName, radius: 22),
          ),
          Positioned(
            left: 26,
            top: 2,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                shape: BoxShape.circle,
              ),
              child: Avatar(url: secondAvatar, name: secondName, radius: 22),
            ),
          ),
          Positioned(
            left: 22,
            bottom: 0,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: directionColor,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  width: 2,
                ),
              ),
              child: Icon(
                isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                color: Colors.white,
                size: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _routeText(CallHistoryItem call, bool isRu) {
    final me = isRu ? 'Вы' : 'You';
    return call.isIncoming ? '${call.name} → $me' : '$me → ${call.name}';
  }

  String _statusText(CallHistoryItem call, bool isRu) {
    if (call.status == 'completed' && (call.durationSeconds ?? 0) > 0) {
      final duration = Duration(seconds: call.durationSeconds!);
      final minutes = duration.inMinutes
          .remainder(60)
          .toString()
          .padLeft(2, '0');
      final seconds = duration.inSeconds
          .remainder(60)
          .toString()
          .padLeft(2, '0');
      return '$minutes:$seconds';
    }
    switch (call.status) {
      case 'missed':
        return isRu ? 'Пропущенный' : 'Missed';
      case 'declined':
        return isRu ? 'Отклонён' : 'Declined';
      case 'canceled':
        return isRu ? 'Отменён' : 'Canceled';
      case 'unavailable':
        return isRu ? 'Не в сети' : 'Offline';
      default:
        return call.isIncoming
            ? (isRu ? 'Входящий' : 'Incoming')
            : (isRu ? 'Исходящий' : 'Outgoing');
    }
  }
}
