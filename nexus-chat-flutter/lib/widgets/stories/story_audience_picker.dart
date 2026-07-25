import 'package:flutter/material.dart';

import '../../models/story.dart';
import '../../models/user.dart';
import '../avatar.dart';

Future<StoryAudienceDraft?> showStoryAudiencePicker({
  required BuildContext context,
  required StoryAudienceDraft initial,
  required Future<List<User>> Function() loadContacts,
  required bool isRussian,
  StoryChannelInfo? newsChannel,
}) {
  return showDialog<StoryAudienceDraft>(
    context: context,
    builder: (context) => _StoryAudienceDialog(
      initial: initial,
      loadContacts: loadContacts,
      isRussian: isRussian,
      newsChannel: newsChannel,
    ),
  );
}

class _StoryAudienceDialog extends StatefulWidget {
  final StoryAudienceDraft initial;
  final Future<List<User>> Function() loadContacts;
  final bool isRussian;
  final StoryChannelInfo? newsChannel;

  const _StoryAudienceDialog({
    required this.initial,
    required this.loadContacts,
    required this.isRussian,
    required this.newsChannel,
  });

  @override
  State<_StoryAudienceDialog> createState() => _StoryAudienceDialogState();
}

class _StoryAudienceDialogState extends State<_StoryAudienceDialog> {
  static const _contactsExceptMode = 'contacts_except';

  late String _mode;
  late final Set<String> _selectedIds;
  late final Set<String> _excludedIds;
  late final Future<List<User>> _contactsFuture;

  bool get _isRu => widget.isRussian;
  bool get _isContactPickerMode =>
      _mode == 'selected' || _mode == _contactsExceptMode;
  bool get _canPublishNewsChannel => widget.newsChannel?.canPublish == true;
  bool get _submitDisabled =>
      (_mode == 'selected' && _selectedIds.isEmpty) ||
      (_mode == _contactsExceptMode && _excludedIds.isEmpty);

  @override
  void initState() {
    super.initState();
    final initialAudience = widget.initial.audience.trim().toLowerCase();
    _mode =
        initialAudience == 'global' &&
            widget.initial.channelId?.trim().isNotEmpty == true &&
            _canPublishNewsChannel
        ? 'global_channel'
        : initialAudience == 'contacts' &&
              widget.initial.excludeUserIds.isNotEmpty
        ? _contactsExceptMode
        : initialAudience == 'selected'
        ? 'selected'
        : 'contacts';
    _selectedIds = widget.initial.includeUserIds.toSet();
    _excludedIds = widget.initial.excludeUserIds.toSet();
    _contactsFuture = widget.loadContacts();
  }

  StoryAudienceDraft _draft() {
    if (_mode == 'selected') {
      return StoryAudienceDraft.selected(
        List<String>.unmodifiable(_selectedIds),
      );
    }
    if (_mode == _contactsExceptMode) {
      return StoryAudienceDraft.contactsExcept(
        List<String>.unmodifiable(_excludedIds),
      );
    }
    if (_mode == 'global_channel') {
      final channelId = widget.newsChannel?.id.trim() ?? '';
      return StoryAudienceDraft.globalChannel(channelId);
    }
    return const StoryAudienceDraft.contacts();
  }

  void _submit() {
    if (_submitDisabled) return;
    Navigator.pop(context, _draft());
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: Text(_isRu ? 'Кто увидит статус' : 'Who can see this status'),
      content: SizedBox(
        width: (size.width - 48).clamp(280.0, 460.0).toDouble(),
        child: FutureBuilder<List<User>>(
          future: _contactsFuture,
          builder: (context, snapshot) {
            final contacts = snapshot.data ?? const <User>[];
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _AudienceChoiceTile(
                  selected: _mode == 'contacts',
                  onTap: () => setState(() => _mode = 'contacts'),
                  title: Text(_isRu ? 'Мои контакты' : 'My contacts'),
                  subtitle: Text(
                    _isRu
                        ? 'Статус увидят ваши контакты и общие чаты'
                        : 'Visible to your contacts and shared chats',
                  ),
                ),
                if (_canPublishNewsChannel)
                  _AudienceChoiceTile(
                    selected: _mode == 'global_channel',
                    onTap: () => setState(() => _mode = 'global_channel'),
                    title: Text(
                      _isRu
                          ? 'Канал ${widget.newsChannel!.title}'
                          : '${widget.newsChannel!.title} channel',
                    ),
                    subtitle: Text(
                      _isRu
                          ? 'Новостной статус увидят все пользователи Nexus'
                          : 'News status visible to all Nexus users',
                    ),
                  ),
                _AudienceChoiceTile(
                  selected: _mode == _contactsExceptMode,
                  onTap: () => setState(() => _mode = _contactsExceptMode),
                  title: Text(
                    _isRu ? 'Контакты, кроме...' : 'My contacts except...',
                  ),
                  subtitle: Text(
                    _excludedIds.isEmpty
                        ? (_isRu
                              ? 'Выберите, от кого скрыть статус'
                              : 'Choose who cannot see this status')
                        : (_isRu
                              ? 'Скрыто от: ${_excludedIds.length}'
                              : 'Hidden from: ${_excludedIds.length}'),
                  ),
                ),
                _AudienceChoiceTile(
                  selected: _mode == 'selected',
                  onTap: () => setState(() => _mode = 'selected'),
                  title: Text(_isRu ? 'Только выбранные' : 'Only selected'),
                  subtitle: Text(
                    _selectedIds.isEmpty
                        ? (_isRu
                              ? 'Выберите хотя бы один контакт'
                              : 'Select at least one contact')
                        : (_isRu
                              ? 'Выбрано: ${_selectedIds.length}'
                              : 'Selected: ${_selectedIds.length}'),
                  ),
                ),
                if (_isContactPickerMode) ...[
                  const Divider(height: 18),
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const Padding(
                      padding: EdgeInsets.all(18),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else if (contacts.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _isRu
                            ? 'Сначала добавьте контакты'
                            : 'Add contacts first',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 260),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: contacts.length,
                        itemBuilder: (context, index) {
                          final user = contacts[index];
                          final activeIds = _mode == _contactsExceptMode
                              ? _excludedIds
                              : _selectedIds;
                          final checked = activeIds.contains(user.id);
                          return CheckboxListTile(
                            value: checked,
                            onChanged: (_) {
                              setState(() {
                                checked
                                    ? activeIds.remove(user.id)
                                    : activeIds.add(user.id);
                              });
                            },
                            secondary: Avatar(
                              url: user.avatarUrl,
                              name: _displayName(user),
                              radius: 18,
                            ),
                            title: Text(
                              _displayName(user),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: user.username.trim().isEmpty
                                ? null
                                : Text(
                                    '@${user.username.trim()}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                          );
                        },
                      ),
                    ),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_isRu ? 'Отмена' : 'Cancel'),
        ),
        FilledButton(
          onPressed: _submitDisabled ? null : _submit,
          child: Text(_isRu ? 'Готово' : 'Done'),
        ),
      ],
    );
  }
}

class _AudienceChoiceTile extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  final Widget title;
  final Widget subtitle;

  const _AudienceChoiceTile({
    required this.selected,
    required this.onTap,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DefaultTextStyle.merge(
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      child: title,
                    ),
                    const SizedBox(height: 2),
                    DefaultTextStyle.merge(
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      child: subtitle,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _displayName(User user) {
  final displayName = user.displayName.trim();
  if (displayName.isNotEmpty) return displayName;
  final username = user.username.trim();
  if (username.isNotEmpty) return username;
  return 'Nexus';
}
