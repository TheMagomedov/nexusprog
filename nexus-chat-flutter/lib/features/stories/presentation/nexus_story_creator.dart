import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/tokens.dart';
import '../domain/nexus_story_models.dart';
import '../domain/nexus_story_upload.dart';
import 'nexus_story_editor.dart';

typedef NexusStorySourceHook = Future<NexusStoryUploadAsset?> Function();
typedef NexusStoryPrivacyEditor =
    FutureOr<NexusStoryPrivacyRule> Function(NexusStoryPrivacyRule current);

@immutable
class NexusStoryCreatorResult {
  NexusStoryCreatorResult({
    required this.asset,
    required List<NexusStoryOverlayEntity> overlays,
    required this.caption,
    required this.privacy,
    required this.lifetime,
  }) : overlays = List<NexusStoryOverlayEntity>.unmodifiable(overlays);

  final NexusStoryUploadAsset asset;
  final List<NexusStoryOverlayEntity> overlays;
  final NexusAttributedTextSnapshot? caption;
  final NexusStoryPrivacyRule privacy;
  final NexusStoryLifetime lifetime;
}

enum NexusStoryCreatorStep { source, editor, privacy, lifetime }

class NexusStoryCreator extends StatefulWidget {
  const NexusStoryCreator({
    super.key,
    required this.previewBuilder,
    required this.onPublish,
    this.initialAsset,
    this.onCamera,
    this.onGallery,
    this.onEditPrivacy,
    this.onClose,
    this.initialPrivacy,
    this.initialLifetime,
  });

  final NexusStoryUploadAsset? initialAsset;
  final NexusStorySourceHook? onCamera;
  final NexusStorySourceHook? onGallery;
  final NexusStoryAssetPreviewBuilder previewBuilder;
  final FutureOr<void> Function(NexusStoryCreatorResult result) onPublish;
  final NexusStoryPrivacyEditor? onEditPrivacy;
  final VoidCallback? onClose;
  final NexusStoryPrivacyRule? initialPrivacy;
  final NexusStoryLifetime? initialLifetime;

  @override
  State<NexusStoryCreator> createState() => _NexusStoryCreatorState();
}

class _NexusStoryCreatorState extends State<NexusStoryCreator> {
  late final NexusStoryEditorController _editor;
  late final TextEditingController _caption;
  late NexusStoryPrivacyRule _privacy;
  late NexusStoryLifetime _lifetime;
  late NexusStoryCreatorStep _step;
  NexusStoryUploadAsset? _asset;
  bool _sourceLoading = false;
  bool _publishing = false;

  @override
  void initState() {
    super.initState();
    _editor = NexusStoryEditorController();
    _editor.addListener(_editorChanged);
    _caption = TextEditingController();
    _asset = widget.initialAsset;
    _step = _asset == null
        ? NexusStoryCreatorStep.source
        : NexusStoryCreatorStep.editor;
    _privacy =
        widget.initialPrivacy ??
        NexusStoryPrivacyRule(audience: NexusStoryAudience.everyone);
    _lifetime = widget.initialLifetime ?? NexusStoryHoursLifetime(24);
  }

  @override
  void dispose() {
    _editor.removeListener(_editorChanged);
    _editor.dispose();
    _caption.dispose();
    super.dispose();
  }

  void _editorChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _choose(NexusStorySourceHook? source) async {
    if (source == null || _sourceLoading) return;
    setState(() => _sourceLoading = true);
    try {
      final asset = await source();
      if (!mounted || asset == null) return;
      setState(() {
        _asset = asset;
        _step = NexusStoryCreatorStep.editor;
      });
    } finally {
      if (mounted) setState(() => _sourceLoading = false);
    }
  }

  void _addOverlay(NexusStoryOverlayKind kind, String payload) {
    final index = _editor.entities.length;
    _editor.add(
      NexusStoryOverlayEntity(
        id: nexusStoryOverlayId(),
        kind: kind,
        normalizedFrame: Rect.fromCenter(
          center: Offset(.5, .4 + (index % 3) * .08),
          width: kind == NexusStoryOverlayKind.emoji ? .20 : .55,
          height: kind == NexusStoryOverlayKind.emoji ? .12 : .10,
        ),
        rotation: 0,
        scale: 1,
        zIndex: index,
        payload: payload,
      ),
    );
  }

