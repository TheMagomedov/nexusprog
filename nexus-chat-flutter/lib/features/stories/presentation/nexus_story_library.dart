import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design_system/nexus_glass.dart';
import '../../../nexus_system/geometry_registry.dart';
import '../../../nexus_system/tokens.dart';
import '../domain/nexus_story_models.dart';
import '../domain/nexus_story_upload.dart';
import 'nexus_story_editor.dart';
import 'nexus_story_viewer.dart';

typedef NexusStoryIndexedCallback =
    FutureOr<void> Function(NexusStoryItem story, int index);

class NexusStoryProfileGrid extends StatefulWidget {
  const NexusStoryProfileGrid({
    super.key,
    required this.stories,
    required this.onOpen,
    this.onPinChanged,
    this.onEditPrivacy,
    this.onDelete,
    this.onReorder,
    this.onLoadMore,
    this.geometryRegistry,
    this.isOwner = false,
    this.hasMore = false,
  });

  final List<NexusStoryItem> stories;
  final NexusStoryIndexedCallback onOpen;
  final FutureOr<void> Function(NexusStoryItem story, bool pinned)?
  onPinChanged;
  final FutureOr<void> Function(NexusStoryItem story)? onEditPrivacy;
  final FutureOr<void> Function(NexusStoryItem story)? onDelete;
  final FutureOr<void> Function(int oldIndex, int newIndex)? onReorder;
  final Future<void> Function()? onLoadMore;
  final NexusGeometryRegistry? geometryRegistry;
  final bool isOwner;
  final bool hasMore;

  @override
  State<NexusStoryProfileGrid> createState() => _NexusStoryProfileGridState();
}

class _NexusStoryProfileGridState extends State<NexusStoryProfileGrid> {
  late final ScrollController _scrollController;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_checkLoadMore);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_checkLoadMore)
      ..dispose();
    super.dispose();
  }

  Future<void> _checkLoadMore() async {
    if (!widget.hasMore ||
        _loadingMore ||
        widget.onLoadMore == null ||
        !_scrollController.hasClients ||
        _scrollController.position.extentAfter > 480) {
      return;
    }
    _loadingMore = true;
    try {
      await widget.onLoadMore!();
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.stories.isEmpty) {
      return const _EmptyLibrary(
        icon: Icons.auto_stories_outlined,
        title: 'Нет историй в профиле',
      );
    }
    return GridView.builder(
      key: const ValueKey<String>('story-profile-grid'),
      controller: _scrollController,
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 2,
        mainAxisSpacing: 2,
        childAspectRatio: .76,
      ),
      itemCount: widget.stories.length,
      itemBuilder: (context, index) {
        final story = widget.stories[index];
        Widget tile = _ProfileStoryTile(
          story: story,
          isOwner: widget.isOwner,
          onTap: () => widget.onOpen(story, index),
          onPinChanged: widget.onPinChanged == null
              ? null
              : () => widget.onPinChanged!(story, !story.isPinnedToProfile),
          onEditPrivacy: widget.onEditPrivacy == null
              ? null
              : () => widget.onEditPrivacy!(story),
          onDelete: widget.onDelete == null
              ? null
              : () => widget.onDelete!(story),
        );
        final registry = widget.geometryRegistry;
        if (registry != null) {
          tile = NexusGeometryReporter(
            registry: registry,
            kind: NexusGeometryKind.profileStoryCell,
            id: story.id,
            child: tile,
          );
        }
        tile = Hero(
          tag: NexusStoryHeroTag.forStory(story.id),
          child: Material(color: Colors.transparent, child: tile),
        );
        final reorder = widget.onReorder;
        if (reorder != null && widget.isOwner) {
          final baseTile = tile;
          tile = DragTarget<int>(
            onWillAcceptWithDetails: (details) => details.data != index,
            onAcceptWithDetails: (details) {
              Future<void>.sync(() => reorder(details.data, index));
              NexusHapticTokens.perform(NexusHaptic.selection);
            },
            builder: (context, candidates, rejected) => LongPressDraggable<int>(
              data: index,
              feedback: SizedBox(
                width: 120,
                height: 158,
                child: HeroMode(
                  enabled: false,
                  child: Opacity(opacity: .82, child: baseTile),
                ),
              ),
              childWhenDragging: Opacity(opacity: .34, child: baseTile),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: candidates.isEmpty
                      ? null
                      : Border.all(color: NexusColorTokens.blue, width: 2),
                ),
                child: baseTile,
              ),
            ),
          );
        }
        return tile;
      },
    );
  }
}

class _ProfileStoryTile extends StatelessWidget {
  const _ProfileStoryTile({
    required this.story,
    required this.isOwner,
    required this.onTap,
    this.onPinChanged,
    this.onEditPrivacy,
    this.onDelete,
  });

