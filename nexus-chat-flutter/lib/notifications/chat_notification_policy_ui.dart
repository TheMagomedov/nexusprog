import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../design_system/nexus_glass.dart';
import '../nexus_system/tokens.dart';
import '../services/push_service.dart';
import 'chat_notification_policy.dart';
import 'chat_notification_policy_coordinator.dart';

/// Single owner for transient chat-row swipe state. It deliberately does not
/// live in Chat or persist anywhere, so list refreshes cannot reopen actions.
class ChatSwipeSession extends ChangeNotifier {
  ChatSwipeSession._();
  static final ChatSwipeSession instance = ChatSwipeSession._();
  String? openChatId;
  String? draggingChatId;

  /// One row owns the horizontal interaction from pointer-down until the row
  /// is either fully open or closed. This removes the transient "no owner"
  /// state that previously let two rows remain revealed at once.
  String? get activeChatId => draggingChatId ?? openChatId;

  bool owns(String chatId) => activeChatId == chatId;

  void begin(String chatId) {
    if (draggingChatId == chatId) return;
    openChatId = null;
    draggingChatId = chatId;
    notifyListeners();
  }

  void open(String chatId) {
    openChatId = chatId;
    draggingChatId = null;
    notifyListeners();
  }

  void close({String? ifOwnedBy}) {
    if (ifOwnedBy != null && activeChatId != ifOwnedBy) return;
    if (openChatId == null && draggingChatId == null) return;
    openChatId = null;
    draggingChatId = null;
    notifyListeners();
  }

  void reset() => close();
}

class ChatRowSwipeActions extends StatefulWidget {
  const ChatRowSwipeActions({
    super.key,
    required this.child,
    required this.muted,
    required this.onMuteAction,
    this.chatId = '',
    this.onArchive,
    this.onFullSwipe,
    this.onProgress,
    this.enabled = true,
  });

  final Widget child;
  final String chatId;
  final bool muted;
  final VoidCallback onMuteAction;
  final VoidCallback? onArchive;
  final VoidCallback? onFullSwipe;
  final ValueChanged<double>? onProgress;
  final bool enabled;

  @override
  State<ChatRowSwipeActions> createState() => _ChatRowSwipeActionsState();
}