  Future<void> _publish() async {
    final asset = _asset;
    if (asset == null || _publishing) return;
    setState(() => _publishing = true);
    final text = _caption.text.trim();
    try {
      await Future<void>.sync(
        () => widget.onPublish(
          NexusStoryCreatorResult(
            asset: asset,
            overlays: _editor.entities,
            caption: text.isEmpty
                ? null
                : NexusAttributedTextSnapshot(plainText: text),
            privacy: _privacy,
            lifetime: _lifetime,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  void _back() {
    switch (_step) {
      case NexusStoryCreatorStep.source:
        widget.onClose?.call();
      case NexusStoryCreatorStep.editor:
        if (widget.initialAsset != null) {
          widget.onClose?.call();
        } else {
          setState(() => _step = NexusStoryCreatorStep.source);
        }
      case NexusStoryCreatorStep.privacy:
        setState(() => _step = NexusStoryCreatorStep.editor);
      case NexusStoryCreatorStep.lifetime:
        setState(() => _step = NexusStoryCreatorStep.privacy);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: NexusColorTokens.canvas,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        leading: IconButton(
          onPressed: _back,
          tooltip: 'Назад',
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(_title),
        actions: [
          if (_step == NexusStoryCreatorStep.editor) ...[
            IconButton(
              onPressed: _editor.canUndo ? _editor.undo : null,
              tooltip: 'Отменить',
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              onPressed: _editor.canRedo ? _editor.redo : null,
              tooltip: 'Повторить',
              icon: const Icon(Icons.redo_rounded),
            ),
          ],
        ],
      ),
      body: AnimatedSwitcher(
        duration: NexusMotionTokens.reflow,
        switchInCurve: NexusMotionTokens.standard,
        child: switch (_step) {
          NexusStoryCreatorStep.source => _buildSources(),
          NexusStoryCreatorStep.editor => _buildEditor(),
          NexusStoryCreatorStep.privacy => NexusStoryPrivacyPicker(
            key: const ValueKey<String>('story-privacy-step'),
            value: _privacy,
            onChanged: (value) => setState(() => _privacy = value),
            onEditRule: widget.onEditPrivacy,
          ),
          NexusStoryCreatorStep.lifetime => NexusStoryLifetimePicker(
            key: const ValueKey<String>('story-lifetime-step'),
            value: _lifetime,
            onChanged: (value) => setState(() => _lifetime = value),
          ),
        },
      ),
      bottomNavigationBar: _step == NexusStoryCreatorStep.source
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: NexusGlassButton(
                key: const ValueKey<String>('story-creator-primary'),
                height: 52,
                loading: _publishing,
                onPressed: _publishing
                    ? null
                    : _step == NexusStoryCreatorStep.editor
                    ? () =>
                          setState(() => _step = NexusStoryCreatorStep.privacy)
                    : _step == NexusStoryCreatorStep.privacy
                    ? () =>
                          setState(() => _step = NexusStoryCreatorStep.lifetime)
                    : _publish,
                emphasis: NexusGlassEmphasis.emphasized,
                semanticLabel: _step == NexusStoryCreatorStep.lifetime
                    ? 'Опубликовать историю'
                    : 'Продолжить',
                child: Text(
                  _step == NexusStoryCreatorStep.lifetime
                      ? 'Опубликовать'
                      : 'Продолжить',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
    );
  }

  String get _title => switch (_step) {
    NexusStoryCreatorStep.source => 'Новая история',
    NexusStoryCreatorStep.editor => 'Редактор',
    NexusStoryCreatorStep.privacy => 'Кто увидит',
    NexusStoryCreatorStep.lifetime => 'Срок жизни',
  };

  Widget _buildSources() {
    return Center(
      key: const ValueKey<String>('story-source-step'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.auto_stories_rounded,
                color: NexusColorTokens.cyan,
                size: 58,
              ),
              const SizedBox(height: 24),
              NexusGlassButton(
                key: const ValueKey<String>('story-source-camera'),
                height: 54,
                onPressed: widget.onCamera == null
                    ? null
                    : () => _choose(widget.onCamera),
                loading: _sourceLoading,
                semanticLabel: 'Создать историю через камеру',
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.camera_alt_rounded),
                    SizedBox(width: 10),
                    Text('Камера'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              NexusGlassButton(
                key: const ValueKey<String>('story-source-gallery'),
                height: 54,
                onPressed: widget.onGallery == null
                    ? null
                    : () => _choose(widget.onGallery),
                loading: _sourceLoading,
                semanticLabel: 'Выбрать фото или видео из галереи',
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.photo_library_rounded),
                    SizedBox(width: 10),
                    Text('Галерея'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditor() {
    final asset = _asset!;
    return Column(
      key: const ValueKey<String>('story-editor-step'),
      children: [
        Expanded(
          child: NexusStoryEditorCanvas(
            asset: asset,
            controller: _editor,
            previewBuilder: widget.previewBuilder,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            key: const ValueKey<String>('story-caption'),
            controller: _caption,
            minLines: 1,
            maxLines: 3,
            maxLength: 2048,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Добавить подпись…',
              hintStyle: const TextStyle(color: Colors.white54),
              filled: true,
              fillColor: NexusColorTokens.elevatedSurface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              _EditorTool(
                icon: Icons.text_fields_rounded,
                label: 'Текст',
                onTap: () => _addOverlay(NexusStoryOverlayKind.text, 'Текст'),
              ),
              _EditorTool(
                icon: Icons.emoji_emotions_rounded,
                label: 'Emoji',
                onTap: () => _addOverlay(NexusStoryOverlayKind.emoji, '😍'),
              ),
              _EditorTool(
                icon: Icons.alternate_email_rounded,
                label: 'Упоминание',
                onTap: () =>
                    _addOverlay(NexusStoryOverlayKind.mention, '@username'),
              ),
              _EditorTool(
                icon: Icons.link_rounded,
                label: 'Ссылка',
                onTap: () =>
                    _addOverlay(NexusStoryOverlayKind.link, 'nexus.app'),
              ),
              _EditorTool(
                icon: Icons.location_on_rounded,
                label: 'Место',
                onTap: () =>
                    _addOverlay(NexusStoryOverlayKind.location, 'Локация'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class NexusStoryPrivacyPicker extends StatelessWidget {
  const NexusStoryPrivacyPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.onEditRule,
  });

  final NexusStoryPrivacyRule value;
  final ValueChanged<NexusStoryPrivacyRule> onChanged;
  final NexusStoryPrivacyEditor? onEditRule;

  Future<void> _edit() async {
    final editor = onEditRule;
    if (editor == null) return;
    onChanged(await Future<NexusStoryPrivacyRule>.sync(() => editor(value)));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        for (final audience in NexusStoryAudience.values)
          _AudienceRow(
            audience: audience,
            selected: value.audience == audience,
            summary: _privacySummary(value, audience),
            onTap: () {
              onChanged(
                NexusStoryPrivacyRule(
                  audience: audience,
                  includedUserIds: value.includedUserIds,
                  excludedUserIds: value.excludedUserIds,
                  allowReplies: value.allowReplies,
                  allowSharing: value.allowSharing,
                ),
              );
            },
          ),
        const Divider(color: NexusColorTokens.separator),
        ListTile(
          key: const ValueKey<String>('story-privacy-exceptions'),
          leading: const Icon(Icons.person_off_rounded),
          title: const Text('Исключения'),
          subtitle: Text(
            value.excludedUserIds.isEmpty
                ? 'Нет исключений'
                : 'Исключено: ${value.excludedUserIds.length}',
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onEditRule == null ? null : _edit,
        ),
        SwitchListTile.adaptive(
          title: const Text('Разрешить ответы'),
          value: value.allowReplies,
          onChanged: (enabled) => onChanged(
            NexusStoryPrivacyRule(
              audience: value.audience,
              includedUserIds: value.includedUserIds,
              excludedUserIds: value.excludedUserIds,
              allowReplies: enabled,
              allowSharing: value.allowSharing,
            ),
          ),
        ),
        SwitchListTile.adaptive(
          title: const Text('Разрешить пересылку'),
          value: value.allowSharing,
          onChanged: (enabled) => onChanged(
            NexusStoryPrivacyRule(
              audience: value.audience,
              includedUserIds: value.includedUserIds,
              excludedUserIds: value.excludedUserIds,
              allowReplies: value.allowReplies,
              allowSharing: enabled,
            ),
          ),
        ),
      ],
    );
  }
}

class NexusStoryLifetimePicker extends StatelessWidget {
  NexusStoryLifetimePicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final NexusStoryLifetime value;
  final ValueChanged<NexusStoryLifetime> onChanged;
  final List<NexusStoryLifetime> _options = <NexusStoryLifetime>[
    NexusStoryHoursLifetime(6),
    NexusStoryHoursLifetime(12),
    NexusStoryHoursLifetime(24),
    NexusStoryHoursLifetime(48),
    const NexusStoryProfilePermanentLifetime(),
  ];

  @override
  Widget build(BuildContext context) {
    return RadioGroup<NexusStoryLifetime>(
      groupValue: value,
      onChanged: (selected) {
        if (selected != null) onChanged(selected);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              'Таймер истечения рассчитывается сервером.',
              style: TextStyle(color: NexusColorTokens.secondaryText),
            ),
          ),
          for (final option in _options)
            RadioListTile<NexusStoryLifetime>(
              key: ValueKey<String>('story-lifetime-${_lifetimeKey(option)}'),
              value: option,
              title: Text(_lifetimeTitle(option)),
              secondary: Icon(
                option.isProfilePermanent
                    ? Icons.push_pin_rounded
                    : Icons.schedule_rounded,
              ),
            ),
        ],
      ),
    );
  }
}

class _AudienceRow extends StatelessWidget {
  const _AudienceRow({
    required this.audience,
    required this.selected,
    required this.summary,
    required this.onTap,
  });

  final NexusStoryAudience audience;
  final bool selected;
  final String summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: ValueKey<String>('story-audience-${audience.name}'),
      leading: Icon(_audienceIcon(audience)),
      title: Text(_audienceTitle(audience)),
      subtitle: Text(summary),
      trailing: selected
          ? const Icon(Icons.check_circle_rounded, color: NexusColorTokens.blue)
          : const Icon(Icons.circle_outlined),
      selected: selected,
      onTap: onTap,
    );
  }
}

class _EditorTool extends StatelessWidget {
  const _EditorTool({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: NexusGlassIconButton(icon: icon, onPressed: onTap, tooltip: label),
    );
  }
}

String _audienceTitle(NexusStoryAudience audience) => switch (audience) {
  NexusStoryAudience.everyone => 'Все',
  NexusStoryAudience.contacts => 'Мои контакты',
  NexusStoryAudience.closeFriends => 'Близкие друзья',
  NexusStoryAudience.selectedContacts => 'Выбранные контакты',
};

IconData _audienceIcon(NexusStoryAudience audience) => switch (audience) {
  NexusStoryAudience.everyone => Icons.public_rounded,
  NexusStoryAudience.contacts => Icons.people_alt_rounded,
  NexusStoryAudience.closeFriends => Icons.star_rounded,
  NexusStoryAudience.selectedContacts => Icons.person_add_alt_1_rounded,
};

String _privacySummary(
  NexusStoryPrivacyRule rule,
  NexusStoryAudience audience,
) {
  if (audience != rule.audience) return _audienceTitle(audience);
  return switch (audience) {
    NexusStoryAudience.everyone =>
      rule.excludedUserIds.isEmpty
          ? 'Видно всем'
          : 'Все, кроме ${rule.excludedUserIds.length} пользователей',
    NexusStoryAudience.contacts =>
      rule.excludedUserIds.isEmpty
          ? 'Все контакты'
          : 'Контакты, кроме ${rule.excludedUserIds.length}',
    NexusStoryAudience.closeFriends =>
      '${rule.includedUserIds.length} близких друзей',
    NexusStoryAudience.selectedContacts =>
      'Выбрано ${rule.includedUserIds.length} контактов',
  };
}

String _lifetimeKey(NexusStoryLifetime lifetime) =>
    lifetime is NexusStoryHoursLifetime ? '${lifetime.hours}h' : 'profile';

String _lifetimeTitle(NexusStoryLifetime lifetime) =>
    lifetime is NexusStoryHoursLifetime
    ? '${lifetime.hours} часов'
    : 'Оставить в профиле';