  final NexusStoryItem story;
  final bool isOwner;
  final VoidCallback onTap;
  final VoidCallback? onPinChanged;
  final VoidCallback? onEditPrivacy;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final duration = story.media is NexusStoryVideo
        ? (story.media as NexusStoryVideo).duration
        : null;
    return Semantics(
      button: true,
      label:
          '${story.media is NexusStoryVideo ? 'Видео' : 'Фото'}, '
          '${story.isPinnedToProfile ? 'закреплено' : 'история'}',
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InkWell(
            key: ValueKey<String>('profile-story-${story.id}'),
            onTap: onTap,
            child: Image.network(
              story.media.thumbnailUri.toString(),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const ColoredBox(
                color: NexusColorTokens.elevatedSurface,
                child: Icon(Icons.broken_image_outlined),
              ),
            ),
          ),
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[Colors.transparent, Color(0x99000000)],
                  ),
                ),
              ),
            ),
          ),
          if (duration != null)
            Positioned(
              left: 6,
              bottom: 6,
              child: _TileBadge(
                icon: Icons.play_arrow_rounded,
                label: _formatDuration(duration),
              ),
            ),
          if (isOwner)
            Positioned(
              right: 5,
              bottom: 5,
              child: _TileBadge(
                icon: Icons.visibility_rounded,
                label: '${story.viewCount}',
              ),
            ),
          Positioned(
            left: 5,
            top: 5,
            child: Row(
              children: [
                _TileIcon(icon: _privacyIcon(story.privacy.audience)),
                if (story.isPinnedToProfile)
                  const _TileIcon(icon: Icons.push_pin_rounded),
              ],
            ),
          ),
          if (isOwner &&
              (onPinChanged != null ||
                  onEditPrivacy != null ||
                  onDelete != null))
            Positioned(
              right: 2,
              top: 2,
              child: PopupMenuButton<_ProfileAction>(
                key: ValueKey<String>('profile-story-menu-${story.id}'),
                tooltip: 'Действия с историей',
                color: NexusColorTokens.elevatedSurface,
                iconColor: Colors.white,
                onSelected: (action) {
                  switch (action) {
                    case _ProfileAction.pin:
                      onPinChanged?.call();
                    case _ProfileAction.privacy:
                      onEditPrivacy?.call();
                    case _ProfileAction.delete:
                      onDelete?.call();
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<_ProfileAction>>[
                  if (onPinChanged != null)
                    PopupMenuItem<_ProfileAction>(
                      value: _ProfileAction.pin,
                      child: Text(
                        story.isPinnedToProfile ? 'Открепить' : 'Закрепить',
                      ),
                    ),
                  if (onEditPrivacy != null)
                    const PopupMenuItem<_ProfileAction>(
                      value: _ProfileAction.privacy,
                      child: Text('Изменить приватность'),
                    ),
                  if (onDelete != null)
                    const PopupMenuItem<_ProfileAction>(
                      value: _ProfileAction.delete,
                      child: Text(
                        'Удалить',
                        style: TextStyle(color: NexusColorTokens.destructive),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

enum NexusStoryArchiveSection { current, expired, pinned, drafts, failed }

class NexusStoryArchive extends StatefulWidget {
  const NexusStoryArchive({
    super.key,
    required this.current,
    required this.expired,
    required this.pinned,
    required this.drafts,
    required this.failedUploads,
    required this.onOpen,
    this.onRepost,
    this.onAddToProfile,
    this.onDelete,
    this.onResumeDraft,
    this.draftPreviewBuilder,
  });

  final List<NexusStoryItem> current;
  final List<NexusStoryItem> expired;
  final List<NexusStoryItem> pinned;
  final List<NexusStoryUploadDraft> drafts;
  final List<NexusStoryUploadDraft> failedUploads;
  final NexusStoryItemCallback onOpen;
  final NexusStoryItemCallback? onRepost;
  final NexusStoryItemCallback? onAddToProfile;
  final NexusStoryItemCallback? onDelete;
  final FutureOr<void> Function(NexusStoryUploadDraft draft)? onResumeDraft;
  final NexusStoryAssetPreviewBuilder? draftPreviewBuilder;

  @override
  State<NexusStoryArchive> createState() => _NexusStoryArchiveState();
}

class _NexusStoryArchiveState extends State<NexusStoryArchive>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final TextEditingController _search;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: NexusStoryArchiveSection.values.length,
      vsync: this,
    );
    _search = TextEditingController();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: NexusGlassSurface(
            borderRadius: BorderRadius.circular(NexusCornerTokens.capsule),
            child: TextField(
              key: const ValueKey<String>('story-archive-search'),
              controller: _search,
              onChanged: (value) => setState(() => _query = value.trim()),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Поиск в архиве',
                border: InputBorder.none,
              ),
            ),
          ),
        ),
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: const <Tab>[
            Tab(text: 'Текущие'),
            Tab(text: 'Истёкшие'),
            Tab(text: 'Закреплённые'),
            Tab(text: 'Черновики'),
            Tab(text: 'Ошибки'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _storyGrid(widget.current),
              _storyGrid(widget.expired),
              _storyGrid(widget.pinned),
              _draftGrid(widget.drafts),
              _draftGrid(widget.failedUploads),
            ],
          ),
        ),
      ],
    );
  }

  Widget _storyGrid(List<NexusStoryItem> input) {
    final stories = input
        .where((story) {
          if (_query.isEmpty) return true;
          return (story.caption?.plainText ?? '').toLowerCase().contains(
            _query.toLowerCase(),
          );
        })
        .toList(growable: false);
    if (stories.isEmpty) {
      return const _EmptyLibrary(
        icon: Icons.archive_outlined,
        title: 'В этом разделе пока пусто',
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(3),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 3,
        mainAxisSpacing: 3,
        childAspectRatio: .78,
      ),
      itemCount: stories.length,
      itemBuilder: (context, index) {
        final story = stories[index];
        return _ArchiveStoryTile(
          story: story,
          onOpen: () => widget.onOpen(story),
          onRepost: widget.onRepost == null
              ? null
              : () => widget.onRepost!(story),
          onAddToProfile: widget.onAddToProfile == null
              ? null
              : () => widget.onAddToProfile!(story),
          onDelete: widget.onDelete == null
              ? null
              : () => widget.onDelete!(story),
        );
      },
    );
  }

  Widget _draftGrid(List<NexusStoryUploadDraft> input) {
    final drafts = input
        .where((draft) {
          if (_query.isEmpty) return true;
          return (draft.caption?.plainText ?? '').toLowerCase().contains(
            _query.toLowerCase(),
          );
        })
        .toList(growable: false);
    if (drafts.isEmpty) {
      return const _EmptyLibrary(
        icon: Icons.edit_note_rounded,
        title: 'Нет черновиков',
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(3),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 3,
        mainAxisSpacing: 3,
        childAspectRatio: .78,
      ),
      itemCount: drafts.length,
      itemBuilder: (context, index) {
        final draft = drafts[index];
        return InkWell(
          key: ValueKey<String>('story-draft-${draft.id}'),
          onTap: widget.onResumeDraft == null
              ? null
              : () => widget.onResumeDraft!(draft),
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.draftPreviewBuilder?.call(context, draft.asset) ??
                  const ColoredBox(
                    color: NexusColorTokens.elevatedSurface,
                    child: Icon(Icons.edit_note_rounded, size: 34),
                  ),
              const Positioned(
                left: 6,
                bottom: 6,
                child: _TileBadge(icon: Icons.edit_rounded, label: 'Черновик'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ArchiveStoryTile extends StatelessWidget {
  const _ArchiveStoryTile({
    required this.story,
    required this.onOpen,
    this.onRepost,
    this.onAddToProfile,
    this.onDelete,
  });

  final NexusStoryItem story;
  final VoidCallback onOpen;
  final VoidCallback? onRepost;
  final VoidCallback? onAddToProfile;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        InkWell(
          key: ValueKey<String>('archive-story-${story.id}'),
          onTap: onOpen,
          child: Image.network(
            story.media.thumbnailUri.toString(),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const ColoredBox(
              color: NexusColorTokens.elevatedSurface,
              child: Icon(Icons.broken_image_outlined),
            ),
          ),
        ),
        Positioned(
          right: 1,
          top: 1,
          child: PopupMenuButton<_ArchiveAction>(
            tooltip: 'Действия в архиве',
            color: NexusColorTokens.elevatedSurface,
            onSelected: (action) {
              switch (action) {
                case _ArchiveAction.repost:
                  onRepost?.call();
                case _ArchiveAction.profile:
                  onAddToProfile?.call();
                case _ArchiveAction.delete:
                  onDelete?.call();
              }
            },
            itemBuilder: (_) => <PopupMenuEntry<_ArchiveAction>>[
              if (onRepost != null)
                const PopupMenuItem<_ArchiveAction>(
                  value: _ArchiveAction.repost,
                  child: Text('Опубликовать снова'),
                ),
              if (onAddToProfile != null)
                const PopupMenuItem<_ArchiveAction>(
                  value: _ArchiveAction.profile,
                  child: Text('Добавить в профиль'),
                ),
              if (onDelete != null)
                const PopupMenuItem<_ArchiveAction>(
                  value: _ArchiveAction.delete,
                  child: Text(
                    'Удалить',
                    style: TextStyle(color: NexusColorTokens.destructive),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TileBadge extends StatelessWidget {
  const _TileBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 3),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _TileIcon extends StatelessWidget {
  const _TileIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 3),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: Colors.black54,
          shape: BoxShape.circle,
        ),
        child: SizedBox.square(
          dimension: 22,
          child: Icon(icon, size: 13, color: Colors.white),
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        label: title,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: NexusColorTokens.secondaryText),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(color: NexusColorTokens.secondaryText),
            ),
          ],
        ),
      ),
    );
  }
}

enum _ProfileAction { pin, privacy, delete }

enum _ArchiveAction { repost, profile, delete }

IconData _privacyIcon(NexusStoryAudience audience) => switch (audience) {
  NexusStoryAudience.everyone => Icons.public_rounded,
  NexusStoryAudience.contacts => Icons.people_alt_rounded,
  NexusStoryAudience.closeFriends => Icons.star_rounded,
  NexusStoryAudience.selectedContacts => Icons.person_add_alt_1_rounded,
};

String _formatDuration(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}
