import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/locale_provider.dart';
import '../services/auth_service.dart';
import '../services/api_config.dart';
import '../services/chat_service.dart';
import '../models/chat.dart';
import '../models/user.dart';
import '../widgets/avatar.dart';
import '../widgets/call_type_picker_sheet.dart';
import '../widgets/empty_state.dart';
import '../widgets/liquid_glass_controls.dart';
import '../widgets/lifecycle_safe_modal.dart';
import '../widgets/settings_material.dart';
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

  Future<void> _showCallTypeSheet(CallHistoryItem item) async {
    if (!_canRepeatCall(item)) {
      final isRu =
          Provider.of<LocaleProvider>(
            context,
            listen: false,
          ).locale.languageCode ==
          'ru';
      _showSnackBar(
        isRu ? 'Звонок недоступен' : 'Call unavailable',
        isError: true,
      );
      return;
    }
    final isRu =
        Provider.of<LocaleProvider>(
          context,
          listen: false,
        ).locale.languageCode ==
        'ru';
    final selectedVideo = await showCallTypePickerSheet(
      context: context,
      isRussian: isRu,
    );
    if (selectedVideo == null || !mounted) return;
    await _startCall(item, selectedVideo);
  }

  bool _canRepeatCall(CallHistoryItem item) {
    final currentUserId =
        Provider.of<AuthService>(
          context,
          listen: false,
        ).currentUser?.id.trim() ??
        '';
    final peerId = item.peerId.trim();
    return item.chatId.trim().isNotEmpty &&
        peerId.isNotEmpty &&
        currentUserId.isNotEmpty &&
        peerId != currentUserId;
  }

  Future<void> _startCall(CallHistoryItem item, bool isVideo) async {
    final isRu =
        Provider.of<LocaleProvider>(
          context,
          listen: false,
        ).locale.languageCode ==
        'ru';
    final currentUserId =
        Provider.of<AuthService>(
          context,
          listen: false,
        ).currentUser?.id.trim() ??
        '';
    final peerId = item.peerId.trim();
    if (peerId.isEmpty || currentUserId.isEmpty || peerId == currentUserId) {
      _showSnackBar(
        isRu ? 'Звонок недоступен' : 'Call unavailable',
        isError: true,
      );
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
            participantIds: [currentUserId, peerId],
          ),
          peerId: peerId,
          isVideo: isVideo,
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

  Future<void> _clearCallHistory(bool isRu) async {
    if (_calls.isEmpty) return;
    final confirmed = await showLifecycleSafeDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.52),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: TransientGlassPanel(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SettingsIconBadge(
                icon: CupertinoIcons.trash,
                color: Colors.redAccent,
                size: 48,
                iconSize: 23,
              ),
              const SizedBox(height: 14),
              Text(
                isRu ? 'Очистить историю звонков?' : 'Clear call history?',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  height: 1.18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.25,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                isRu
                    ? 'История звонков исчезнет только у вас.'
                    : 'Call history will be removed only for you.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(isRu ? 'Отмена' : 'Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: Colors.redAccent,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(isRu ? 'Очистить' : 'Clear'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final auth = Provider.of<AuthService>(context, listen: false);
    final ok = await ChatService(authService: auth).clearCallHistory();
    if (!mounted) return;
    if (ok) {
      setState(() => _calls = []);
      _showSnackBar(isRu ? 'История звонков очищена' : 'Call history cleared');
    } else {
      _showSnackBar(
        isRu ? 'Не удалось очистить историю' : 'Could not clear history',
        isError: true,
      );
    }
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
        toolbarHeight: 64,
        actions: [
          if (_calls.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: LiquidGlassRoundButton(
                icon: CupertinoIcons.trash,
                symbol: 'trash',
                tooltip: isRu ? 'Очистить историю' : 'Clear history',
                onPressed: () => _clearCallHistory(isRu),
                size: 44,
                tintColor: Colors.redAccent,
              ),
            ),
        ],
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
    return EmptyStatePlaceholder(
      icon: Icons.call_rounded,
      title: isRu ? 'Нет звонков' : 'No calls yet',
      subtitle: isRu
          ? 'История звонков появится здесь'
          : 'Call history will appear here',
      gradient: isDark
          ? const [Color(0xFF1E88E5), Color(0xFF7B1FA2)]
          : const [Color(0xFF1565C0), Color(0xFF6A1B9A)],
    );
  }

  // ─────────────────────────────────────────────
  // 📋 Список звонков
  // ─────────────────────────────────────────────
  Widget _buildList(bool isRu, bool isDark) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
      itemCount: _calls.length,
      itemBuilder: (context, index) {
        final call = _calls[index];
        return _buildCallTile(call, isRu, isDark);
      },
    );
  }

  Widget _buildCallTile(CallHistoryItem call, bool isRu, bool isDark) {
    final isVideo = call.type == 'video';
    final canRepeatCall = _canRepeatCall(call);
    final directionIcon = call.isIncoming
        ? Icons.call_received_rounded
        : Icons.call_made_rounded;
    final missed = call.status == 'missed' || call.status == 'canceled';
    final directionColor = missed
        ? Colors.red
        : (call.isIncoming ? Colors.green : Colors.blue);

    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: DeepSettingsMaterial(
        borderRadius: BorderRadius.circular(22),
        onTap: canRepeatCall ? () => _showCallTypeSheet(call) : null,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            _buildParticipantAvatars(call, isVideo, directionColor),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    call.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(directionIcon, size: 14, color: directionColor),
                      const SizedBox(width: 5),
                      Expanded(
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
            if (canRepeatCall) ...[
              const SizedBox(width: 9),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: isDark ? 0.12 : 0.09),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.14),
                  ),
                ),
                child: Icon(
                  isVideo
                      ? CupertinoIcons.video_camera_solid
                      : CupertinoIcons.phone_fill,
                  color: Colors.green,
                  size: 19,
                ),
              ),
            ],
          ],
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
