import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/nexus_glass.dart';
import '../../nexus_system/tokens.dart';
import '../attachment_models.dart';
import '../attachment_module.dart';

class NexusAttachmentCategoryDock extends StatefulWidget {
  const NexusAttachmentCategoryDock({
    super.key,
    required this.selectedCategory,
    required this.onSelected,
    required this.isRussian,
    this.enabled = true,
    this.allowedCategories = AttachmentCategory.values,
  });

  final AttachmentCategory selectedCategory;
  final ValueChanged<AttachmentCategory> onSelected;
  final bool isRussian;
  final bool enabled;
  final List<AttachmentCategory> allowedCategories;

  @override
  State<NexusAttachmentCategoryDock> createState() =>
      _NexusAttachmentCategoryDockState();
}

class _NexusAttachmentCategoryDockState
    extends State<NexusAttachmentCategoryDock>
    with SingleTickerProviderStateMixin {
  static const double _itemExtent = 78;
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _blobController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  )..addListener(_handleBlobTick);
  late double _blobFrom = _selectedIndex(widget).toDouble();
  late double _blobTarget = _blobFrom;
  bool _selectionHapticPending = false;
  bool _reduceMotion = false;

  static int _selectedIndex(NexusAttachmentCategoryDock widget) {
    final categories = <AttachmentCategory>[
      for (final category in AttachmentCategory.values)
        if (widget.allowedCategories.contains(category)) category,
    ];
    return math.max(0, categories.indexOf(widget.selectedCategory));
  }

  double get _blobPosition {
    final t = _reduceMotion
        ? _blobController.value
        : NexusMotionTokens.emphasized.transform(_blobController.value);
    return _blobFrom + ((_blobTarget - _blobFrom) * t);
  }

  void _handleBlobTick() {
    if (_selectionHapticPending && _blobController.value >= 0.52) {
      _selectionHapticPending = false;
      unawaited(HapticFeedback.selectionClick());
    }
  }

  @override
  void didUpdateWidget(NexusAttachmentCategoryDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selectionChanged =
        oldWidget.selectedCategory != widget.selectedCategory;
    final categoriesChanged = !_sameCategories(
      oldWidget.allowedCategories,
      widget.allowedCategories,
    );
    if (!selectionChanged && !categoriesChanged) return;
    final current = _blobPosition;
    _blobFrom = current;
    _blobTarget = _selectedIndex(widget).toDouble();
    _blobController.duration = _reduceMotion
        ? NexusMotionTokens.reduceMotion
        : const Duration(milliseconds: 300);
    _selectionHapticPending = selectionChanged;
    _blobController.forward(from: 0);
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelection());
  }

  @override
  void dispose() {
    _blobController
      ..removeListener(_handleBlobTick)
      ..dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _revealSelection() {
    if (!mounted || !_scrollController.hasClients) return;
    final categories = _effectiveCategories;
    final index = categories.indexOf(widget.selectedCategory);
    if (index < 0) return;
    final viewport = _scrollController.position.viewportDimension;
    final contentExtent = math.max(viewport, categories.length * _itemExtent);
    final actualExtent = contentExtent / categories.length;
    final target = index * actualExtent + actualExtent / 2 - viewport / 2;
    final offset = target.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    if (_reduceMotion) {
      _scrollController.jumpTo(offset);
    } else {
      _scrollController.animateTo(
        offset,
        duration: const Duration(milliseconds: 240),
        curve: NexusMotionTokens.standard,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = _effectiveCategories;
    if (categories.isEmpty || !categories.contains(widget.selectedCategory)) {
      return const SizedBox.shrink();
    }
    final environment = NexusGlassEnvironment.of(context);
    _reduceMotion = environment.reduceMotion;
    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = math.max(
          constraints.maxWidth,
          categories.length * _itemExtent,
        );
        final actualExtent = contentWidth / categories.length;
        return NexusGlassSurface(
          key: const ValueKey<String>('attachment-category-dock'),
          height: 70,
          borderRadius: BorderRadius.circular(35),
          configuration: const NexusGlassConfiguration(
            tint: Color(0xB3111216),
            borderOpacity: 0.09,
            innerHighlightOpacity: 0.08,
            shadowOpacity: 0.24,
            blurSigma: 20,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(35),
            child: SingleChildScrollView(
              controller: _scrollController,
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: SizedBox(
                width: contentWidth,
                height: 70,
                child: Stack(
                  children: [
                    AnimatedBuilder(
                      animation: _blobController,
                      builder: (context, _) {
                        final blobPosition = _blobPosition.clamp(
                          0.0,
                          math.max(0, categories.length - 1).toDouble(),
                        );
                        final travel = (_blobTarget - _blobFrom).abs();
                        final stretchPhase = environment.reduceMotion
                            ? 0.0
                            : math.sin(math.pi * _blobController.value);
                        final stretch = math.min(
                          actualExtent * 0.54,
                          stretchPhase * (actualExtent * 0.24 + travel * 5),
                        );
                        final blobLeft =
                            actualExtent * blobPosition + 4 - stretch / 2;
                        return Positioned(
                          key: const ValueKey<String>(
                            'attachment-selection-blob',
                          ),
                          left: blobLeft,
                          top: 4,
                          bottom: 4,
                          width: actualExtent - 8 + stretch,
                          child: IgnorePointer(
                            child: RepaintBoundary(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(30),
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: environment.reduceTransparency
                                        ? const <Color>[
                                            Color(0xFF25384D),
                                            Color(0xFF1F2D3D),
                                          ]
                                        : const <Color>[
                                            Color(0x3D5DAEFF),
                                            Color(0x1F0A84FF),
                                          ],
                                  ),
                                  border: Border.all(
                                    color: Colors.white.withValues(
                                      alpha: environment.increaseContrast
                                          ? 0.24
                                          : 0.12,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    Row(
                      children: [
                        for (final category in categories)
                          SizedBox(
                            width: actualExtent,
                            child: _CategoryButton(
                              category: category,
                              selected: category == widget.selectedCategory,
                              isRussian: widget.isRussian,
                              enabled: widget.enabled,
                              onTap: () => widget.onSelected(category),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  List<AttachmentCategory> get _effectiveCategories => <AttachmentCategory>[
    for (final category in AttachmentCategory.values)
      if (widget.allowedCategories.contains(category)) category,
  ];

  static bool _sameCategories(
    List<AttachmentCategory> left,
    List<AttachmentCategory> right,
  ) {
    if (identical(left, right)) return true;
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}

class _CategoryButton extends StatelessWidget {
  const _CategoryButton({
    required this.category,
    required this.selected,
    required this.isRussian,
    required this.enabled,
    required this.onTap,
  });

  final AttachmentCategory category;
  final bool selected;
  final bool isRussian;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = category.title(isRussian: isRussian);
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: selected ? '$label, ${isRussian ? 'выбрано' : 'selected'}' : label,
      child: InkWell(
        key: ValueKey<String>('attachment-category-${category.name}'),
        borderRadius: BorderRadius.circular(30),
        onTap: enabled ? onTap : null,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _categoryIcon(category),
              size: 20,
              color: selected
                  ? NexusGlassTokens.accent
                  : NexusGlassTokens.primaryText.withValues(alpha: 0.62),
            ),
            const SizedBox(height: 4),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                color: selected
                    ? NexusGlassTokens.accent
                    : NexusGlassTokens.primaryText.withValues(alpha: 0.62),
                fontSize: 10,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

IconData _categoryIcon(AttachmentCategory category) => switch (category) {
  AttachmentCategory.gallery => CupertinoIcons.photo_on_rectangle,
  AttachmentCategory.file => CupertinoIcons.doc,
  AttachmentCategory.location => CupertinoIcons.location,
  AttachmentCategory.poll => CupertinoIcons.chart_bar,
  AttachmentCategory.checklist => CupertinoIcons.checkmark_square,
  AttachmentCategory.contact => CupertinoIcons.person_crop_circle,
};
