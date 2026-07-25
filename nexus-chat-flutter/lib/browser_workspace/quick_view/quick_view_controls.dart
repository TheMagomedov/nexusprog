import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../design_system/nexus_glass.dart';
import '../domain/quick_view_models.dart';
import 'search_index.dart';

class QuickViewOutlineSheet extends StatelessWidget {
  const QuickViewOutlineSheet({
    super.key,
    required this.items,
    required this.onSelected,
    this.activeBlockIndex,
  });

  final List<QuickViewOutlineItem> items;
  final int? activeBlockIndex;
  final ValueChanged<QuickViewOutlineItem> onSelected;

  @override
  Widget build(BuildContext context) {
    return NexusGlassBottomSheet(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(6, 6, 6, 12),
                child: Text(
                  'Оглавление',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final selected = item.blockIndex == activeBlockIndex;
                    return Semantics(
                      button: true,
                      selected: selected,
                      header: true,
                      child: Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          contentPadding: EdgeInsets.only(
                            left: 8 + (item.level - 1).clamp(0, 5) * 12,
                            right: 8,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: selected
                              ? const Icon(
                                  CupertinoIcons.circle_fill,
                                  size: 8,
                                  color: NexusGlassTokens.accent,
                                )
                              : null,
                          onTap: () => onSelected(item),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class QuickViewAppearanceSheet extends StatelessWidget {
  const QuickViewAppearanceSheet({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final QuickViewAppearance value;
  final ValueChanged<QuickViewAppearance> onChanged;

  QuickViewAppearance _copy({
    double? textScale,
    double? lineHeight,
    QuickViewTheme? theme,
    bool? useSerif,
    bool? hideImages,
  }) => QuickViewAppearance(
    textScale: textScale ?? value.textScale,
    lineHeight: lineHeight ?? value.lineHeight,
    columnWidth: value.columnWidth,
    theme: theme ?? value.theme,
    useSerif: useSerif ?? value.useSerif,
    hideImages: hideImages ?? value.hideImages,
  );

  @override
  Widget build(BuildContext context) {
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final systemTextScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final preferredHeight = 320 + ((systemTextScale - 1).clamp(0.0, 2.0) * 180);
    final maximumHeight = math.max(220.0, viewportHeight * 0.82 - 40);
    final contentHeight = math.min(preferredHeight, maximumHeight);
    return NexusGlassBottomSheet(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: contentHeight,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Оформление текста',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    const Text('A', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: Slider(
                        value: value.textScale.clamp(0.8, 1.6),
                        min: 0.8,
                        max: 1.6,
                        divisions: 8,
                        label: '${(value.textScale * 100).round()}%',
                        onChanged: (next) => onChanged(_copy(textScale: next)),
                      ),
                    ),
                    const Text('A', style: TextStyle(fontSize: 22)),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: QuickViewTheme.values
                      .map(
                        (theme) => ChoiceChip(
                          label: Text(_themeLabel(theme)),
                          selected: theme == value.theme,
                          onSelected: (_) => onChanged(_copy(theme: theme)),
                        ),
                      )
                      .toList(growable: false),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Шрифт с засечками'),
                    value: value.useSerif,
                    onChanged: (next) => onChanged(_copy(useSerif: next)),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Скрыть изображения'),
                    value: value.hideImages,
                    onChanged: (next) => onChanged(_copy(hideImages: next)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _themeLabel(QuickViewTheme theme) => switch (theme) {
    QuickViewTheme.automatic => 'Авто',
    QuickViewTheme.dark => 'Тёмная',
    QuickViewTheme.light => 'Светлая',
    QuickViewTheme.sepia => 'Сепия',
  };
}

class QuickViewSearchBar extends StatelessWidget {
  const QuickViewSearchBar({
    super.key,
    required this.controller,
    required this.textController,
    required this.onClose,
  });

  final QuickViewSearchController controller;
  final TextEditingController textController;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = 48 + ((textScale - 1).clamp(0.0, 1.0) * 12);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => NexusGlassSurface(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        borderRadius: BorderRadius.circular(22),
        child: Row(
          children: [
            const Icon(CupertinoIcons.search, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: textController,
                autofocus: true,
                decoration: const InputDecoration.collapsed(
                  hintText: 'Найти в статье',
                ),
                onChanged: controller.updateQuery,
              ),
            ),
            Text(
              controller.matches.isEmpty
                  ? '0'
                  : '${controller.currentIndex + 1}/${controller.matches.length}',
              style: const TextStyle(
                color: NexusGlassTokens.secondaryText,
                fontSize: 12,
              ),
            ),
            IconButton(
              tooltip: 'Предыдущее совпадение',
              onPressed: controller.matches.isEmpty
                  ? null
                  : controller.previous,
              icon: const Icon(CupertinoIcons.chevron_up, size: 17),
            ),
            IconButton(
              tooltip: 'Следующее совпадение',
              onPressed: controller.matches.isEmpty ? null : controller.next,
              icon: const Icon(CupertinoIcons.chevron_down, size: 17),
            ),
            IconButton(
              tooltip: 'Закрыть поиск',
              onPressed: onClose,
              icon: const Icon(CupertinoIcons.xmark, size: 17),
            ),
          ],
        ),
      ),
    );
  }
}