class _ChatRowSwipeActionsState extends State<ChatRowSwipeActions>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _offset = 0;
  double _dragDistance = 0;
  bool _fullSwipeArmed = false;
  bool _hapticSent = false;
  ChatSwipeSession get _session => ChatSwipeSession.instance;

  String get _sessionKey => widget.chatId.isNotEmpty
      ? widget.chatId
      : 'local-row-${identityHashCode(this)}';

  double get _revealExtent => widget.onArchive == null ? 74 : 148;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (mounted) setState(() => _offset = _controller.value);
      });
    _session.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    if (!mounted || _session.owns(_sessionKey)) return;
    if (_offset.abs() > 0.1) _animateTo(0);
  }

  @override
  void dispose() {
    _controller.dispose();
    _session.removeListener(_sessionChanged);
    super.dispose();
  }

  double _directionSign(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl ? 1 : -1;

  void _onDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _controller.stop();
    _session.begin(_sessionKey);
    _dragDistance = _offset.abs();
    _fullSwipeArmed = false;
    _hapticSent = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    final sign = _directionSign(context);
    final logicalDelta = details.delta.dx * sign;
    _dragDistance = math.max(0, _dragDistance + logicalDelta);
    final width = context.size?.width ?? 360;
    final fullThreshold = math.min(width * 0.68, 260.0);
    final nextVisual = math.min(_dragDistance, _revealExtent + 12);
    setState(() {
      _offset = sign * nextVisual;
      _fullSwipeArmed =
          widget.onFullSwipe != null && _dragDistance >= fullThreshold;
    });
    final progress = (_dragDistance / fullThreshold).clamp(0.0, 1.0);
    widget.onProgress?.call(progress);
    if (_fullSwipeArmed && !_hapticSent) {
      _hapticSent = true;
      unawaited(NexusHapticTokens.perform(NexusHaptic.medium));
    } else if (!_fullSwipeArmed) {
      _hapticSent = false;
    }
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.enabled) return;
    final sign = _directionSign(context);
    final logicalVelocity = details.velocity.pixelsPerSecond.dx * sign;
    final commit = _fullSwipeArmed || logicalVelocity > 920;
    if (commit && widget.onFullSwipe != null) {
      _session.close(ifOwnedBy: _sessionKey);
      widget.onFullSwipe!();
      _animateTo(0);
      return;
    }
    final reveal = _dragDistance > _revealExtent * 0.32;
    if (reveal) {
      _session.open(_sessionKey);
      _animateTo(sign * _revealExtent);
    } else {
      _session.close(ifOwnedBy: _sessionKey);
      _animateTo(0);
    }
  }

  void _onDragCancel() {
    _session.close(ifOwnedBy: _sessionKey);
    _animateTo(0);
  }

  void _animateTo(double target) {
    _controller.value = _offset;
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    _controller.animateTo(
      target,
      duration: reduceMotion ? Duration.zero : NexusMotionTokens.control,
      curve: reduceMotion ? Curves.linear : NexusMotionTokens.emphasized,
    );
    widget.onProgress?.call(target == 0 ? 0 : 1);
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final progress = (_offset.abs() / _revealExtent).clamp(0.0, 1.0);
    final actions = <Widget>[
      _ChatSwipeAction(
        width: 74,
        icon: widget.muted
            ? CupertinoIcons.bell_fill
            : CupertinoIcons.bell_slash_fill,
        label: widget.muted ? 'Включить' : 'Без звука',
        color: const Color(0xFF171A20),
        iconColor: widget.muted
            ? const Color(0xFF0A84FF)
            : const Color(0xFFFFB340),
        progress: progress,
        onTap: () {
          _session.close(ifOwnedBy: _sessionKey);
          _animateTo(0);
          widget.onMuteAction();
        },
      ),
      if (widget.onArchive != null)
        _ChatSwipeAction(
          width: 74,
          icon: CupertinoIcons.archivebox_fill,
          label: 'Архив',
          color: const Color(0xFF171A20),
          iconColor: const Color(0xFF4AA3FF),
          progress: progress,
          onTap: () {
            _session.close(ifOwnedBy: _sessionKey);
            _animateTo(0);
            widget.onArchive!();
          },
        ),
    ];
    return ClipRect(
      child: Stack(
        fit: StackFit.loose,
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              excluding: _offset.abs() <= 0.5,
              child: IgnorePointer(
                ignoring: _offset.abs() <= 0.5,
                child: Opacity(
                  opacity: (progress * 1.55).clamp(0.0, 1.0),
                  child: Align(
                    alignment: rtl
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      textDirection: rtl
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      children: actions,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(_offset, 0),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: _onDragStart,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onHorizontalDragCancel: _onDragCancel,
              child: Stack(
                children: <Widget>[
                  AbsorbPointer(
                    absorbing: _offset.abs() > 0.5,
                    child: widget.child,
                  ),
                  if (_offset.abs() > 0.5)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _session.close(ifOwnedBy: _sessionKey);
                          _animateTo(0);
                        },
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

class _ChatSwipeAction extends StatelessWidget {
  const _ChatSwipeAction({
    required this.width,
    required this.icon,
    required this.label,
    required this.color,
    required this.iconColor,
    required this.progress,
    required this.onTap,
  });

  final double width;
  final IconData icon;
  final String label;
  final Color color;
  final Color iconColor;
  final double progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = NexusGlassEnvironment.of(context).reduceMotion;
    return Semantics(
      button: true,
      label: label,
      child: SizedBox(
        width: width,
        child: Material(
          color: color,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Transform.scale(
                    scale: reduceMotion ? 1 : 0.75 + progress * 0.25,
                    child: Icon(icon, color: iconColor, size: 20),
                  ),
                  const SizedBox(height: 3),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.86),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum ChatMuteMenuAction { preset, custom, unmute, settings }

@immutable
class ChatMuteMenuResult {
  const ChatMuteMenuResult(this.action, {this.preset});
  final ChatMuteMenuAction action;
  final MuteDurationPreset? preset;
}

abstract final class ChatMuteMenu {
  static Future<ChatMuteMenuResult?> show(
    BuildContext context, {
    required ChatNotificationPolicy policy,
    required DateTime serverNow,
    bool isRussian = true,
  }) => showModalBottomSheet<ChatMuteMenuResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (sheetContext) => SafeArea(
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: NexusGlassSurface(
        borderRadius: BorderRadius.circular(NexusCornerTokens.sheet),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      sheetContext,
                    ).colorScheme.onSurface.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  policy.isMutedAt(serverNow)
                      ? (isRussian
                            ? 'Уведомления отключены'
                            : 'Notifications are muted')
                      : (isRussian
                            ? 'Отключить уведомления'
                            : 'Mute notifications'),
                  style: NexusTypographyTokens.headline.copyWith(
                    color: Theme.of(sheetContext).colorScheme.onSurface,
                  ),
                ),
              ),
              if (policy.isMutedAt(serverNow))
                _menuRow(
                  sheetContext,
                  icon: CupertinoIcons.bell_fill,
                  title: isRussian
                      ? 'Включить уведомления'
                      : 'Turn notifications on',
                  onTap: () => Navigator.pop(
                    sheetContext,
                    const ChatMuteMenuResult(ChatMuteMenuAction.unmute),
                  ),
                ),
              if (policy.isMutedAt(serverNow)) ...<Widget>[
                Divider(
                  height: 9,
                  indent: 16,
                  endIndent: 16,
                  color: Theme.of(
                    sheetContext,
                  ).colorScheme.onSurface.withValues(alpha: 0.10),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 3),
                  child: Text(
                    isRussian ? 'Изменить срок' : 'Change duration',
                    style: NexusTypographyTokens.metadata.copyWith(
                      color: Theme.of(
                        sheetContext,
                      ).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              ...<({MuteDurationPreset preset, String ru, String en})>[
                (
                  preset: MuteDurationPreset.oneHour,
                  ru: 'На 1 час',
                  en: 'For 1 hour',
                ),
                (
                  preset: MuteDurationPreset.eightHours,
                  ru: 'На 8 часов',
                  en: 'For 8 hours',
                ),
                (
                  preset: MuteDurationPreset.oneDay,
                  ru: 'На 1 день',
                  en: 'For 1 day',
                ),
                (
                  preset: MuteDurationPreset.twoDays,
                  ru: 'На 2 дня',
                  en: 'For 2 days',
                ),
                (
                  preset: MuteDurationPreset.oneWeek,
                  ru: 'На неделю',
                  en: 'For 1 week',
                ),
                (
                  preset: MuteDurationPreset.forever,
                  ru: 'Навсегда',
                  en: 'Forever',
                ),
              ].map(
                (item) => _menuRow(
                  sheetContext,
                  icon: _presetIcon(item.preset),
                  title: isRussian ? item.ru : item.en,
                  onTap: () {
                    unawaited(NexusHapticTokens.perform(NexusHaptic.selection));
                    Navigator.pop(
                      sheetContext,
                      ChatMuteMenuResult(
                        ChatMuteMenuAction.preset,
                        preset: item.preset,
                      ),
                    );
                  },
                ),
              ),
              _menuRow(
                sheetContext,
                icon: CupertinoIcons.calendar,
                title: isRussian ? 'Настроить' : 'Custom',
                onTap: () => Navigator.pop(
                  sheetContext,
                  const ChatMuteMenuResult(ChatMuteMenuAction.custom),
                ),
              ),
              _menuRow(
                sheetContext,
                icon: CupertinoIcons.gear,
                title: isRussian
                    ? 'Настройки уведомлений'
                    : 'Notification settings',
                onTap: () => Navigator.pop(
                  sheetContext,
                  const ChatMuteMenuResult(ChatMuteMenuAction.settings),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  static Widget _menuRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) => Material(
    type: MaterialType.transparency,
    child: ListTile(
      minTileHeight: 48,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(NexusCornerTokens.compact),
      ),
      minLeadingWidth: 28,
      leading: Icon(icon, size: 21),
      title: Text(
        title,
        style: NexusTypographyTokens.body.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
      onTap: onTap,
    ),
  );

  static IconData _presetIcon(MuteDurationPreset preset) => switch (preset) {
    MuteDurationPreset.oneHour => CupertinoIcons.clock,
    MuteDurationPreset.eightHours => CupertinoIcons.moon_stars,
    MuteDurationPreset.oneDay => CupertinoIcons.sunset,
    MuteDurationPreset.twoDays => CupertinoIcons.calendar_today,
    MuteDurationPreset.oneWeek => CupertinoIcons.calendar,
    MuteDurationPreset.forever => CupertinoIcons.bell_slash_fill,
    MuteDurationPreset.custom => CupertinoIcons.slider_horizontal_3,
  };
}

abstract final class ChatMuteDurationSheet {
  static Future<DateTime?> show(
    BuildContext context, {
    required DateTime serverNow,
    bool isRussian = true,
  }) => showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) =>
        _ChatMuteDurationContent(serverNow: serverNow, isRussian: isRussian),
  );
}

class _ChatMuteDurationContent extends StatefulWidget {
  const _ChatMuteDurationContent({
    required this.serverNow,
    required this.isRussian,
  });

  final DateTime serverNow;
  final bool isRussian;

  @override
  State<_ChatMuteDurationContent> createState() =>
      _ChatMuteDurationContentState();
}

class _ChatMuteDurationContentState extends State<_ChatMuteDurationContent> {
  late DateTime _selected = widget.serverNow.add(const Duration(days: 1));

  Future<void> _pickDate() async {
    final local = _selected.toLocal();
    final date = await showDatePicker(
      context: context,
      initialDate: local,
      firstDate: widget.serverNow.toLocal(),
      lastDate: widget.serverNow.toLocal().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    setState(() {
      _selected = DateTime(
        date.year,
        date.month,
        date.day,
        local.hour,
        local.minute,
      ).toUtc();
    });
  }

  Future<void> _pickTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selected.toLocal()),
    );
    if (time == null || !mounted) return;
    final local = _selected.toLocal();
    setState(() {
      _selected = DateTime(
        local.year,
        local.month,
        local.day,
        time.hour,
        time.minute,
      ).toUtc();
    });
  }

  @override
  Widget build(BuildContext context) {
    final valid = _selected.isAfter(widget.serverNow.toUtc());
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          12,
          12,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: NexusGlassSurface(
          borderRadius: BorderRadius.circular(NexusCornerTokens.sheet),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.isRussian
                    ? 'Отключить уведомления'
                    : 'Mute notifications',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickDate,
                      icon: const Icon(CupertinoIcons.calendar),
                      label: Text(_formatDate(_selected)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickTime,
                      icon: const Icon(CupertinoIcons.clock),
                      label: Text(_formatTime(_selected)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                widget.isRussian
                    ? 'Часовой пояс устройства: ${DateTime.now().timeZoneName}'
                    : 'Device time zone: ${DateTime.now().timeZoneName}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: valid
                    ? () => Navigator.pop(context, _selected)
                    : null,
                child: Text(
                  widget.isRussian
                      ? 'Отключить до ${_formatDate(_selected)}, ${_formatTime(_selected)}'
                      : 'Mute until ${_formatDate(_selected)}, ${_formatTime(_selected)}',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChatMuteStatusIcon extends StatelessWidget {
  const ChatMuteStatusIcon({
    super.key,
    required this.policy,
    required this.serverNow,
    this.size = 14,
  });

  final ChatNotificationPolicy policy;
  final DateTime serverNow;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!policy.isMutedAt(serverNow)) return const SizedBox.shrink();
    final label = policy.permanentlyMuted
        ? 'Уведомления отключены'
        : 'Без звука до ${_formatTime(policy.mutedUntil!)}';
    return Semantics(
      label: label,
      child: Tooltip(
        message: label,
        child: Icon(
          CupertinoIcons.bell_slash_fill,
          size: size,
          color: Theme.of(
            context,
          ).colorScheme.onSurface.withValues(alpha: 0.62),
        ),
      ),
    );
  }
}

abstract final class ChatMuteToast {
  static void show(
    BuildContext context, {
    required ChatNotificationPolicy policy,
    required DateTime serverNow,
    required VoidCallback onUndo,
    bool isRussian = true,
  }) {
    final muted = policy.isMutedAt(serverNow);
    final title = !muted
        ? (isRussian ? 'Уведомления включены' : 'Notifications enabled')
        : (isRussian ? 'Уведомления отключены' : 'Notifications muted');
    final subtitle = !muted
        ? null
        : policy.permanentlyMuted
        ? (isRussian ? 'Навсегда' : 'Forever')
        : (isRussian
              ? 'До ${_formatTime(policy.mutedUntil!)}'
              : 'Until ${_formatTime(policy.mutedUntil!)}');
    unawaited(NexusHapticTokens.perform(NexusHaptic.success));
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        backgroundColor: Colors.transparent,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          68 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        content: Semantics(
          liveRegion: true,
          label: subtitle == null ? title : '$title. $subtitle',
          child: NexusGlassSurface(
            borderRadius: BorderRadius.circular(NexusCornerTokens.control),
            padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
            child: Row(
              children: <Widget>[
                Icon(
                  muted
                      ? CupertinoIcons.bell_slash_fill
                      : CupertinoIcons.bell_fill,
                  size: 19,
                  color: muted
                      ? NexusColorTokens.warning
                      : NexusColorTokens.blue,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NexusTypographyTokens.caption.copyWith(
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NexusTypographyTokens.metadata.copyWith(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () {
                    messenger.hideCurrentSnackBar();
                    onUndo();
                  },
                  child: Text(isRussian ? 'Отменить' : 'Undo'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ChatNotificationProfileButton extends StatelessWidget {
  const ChatNotificationProfileButton({
    super.key,
    required this.policy,
    required this.serverNow,
    required this.onTap,
    this.isRussian = true,
  });

  final ChatNotificationPolicy policy;
  final DateTime serverNow;
  final VoidCallback onTap;
  final bool isRussian;

  @override
  Widget build(BuildContext context) {
    final muted = policy.isMutedAt(serverNow);
    final subtitle = !muted
        ? (isRussian ? 'Включены' : 'On')
        : policy.permanentlyMuted
        ? (isRussian ? 'Выключены' : 'Off')
        : (isRussian
              ? 'До ${_formatDate(policy.mutedUntil!)}, ${_formatTime(policy.mutedUntil!)}'
              : 'Until ${_formatDate(policy.mutedUntil!)}, ${_formatTime(policy.mutedUntil!)}');
    return Semantics(
      button: true,
      label: '${isRussian ? 'Уведомления' : 'Notifications'}, $subtitle',
      child: ListTile(
        leading: Icon(
          muted ? CupertinoIcons.bell_slash_fill : CupertinoIcons.bell_fill,
        ),
        title: Text(isRussian ? 'Уведомления' : 'Notifications'),
        subtitle: Text(subtitle),
        trailing: const Icon(CupertinoIcons.chevron_forward, size: 18),
        onTap: onTap,
      ),
    );
  }
}

class ChatNotificationSettingsScreen extends StatefulWidget {
  const ChatNotificationSettingsScreen({
    super.key,
    required this.coordinator,
    required this.chatId,
    required this.chatType,
    this.systemNotificationsEnabled,
    this.onOpenSystemSettings,
    this.isRussian = true,
  });

  final ChatNotificationPolicyCoordinator coordinator;
  final String chatId;
  final String chatType;
  final bool? systemNotificationsEnabled;
  final VoidCallback? onOpenSystemSettings;
  final bool isRussian;

  @override
  State<ChatNotificationSettingsScreen> createState() =>
      _ChatNotificationSettingsScreenState();
}

class _ChatNotificationSettingsScreenState
    extends State<ChatNotificationSettingsScreen> {
  ChatNotificationPolicy? _policy;
  bool _loading = true;
  bool _saving = false;
  bool _systemNotificationsEnabled = true;

  String _t(String ru, String en) => widget.isRussian ? ru : en;

  @override
  void initState() {
    super.initState();
    _systemNotificationsEnabled = widget.systemNotificationsEnabled ?? true;
    unawaited(_load());
    if (widget.systemNotificationsEnabled == null) {
      unawaited(_loadSystemPermission());
    }
  }

  Future<void> _loadSystemPermission() async {
    final enabled = await PushService.instance.areSystemNotificationsEnabled();
    if (mounted) setState(() => _systemNotificationsEnabled = enabled);
  }

  Future<void> _load() async {
    final policy = await widget.coordinator.ensurePolicy(widget.chatId);
    if (!mounted) return;
    setState(() {
      _policy = policy;
      _loading = false;
    });
  }

  Future<void> _apply(ChatNotificationPolicyPatch patch) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final next = await widget.coordinator.applyPatch(widget.chatId, patch);
      if (mounted) setState(() => _policy = next);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final policy = _policy;
    return Scaffold(
      appBar: AppBar(title: Text(_t('Уведомления', 'Notifications'))),
      body: _loading || policy == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                if (!_systemNotificationsEnabled)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: NexusGlassBanner(
                      icon: CupertinoIcons.exclamationmark_triangle_fill,
                      title: _t(
                        'Уведомления Nexus отключены в настройках iPhone',
                        'Nexus notifications are disabled in iPhone Settings',
                      ),
                      subtitle: _t(
                        'Нажмите, чтобы открыть Настройки',
                        'Tap to open Settings',
                      ),
                      onTap:
                          widget.onOpenSystemSettings ??
                          () => unawaited(openAppSettings()),
                    ),
                  ),
                SwitchListTile.adaptive(
                  title: Text(
                    _t('Включить уведомления', 'Enable notifications'),
                  ),
                  value: !policy.isMutedAt(widget.coordinator.serverNow),
                  onChanged: _saving
                      ? null
                      : (enabled) => enabled
                            ? _apply(ChatNotificationPolicyPatch.unmute())
                            : _apply(ChatNotificationPolicyPatch.muteForever()),
                ),
                ListTile(
                  title: Text(_t('Срок отключения', 'Mute duration')),
                  subtitle: Text(
                    policy.permanentlyMuted
                        ? _t('Навсегда', 'Forever')
                        : policy.mutedUntil == null
                        ? _t('Не отключены', 'Not muted')
                        : '${_formatDate(policy.mutedUntil!)}, ${_formatTime(policy.mutedUntil!)}',
                  ),
                  onTap: _saving
                      ? null
                      : () async {
                          final until = await ChatMuteDurationSheet.show(
                            context,
                            serverNow: widget.coordinator.serverNow,
                            isRussian: widget.isRussian,
                          );
                          if (until != null) {
                            await _apply(
                              ChatNotificationPolicyPatch.muteUntil(until),
                            );
                          }
                        },
                ),
                SwitchListTile.adaptive(
                  title: Text(_t('Показывать текст', 'Show preview')),
                  value: policy.showPreview,
                  onChanged: _saving
                      ? null
                      : (value) => _apply(
                          ChatNotificationPolicyPatch(showPreview: value),
                        ),
                ),
                ListTile(
                  title: Text(_t('Звук', 'Sound')),
                  subtitle: Text(
                    policy.soundId == null || policy.soundId == 'default'
                        ? _t('По умолчанию', 'Default')
                        : policy.soundId == 'none'
                        ? _t('Без звука', 'None')
                        : policy.soundId!,
                  ),
                  onTap: _saving
                      ? null
                      : () async {
                          final sound = await showModalBottomSheet<String>(
                            context: context,
                            builder: (context) => SafeArea(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ListTile(
                                    title: Text(_t('По умолчанию', 'Default')),
                                    onTap: () =>
                                        Navigator.pop(context, 'default'),
                                  ),
                                  ListTile(
                                    title: Text(_t('Мягкий', 'Soft')),
                                    onTap: () => Navigator.pop(context, 'soft'),
                                  ),
                                  ListTile(
                                    title: Text(_t('Без звука', 'None')),
                                    onTap: () => Navigator.pop(context, 'none'),
                                  ),
                                ],
                              ),
                            ),
                          );
                          if (sound != null) {
                            await _apply(
                              ChatNotificationPolicyPatch(soundId: sound),
                            );
                          }
                        },
                ),
                SwitchListTile.adaptive(
                  title: Text(_t('Упоминания', 'Mentions')),
                  subtitle: Text(
                    _t('Приходят даже без звука', 'Can bypass chat mute'),
                  ),
                  value: policy.notifyOnDirectMentions,
                  onChanged: _saving
                      ? null
                      : (value) => _apply(
                          ChatNotificationPolicyPatch(
                            notifyOnDirectMentions: value,
                          ),
                        ),
                ),
                SwitchListTile.adaptive(
                  title: Text(_t('Ответы', 'Replies')),
                  subtitle: Text(
                    _t('Ответы на мои сообщения', 'Replies to my messages'),
                  ),
                  value: policy.notifyOnReplies,
                  onChanged: _saving
                      ? null
                      : (value) => _apply(
                          ChatNotificationPolicyPatch(notifyOnReplies: value),
                        ),
                ),
                if (widget.chatType != 'personal')
                  SwitchListTile.adaptive(
                    title: Text(_t('Цепочки', 'Threads')),
                    value: policy.notifyOnFollowedThreads,
                    onChanged: _saving
                        ? null
                        : (value) => _apply(
                            ChatNotificationPolicyPatch(
                              notifyOnFollowedThreads: value,
                            ),
                          ),
                  ),
                if (widget.chatType != 'channel')
                  SwitchListTile.adaptive(
                    title: Text(_t('Звонки', 'Calls')),
                    value: policy.notifyOnCalls,
                    onChanged: _saving
                        ? null
                        : (value) => _apply(
                            ChatNotificationPolicyPatch(notifyOnCalls: value),
                          ),
                  ),
                SwitchListTile.adaptive(
                  title: Text(_t('Закреплённые сообщения', 'Pinned messages')),
                  value: policy.notifyOnPinnedMessages,
                  onChanged: _saving
                      ? null
                      : (value) => _apply(
                          ChatNotificationPolicyPatch(
                            notifyOnPinnedMessages: value,
                          ),
                        ),
                ),
                SwitchListTile.adaptive(
                  title: Text(_t('Истории', 'Stories')),
                  value: policy.notifyOnStories,
                  onChanged: _saving
                      ? null
                      : (value) => _apply(
                          ChatNotificationPolicyPatch(notifyOnStories: value),
                        ),
                ),
                SwitchListTile.adaptive(
                  title: const Text('Badge'),
                  value: policy.includeInBadge,
                  onChanged: _saving
                      ? null
                      : (value) => _apply(
                          ChatNotificationPolicyPatch(includeInBadge: value),
                        ),
                ),
                ListTile(
                  leading: const Icon(CupertinoIcons.refresh),
                  title: Text(_t('Сбросить настройки', 'Reset to default')),
                  onTap: _saving
                      ? null
                      : () async {
                          setState(() => _saving = true);
                          try {
                            final next = await widget.coordinator.reset(
                              widget.chatId,
                            );
                            if (mounted) setState(() => _policy = next);
                          } finally {
                            if (mounted) setState(() => _saving = false);
                          }
                        },
                ),
              ],
            ),
    );
  }
}

String _formatTime(DateTime value) {
  final local = value.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

String _formatDate(DateTime value) {
  final local = value.toLocal();
  return '${local.day.toString().padLeft(2, '0')}.${local.month.toString().padLeft(2, '0')}.${local.year}';
}
